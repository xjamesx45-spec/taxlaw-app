// 한국회계기준원(KASB) 홈페이지의 기준서 파일(HWP)을 받아 앱 형식(assets/data/kifrs_*.json, kgaap_*.json)으로 저장한다.
//   - K-IFRS: 재무보고를 위한 개념체계, 기업회계기준서 제1001~1117호, 기업회계기준해석서 제2xxx호 (시행 중인 것)
//   - 일반기업회계기준: 재무회계개념체계, 제1~33장, 시행일 및 경과규정
// 본문과 부록(용어의 정의, 적용지침, 시행일과 경과규정)·실무지침만 넣고,
// 적용사례·결론도출근거·기타 참고사항은 넣지 않는다 (기준서의 구성 부분이 아님).
//
// 실행:  dart run tool/collect_kasb.dart            (바뀐 기준서만 받기)
//        dart run tool/collect_kasb.dart --force    (전부 다시 받기)
//
// 출처: 한국회계기준원 (https://www.kasb.or.kr). 앱 화면과 데이터에 출처를 남긴다.
// db.kasb.or.kr(회계기준열람서비스)은 robots.txt로 수집을 막고 있으므로 쓰지 않는다.

import 'dart:convert';
import 'dart:io';

import 'hwp_reader.dart';

const _site = 'https://www.kasb.or.kr';
const _groupId = 'accounting';
const kasbKind = '회계기준서';

final _root = File(Platform.script.toFilePath()).parent.parent;
final _outDir = Directory('${_root.path}/assets/data');

/// 묶음 안의 법령군(검색 범위 4개)
const _families = [
  ('kifrs', 'K-IFRS'),
  ('kifrs_cf', 'K-IFRS 개념체계'),
  ('kgaap', '일반기업회계기준'),
  ('kgaap_cf', '재무회계개념체계'),
];

class _Item {
  final String id, family, name, title, fileNo, fileSeq, fileName;
  _Item(this.id, this.family, this.name, this.title, this.fileNo, this.fileSeq, this.fileName);
  String get version => '$fileNo-$fileSeq';
  String get source => family.startsWith('kifrs')
      ? '한국회계기준원 「한국채택국제회계기준」 (kasb.or.kr). 기준서 본문 한국어판: 국제회계기준재단(IFRS Foundation) 저작물'
      : '한국회계기준원 「일반기업회계기준」 (kasb.or.kr)';
}

Future<void> main(List<String> args) async {
  final force = args.contains('--force');
  // --cache <폴더>: 받은 HWP를 보관했다가 같은 판이면 다시 받지 않는다 (변환 규칙을 고칠 때 편함)
  final ci = args.indexOf('--cache');
  final cache = ci >= 0 ? (Directory(args[ci + 1])..createSync(recursive: true)) : null;
  final catalogFile = File('${_outDir.path}/catalog.json');
  final catalog = jsonDecode(await catalogFile.readAsString()) as Map<String, dynamic>;
  final old = <String, Map<String, dynamic>>{};
  for (final g in catalog['groups'] as List) {
    if (g['id'] != _groupId) continue;
    for (final l in g['laws']) {
      for (final d in l['docs']) {
        old[d['id'] as String] = Map<String, dynamic>.from(d);
      }
    }
  }

  final client = HttpClient()
    ..userAgent = 'Mozilla/5.0 (taxlaw-app collector)'
    ..connectionTimeout = const Duration(seconds: 60);
  final items = <_Item>[
    ..._ifrsItems(await _get(client, '$_site/front/board/ingAccountingList.do')),
    ..._gaapItems(await _get(client, '$_site/front/board/List3003.do')),
  ];
  if (items.length < 60) throw '기준서 목록이 ${items.length}개뿐입니다. 홈페이지 형식이 바뀌었는지 확인하세요.';

  final docsOut = <String, Map<String, dynamic>>{};
  var changed = 0, failed = 0;
  for (final it in items) {
    final file = '${it.id}.json';
    final prev = old[it.id];
    final upToDate =
        prev != null && prev['version'] == it.version && File('${_outDir.path}/$file').existsSync();
    final meta = {
      'id': it.id,
      'kind': kasbKind,
      'name': it.name,
      'title': it.title,
      'file': file,
      'version': it.version,
      'effectiveDate': '',
    };
    if (upToDate && !force) {
      docsOut[it.id] = meta;
      continue;
    }
    try {
      final cached = cache == null ? null : File('${cache.path}/${it.id}_${it.version}.hwp');
      final List<int> bytes;
      if (cached != null && cached.existsSync()) {
        bytes = cached.readAsBytesSync();
      } else {
        bytes = await _download(client, it.fileNo, it.fileSeq);
        cached?.writeAsBytesSync(bytes);
      }
      final doc = buildKasbDoc(readHwp(bytes), it.id, it.name, it.title, it.source);
      if ((doc['paragraphCount'] as int) < 3) throw '문단을 거의 찾지 못했습니다';
      await File('${_outDir.path}/$file').writeAsString(jsonEncode(doc));
      docsOut[it.id] = meta;
      changed++;
      stdout.writeln('  받음  ${it.name} ${it.title} (문단 ${doc['paragraphCount']}개)');
    } catch (e) {
      failed++;
      stderr.writeln('  실패  ${it.name} ${it.title}: $e');
      if (prev != null) docsOut[it.id] = prev; // 실패하면 예전 것을 유지
    }
  }
  client.close();

  // catalog.json 에 "회계기준" 묶음 (법령군 4개)
  String familyOf(String id) => id == 'kifrs_cf'
      ? 'kifrs_cf'
      : id == 'kgaap_cf'
          ? 'kgaap_cf'
          : id.startsWith('kifrs')
              ? 'kifrs'
              : 'kgaap';
  final group = {
    'id': _groupId,
    'name': '회계기준',
    'laws': [
      for (final (fid, fname) in _families)
        {
          'id': fid,
          'name': fname,
          'docs': [
            for (final it in items)
              if (familyOf(it.id) == fid && docsOut[it.id] != null) docsOut[it.id]
          ],
        }
    ],
  };
  // 목록에서 빠진 기준서의 옛 파일은 지운다
  final keep = {for (final d in docsOut.values) d['file']};
  for (final f in _outDir.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if ((name.startsWith('kifrs_') || name.startsWith('kgaap_')) && !keep.contains(name)) f.deleteSync();
  }
  final groups = (catalog['groups'] as List).where((g) => g['id'] != _groupId).toList()..add(group);
  catalog['groups'] = groups;
  if (changed > 0) {
    final now = DateTime.now();
    catalog['updatedAt'] = '${now.year}.${_two(now.month)}.${_two(now.day)}';
  }
  await catalogFile.writeAsString(const JsonEncoder.withIndent('  ').convert(catalog));
  stdout.writeln('완료: 기준서 ${docsOut.length}개, 새로 받음 $changed개, 실패 $failed개');
  if (failed > 0) exitCode = 1;
}

String _two(int n) => n.toString().padLeft(2, '0');

Future<String> _get(HttpClient client, String url) async {
  for (var attempt = 1;; attempt++) {
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 180));
      if (res.statusCode != 200) throw '$url → HTTP ${res.statusCode}';
      return utf8.decode(await res.fold<List<int>>([], (a, b) => a..addAll(b)), allowMalformed: true);
    } catch (e) {
      if (attempt >= 3) rethrow;
      await Future<void>.delayed(Duration(seconds: 5 * attempt));
    }
  }
}

Future<List<int>> _download(HttpClient client, String fileNo, String fileSeq) async {
  for (var attempt = 1;; attempt++) {
    try {
      final req = await client.postUrl(Uri.parse('$_site/commonFile/fileDownload.do'));
      req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
      req.write('fileNo=${Uri.encodeQueryComponent(fileNo)}&fileSeq=$fileSeq');
      final res = await req.close().timeout(const Duration(seconds: 300));
      final bytes = await res.fold<List<int>>([], (a, b) => a..addAll(b));
      if (res.statusCode != 200 || bytes.length < 1000) throw 'HTTP ${res.statusCode}, ${bytes.length}B';
      return bytes;
    } catch (e) {
      if (attempt >= 3) rethrow;
      await Future<void>.delayed(Duration(seconds: 5 * attempt));
    }
  }
}

String _unescape(String s) => s
    .replaceAll('&#039;', "'")
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .trim();

/// 목록 페이지의 행: (상태, 기준명, [(fileNo, fileSeq, 파일 이름)])
List<(String, String, List<(String, String, String)>)> _rows(String html) {
  final out = <(String, String, List<(String, String, String)>)>[];
  for (final chunk in html.split('<tr>').skip(1)) {
    final name = RegExp(r'fn_Detail\([^)]*\);?"><span>([^<]+)</span>').firstMatch(chunk)?.group(1);
    if (name == null) continue;
    final status = RegExp(r'<td><span>([^<]+)</span></td>').firstMatch(chunk)?.group(1)?.trim() ?? '';
    final files = [
      for (final m in RegExp(r"fileDownload\('(-?\d+)','(\d+)'\)[^>]*><span>([^<]+)</span>").allMatches(chunk))
        (m[1]!, m[2]!, _unescape(m[3]!))
    ];
    out.add((status, _unescape(name), files));
  }
  return out;
}

(String, String)? _hwp(List<(String, String, String)> files) {
  for (final (no, seq, name) in files) {
    if (name.toLowerCase().endsWith('.hwp')) return (no, seq);
  }
  return null;
}

List<_Item> _ifrsItems(String html) {
  final out = <_Item>[];
  final seen = <String>{};
  for (final (status, name, files) in _rows(html)) {
    if (!status.contains('시행')) continue; // 조기적용가능 기준은 넣지 않는다
    final f = _hwp(files);
    if (f == null) continue;
    final fileName = files.firstWhere((x) => x.$1 == f.$1 && x.$2 == f.$2).$3;
    if (name.contains('재무보고를 위한 개념체계')) {
      if (seen.add('kifrs_cf')) {
        out.add(_Item('kifrs_cf', 'kifrs_cf', '재무보고를 위한 개념체계', '', f.$1, f.$2, fileName));
      }
      continue;
    }
    final m = RegExp(r'^제(\d{4})호\s*(.*)$').firstMatch(name);
    if (m == null) continue;
    final no = m[1]!;
    if (!seen.add('kifrs_$no')) continue;
    final kind = no.startsWith('2') ? '기업회계기준해석서' : '기업회계기준서';
    out.add(_Item('kifrs_$no', 'kifrs', 'K-IFRS 제$no호', m[2]!.trim(), f.$1, f.$2, '$kind $fileName'));
  }
  return out;
}

List<_Item> _gaapItems(String html) {
  final out = <_Item>[];
  final seen = <String>{};
  for (final (_, name, files) in _rows(html)) {
    final f = _hwp(files);
    if (f == null) continue;
    final fileName = files.firstWhere((x) => x.$1 == f.$1 && x.$2 == f.$2).$3;
    if (name.contains('재무회계개념체계')) {
      if (seen.add('kgaap_cf')) out.add(_Item('kgaap_cf', 'kgaap_cf', '재무회계개념체계', '', f.$1, f.$2, fileName));
      continue;
    }
    if (name.contains('시행일') && name.contains('경과규정')) {
      if (seen.add('kgaap_tr')) {
        out.add(_Item('kgaap_tr', 'kgaap', '일반기업회계기준 시행일 및 경과규정', '', f.$1, f.$2, fileName));
      }
      continue;
    }
    final m = RegExp(r'^제(\d{1,2})장\s*(.*)$').firstMatch(name);
    if (m == null) continue;
    final no = '${int.parse(m[1]!)}'; // "01" → "1"
    if (!seen.add('kgaap_$no')) continue;
    out.add(_Item('kgaap_$no', 'kgaap', '일반기업회계기준 제$no장', m[2]!.trim(), f.$1, f.$2, fileName));
  }
  return out;
}

// ─────────────────────────────────────────────────────────────
// HWP 문단 → 앱 문서

/// 문단 번호: "1", "13.1", "한2.1", "B12A", "SP1.1", "실13.2", "27.30의2", "IN3"
/// 재무회계개념체계는 "7. 재무보고는…"처럼 마침표를 붙인다 (날짜 "2019. 9. 27."는 아님: 500 미만만)
/// 제1109호처럼 "3.2.1", "B5.7.1" 같은 여러 단계 번호도 있다
final _paraNoRe = RegExp(r'^((?:한|실)?(?:[A-Z]{1,2})?\d+(?:\.\d+)*[A-Z]?(?:의\d+)?)(\.?)(?=\s)');

/// 문단 번호 (없으면 null)
String? paraNo(String t) {
  final m = _paraNoRe.firstMatch(t);
  if (m == null) return null;
  if (m[2]!.isNotEmpty && (int.tryParse(m[1]!) ?? 999) >= 500) return null;
  return m[1];
}
final _item1Re = RegExp(r'^[⑴-⒇]'); // ⑴…⒇
final _item2Re = RegExp(r'^[㈎-㈛]'); // ㈎…
final _sentenceEnd = RegExp(r'[.다:;)」’”"]\s*$');

/// 넣지 않는 부분의 시작 표시 (적용사례·결론도출근거 등)
bool _isExcludedSection(String t) {
  final c = t.replaceAll(RegExp(r'[\s·ㆍ]'), '');
  return c == '적용사례' ||
      c == '적용사례실무적용지침' ||
      c == '실무적용지침' ||
      c == '결론도출근거' ||
      c.startsWith('결론도출근거:') ||
      c == '기타참고사항' ||
      c == '소수의견';
}

/// 끝에 붙는 "…의 제·개정 등에 대한 회계기준위원회의 의결" (위원 명단)
bool _isCommitteeList(String t) {
  final c = t.replaceAll(RegExp(r'\s'), '');
  return c.length < 80 && RegExp(r'회계기준위원회.{0,3}의결').hasMatch(c);
}

bool _isIncludedSection(String t) {
  final c = t.replaceAll(RegExp(r'\s'), '');
  return c == '실무지침' || c.startsWith('부록');
}

Map<String, dynamic> buildKasbDoc(
    List<HwpPara> paras, String id, String name, String title, String source) {
  final b = _Builder();
  var started = false;
  var excluded = false;
  final pendingIntro = <String>[]; // 첫 번호 문단 바로 앞의 소제목
  // K-IFRS 파일은 앞에 저작권 안내(주소 "7 Westferry Circus" 등)가 있다. "본 문" 표시가 있으면 그 뒤부터 읽는다
  var bodyMarkSeen = !paras.any((p) => p.text.replaceAll(RegExp(r'\s'), '') == '본문');
  for (final p in paras) {
    final t = p.text.trim();
    if (t.isEmpty) continue;
    if (!bodyMarkSeen) {
      if (t.replaceAll(RegExp(r'\s'), '') == '본문') bodyMarkSeen = true;
      continue;
    }
    // 목차·문단번호 표는 건너뛴다
    if (p.table && (t.startsWith('목 차') || t.startsWith('목차') || t.startsWith('문단번호') || t.contains('목차 |'))) {
      continue;
    }
    final single = p.table && !t.contains(' | ');
    final headingLike = (single || !p.table) &&
        t.length <= 60 &&
        paraNo(t) == null &&
        !_item1Re.hasMatch(t) &&
        !_item2Re.hasMatch(t) &&
        !_sentenceEnd.hasMatch(t);
    // 구역 경계(적용사례·결론도출근거·기타 참고사항·실무지침)는 원문에서 한 칸짜리 표로 표시된다.
    // 본문 속 같은 이름의 소제목(예: 제1110호 부록 B의 "적용사례")은 경계가 아니다.
    if (single && headingLike && _isExcludedSection(t)) {
      excluded = true;
      continue;
    }
    if (started && !p.table && _isCommitteeList(t)) {
      excluded = true;
      continue;
    }
    if (single && headingLike && excluded && _isIncludedSection(t)) excluded = false;
    if (excluded) continue;

    final no = paraNo(t);
    if (!started) {
      if (no == null) {
        if (headingLike) {
          pendingIntro.add(t);
          if (pendingIntro.length > 2) pendingIntro.removeAt(0);
        } else {
          pendingIntro.clear();
        }
        continue;
      }
      started = true;
      for (final h in pendingIntro) {
        b.heading(h);
      }
    }
    if (no != null && !p.table) {
      b.paragraph(no, t);
    } else if (headingLike) {
      b.heading(t);
    } else if (!p.table && _item1Re.hasMatch(t)) {
      b.item(t, 1);
    } else if (!p.table && _item2Re.hasMatch(t)) {
      b.item(t, 2);
    } else {
      b.plain(t, table: p.table && !single);
    }
  }
  return b.toJson(id, name, title, source);
}

class _Builder {
  final units = <Map<String, dynamic>>[];
  final _pendingHeads = <String>[];
  Map<String, dynamic>? _art, _para, _item;
  int paragraphCount = 0;
  final _ids = <String>{};

  void heading(String t) {
    _pendingHeads.add(t);
    _art = null;
  }

  Map<String, dynamic> _article() {
    if (_art != null) return _art!;
    for (var i = 0; i < _pendingHeads.length - 1; i++) {
      units.add({'type': 'heading', 'text': _pendingHeads[i]});
    }
    final title = _pendingHeads.isEmpty ? '' : _pendingHeads.last;
    _pendingHeads.clear();
    _art = {
      'type': 'article',
      'key': 's${units.where((u) => u['type'] == 'article').length}',
      'title': title,
      'paragraphs': <Map<String, dynamic>>[],
      'ids': <String>[],
    };
    units.add(_art!);
    _para = null;
    _item = null;
    return _art!;
  }

  void paragraph(String id, String text) {
    final art = _article();
    final ps = art['paragraphs'] as List;
    _para = {'n': ps.length + 1, 'text': text, 'items': <Map<String, dynamic>>[]};
    // 같은 번호가 다시 나오면(인용 표 등) 처음 것만 문단 키로 쓴다
    if (_ids.add(id)) {
      _para!['id'] = id;
      (art['ids'] as List).add(id);
    }
    ps.add(_para);
    _item = null;
    paragraphCount++;
  }

  void item(String text, int level) {
    if (_para == null) {
      plain(text);
      return;
    }
    final items = _para!['items'] as List;
    if (level == 1 || _item == null) {
      _item = {'n': '', 'text': text, 'subs': <Map<String, dynamic>>[]};
      items.add(_item);
    } else {
      (_item!['subs'] as List).add({'n': '', 'text': text});
    }
  }

  void plain(String text, {bool table = false}) {
    final art = _article();
    final ps = art['paragraphs'] as List;
    final last = ps.isEmpty ? null : ps.last as Map<String, dynamic>;
    if (table && last != null && last['table'] == true) {
      last['text'] = '${last['text']}\n$text';
      return;
    }
    _para = {'n': null, 'text': text, 'items': <Map<String, dynamic>>[], if (table) 'table': true};
    ps.add(_para);
    _item = null;
  }

  Map<String, dynamic> toJson(String id, String name, String title, String source) {
    final cleaned = <Map<String, dynamic>>[];
    for (final u in units) {
      if (u['type'] != 'article') {
        cleaned.add(u);
        continue;
      }
      final ids = (u['ids'] as List).cast<String>();
      cleaned.add({
        'type': 'article',
        'key': u['key'],
        'label': ids.isEmpty ? '' : (ids.length == 1 ? '문단 ${ids.first}' : '문단 ${ids.first}~${ids.last}'),
        'title': u['title'],
        'keys': [for (final i in ids) 'p$i'],
        'paragraphs': [
          for (final p in u['paragraphs'] as List)
            {'n': p['n'], if (p['id'] != null) 'id': p['id'], 'text': p['text'], 'items': p['items']}
        ],
      });
    }
    while (cleaned.isNotEmpty && cleaned.last['type'] == 'heading') {
      cleaned.removeLast();
    }
    return {
      'id': id,
      'name': name,
      'kind': kasbKind,
      'title': title,
      'source': source,
      'effectiveDate': '',
      'promulgationDate': '',
      'paragraphCount': paragraphCount,
      'units': cleaned,
    };
  }
}
