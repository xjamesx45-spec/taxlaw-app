// 한국공인회계사회(KICPA) 게시판의 "회계감사기준 전문[全文]"을 받아 앱 형식(assets/data/ksa_*.json)으로 저장한다.
//
// 실행:  dart run tool/collect_ksa.dart            (새 전문이 올라왔을 때만 받기)
//        dart run tool/collect_ksa.dart --force    (다시 받기)
//        dart run tool/collect_ksa.dart --file <전문.docx 또는 .zip>   (내려받은 파일로 만들기)
//
// 출처: 한국공인회계사회 회계감사기준 (https://www.kicpa.or.kr). 앱 화면과 데이터에 출처를 남긴다.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import 'docx_reader.dart';

const _site = 'https://www.kicpa.or.kr';
const _boardId = 'acc0102'; // 회계·감사 > 감사인증기준 > 회계감사기준
const _groupId = 'audit';
const _familyId = 'ksa';
const _kind = '감사기준서';

final _root = File(Platform.script.toFilePath()).parent.parent;
final _outDir = Directory('${_root.path}/assets/data');

Future<void> main(List<String> args) async {
  final force = args.contains('--force');
  final fileArg = args.indexOf('--file');
  final catalogFile = File('${_outDir.path}/catalog.json');
  final catalog = jsonDecode(await catalogFile.readAsString()) as Map<String, dynamic>;

  List<int> docx;
  _Post post;
  if (fileArg >= 0) {
    final path = args[fileArg + 1];
    docx = _docxFrom(await File(path).readAsBytes());
    post = _Post('local', '회계감사기준 전문[全文]', _yearOf(path) ?? DateTime.now().year, '');
  } else {
    final client = HttpClient()..userAgent = 'Mozilla/5.0 (taxlaw-app collector)';
    try {
      post = await _latestPost(client);
      final prev = _currentVersion(catalog);
      if (prev == post.id && !force && _filesExist(catalog)) {
        stdout.writeln('그대로  ${post.title} (글 번호 ${post.id})');
        return;
      }
      stdout.writeln('받는 중  ${post.title} (글 번호 ${post.id})');
      docx = await _downloadDocx(client, post);
    } finally {
      client.close();
    }
  }

  final source = '한국공인회계사회 「${post.title}」 (kicpa.or.kr)';
  final standards = buildStandards(readDocx(docx), source: source);
  if (standards.length < 20) throw '감사기준서가 ${standards.length}개뿐입니다. 문서 형식이 바뀌었는지 확인하세요.';

  // 기준서 파일 쓰기 (빠진 기준서의 옛 파일은 지운다)
  final keep = <String>{};
  for (final s in standards) {
    final file = '${s['id']}.json';
    keep.add(file);
    await File('${_outDir.path}/$file').writeAsString(jsonEncode(s));
  }
  for (final f in _outDir.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if (name.startsWith('ksa_') && name.endsWith('.json') && !keep.contains(name)) f.deleteSync();
  }

  // catalog.json 에 "회계감사기준" 묶음을 넣는다 (세법 묶음은 그대로)
  final group = {
    'id': _groupId,
    'name': '회계감사기준',
    'laws': [
      {
        'id': _familyId,
        'name': '회계감사기준',
        'docs': [
          for (final s in standards)
            {
              'id': s['id'],
              'kind': _kind,
              'name': s['name'],
              'title': s['title'],
              'file': '${s['id']}.json',
              'version': post.id,
              'effectiveDate': '',
            }
        ],
      }
    ],
  };
  final groups = (catalog['groups'] as List).where((g) => g['id'] != _groupId).toList()..add(group);
  catalog['groups'] = groups;
  final now = DateTime.now();
  catalog['updatedAt'] = '${now.year}.${_two(now.month)}.${_two(now.day)}';
  await catalogFile.writeAsString(const JsonEncoder.withIndent('  ').convert(catalog));
  final paras = standards.fold<int>(0, (n, s) => n + (s['paragraphCount'] as int));
  stdout.writeln('완료: 감사기준서 ${standards.length}개, 문단 $paras개 (${post.title})');
}

String _two(int n) => n.toString().padLeft(2, '0');

int? _yearOf(String s) => int.tryParse(RegExp(r'(20\d\d)').firstMatch(s)?.group(1) ?? '');

class _Post {
  final String id; // 게시글 번호 (bltnNo). 바뀌면 새 전문
  final String title;
  final int year;
  final String listHtml;
  _Post(this.id, this.title, this.year, this.listHtml);
}

Future<String> _get(HttpClient client, String url) async {
  final req = await client.getUrl(Uri.parse(url));
  final res = await req.close();
  if (res.statusCode != 200) throw '$url → HTTP ${res.statusCode}';
  return utf8.decode(await res.fold<List<int>>([], (a, b) => a..addAll(b)), allowMalformed: true);
}

/// 게시판 목록에서 가장 최근 연도의 "회계감사기준 전문[全文] (YYYY년 개정)" 글을 찾는다.
Future<_Post> _latestPost(HttpClient client) async {
  final html = await _get(client, '$_site/board/list.brd?boardId=$_boardId');
  final re = RegExp(
    "title='([^']*회계감사기준\\s*전문[^']*)'[^>]*?readBulletin\\('$_boardId','(\\d+)'\\)",
    dotAll: true,
  );
  final posts = <_Post>[];
  for (final m in re.allMatches(html)) {
    final title = m[1]!.trim();
    final year = _yearOf(title);
    if (year == null || title.contains('안내')) continue;
    posts.add(_Post(m[2]!, title, year, html));
  }
  if (posts.isEmpty) throw '게시판에서 회계감사기준 전문 글을 찾지 못했습니다';
  posts.sort((a, b) => b.year != a.year ? b.year - a.year : b.id.compareTo(a.id));
  return posts.first;
}

/// 글의 첨부파일 중 Word(docx)가 든 것을 받는다 (zip이면 안의 docx를 꺼낸다).
Future<List<int>> _downloadDocx(HttpClient client, _Post post) async {
  final re = RegExp(
    "fileMngr\\?cmd=down&boardId=$_boardId&bltnNo=${post.id}&fileSeq=(\\d+)[^']*'[^>]*>\\s*<img[^>]*alt='([^']*)'",
  );
  final files = [for (final m in re.allMatches(post.listHtml)) (m[1]!, m[2]!)];
  if (files.isEmpty) files.add(('1', ''));
  files.sort((a, b) => _score(b.$2) - _score(a.$2));
  Object? lastError;
  for (final (seq, name) in files) {
    try {
      final req = await client.getUrl(Uri.parse(
          '$_site/board/fileMngr?cmd=down&boardId=$_boardId&bltnNo=${post.id}&fileSeq=$seq&subId=sub06'));
      final res = await req.close();
      final bytes = await res.fold<List<int>>([], (a, b) => a..addAll(b));
      if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
      stdout.writeln('  첨부  $name (${(bytes.length / 1024 / 1024).toStringAsFixed(1)}MB)');
      return _docxFrom(bytes);
    } catch (e) {
      lastError = e;
    }
  }
  throw '첨부파일에서 Word 문서를 찾지 못했습니다: $lastError';
}

int _score(String name) =>
    (name.contains('Word') || name.contains('docx') ? 2 : 0) + (name.endsWith('.zip') ? 1 : 0);

/// docx 그대로이거나, docx가 든 zip
List<int> _docxFrom(List<int> bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  if (zip.findFile('word/document.xml') != null) return bytes;
  for (final f in zip.files) {
    if (f.isFile && f.name.toLowerCase().endsWith('.docx')) return f.content as List<int>;
  }
  throw 'zip 안에 docx가 없습니다';
}

String? _currentVersion(Map<String, dynamic> catalog) {
  for (final g in catalog['groups'] as List) {
    if (g['id'] != _groupId) continue;
    for (final l in g['laws']) {
      for (final d in l['docs']) {
        return d['version'] as String?;
      }
    }
  }
  return null;
}

bool _filesExist(Map<String, dynamic> catalog) {
  for (final g in catalog['groups'] as List) {
    if (g['id'] != _groupId) continue;
    for (final l in g['laws']) {
      for (final d in l['docs']) {
        if (!File('${_outDir.path}/${d['file']}').existsSync()) return false;
      }
    }
    return true;
  }
  return false;
}

// ─────────────────────────────────────────────────────────────
// 문서 → 기준서별 JSON

/// 전문 문서의 문단 목록을 기준서별 앱 데이터로 바꾼다.
/// 소제목 하나가 "조문" 하나(목록의 한 줄), 번호 문단(1., A1.)이 "항", (a)(i)가 "호·목"이 된다.
List<Map<String, dynamic>> buildStandards(List<DocxPara> paras, {required String source}) {
  final out = <Map<String, dynamic>>[];
  _Std? cur;
  for (final p in paras) {
    if (p.styleName == 'heading 1') {
      final m = RegExp(r'^감사기준서\s*(\d{3,4})\s*(.*)$').firstMatch(p.text.trim());
      if (m == null) continue; // 빈 제목 줄 등
      if (cur != null) out.add(cur.toJson(source));
      cur = _Std(m[1]!, m[2]!.trim());
      continue;
    }
    cur?.add(p);
  }
  if (cur != null) out.add(cur.toJson(source));
  return out;
}

class _Std {
  final String no, title;
  _Std(this.no, this.title);

  final units = <Map<String, dynamic>>[];
  final _pendingHeads = <String>[];
  Map<String, dynamic>? _art;
  Map<String, dynamic>? _para; // 지금 채우는 항
  Map<String, dynamic>? _item;
  bool _started = false; // 기준서 앞쪽 목차를 지나 본문(서론 등)이 시작됨
  bool _appendix = false;
  int _lastMain = 0, _lastA = 0; // 번호가 줄어드는 원문 결함을 바로잡기 위한 직전 번호
  int paragraphCount = 0;
  final _intro = <String>[]; // 본문 앞의 안내문 (예: "이 감사기준서는 감사기준서 200과 함께 읽어야 한다")

  void add(DocxPara p) {
    final style = p.styleName;
    if (style == '목차' || style.startsWith('toc')) return;
    if (style.startsWith('heading')) {
      if (p.text.isEmpty) return;
      _started = true;
      if (_appendix) {
        _plain(p.text); // 보론 안의 소제목은 본문 한 줄로
      } else {
        _pendingHeads.add(p.text);
        _art = null;
      }
      return;
    }
    if (style == '보론 제목') {
      _startAppendix(p.text);
      return;
    }
    if (p.text.isEmpty) return;
    if (!_started) {
      if (p.text != '목차' && p.text != '문단번호' && p.text != '페이지') _intro.add(p.text);
      return;
    }
    if (_appendix) {
      _plain([if (p.label != null) p.label!, if (p.bullet) '•', p.text].join(' '));
      return;
    }

    final numbered = p.label != null && p.level == 0 && (style == '문단' || style == '문단A');
    if (numbered) {
      final isA = style == '문단A';
      final word = int.tryParse(p.label!.replaceAll(RegExp(r'[A.\s]'), '')) ?? 0;
      // 원문 자동번호가 앞 번호보다 같거나 작아지면(문서 결함) 앞 번호 + 1로 바로잡는다
      final last = isA ? _lastA : _lastMain;
      final n = word > last ? word : last + 1;
      if (isA) {
        _lastA = n;
      } else {
        _lastMain = n;
      }
      final id = isA ? 'A$n' : '$n';
      final art = _article();
      final paragraphs = art['paragraphs'] as List;
      _para = {
        'n': paragraphs.length + 1,
        'id': id,
        'text': '$id. ${p.text}',
        'items': <Map<String, dynamic>>[],
      };
      paragraphs.add(_para);
      (art['ids'] as List).add(id);
      _item = null;
      paragraphCount++;
      return;
    }
    if (p.table) {
      _plain(p.text, table: true);
      return;
    }
    // 일반 글자로 쓴 짧은 소제목 (예: "재무제표감사")
    if (style.isEmpty && p.label == null && p.text.length <= 40 && !_sentenceEnd.hasMatch(p.text)) {
      _pendingHeads.add(p.text);
      _art = null;
      return;
    }
    // 번호를 뗀 목록 문단은 그 목록 안의 이어지는 문단
    final listLevel = _listLevel[style];
    if (p.label == null && !p.bullet && listLevel != null && _para != null) {
      final items = _para!['items'] as List;
      if (listLevel == 1 || _item == null) {
        _item = {'n': '', 'text': p.text, 'subs': <Map<String, dynamic>>[]};
        items.add(_item);
      } else {
        (_item!['subs'] as List).add({'n': '', 'text': p.text});
      }
      return;
    }
    final marker = p.bullet ? (p.level != null && p.level! >= 2 ? '–' : '•') : p.label;
    final text = marker == null ? p.text : '$marker ${p.text}';
    if (p.level != null && p.level! >= 1 && _para != null) {
      final items = _para!['items'] as List;
      if (p.level == 1 || _item == null) {
        _item = {'n': '', 'text': text, 'subs': <Map<String, dynamic>>[]};
        items.add(_item);
      } else {
        (_item!['subs'] as List).add({'n': '', 'text': text});
      }
      return;
    }
    _plain(text);
  }

  /// 번호 없는 문단: 지금 조문에 별도 블록으로 붙인다. 표는 연속된 행을 한 블록으로.
  void _plain(String text, {bool table = false}) {
    final art = _article();
    final paragraphs = art['paragraphs'] as List;
    final last = paragraphs.isEmpty ? null : paragraphs.last as Map<String, dynamic>;
    if (table && last != null && last['table'] == true) {
      last['text'] = '${last['text']}\n$text';
      return;
    }
    _para = {'n': null, 'text': text, 'items': <Map<String, dynamic>>[], if (table) 'table': true};
    paragraphs.add(_para);
    _item = null;
  }

  Map<String, dynamic> _article() {
    if (_art != null) return _art!;
    // 쌓인 소제목: 마지막 것이 이 조문의 제목, 나머지는 목록의 구분 제목
    for (var i = 0; i < _pendingHeads.length - 1; i++) {
      units.add({'type': 'heading', 'text': _pendingHeads[i]});
    }
    final title = _pendingHeads.isEmpty ? '' : _pendingHeads.last;
    _pendingHeads.clear();
    _art = {
      'type': 'article',
      'key': 's${units.whereType<Map>().where((u) => u['type'] == 'article').length}',
      'title': title,
      'paragraphs': <Map<String, dynamic>>[],
      'ids': <String>[],
    };
    units.add(_art!);
    _para = null;
    _item = null;
    return _art!;
  }

  void _startAppendix(String text) {
    _appendix = true;
    for (final h in _pendingHeads) {
      units.add({'type': 'heading', 'text': h});
    }
    _pendingHeads.clear();
    final m = RegExp(r'^보론\s*(\d*)\s*(?:\(([^)]*)\))?\s*(.*)$', dotAll: true).firstMatch(text.trim());
    final no = m?.group(1) ?? '';
    final title = (m?.group(3) ?? text).replaceAll(RegExp(r'\s+'), ' ').trim();
    final ref = m?.group(2);
    _art = {
      'type': 'article',
      'key': 's${units.where((u) => u['type'] == 'article').length}',
      'label': no.isEmpty ? '보론' : '보론 $no',
      'title': title,
      'paragraphs': <Map<String, dynamic>>[
        if (ref != null && ref.trim().isNotEmpty) {'n': null, 'text': '(${ref.trim()})', 'items': []},
      ],
      'ids': <String>[],
      'appendix': no.isEmpty ? 'app' : 'app$no',
    };
    units.add(_art!);
    _para = null;
    _item = null;
  }

  Map<String, dynamic> toJson(String source) {
    final cleaned = <Map<String, dynamic>>[];
    if (_intro.isNotEmpty) {
      cleaned.add({
        'type': 'article',
        'key': 'intro',
        'label': '',
        'title': '이 감사기준서를 읽을 때',
        'paragraphs': [
          for (final t in _intro) {'n': null, 'text': t, 'items': []}
        ],
      });
    }
    for (final u in units) {
      if (u['type'] != 'article') {
        cleaned.add(u);
        continue;
      }
      final ids = (u['ids'] as List).cast<String>();
      final keys = [for (final id in ids) 'p$id', if (u['appendix'] != null) u['appendix'] as String];
      String label = (u['label'] as String?) ?? _range(ids);
      cleaned.add({
        'type': 'article',
        'key': u['key'],
        'label': label,
        'title': u['title'],
        'keys': keys,
        'paragraphs': [
          for (final p in u['paragraphs'] as List)
            {
              'n': p['n'],
              if (p['id'] != null) 'id': p['id'],
              'text': p['text'],
              'items': p['items'],
            }
        ],
      });
    }
    // 목록 끝에 남은 구분 제목은 버린다
    while (cleaned.isNotEmpty && cleaned.last['type'] == 'heading') {
      cleaned.removeLast();
    }
    return {
      'id': 'ksa_$no',
      'name': '감사기준서 $no',
      'kind': _kind,
      'title': title,
      'source': source,
      'effectiveDate': '',
      'promulgationDate': '',
      'paragraphCount': paragraphCount,
      'units': cleaned,
    };
  }
}

final _sentenceEnd = RegExp(r'[.다:;)」”"]\s*$');
const _listLevel = {'목록A': 1, '불릿목록A': 1, '목록B': 2, '불릿목록B': 2, '목록C': 3};

/// ["3","4","5"] → "문단 3-5", ["A1"] → "문단 A1", [] → ""
String _range(List<String> ids) {
  if (ids.isEmpty) return '';
  if (ids.length == 1) return '문단 ${ids.first}';
  return '문단 ${ids.first}-${ids.last}';
}
