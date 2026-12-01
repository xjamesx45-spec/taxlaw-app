// 한국거래소 KRX 법무포털(rule.krx.co.kr)에서 유가증권시장·코스닥시장의 상장규정·공시규정과 각 시행세칙을 받아
// 앱 형식(assets/data/kospi_*.json, kosdaq_*.json)으로 저장하고 catalog.json의 kospi/kosdaq 묶음에 넣는다.
// 두 묶음에 함께 들어가는 자본시장법(법·시행령·시행규칙)은 tool/collect.dart가 법제처에서 받는다.
//
// 실행:  dart run tool/collect_krx.dart            (개정된 규정만 받기)
//        dart run tool/collect_krx.dart --force    (전부 다시 받기)
//
// 규정마다 바뀌지 않는 번호(OBOOKID)가 있고, 개정될 때마다 새 BOOKID가 붙는다. BOOKID가 version.
// 본문만 넣는다 (부칙·별표·서식 제외). 출처: 한국거래소 KRX 법무포털.

import 'dart:convert';
import 'dart:io';

const _site = 'https://rule.krx.co.kr';
const krxSource = '한국거래소 KRX 법무포털 (rule.krx.co.kr)';

final _root = File(Platform.script.toFilePath()).parent.parent;
final _outDir = Directory('${_root.path}/assets/data');

class _Rule {
  final String id, obookId, name, kind;
  const _Rule(this.id, this.obookId, this.name, this.kind);
}

class _Family {
  final String id, name;
  final List<_Rule> rules;
  const _Family(this.id, this.name, this.rules);
}

class _Market {
  final String id, name;
  final List<_Family> families;
  const _Market(this.id, this.name, this.families);
}

/// 넣을 규정 (OBOOKID는 KRX 법무포털 목록의 고정 번호)
const markets = [
  _Market('kospi', '유가증권시장', [
    _Family('kospi_listing', '유가증권시장 상장규정', [
      _Rule('kospi_listing', '15', '유가증권시장 상장규정', '규정'),
      _Rule('kospi_listing_detail', '16', '유가증권시장 상장규정 시행세칙', '시행세칙'),
    ]),
    _Family('kospi_disclosure', '유가증권시장 공시규정', [
      _Rule('kospi_disclosure', '12', '유가증권시장 공시규정', '규정'),
      _Rule('kospi_disclosure_detail', '13', '유가증권시장 공시규정 시행세칙', '시행세칙'),
    ]),
  ]),
  _Market('kosdaq', '코스닥시장', [
    _Family('kosdaq_listing', '코스닥시장 상장규정', [
      _Rule('kosdaq_listing', '20', '코스닥시장 상장규정', '규정'),
      _Rule('kosdaq_listing_detail', '112', '코스닥시장 상장규정 시행세칙', '시행세칙'),
    ]),
    _Family('kosdaq_disclosure', '코스닥시장 공시규정', [
      _Rule('kosdaq_disclosure', '17', '코스닥시장 공시규정', '규정'),
      _Rule('kosdaq_disclosure_detail', '110', '코스닥시장 공시규정 시행세칙', '시행세칙'),
    ]),
  ]),
];

/// 두 시장 묶음에 함께 넣는 근거 법률 (tool/collect.dart가 받는다)
const baseLawFamily = 'capital';

Future<void> main(List<String> args) async {
  final force = args.contains('--force');
  final catalogFile = File('${_outDir.path}/catalog.json');
  final catalog = jsonDecode(await catalogFile.readAsString()) as Map<String, dynamic>;
  final oldDocs = <String, Map<String, dynamic>>{};
  for (final g in (catalog['groups'] as List)) {
    for (final l in g['laws']) {
      for (final d in l['docs']) {
        oldDocs[d['id']] = Map<String, dynamic>.from(d);
      }
    }
  }

  final s = await _Session.open();
  var changed = 0, failed = 0;
  try {
    final list = await s.ruleList();
    for (final m in markets) {
      final families = <Map<String, dynamic>>[];
      for (final f in m.families) {
        final docs = <Map<String, dynamic>>[];
        for (final r in f.rules) {
          final prev = oldDocs[r.id];
          try {
            // 같은 OBOOKID에 시행 예정본(시행일 6666 등)이 함께 있으면 지금 시행 중인 것
            final rows = list.where((x) => '${x['OBOOKID']}' == r.obookId).toList()
              ..sort((a, b) => '${b['BOOKID']}'.compareTo('${a['BOOKID']}'));
            final current = rows.where((x) => _date('${x['STARTDT']}').compareTo('2100') < 0).firstOrNull ??
                rows.firstOrNull;
            if (current == null) throw '목록에 없습니다 (OBOOKID ${r.obookId})';
            final bookId = '${current['BOOKID']}';
            final meta = {
              'id': r.id,
              'kind': r.kind,
              'name': r.name,
              'file': '${r.id}.json',
              'version': bookId,
              'effectiveDate': _date('${current['STARTDT']}'),
            };
            final upToDate = prev != null &&
                prev['version'] == bookId &&
                File('${_outDir.path}/${r.id}.json').existsSync();
            if (upToDate && !force) {
              docs.add(meta);
              stdout.writeln('  그대로  ${r.name} ($bookId)');
              continue;
            }
            final html = await s.view(bookId);
            final doc = parseKrxRule(html,
                id: r.id,
                name: r.name,
                kind: r.kind,
                effectiveDate: _date('${current['STARTDT']}'),
                promulgationDate: _date('${current['PROMULDT']}'),
                revision: '제${current['REVCHA']}차 ${current['REVCD']}');
            final articles = (doc['units'] as List).where((u) => u['type'] == 'article').length;
            if (articles < 5) throw '조문이 $articles개뿐입니다. 화면 형식이 바뀌었는지 확인하세요.';
            await File('${_outDir.path}/${r.id}.json').writeAsString(jsonEncode(doc));
            docs.add(meta);
            changed++;
            stdout.writeln('  받음    ${r.name} ($bookId, 조문 $articles개)');
          } catch (e) {
            failed++;
            stderr.writeln('  실패    ${r.name}: $e');
            if (prev != null) docs.add(prev); // 예전 것을 유지
          }
        }
        families.add({'id': f.id, 'name': f.name, 'baseLaw': baseLawFamily, 'docs': docs});
      }
      _putGroup(catalog, m.id, m.name, families);
    }
  } finally {
    s.close();
  }

  if (changed > 0) {
    final now = DateTime.now();
    catalog['updatedAt'] = '${now.year}.${_two(now.month)}.${_two(now.day)}';
  }
  await catalogFile.writeAsString(const JsonEncoder.withIndent('  ').convert(catalog));
  stdout.writeln('완료: 새로 받음 $changed건, 실패 $failed건');
  if (failed > 0) exitCode = 1;
}

/// 묶음의 거래소 규정 법령군만 바꾸고, 같은 묶음의 다른 법령군(자본시장법)은 뒤에 그대로 둔다.
void _putGroup(Map<String, dynamic> catalog, String id, String name, List<Map<String, dynamic>> families) {
  final groups = catalog['groups'] as List;
  final old = groups.where((g) => g['id'] == id).firstOrNull as Map?;
  final mine = {for (final f in families) f['id']};
  final others = [
    for (final l in (old?['laws'] as List? ?? []))
      if (!mine.contains(l['id'])) l,
  ];
  final group = {'id': id, 'name': name, 'laws': [...families, ...others]};
  if (old == null) {
    groups.add(group);
  } else {
    groups[groups.indexOf(old)] = group;
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// "2026. 10. 2." / "2025-07-10" / "2025.11.21." → "20261002"
String _date(String s) {
  final m = RegExp(r'(\d{4})\D+(\d{1,2})\D+(\d{1,2})').firstMatch(s);
  return m == null ? '' : '${m[1]}${_two(int.parse(m[2]!))}${_two(int.parse(m[3]!))}';
}

/// KRX 법무포털 접속 (세션 쿠키 + CSRF 값이 필요하다)
class _Session {
  final HttpClient client;
  final String csrf;
  final List<Cookie> cookies;
  _Session(this.client, this.csrf, this.cookies);

  static Future<_Session> open() async {
    final client = HttpClient()
      ..userAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) taxlaw-app collector'
      ..connectionTimeout = const Duration(seconds: 30);
    final req = await client.getUrl(Uri.parse('$_site/out/index.do'));
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    final m = RegExp(r'''name\s*[:=]\s*["']?_csrf["']?\s*,\s*value\s*:\s*["']([0-9a-f-]{20,})''').firstMatch(body) ??
        RegExp(r'''_csrf[^>]*content="([0-9a-f-]{20,})"''').firstMatch(body) ??
        RegExp(r'([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})').firstMatch(body);
    if (m == null) throw 'KRX 법무포털 접속 확인값(CSRF)을 찾지 못했습니다';
    return _Session(client, m[1]!, res.cookies);
  }

  Future<String> _post(String path, Map<String, String> form) async {
    for (var i = 1;; i++) {
      try {
        final req = await client.postUrl(Uri.parse('$_site$path'));
        req.headers
          ..contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8')
          ..set('X-CSRF-Token', csrf)
          ..set('Referer', '$_site/out/index.do');
        req.cookies.addAll(cookies);
        req.write(Uri(queryParameters: {...form, '_csrf': csrf}).query);
        final res = await req.close().timeout(const Duration(seconds: 120));
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
        return body;
      } on IOException catch (e) {
        if (i >= 3) rethrow;
        stderr.writeln('    재시도 $i/2: $e');
        await Future<void>.delayed(Duration(seconds: 5 * i));
      }
    }
  }

  /// 현행 규정 전체 목록
  Future<List<Map<String, dynamic>>> ruleList() async {
    final j = jsonDecode(await _post('/web/regulation/regulationListData.do',
        {'start': '0', 'limit': '1000', 'pagesize': '1000', 'gbn2': 'out'}));
    final list = [for (final r in (j['result'] as List)) Map<String, dynamic>.from(r)];
    if (list.length < 50) throw '규정 목록이 ${list.length}개뿐입니다';
    return list;
  }

  /// 규정 본문 화면 (HTML)
  Future<String> view(String bookId) =>
      _post('/out/regulation/regulationViewPop.do', {'bookid': bookId, 'noformyn': 'N'});

  void close() => client.close(force: true);
}

// ───────────────────────── 본문 HTML → 앱 형식 ─────────────────────────

const _circled = '①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳㉑㉒㉓㉔㉕㉖㉗㉘㉙㉚㉛㉜㉝㉞㉟㊱㊲㊳㊴㊵㊶㊷㊸㊹㊺㊻㊼㊽㊾㊿';

/// 규정 본문 화면에서 장·절 제목과 조문(항·호·목)을 읽는다. 부칙과 별표는 뺀다.
Map<String, dynamic> parseKrxRule(String html,
    {required String id,
    required String name,
    required String kind,
    String effectiveDate = '',
    String promulgationDate = '',
    String revision = ''}) {
  var start = html.indexOf('id="innerbody"');
  if (start < 0) start = html.indexOf('id="regulCont"');
  if (start < 0) throw '본문(innerbody)이 없습니다';
  var body = html.substring(start);
  for (final stop in ['class="buchik_title"', 'class="byulText"']) {
    final i = body.indexOf(stop);
    if (i > 0) body = body.substring(0, body.lastIndexOf('<', i));
  }

  const mark = '\u0001';
  body = body
      .replaceAll(RegExp(r'<img[^>]*>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<(script|style)[\s\S]*?</\1>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<p[^>]*class="(?:pyun|jang|jeol|gwan)"[^>]*>'), '${mark}H')
      .replaceAll(RegExp(r'</p>'), '\n')
      .replaceAll(RegExp(r'<div[^>]*class="Mjo"[^>]*>'), '${mark}A')
      .replaceAll(RegExp(r'<div[^>]*id="hang"[^>]*>'), '${mark}P')
      .replaceAll(RegExp(r'<div[^>]*id="ho"[^>]*>'), '${mark}I')
      .replaceAll(RegExp(r'<div[^>]*id="mok"[^>]*>'), '${mark}S')
      .replaceAll(RegExp(r'<div[^>]*id="dan"[^>]*>'), '${mark}D')
      .replaceAll(RegExp(r'<div[^>]*class="jotag"[^>]*>'), '${mark}N')
      .replaceAll(RegExp(r'</strong>'), '\u0002')
      .replaceAll(RegExp(r'<br\s*/?>|</tr>|</div>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</t[dh]>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  body = _entities(body);

  final units = <Map<String, dynamic>>[];
  Map<String, dynamic>? art;
  // 지금 글을 덧붙일 곳 (단·조 꼬리표용)
  Map<String, dynamic>? last;

  List paras() => art!['paragraphs'] as List;
  Map<String, dynamic> lastPara() {
    if (paras().isEmpty) paras().add({'n': null, 'text': '', 'items': []});
    return paras().last as Map<String, dynamic>;
  }

  for (final chunk in body.split(mark).skip(1)) {
    if (chunk.isEmpty) continue;
    final type = chunk[0];
    final text = _clean(chunk.substring(1));
    switch (type) {
      case 'H':
        art = null;
        if (text.isNotEmpty) units.add({'type': 'heading', 'text': text.replaceAll('\n', ' ')});
      case 'A':
        final cut = text.indexOf('\u0002');
        final head = (cut < 0 ? '' : text.substring(0, cut)).trim();
        final rest = (cut < 0 ? text : text.substring(cut + 1)).trim();
        final m = RegExp(r'^제\s*(\d+)\s*조(?:\s*의\s*(\d+))?\s*(?:\((.*)\))?$', dotAll: true).firstMatch(head);
        if (m == null) {
          art = null;
          continue;
        }
        art = {
          'type': 'article',
          'no': int.parse(m[1]!),
          if (m[2] != null) 'branch': int.parse(m[2]!),
          'title': (m[3] ?? '').trim(),
          'body': '',
          'paragraphs': <Map<String, dynamic>>[],
        };
        units.add(art);
        if (rest.isNotEmpty && _circled.contains(rest.characters1)) {
          final p = {'n': _circled.indexOf(rest.characters1) + 1, 'text': rest, 'items': []};
          paras().add(p);
          last = p;
        } else {
          art['body'] = rest;
          last = art;
        }
      case 'P' when art != null:
        final n = text.isNotEmpty && _circled.contains(text.characters1) ? _circled.indexOf(text.characters1) + 1 : null;
        final p = {'n': n, 'text': text, 'items': []};
        paras().add(p);
        last = p;
      case 'I' when art != null:
        final m = RegExp(r'^(\d+(?:의\d+)?)\.').firstMatch(text);
        final it = {'n': m?[1] ?? '', 'text': text, 'subs': []};
        (lastPara()['items'] as List).add(it);
        last = it;
      case 'S' when art != null:
        final m = RegExp(r'^([가-힣])\.').firstMatch(text);
        final items = lastPara()['items'] as List;
        if (items.isEmpty) items.add({'n': '', 'text': '', 'subs': []});
        final sub = {'n': m?[1] ?? '', 'text': text};
        ((items.last as Map)['subs'] as List).add(sub);
        last = sub;
      case 'D' || 'N' when art != null && last != null && text.isNotEmpty:
        // 목 아래 (1)·(2), 조 끝의 [본조신설 …] 꼬리표는 바로 앞 글에 줄을 바꿔 붙인다
        final key = last.containsKey('body') && !last.containsKey('items') ? 'body' : 'text';
        final prev = (last[key] as String?) ?? '';
        last[key] = prev.isEmpty ? text : '$prev\n$text';
    }
  }
  // "삭제" 조문처럼 본문 없이 항 하나만 있는 경우 정리
  for (final u in units) {
    if (u['type'] != 'article') continue;
    final ps = u['paragraphs'] as List;
    ps.removeWhere((p) => p['n'] == null && (p['text'] as String).isEmpty && (p['items'] as List).isEmpty);
  }

  return {
    'id': id,
    'name': name,
    'kind': kind,
    'effectiveDate': effectiveDate,
    'promulgationDate': promulgationDate,
    'source': '$krxSource${revision.isEmpty ? '' : ' · $revision'}',
    'units': units,
  };
}

String _entities(String s) => s
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m[1]!)))
    .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)))
    .replaceAll('&amp;', '&');

/// 줄마다 공백을 정리하고 빈 줄을 뺀다
String _clean(String s) => s
    .split('\n')
    .map((l) => l.replaceAll(RegExp(r'[ \t \r]+'), ' ').trim())
    .where((l) => l.isNotEmpty)
    .join('\n');

extension on String {
  String get characters1 => isEmpty ? '' : String.fromCharCode(runes.first);
}
