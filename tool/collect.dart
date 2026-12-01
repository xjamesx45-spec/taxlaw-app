// 법제처 국가법령정보 Open API에서 세법을 받아 앱 형식(assets/data/*.json)으로 저장한다.
//
// 실행:  dart tool/collect.dart            (바뀐 법령만 받기)
//        dart tool/collect.dart --force    (전부 다시 받기)
//
// 인증키(OC)는 환경변수 LAW_OC 또는 tool/.law_oc 파일(한 줄)에 넣는다. 저장소에 올리지 않는다.

import 'dart:convert';
import 'dart:io';

const _api = 'https://www.law.go.kr/DRF';
final _root = File(Platform.script.toFilePath()).parent.parent;
final _outDir = Directory('${_root.path}/assets/data');

Future<void> main(List<String> args) async {
  final force = args.contains('--force');
  final oc = _readOc();
  final config = jsonDecode(await File('${_root.path}/tool/laws.json').readAsString());
  final catalogFile = File('${_outDir.path}/catalog.json');
  final old = await catalogFile.exists()
      ? jsonDecode(await catalogFile.readAsString()) as Map<String, dynamic>
      : <String, dynamic>{};
  final oldDocs = <String, Map<String, dynamic>>{};
  for (final g in (old['groups'] as List? ?? [])) {
    for (final l in g['laws']) {
      for (final d in l['docs']) {
        oldDocs[d['id']] = Map<String, dynamic>.from(d);
      }
    }
  }

  final client = HttpClient()..userAgent = 'taxlaw-collector/1.0';
  var changed = 0;
  var failed = 0;
  // 같은 문서(자본시장법)가 여러 묶음에 들어 있으면 한 번만 받는다
  final done = <String, Map<String, dynamic>>{};
  for (final g in config['groups']) {
    for (final l in g['laws']) {
      for (final d in l['docs']) {
        final name = d['name'] as String;
        final again = done[d['id']];
        if (again != null) {
          d.addAll(again);
          continue;
        }
        try {
          final hit = await _search(client, oc, name);
          final mst = hit['법령일련번호'].toString();
          final prev = oldDocs[d['id']];
          final file = '${d['id']}.json';
          final upToDate = prev != null &&
              prev['version'] == mst &&
              prev['sample'] != true &&
              await File('${_outDir.path}/$file').exists();
          void record() {
            d['file'] = file;
            d['version'] = mst;
            d['effectiveDate'] = hit['시행일자']?.toString() ?? '';
          }

          if (upToDate && !force) {
            record();
            done[d['id']] = Map<String, dynamic>.from(d);
            stdout.writeln('  그대로  $name ($mst)');
            continue;
          }
          final raw = await _getJson(client, '$_api/lawService.do',
              {'OC': oc, 'target': 'law', 'MST': mst, 'type': 'JSON'});
          final doc = normalize(raw, d['id'], d['kind']);
          if ((doc['units'] as List).isEmpty) throw '조문이 비어 있습니다';
          await _downloadImages(client, jsonEncode(doc));
          await File('${_outDir.path}/$file').writeAsString(jsonEncode(doc));
          record();
          done[d['id']] = Map<String, dynamic>.from(d);
          changed++;
          stdout.writeln('  받음    $name ($mst, 조문 ${(doc['units'] as List).length}개)');
        } catch (e) {
          failed++;
          stderr.writeln('  실패    $name: $e');
          // 실패하면 예전 정보를 유지한다
          final prev = oldDocs[d['id']];
          if (prev != null) d.addAll(prev);
        }
      }
    }
  }
  client.close();

  // laws.json에 없는 묶음(회계감사기준 등)과, 같은 묶음 안의 다른 법령군(collect_krx.dart가 넣은 거래소 규정)은
  // 그대로 두고 묶음 순서도 예전대로 한다
  final mine = {for (final g in config['groups']) g['id']: g as Map<String, dynamic>};
  final groups = <dynamic>[];
  for (final g in (old['groups'] as List? ?? [])) {
    final c = mine.remove(g['id']);
    if (c == null) {
      groups.add(g);
      continue;
    }
    final ours = {for (final l in c['laws']) l['id']};
    c['laws'] = [
      for (final l in g['laws'])
        if (!ours.contains(l['id'])) l,
      ...c['laws'],
    ];
    groups.add(c);
  }
  groups.addAll(mine.values);
  config['groups'] = groups;

  final now = DateTime.now();
  config['updatedAt'] = changed > 0 || old['updatedAt'] == null
      ? '${now.year}.${_two(now.month)}.${_two(now.day)}'
      : old['updatedAt'];
  await catalogFile.writeAsString(const JsonEncoder.withIndent('  ').convert(config));
  stdout.writeln('완료: 새로 받음 $changed건, 실패 $failed건');
  if (failed > 0) exitCode = 1;
}

String _two(int n) => n.toString().padLeft(2, '0');

/// 조문 속 수식 그림({{img:번호}})을 assets/data/img/번호.img 로 받아둔다 (이미 있으면 건너뜀).
Future<void> _downloadImages(HttpClient client, String docJson) async {
  final dir = Directory('${_outDir.path}/img');
  await dir.create(recursive: true);
  for (final m in imageMarkerRe.allMatches(docJson)) {
    final seq = m.group(1)!;
    final f = File('${dir.path}/$seq.img');
    if (await f.exists()) continue;
    try {
      await _retry(() async {
        final req = await client.getUrl(Uri.parse('https://www.law.go.kr/flDownload.do?flSeq=$seq'));
        final res = await req.close();
        final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        if (res.statusCode >= 500) throw _Transient('HTTP ${res.statusCode}');
        final isImage = (res.headers.contentType?.primaryType ?? '') == 'image';
        if (res.statusCode == 200 && isImage && bytes.isNotEmpty) {
          await f.writeAsBytes(bytes);
        } else {
          stderr.writeln('    그림 $seq 받기 실패 (HTTP ${res.statusCode})');
        }
      });
    } catch (e) {
      // 그림 하나 실패로 법령 전체를 실패시키지 않는다 (앱은 법제처에서 직접 받아 보여준다)
      stderr.writeln('    그림 $seq 받기 실패: $e');
    }
  }
}

/// 앱이 그림 자리로 인식하는 표시
final imageMarkerRe = RegExp(r'\{\{img:(\d+)\}\}');

/// 법제처 본문의 <img src="...flSeq=N" ...>글자로 그린 표</img> 를 {{img:N}} 으로 바꾼다.
/// 글자로 그린 표는 그림과 내용이 같으므로 버린다.
String _replaceImages(String s) {
  s = s.replaceAllMapped(
    RegExp(r'<img[^>]*?flSeq=(\d+)[^>]*>[\s\S]*?</img>', caseSensitive: false),
    (m) => '\n{{img:${m.group(1)}}}\n',
  );
  s = s.replaceAllMapped(
    RegExp(r'<img[^>]*?flSeq=(\d+)[^>]*>', caseSensitive: false),
    (m) => '\n{{img:${m.group(1)}}}\n',
  );
  s = s.replaceAll(RegExp(r'</?img[^>]*>', caseSensitive: false), '');
  return s.replaceAll(RegExp(r'\n{2,}'), '\n').trim();
}

String _readOc() {
  final env = Platform.environment['LAW_OC'];
  if (env != null && env.trim().isNotEmpty) return env.trim();
  final f = File('${_root.path}/tool/.law_oc');
  if (f.existsSync()) return f.readAsStringSync().trim();
  stderr.writeln('인증키(OC)가 없습니다. 환경변수 LAW_OC 또는 tool/.law_oc 파일에 넣어 주세요.');
  exit(2);
}

/// 네트워크 순간 오류(주소 조회 실패, 연결 끊김, 서버 5xx)는 잠시 쉬었다가 다시 시도한다.
Future<T> _retry<T>(Future<T> Function() f, {int tries = 4}) async {
  for (var i = 1;; i++) {
    try {
      return await f();
    } on _Transient catch (e) {
      if (i >= tries) throw e.message;
      stderr.writeln('    재시도 $i/${tries - 1}: ${e.message}');
    } on SocketException catch (e) {
      if (i >= tries) rethrow;
      stderr.writeln('    재시도 $i/${tries - 1}: ${e.message}');
    } on HttpException catch (e) {
      if (i >= tries) rethrow;
      stderr.writeln('    재시도 $i/${tries - 1}: ${e.message}');
    }
    await Future<void>.delayed(Duration(seconds: 5 * i));
  }
}

class _Transient implements Exception {
  final String message;
  _Transient(this.message);
}

Future<dynamic> _getJson(HttpClient client, String url, Map<String, String> q) => _retry(() async {
      final req = await client.getUrl(Uri.parse(url).replace(queryParameters: q));
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 500) throw _Transient('HTTP ${res.statusCode}');
      if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
      final data = jsonDecode(body);
      if (data is Map && data['result'] != null && data.length <= 2) {
        throw '${data['result']} ${data['msg'] ?? ''}';
      }
      return data;
    });

/// 법령명이 정확히 일치하는 현행 법령을 찾는다.
Future<Map<String, dynamic>> _search(HttpClient client, String oc, String name) async {
  final data = await _getJson(client, '$_api/lawSearch.do',
      {'OC': oc, 'target': 'law', 'type': 'JSON', 'query': name, 'display': '100'});
  final key = name.replaceAll(' ', '');
  final hits = [
    for (final l in _list(data['LawSearch']?['law']))
      if ((l['법령명한글'] ?? '').toString().replaceAll(' ', '') == key) l as Map<String, dynamic>
  ];
  if (hits.isEmpty) throw '검색 결과에 "$name"이(가) 없습니다';
  final current = hits.where((h) => (h['현행연혁코드'] ?? '현행') == '현행').toList();
  final pool = current.isNotEmpty ? current : hits;
  pool.sort((a, b) => b['시행일자'].toString().compareTo(a['시행일자'].toString()));
  return pool.first;
}

// ───────────────────────── 법제처 응답 → 앱 형식 ─────────────────────────

List _list(dynamic v) => v == null ? const [] : (v is List ? v : [v]);

/// 문자열/배열/중첩배열 어느 형태로 와도 줄 단위 문자열로 합친다.
String _text(dynamic v) => _replaceImages(_rawText(v));

String _rawText(dynamic v) {
  if (v == null) return '';
  if (v is String) return v.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).join('\n');
  if (v is List) return v.map(_rawText).where((s) => s.isNotEmpty).join('\n');
  if (v is Map && v['content'] != null) return _rawText(v['content']);
  return v.toString().trim();
}

int _int(dynamic v) => int.tryParse(v?.toString().trim() ?? '') ?? 0;

const _circled = '①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳㉑㉒㉓㉔㉕㉖㉗㉘㉙㉚㉛㉜㉝㉞㉟㊱㊲㊳㊴㊵㊶㊷㊸㊹㊺㊻㊼㊽㊾㊿';

int? _paraNo(String s) {
  s = s.trim();
  if (s.isEmpty) return null;
  final i = _circled.indexOf(s.characters1);
  if (i >= 0) return i + 1;
  final m = RegExp(r'\d+').firstMatch(s);
  return m == null ? null : int.parse(m.group(0)!);
}

extension on String {
  String get characters1 => isEmpty ? '' : String.fromCharCode(runes.first);
}

/// "1." → "1", "1의2." → "1의2", "가." → "가"
String _itemNo(dynamic v) => (v ?? '').toString().trim().replaceAll(RegExp(r'[.\s]'), '');

Map<String, dynamic> normalize(dynamic raw, String id, String kind) {
  final law = raw['법령'] as Map<String, dynamic>;
  final info = law['기본정보'] as Map<String, dynamic>? ?? {};
  final units = <Map<String, dynamic>>[];

  for (final u in _list(law['조문']?['조문단위'])) {
    final content = _text(u['조문내용']);
    if (u['조문여부'] == '전문') {
      if (content.isNotEmpty) units.add({'type': 'heading', 'text': content});
      continue;
    }
    final no = _int(u['조문번호']);
    final branch = _int(u['조문가지번호']);
    final title = _text(u['조문제목']);

    // 조문내용 앞의 "제19조의2(대손금의 손금불산입)" 머리글을 떼고 남는 본문
    var body = content;
    final label = branch > 0 ? '제$no조의$branch' : '제$no조';
    if (title.isNotEmpty && body.startsWith('$label($title)')) {
      body = body.substring('$label($title)'.length);
    } else {
      body = body.replaceFirst(RegExp('^${RegExp.escape(label)}(\\([^)]*\\))?'), '');
    }
    body = body.trim();

    final paragraphs = <Map<String, dynamic>>[];
    for (final p in _list(u['항'])) {
      paragraphs.add({
        'n': _paraNo((p['항번호'] ?? '').toString()),
        'text': _text(p['항내용']),
        'items': _items(p['호']),
      });
    }
    // 항 없이 호가 조문 바로 아래 있는 경우
    if (paragraphs.isEmpty && u['호'] != null) {
      paragraphs.add({'n': null, 'text': '', 'items': _items(u['호'])});
    }
    // 항이 하나뿐이고 번호가 없으면서 본문과 같은 내용이면 중복 제거
    if (paragraphs.length == 1 && paragraphs[0]['n'] == null && paragraphs[0]['text'] == body) {
      paragraphs[0]['text'] = '';
    }

    units.add({
      'type': 'article',
      'no': no,
      if (branch > 0) 'branch': branch,
      'title': title,
      'body': body,
      'paragraphs': paragraphs,
    });
  }

  return {
    'id': id,
    'name': _text(info['법령명_한글']),
    'kind': kind,
    'effectiveDate': _text(info['시행일자']),
    'promulgationDate': _text(info['공포일자']),
    'units': units,
  };
}

/// 호 번호: "5의2"처럼 가지번호가 있으면 붙인다 (호번호 "5.", 호가지번호 "2")
String _itemNoOf(Map h) {
  final fromText = RegExp(r'^(\d+(?:의\d+)?)\.').firstMatch(_text(h['호내용']));
  if (fromText != null) return fromText.group(1)!;
  final n = _itemNo(h['호번호']);
  final b = _itemNo(h['호가지번호']);
  return b.isNotEmpty && !n.contains('의') ? '$n의$b' : n;
}

List<Map<String, dynamic>> _items(dynamic v) => [
      for (final h in _list(v))
        {
          'n': _itemNoOf(h),
          'text': _text(h['호내용']),
          'subs': [
            for (final m in _list(h['목']))
              {'n': _itemNo(m['목번호']), 'text': _text(m['목내용'])},
          ],
        },
    ];
