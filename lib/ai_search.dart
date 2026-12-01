// AI 질문: 질문 → (AI) 영역 판단·검색어 만들기 → (앱) 조문·문단 검색 → (AI) 원문을 읽고 답변 + 충분한지 판정
//          → 부족하거나 근거가 찾은 원문과 맞지 않으면 (AI) 다른 검색어 → (앱) 추가 검색 → 다시 답변 (최대 2회)
//
// AI는 조문 원문을 직접 갖고 있지 않다. 앱이 폰 안에서 찾은 원문을 보내고,
// AI는 그 원문만 근거로 답하도록 지시한다 (server/ai-search-worker.js).
// 세법(tax)과 회계감사기준(audit) 두 영역을 다룬다.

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

/// AI 질문의 영역
enum AiDomain {
  tax('tax'),
  audit('audit'),
  accounting('accounting'), // K-IFRS, 일반기업회계기준, 각 개념체계
  listing('listing'); // 유가증권시장·코스닥시장 상장규정·공시규정, 자본시장법

  final String code;
  const AiDomain(this.code);

  static AiDomain? of(String? code) => values.where((d) => d.code == code).firstOrNull;

  /// 문서의 영역 (거래소 묶음에 든 자본시장법도 listing)
  static AiDomain ofDoc(DocMeta m) => m.kind == ksaKind
      ? audit
      : m.kind == kasbKind
          ? accounting
          : (m.group == 'kospi' || m.group == 'kosdaq' || m.kind == krxRuleKind || m.kind == krxDetailKind)
              ? listing
              : tax;

  /// 이 영역에 속한 문서인지
  bool contains(DocMeta m) => ofDoc(m) == this;

  /// 문단 단위 기준서 영역인지 (세법·거래소 규정은 조문 단위)
  bool get isStandard => this == audit || this == accounting;

  /// 원문 단위 (진행 표시용)
  String get unit => isStandard ? '문단' : '조문';
}

class AiAnswer {
  final String answer;
  final AiDomain domain;

  /// AI가 답변 근거로 든 조문·문단 (앱에 실제로 있는 것만)
  final List<SearchHit> cited;

  /// AI에게 읽힌 조문 전체
  final List<SearchHit> sources;

  /// AI가 만든 검색어 (추가 검색어 포함)
  final List<String> queries;

  /// 추가 검색 횟수 (0이면 처음 찾은 원문만으로 답함)
  final int retries;

  /// AI가 찾은 원문만으로 충분히 답했다고 판정했는지
  final bool sufficient;

  AiAnswer(this.answer, this.domain, this.cited, this.sources, this.queries,
      {this.retries = 0, this.sufficient = true});
}

/// 화면 테스트용: 중계 서버 대신 쓸 가짜
AiPost? aiPostOverride;

/// 중계 서버 호출 (테스트에서는 가짜로 바꿔 끼운다)
typedef AiPost = Future<Map<String, dynamic>> Function(Map<String, dynamic> body, Duration timeout);

const _maxSources = 16; // 첫 답변에 읽힐 조문 수
const _maxExtra = 8; // 추가 검색 한 번에 더 읽힐 조문 수
const maxAiRetries = 2; // 추가 검색 최대 횟수
const _maxCharsPerArticle = 5000;
const _maxTotalChars = 90000;

Future<Map<String, dynamic>> _post(Map<String, dynamic> body, Duration timeout, {bool retried = false}) async {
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
  if (res.statusCode >= 500 && !retried) {
    // AI(Gemini)가 잠시 과부하일 때가 있다. 잠깐 쉬고 한 번 더
    await Future<void>.delayed(const Duration(seconds: 2));
    return _post(body, timeout, retried: true);
  }
  if (res.statusCode >= 500) {
    // 중계 서버가 알려 준 원인 (upstream 503 = AI 과부하, parse = AI 답이 잘림)
    var why = '';
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      why = [j['error'], j['status']].whereType<Object>().join(' ');
      // Gemini가 준 오류 문구 (예: "User location is not supported")
      final m = RegExp(r'"message":\s*"([^"]{1,120})').firstMatch('${j['detail'] ?? ''}');
      if (m != null) why = '$why: ${m[1]}';
      if (j['colo'] != null) why = '$why [${j['colo']}]';
    } catch (_) {}
    if (why.contains('location is not supported')) {
      // 중계 서버가 Gemini를 쓸 수 없는 지역의 데이터센터에서 실행됨 (질문 내용과는 상관없음)
      throw AiSearchException('AI 중계 서버가 이번에는 AI를 쓸 수 없는 지역에서 처리되었습니다. '
          '다시 시도하면 될 때도 있습니다.\n(오류 ${res.statusCode} $why)');
    }
    throw AiSearchException('AI 서버가 잠시 바쁩니다. 잠시 후 다시 시도해 주세요.\n'
        '(오류 ${res.statusCode}${why.isEmpty ? '' : ' $why'})');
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
/// [domain]이 없으면(검색 범위 "전체") AI가 질문을 보고 세법/회계감사기준을 정한다.
Future<AiAnswer> askAiAnswer(
  String question, {
  required SearchIndex index,
  required Catalog catalog,
  Set<String>? docIds,
  List<String> scopeNames = const [],
  AiDomain? domain,
  List<AiTurn> history = const [],
  required void Function(String) onStep,
  AiPost? post,
}) async {
  // 이어서 묻기: 앞 대화(최근 3개)를 함께 보내 "그럼 이건?" 같은 질문도 맥락으로 이해하게 한다
  post ??= aiPostOverride ?? _post;
  final hist = aiHistoryJson(history);
  // 1) 영역 판단·검색어 만들기
  onStep('질문을 분석해 검색어를 만드는 중…');
  final plan = await post({
    'mode': 'plan',
    'q': question,
    'laws': scopeNames,
    'domain': domain?.code ?? 'auto',
    if (hist.isNotEmpty) 'history': hist,
  }, const Duration(seconds: 40));
  final dom = domain ?? AiDomain.of(plan['domain'] as String?) ?? AiDomain.tax;
  // 검색 범위: 고른 범위가 있으면 그것, 없으면 판단한 영역의 문서 전체
  final scope = docIds ??
      {
        for (final m in catalog.allDocs)
          if (dom.contains(m)) m.id
      };
  final queries = _strs(plan['queries']);
  final suggested = _strs(plan['articles']);
  if (queries.isEmpty && suggested.isEmpty) {
    throw AiSearchException('AI가 검색어를 만들지 못했습니다. 질문을 조금 바꿔 보세요.');
  }

  // 2) 앱에서 검색
  onStep('검색어 ${queries.length}개로 ${dom.isStandard ? '기준서 문단' : '조문'}을 찾는 중…');
  final picked = _collect(index, catalog, queries, suggested, scope, _maxSources, const {});
  // 이어서 묻기: 바로 앞 답변의 근거 조문도 다시 읽힌다 (같은 조문을 두고 묻는 경우가 많다)
  if (history.isNotEmpty) {
    final have = {for (final h in picked) _key(h)};
    final carry = [
      for (final h in history.last.answer.cited)
        if (have.add(_key(h))) h
    ].take(6).toList();
    picked.insertAll(0, carry);
  }
  if (picked.isEmpty) {
    throw AiSearchException('관련 ${dom.unit}을 찾지 못했습니다.\n'
        'AI 검색어: ${queries.join(', ')}');
  }

  // 3) 원문을 읽고 답변 + 충분한지 판정
  onStep('${_unit(dom)} ${picked.length}개를 읽고 답변을 작성하는 중…');
  var result = await _answer(post, question, dom, picked, queries, hist);
  final tried = {...queries};

  // 4) 답이 부족하거나 근거가 찾은 원문과 맞지 않으면 다른 검색어로 더 찾아 다시 답변
  var retries = 0;
  while (retries < maxAiRetries) {
    final sufficient = result['sufficient'] != false;
    final unmatched = _unmatchedCitations(index, catalog, result, picked);
    if (sufficient && unmatched.isEmpty) break;
    final more = [
      for (final q in _strs(result['more_queries']))
        if (tried.add(q)) q,
    ];
    // 근거로 든 조문·문단이 찾은 원문에 없으면 그것부터 직접 찾아 넣는다
    final have = {for (final h in picked) _key(h)};
    final extra = _collect(index, catalog, more, unmatched, scope, _maxExtra, have);
    if (extra.isEmpty) break;
    retries++;
    picked.addAll(extra);
    queries.addAll(more);
    onStep('답과 맞는 근거가 부족해 ${_unit(dom)} ${extra.length}개를 더 찾아 다시 답변하는 중… '
        '($retries/$maxAiRetries)');
    result = await _answer(post, question, dom, picked, queries, hist);
  }

  final answer = (result['answer'] as String? ?? '').trim();
  if (answer.isEmpty) throw AiSearchException('AI가 답변을 만들지 못했습니다. 다시 시도해 주세요.');
  final cited = <SearchHit>[];
  for (final name in _strs(result['cited'])) {
    final h = resolveCitation(index, catalog, name);
    if (h != null && !cited.any((c) => _key(c) == _key(h))) cited.add(h);
  }
  return AiAnswer(answer, dom, cited, picked, queries,
      retries: retries, sufficient: result['sufficient'] != false);
}

String _unit(AiDomain d) => d.unit;

String _key(SearchHit h) => '${h.doc.id}|${h.articleIndex}';

/// AI가 근거로 든 것 중 실제로 있지만 AI에게 읽히지 않은 조문·문단 (답과 원문이 어긋난 신호)
List<String> _unmatchedCitations(
    SearchIndex index, Catalog catalog, Map<String, dynamic> result, List<SearchHit> picked) {
  final have = {for (final h in picked) _key(h)};
  return [
    for (final name in _strs(result['cited']))
      if (resolveCitation(index, catalog, name) case final h? when !have.contains(_key(h))) name,
  ];
}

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
    final h = resolveCitation(index, catalog, name);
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

final _lawCiteRe = RegExp(r'^\s*「?\s*(.+?)\s*」?\s*제\s*(\d+)\s*조(?:\s*의\s*(\d+))?');
final _ksaCiteRe = RegExp(r'감사기준서\s*(\d{3,4})\s*(?:의\s*)?(?:문단\s*(A?\d+)|보론\s*(\d+))?');

/// "K-IFRS 제1116호 문단 22", "기업회계기준서 제1109호 문단 B5.5.1", "일반기업회계기준 제13장 문단 13.6",
/// "재무보고를 위한 개념체계 문단 4.3", "재무회계개념체계 문단 12"
final _kasbCiteRe = RegExp(r'(?:(?:K-IFRS|기업회계기준(?:해석)?서)\s*제\s*(\d{4})\s*호'
    r'|일반기업회계기준\s*제\s*(\d{1,2})\s*장'
    r'|(재무보고를\s*위한\s*개념체계|재무회계개념체계))'
    r'\s*(?:[‘“「][^’”」]{1,60}[’”」]\s*)?(?:의\s*)?(?:문단\s*((?:한|실)?[A-Z]{0,2}\d+(?:\.\d+)*[A-Z]?))?');

/// "법인세법 시행령 제44조의2", "감사기준서 315 문단 A21", "감사기준서 600 보론 2" → 앱의 조문·문단.
/// 문단은 그 문단이 든 소제목(조문)을 가리키고, 그 문단을 강조하도록 para를 채운다.
/// 기준서 번호만 있으면(문단 없음) 너무 넓어서 null.
SearchHit? resolveCitation(SearchIndex index, Catalog catalog, String name) {
  final k = _ksaCiteRe.firstMatch(name);
  if (k != null) {
    final doc = index.docs.where((d) => d.id == 'ksa_${k.group(1)}').firstOrNull;
    if (doc == null || (k.group(2) == null && k.group(3) == null)) return null;
    final key = k.group(2) != null ? 'p${k.group(2)}' : 'app${k.group(3)}';
    final i = doc.indexOfKey(key);
    if (i < 0) return null;
    final para = k.group(2) != null ? doc.articles[i].paragraphOrdinal(k.group(2)!) : null;
    return SearchHit(
        doc: doc, articleIndex: i, para: para, item: null, snippet: '', score: 0, matchedGroups: 0);
  }
  final c = _kasbCiteRe.firstMatch(name);
  if (c != null) {
    final docId = c.group(1) != null
        ? 'kifrs_${c.group(1)}'
        : c.group(2) != null
            ? 'kgaap_${c.group(2)}'
            : (c.group(3)!.startsWith('재무회계') ? 'kgaap_cf' : 'kifrs_cf');
    final doc = index.docs.where((d) => d.id == docId).firstOrNull;
    final id = c.group(4);
    if (doc == null || id == null) return null; // 기준서만 있으면 너무 넓다
    final i = doc.indexOfKey('p$id');
    if (i < 0) return null;
    return SearchHit(
        doc: doc,
        articleIndex: i,
        para: doc.articles[i].paragraphOrdinal(id),
        item: null,
        snippet: '',
        score: 0,
        matchedGroups: 0);
  }
  final m = _lawCiteRe.firstMatch(name);
  if (m == null) return null;
  final meta = catalog.docByName(m.group(1)!);
  if (meta == null) return null;
  final doc = index.docs.where((d) => d.id == meta.id).firstOrNull;
  final i = doc?.indexOfKey(articleKey(int.parse(m.group(2)!), int.tryParse(m.group(3) ?? '') ?? 0)) ?? -1;
  if (doc == null || i < 0) return null;
  return SearchHit(doc: doc, articleIndex: i, para: null, item: null, snippet: '', score: 0, matchedGroups: 0);
}

/// AI에게 보낼 원문의 머리표. 답변에서 그대로 인용 표기로 쓰도록 형식을 맞춘다.
String sourceRef(SearchHit h) {
  final d = h.doc;
  if (d.isStandard) {
    final a = h.article;
    final title = a.title.isEmpty ? '' : ' — ${a.title}';
    final docTitle = d.title.isEmpty ? '' : ' 「${d.title}」';
    return '${d.name}$docTitle$title (${a.label.isEmpty ? '머리말' : a.label})';
  }
  return '「${d.name}」 ${h.article.heading}';
}

/// 앞선 대화 한 번 (질문과 AI 답변)
class AiTurn {
  final String question;
  final AiAnswer answer;
  const AiTurn(this.question, this.answer);
}

/// 서버에 보낼 앞 대화: 최근 3개, 답변은 앞부분 1500자까지 (보내는 양을 줄인다)
List<Map<String, String>> aiHistoryJson(List<AiTurn> history) => [
      for (final t in history.length > 3 ? history.sublist(history.length - 3) : history)
        {
          'q': t.question,
          'a': t.answer.answer.length > 1500 ? '${t.answer.answer.substring(0, 1500)}…' : t.answer.answer,
        }
    ];

Future<Map<String, dynamic>> _answer(AiPost post, String question, AiDomain domain, List<SearchHit> hits,
    List<String> queries, List<Map<String, String>> history) {
  final terms = queries.expand((q) => parseQuery(q)).expand((g) => g).toSet();
  var total = 0;
  final sources = <Map<String, String>>[];
  for (final h in hits) {
    final text = articleText(h.article, terms);
    if (total + text.length > _maxTotalChars) break;
    total += text.length;
    sources.add({'ref': sourceRef(h), 'text': text});
  }
  return post({
    'mode': 'answer',
    'domain': domain.code,
    'q': question,
    'sources': sources,
    if (history.isNotEmpty) 'history': history,
  },
      const Duration(seconds: 90));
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
