// 폰 안에서 도는 조문 검색. 인터넷 없이 동작한다.
//
// - 띄어쓰기는 무시한다 ("업무용 승용차" = "업무용승용차")
// - 조사가 붙은 단어는 조사를 뗀 형태도 함께 찾는다 ("승용차의" → "승용차")
// - 자주 쓰는 옛 용어·줄임말은 동의어로 함께 찾는다 ("접대비" → "기업업무추진비")
// - 조문 제목에 들어 있으면 더 높은 순위
// - "19의2", "시행령 44조"처럼 조문 번호를 입력하면 그 조문을 맨 위에 보여준다

import 'models.dart';

/// 검색어 하나와 그 대체어들 (동의어, 조사 뗀 형태)
typedef TermGroup = List<String>;

const synonyms = <String, List<String>>{
  '접대비': ['기업업무추진비'],
  '퇴직금': ['퇴직급여'],
  '부가세': ['부가가치세'],
  '상증세': ['상속세', '증여세'],
  '상증법': ['상속세및증여세법'],
  '법인령': ['법인세법시행령'],
  '감가상각': ['상각'],
  '업무용차량': ['업무용승용차'],
  '가지급금': ['가지급금', '업무무관가지급금'],
  '세금계산서': ['세금계산서'],
};

const _particles = ['에서', '으로', '에게', '의', '을', '를', '이', '가', '은', '는', '에', '로', '과', '와', '도'];

String compact(String s) => s.replaceAll(RegExp(r'\s+'), '');

/// 검색창 입력을 검색어 묶음으로 나눈다.
List<TermGroup> parseQuery(String q) {
  final groups = <TermGroup>[];
  for (final raw in q.split(RegExp(r'[\s,·ㆍ/]+'))) {
    final t = raw.replaceAll(RegExp(r'''["'()\[\]「」?!.]'''), '');
    if (t.isEmpty) continue;
    groups.add(termGroup(t));
  }
  return groups;
}

TermGroup termGroup(String term) {
  final t = compact(term);
  final alts = <String>{t};
  for (final p in _particles) {
    if (t.endsWith(p) && t.length - p.length >= 2) alts.add(t.substring(0, t.length - p.length));
  }
  for (final a in alts.toList()) {
    alts.addAll(synonyms[a]?.map(compact) ?? const []);
  }
  return alts.toList();
}

class SearchHit {
  final LawDoc doc;
  final int articleIndex;
  final int? para;
  final String? item;
  final String snippet;
  final double score;
  final int matchedGroups;

  SearchHit({
    required this.doc,
    required this.articleIndex,
    required this.para,
    required this.item,
    required this.snippet,
    required this.score,
    required this.matchedGroups,
  });

  Article get article => doc.articles[articleIndex];
}

class _Seg {
  final int? para;
  final String? item;
  final String text;
  final String compact;
  _Seg(this.para, this.item, this.text) : compact = compact_(text);
}

String compact_(String s) => compact(s.replaceAll(RegExp(r'\{\{img:\d+\}\}'), ''));

class _Art {
  final LawDoc doc;
  final int index;
  final String titleCompact;
  final List<_Seg> segs;
  _Art(this.doc, this.index, this.titleCompact, this.segs);
}

class SearchIndex {
  final List<LawDoc> docs;
  final List<_Art> _arts = [];

  SearchIndex(this.docs) {
    for (final doc in docs) {
      for (var i = 0; i < doc.articles.length; i++) {
        final a = doc.articles[i];
        final segs = <_Seg>[];
        if (a.body.isNotEmpty) segs.add(_Seg(null, null, a.body));
        for (final p in a.paragraphs) {
          if (p.text.isNotEmpty) segs.add(_Seg(p.n, null, p.text));
          for (final it in p.items) {
            segs.add(_Seg(p.n, it.n, it.text));
            for (final s in it.subs) {
              segs.add(_Seg(p.n, it.n, s.text));
            }
          }
        }
        _arts.add(_Art(doc, i, compact(a.title), segs));
      }
    }
  }

  int get articleCount => _arts.length;

  /// [requireAll]이면 모든 검색어가 들어 있는 조문만, 아니면 하나라도 들어 있으면 결과에 포함
  /// (많이 일치할수록 위로). [docIds]가 있으면 그 법령만 찾는다.
  List<SearchHit> search(
    List<TermGroup> groups, {
    bool requireAll = true,
    Set<String>? docIds,
    int limit = 200,
  }) {
    if (groups.isEmpty) return [];
    final hits = <SearchHit>[];
    for (final art in _arts) {
      if (docIds != null && !docIds.contains(art.doc.id)) continue;
      var score = 0.0;
      var matched = 0;
      final segScore = List<int>.filled(art.segs.length, 0);
      for (final g in groups) {
        var groupHit = false;
        if (g.any(art.titleCompact.contains)) {
          score += 10;
          groupHit = true;
        }
        var segHits = 0;
        for (var s = 0; s < art.segs.length; s++) {
          if (g.any(art.segs[s].compact.contains)) {
            segHits++;
            segScore[s]++;
          }
        }
        if (segHits > 0) {
          score += 2 * (segHits > 5 ? 5 : segHits);
          groupHit = true;
        }
        if (groupHit) matched++;
      }
      if (matched == 0 || (requireAll && matched < groups.length)) continue;
      // 여러 검색어가 함께 들어 있는 조문을 크게 우대
      score *= matched * matched;

      // 검색어가 가장 많이 들어 있는 항·호를 미리보기로
      var best = -1;
      for (var s = 0; s < art.segs.length; s++) {
        if (segScore[s] > 0 && (best < 0 || segScore[s] > segScore[best])) best = s;
      }
      final seg = best >= 0 ? art.segs[best] : null;
      hits.add(SearchHit(
        doc: art.doc,
        articleIndex: art.index,
        para: seg?.para,
        item: seg?.item,
        snippet: seg == null ? art.doc.articles[art.index].title : snippetOf(seg.text, groups),
        score: score,
        matchedGroups: matched,
      ));
    }
    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits.length > limit ? hits.sublist(0, limit) : hits;
  }

  /// "44", "제19조의2", "시행령 44조", "법인세법 시행령 제44조" → 해당 조문들
  List<SearchHit> articleNumberHits(String q, {Set<String>? docIds}) {
    final m = RegExp(r'^(.*?)\s*제?\s*(\d+)\s*조?\s*(?:의\s*(\d+))?\s*$').firstMatch(q.trim());
    if (m == null) return [];
    final prefix = compact(m.group(1) ?? '');
    final key = articleKey(int.parse(m.group(2)!), int.tryParse(m.group(3) ?? '') ?? 0);
    final hits = <SearchHit>[];
    for (final doc in docs) {
      if (docIds != null && !docIds.contains(doc.id)) continue;
      if (prefix.isNotEmpty && !_docMatchesPrefix(doc, prefix)) continue;
      final i = doc.indexOfKey(key);
      if (i < 0) continue;
      final a = doc.articles[i];
      final first = a.body.isNotEmpty
          ? a.body
          : (a.paragraphs.isNotEmpty ? a.paragraphs.first.text : '');
      hits.add(SearchHit(
        doc: doc,
        articleIndex: i,
        para: null,
        item: null,
        snippet: _clip(first, 0, 90),
        score: 1e9,
        matchedGroups: 1,
      ));
    }
    return hits;
  }

  bool _docMatchesPrefix(LawDoc doc, String prefix) {
    final name = compact(doc.name);
    if (name.contains(prefix)) return true;
    // "시행령 44" → 모든 세법의 시행령, "법 44" → 모든 세법의 법
    if (prefix == '법') return doc.kind == '법';
    if (prefix == '영' || prefix == '시행령') return doc.kind == '시행령';
    if (prefix == '규칙' || prefix == '시행규칙') return doc.kind == '시행규칙';
    return false;
  }
}

/// 띄어쓰기와 상관없이 검색어를 찾는 정규식 ("업무용승용차" → 업/무/용… 사이 공백 허용)
RegExp spacedPattern(Iterable<String> alts) {
  final parts = [
    for (final a in alts.toSet().toList()..sort((x, y) => y.length.compareTo(x.length)))
      if (a.isNotEmpty) a.split('').map(RegExp.escape).join(r'\s*'),
  ];
  return RegExp(parts.join('|'));
}

String snippetOf(String text, List<TermGroup> groups) {
  final clean = text.replaceAll(RegExp(r'\n?\{\{img:\d+\}\}\n?'), ' ').replaceAll('\n', ' ');
  final m = spacedPattern(groups.expand((g) => g)).firstMatch(clean);
  if (m == null) return _clip(clean, 0, 90);
  return _clip(clean, m.start - 35, m.start + 70);
}

String _clip(String s, int from, int to) {
  final a = from < 0 ? 0 : from;
  final b = to > s.length ? s.length : to;
  return '${a > 0 ? '…' : ''}${s.substring(a, b)}${b < s.length ? '…' : ''}';
}
