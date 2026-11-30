// AI 질문: 질문 → (AI) 검색어 만들기 → (앱) 조문 검색 → (AI) 조문을 읽고 답변 → 부족하면 한 번 더 찾기
//
// AI는 조문 원문을 직접 갖고 있지 않다. 앱이 폰 안에서 찾은 조문 원문을 보내고,
// AI는 그 원문만 근거로 답하도록 지시한다 (server/ai-search-worker.js).

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'models.dart';
import 'search.dart';

class AiSearchException implements Exception {
  final String message;
  AiSearchException(this.message);
  @override
  String toString() => message;
}

class AiAnswer {
  final String answer;

  /// AI가 답변 근거로 든 조문 (앱에 실제로 있는 것만)
  final List<SearchHit> cited;

  /// AI에게 읽힌 조문 전체
  final List<SearchHit> sources;

  /// AI가 만든 검색어
  final List<String> queries;

  AiAnswer(this.answer, this.cited, this.sources, this.queries);
}

const _maxSources = 16; // 첫 답변에 읽힐 조문 수
const _maxExtra = 8; // 추가 검색으로 더 읽힐 조문 수
const _maxCharsPerArticle = 5000;
const _maxTotalChars = 90000;

Future<Map<String, dynamic>> _post(Map<String, dynamic> body, Duration timeout) async {
  if (aiSearchUrl.isEmpty) {
    throw AiSearchException('AI 검색이 아직 설정되지 않았습니다.\n일반 검색을 이용해 주세요.');
  }
  http.Response res;
  try {
    res = await http
        .post(
          Uri.parse(aiSearchUrl),
          headers: {'content-type': 'application/json', 'x-app-token': aiSearchToken},
          body: jsonEncode(body),
        )
        .timeout(timeout);
  } on TimeoutException {
    throw AiSearchException('AI 응답이 너무 늦습니다. 잠시 후 다시 시도해 주세요.');
  } catch (_) {
    throw AiSearchException('AI 검색을 사용할 수 없습니다.\n인터넷 연결을 확인해 주세요.');
  }
  if (res.statusCode == 429) {
    throw AiSearchException('AI 사용 한도를 넘었습니다.\n잠시 후(또는 내일) 다시 시도하거나 일반 검색을 이용해 주세요.');
  }
  if (res.statusCode == 401) {
    throw AiSearchException('AI 서버가 이 앱의 요청을 거절했습니다. (확인값 불일치)');
  }
  if (res.statusCode != 200) {
    throw AiSearchException('AI 검색을 사용할 수 없습니다. (오류 ${res.statusCode})');
  }
  try {
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  } catch (_) {
    throw AiSearchException('AI 응답을 이해하지 못했습니다. 다시 시도해 주세요.');
  }
}

List<String> _strs(dynamic v) =>
    [for (final x in (v as List? ?? [])) if (x is String && x.trim().isNotEmpty) x.trim()];

/// 질문에 대한 AI 답변을 만든다. [onStep]으로 진행 상황을 알린다.
Future<AiAnswer> askAiAnswer(
  String question, {
  required SearchIndex index,
  required Catalog catalog,
  Set<String>? docIds,
  List<String> scopeNames = const [],
  required void Function(String) onStep,
}) async {
  // 1) 검색어 만들기
  onStep('질문을 분석해 검색어를 만드는 중…');
  final plan = await _post({'mode': 'plan', 'q': question, 'laws': scopeNames}, const Duration(seconds: 40));
  final queries = _strs(plan['queries']);
  final suggested = _strs(plan['articles']);
  if (queries.isEmpty && suggested.isEmpty) {
    throw AiSearchException('AI가 검색어를 만들지 못했습니다. 질문을 조금 바꿔 보세요.');
  }

  // 2) 앱에서 검색
  onStep('검색어 ${queries.length}개로 조문을 찾는 중…');
  final picked = _collect(index, catalog, queries, suggested, docIds, _maxSources, const {});
  if (picked.isEmpty) {
    throw AiSearchException('관련 조문을 찾지 못했습니다.\nAI 검색어: ${queries.join(', ')}');
  }

  // 3) 조문을 읽고 답변
  onStep('조문 ${picked.length}개를 읽고 답변을 작성하는 중…');
  var result = await _answer(question, picked, queries);

  // 4) AI가 더 필요하다고 하면 한 번 더 찾아서 다시 답변
  final more = _strs(result['more_queries']);
  if (more.isNotEmpty) {
    final have = {for (final h in picked) _key(h)};
    final extra = _collect(index, catalog, more, const [], docIds, _maxExtra, have);
    if (extra.isNotEmpty) {
      picked.addAll(extra);
      queries.addAll(more);
      onStep('조문 ${extra.length}개를 더 찾아 답변을 보완하는 중…');
      result = await _answer(question, picked, queries);
    }
  }

  final answer = (result['answer'] as String? ?? '').trim();
  if (answer.isEmpty) throw AiSearchException('AI가 답변을 만들지 못했습니다. 다시 시도해 주세요.');
  final cited = <SearchHit>[];
  for (final name in _strs(result['cited'])) {
    final h = _resolve(index, catalog, name);
    if (h != null && !cited.any((c) => _key(c) == _key(h))) cited.add(h);
  }
  return AiAnswer(answer, cited, picked, queries);
}

String _key(SearchHit h) => '${h.doc.id}|${h.articleIndex}';

/// AI가 준 검색어와 추천 조문으로 읽힐 조문을 고른다.
/// 추천 조문(실제로 있는 것만)을 먼저, 그다음 여러 검색어에서 자주·높게 나온 조문 순.
List<SearchHit> _collect(
  SearchIndex index,
  Catalog catalog,
  List<String> queries,
  List<String> suggested,
  Set<String>? docIds,
  int limit,
  Set<String> exclude,
) {
  final score = <String, double>{};
  final hitOf = <String, SearchHit>{};
  void add(SearchHit h, double s) {
    final k = _key(h);
    if (exclude.contains(k)) return;
    if (docIds != null && !docIds.contains(h.doc.id)) return;
    score[k] = (score[k] ?? 0) + s;
    hitOf.putIfAbsent(k, () => h);
  }

  for (final name in suggested) {
    final h = _resolve(index, catalog, name);
    if (h != null) add(h, 100);
  }
  for (final q in queries) {
    final groups = parseQuery(q);
    var hits = index.search(groups, docIds: docIds, limit: 12);
    var weight = 1.0;
    if (hits.isEmpty && groups.length > 1) {
      hits = index.search(groups, requireAll: false, docIds: docIds, limit: 6);
      weight = 0.4;
    }
    for (var r = 0; r < hits.length; r++) {
      add(hits[r], weight * (12 - r));
    }
  }
  final keys = score.keys.toList()..sort((a, b) => score[b]!.compareTo(score[a]!));
  return [for (final k in keys.take(limit)) hitOf[k]!];
}

SearchHit? _resolve(SearchIndex index, Catalog catalog, String name) {
  final m = RegExp(r'^\s*「?\s*(.+?)\s*」?\s*제\s*(\d+)\s*조(?:\s*의\s*(\d+))?').firstMatch(name);
  if (m == null) return null;
  final meta = catalog.docByName(m.group(1)!);
  if (meta == null) return null;
  final doc = index.docs.where((d) => d.id == meta.id).firstOrNull;
  final i = doc?.indexOfKey(articleKey(int.parse(m.group(2)!), int.tryParse(m.group(3) ?? '') ?? 0)) ?? -1;
  if (doc == null || i < 0) return null;
  return SearchHit(doc: doc, articleIndex: i, para: null, item: null, snippet: '', score: 0, matchedGroups: 0);
}

Future<Map<String, dynamic>> _answer(String question, List<SearchHit> hits, List<String> queries) {
  final terms = queries.expand((q) => parseQuery(q)).expand((g) => g).toSet();
  var total = 0;
  final sources = <Map<String, String>>[];
  for (final h in hits) {
    final text = articleText(h.article, terms);
    if (total + text.length > _maxTotalChars) break;
    total += text.length;
    sources.add({'ref': '「${h.doc.name}」 ${h.article.heading}', 'text': text});
  }
  return _post({'mode': 'answer', 'q': question, 'sources': sources}, const Duration(seconds: 90));
}

/// 조문 전체를 글로 펼친다. 너무 긴 조문은 앞부분과 검색어가 들어간 항·호 위주로 줄인다.
String articleText(Article a, Set<String> terms) {
  final lines = <(String, bool)>[]; // (글, 검색어 포함 여부)
  void addLine(String t, String indent) {
    if (t.isEmpty) return;
    final clean = t.replaceAll(RegExp(r'\{\{img:\d+\}\}'), '[수식 그림]');
    final c = compact(clean);
    lines.add(('$indent$clean', terms.any(c.contains)));
  }

  addLine(a.body, '');
  for (final p in a.paragraphs) {
    addLine(p.text, '');
    for (final it in p.items) {
      addLine(it.text, '  ');
      for (final s in it.subs) {
        addLine(s.text, '    ');
      }
    }
  }
  final full = lines.map((l) => l.$1).join('\n');
  if (full.length <= _maxCharsPerArticle) return full;

  final out = StringBuffer();
  for (var i = 0; i < lines.length; i++) {
    final (text, hit) = lines[i];
    if (i < 3 || hit) {
      if (out.length + text.length > _maxCharsPerArticle) break;
      out.writeln(text);
    }
  }
  out.write('(조문이 길어 일부만 발췌)');
  return out.toString();
}
