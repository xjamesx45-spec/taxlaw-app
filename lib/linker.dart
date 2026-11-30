// 조문 본문에서 "제19조제2항", "같은 조 제3항", "법 제55조", "「소득세법」 제20조" 같은
// 인용을 찾아 링크로 바꾼다.

/// AI 답변처럼 특정 법령 안이 아닌 글에 쓰는 가상의 문서 id
const answerDocId = '__answer__';

class LinkTarget {
  final String docId;
  final String articleKey; // "19", "19-2"
  final int? para;
  final String? item; // "1", "1의2"
  final String? sub; // "가"

  const LinkTarget(this.docId, this.articleKey, {this.para, this.item, this.sub});

  @override
  String toString() => '$docId:$articleKey${para != null ? '/$para' : ''}'
      '${item != null ? '/$item' : ''}${sub != null ? '/$sub' : ''}';
}

sealed class Segment {
  final String text;
  const Segment(this.text);
}

class PlainSeg extends Segment {
  const PlainSeg(super.text);
}

/// <개정 2018.12.24> 같은 개정 표시
class NoteSeg extends Segment {
  const NoteSeg(super.text);
}

class LinkSeg extends Segment {
  final LinkTarget target;
  const LinkSeg(super.text, this.target);
}

/// 지금 읽고 있는 위치와, 이름으로 법령을 찾는 방법.
class LinkContext {
  final String docId;
  final String kind; // 법 / 시행령 / 시행규칙
  final String articleKey;
  final int? para;
  final String? item;

  /// 같은 법령군의 법/시행령/시행규칙 문서 id
  final String? actId;
  final String? decreeId;
  final String? ruleId;

  /// 「법령명」 → 문서 id (앱에 없으면 null)
  final String? Function(String name) resolveName;

  /// 문서 id → 그 법령군의 {kind: docId}
  final Map<String, String> Function(String docId) familyOf;

  const LinkContext({
    required this.docId,
    required this.kind,
    required this.articleKey,
    this.para,
    this.item,
    this.actId,
    this.decreeId,
    this.ruleId,
    required this.resolveName,
    required this.familyOf,
  });
}

final _noteRe = RegExp(
  r'<[^<>]*\d{4}\s*\.\s*\d{1,2}\s*\.\s*\d{1,2}[^<>]*>'
  r'|\[(?:본조신설|전문개정|제목개정|종전|시행일|법률|대통령령|기획재정부령|타법개정)[^\[\]]*\]',
);

const _subLetters = '가나다라마바사아자차카타파하거너더러머버서어저처커터퍼허';

final _refRe = RegExp(
  // 법률 제12345호, 대통령령 제123호 같은 법령번호는 인용이 아니다
  r'(?<!(?:법률|대통령령|총리령|부령|기획재정부령|조례|규칙)\s?)'
  r'(?:「(?<law>[^「」]+)」(?:\(이하[^()]*\))?\s?)?'
  r'(?:(?<![가-힣])(?<pre>같은\s?법\s?시행령|같은\s?법\s?시행규칙|같은\s?법|같은\s?영|같은\s?규칙'
  r'|동법\s?시행령|동법\s?시행규칙|동법|동령|동영'
  r'|이\s?법|이\s?영|이\s?규칙|법|영|규칙)\s?)?'
  r'(?:(?<![가-힣])(?<same>같은\s?조|이\s?조|같은\s?항|이\s?항|같은\s?호|이\s?호|동조|동항|동호)\s?)?'
  r'(?:제(?<art>\d+)조(?:의(?<artb>\d+))?)?'
  r'(?:\s?제(?<para>\d+)항)?'
  r'(?:\s?제(?<item>\d+)호(?:의(?<itemb>\d+))?(?!\s?서식))?'
  // 목: "제2호가목"처럼 호 바로 뒤, 또는 "같은 호 나목"처럼 단독
  r'(?:\s?(?<=호\s?)(?<sub2>[' '$_subLetters' r'])목'
  r'|(?<![가-힣])(?<sub1>[' '$_subLetters' r'])목(?!적))?',
);

/// 앞 인용과 이 인용 사이가 나열 연결어뿐이면 앞 인용의 법령·조를 이어받는다.
/// 예) 제60조제3항, 제6항 및 제9항 / 「상법」 제852조 및 제853조 / 제46조제2항부터 제4항까지
final _connectorRe = RegExp(
  r'^(?:[\s,ㆍ·]|및|또는|와|과|부터|까지|내지|이나|나|그리고|후단|전단|본문|단서'
  r'|각\s?호\s?외의\s?부분|각\s?호|의\s?규정)*$',
);

String _strip(String s) => s.replaceAll(RegExp(r'\s'), '');

/// 텍스트를 일반 글자 / 개정표시 / 링크 조각으로 나눈다.
List<Segment> linkify(String text, LinkContext ctx) {
  final out = <Segment>[];
  var pos = 0;
  for (final m in _noteRe.allMatches(text)) {
    if (m.start > pos) out.addAll(_linkRefs(text.substring(pos, m.start), ctx));
    out.add(NoteSeg(m.group(0)!));
    pos = m.end;
  }
  if (pos < text.length) out.addAll(_linkRefs(text.substring(pos), ctx));
  return _merge(out);
}

List<Segment> _merge(List<Segment> segs) {
  final out = <Segment>[];
  for (final s in segs) {
    if (s.text.isEmpty) continue;
    if (s is PlainSeg && out.isNotEmpty && out.last is PlainSeg) {
      out[out.length - 1] = PlainSeg(out.last.text + s.text);
    } else {
      out.add(s);
    }
  }
  return out;
}

bool _isSame(String? s, List<String> keys) => s != null && keys.contains(s);

List<Segment> _linkRefs(String text, LinkContext ctx) {
  final out = <Segment>[];

  // 직전 인용 (null이면 아직 없음). known=false면 앱에 없는 법령을 가리킨 것.
  var hasLast = false;
  String? lastDoc;
  var lastKnown = true;
  String? lastArt;
  int? lastPara;
  String? lastItem;
  var prevEnd = -1;

  // 「」나 법/영으로 마지막에 지목한 법령 ("같은 법"이 가리키는 곳)
  String? lawDoc;
  var lawKnown = true;
  var lawMentioned = false;

  var pos = 0;
  for (final m in _refRe.allMatches(text)) {
    if (m.end == m.start) continue;
    final law = m.namedGroup('law');
    final pre = m.namedGroup('pre') == null ? null : _strip(m.namedGroup('pre')!);
    final same = m.namedGroup('same') == null ? null : _strip(m.namedGroup('same')!);
    final art = m.namedGroup('art');
    final artb = m.namedGroup('artb');
    final para = m.namedGroup('para');
    final item = m.namedGroup('item');
    final itemb = m.namedGroup('itemb');
    final sub = m.namedGroup('sub1') ?? m.namedGroup('sub2');

    if (law != null) {
      lawDoc = ctx.resolveName(law);
      lawKnown = lawDoc != null;
      lawMentioned = true;
    }
    final hasNum = art != null || para != null || item != null || sub != null;
    if (!hasNum) {
      if (law != null) prevEnd = -1;
      continue;
    }

    final continued = prevEnd >= 0 &&
        law == null &&
        pre == null &&
        same == null &&
        _connectorRe.hasMatch(text.substring(prevEnd, m.start));

    // 1) 어느 법령인가
    String? doc;
    var known = true;
    if (law != null) {
      doc = lawDoc;
      known = lawKnown;
    } else if (pre != null) {
      switch (pre) {
        case '법':
        case '이법':
          doc = ctx.actId;
        case '영':
        case '이영':
          doc = ctx.decreeId;
        case '규칙':
        case '이규칙':
          doc = ctx.ruleId;
        case '같은법':
        case '동법':
          doc = lawMentioned ? lawDoc : null;
        case '같은법시행령':
        case '동법시행령':
          doc = lawMentioned && lawDoc != null ? ctx.familyOf(lawDoc)['시행령'] : null;
        case '같은법시행규칙':
        case '동법시행규칙':
          doc = lawMentioned && lawDoc != null ? ctx.familyOf(lawDoc)['시행규칙'] : null;
        case '같은영':
        case '동령':
        case '동영':
          doc = lawMentioned ? lawDoc : ctx.decreeId;
        case '같은규칙':
          doc = lawMentioned ? lawDoc : ctx.ruleId;
      }
      known = doc != null;
      if (!pre.startsWith('같은') && !pre.startsWith('동')) {
        lawDoc = doc;
        lawKnown = known;
        lawMentioned = true;
      }
    } else if (_isSame(same, ['같은조', '같은항', '같은호', '동조', '동항', '동호']) || continued) {
      // 이 문장에 앞선 인용이 없으면 지금 조문 기준
      doc = hasLast ? lastDoc : ctx.docId;
      known = hasLast ? lastKnown && lastDoc != null : true;
    } else {
      doc = ctx.docId;
    }

    // 2) 몇 조인가
    final sameArt = _isSame(same, ['같은조', '같은항', '같은호', '동조', '동항', '동호']);
    String artKey;
    if (art != null) {
      artKey = artb != null ? '$art-$artb' : art;
    } else if (sameArt || continued) {
      artKey = lastArt ?? ctx.articleKey;
    } else {
      artKey = ctx.articleKey;
    }

    // 3) 몇 항 / 몇 호인가
    int? paraN = para != null ? int.parse(para) : null;
    String? itemN = item != null ? (itemb != null ? '$item의$itemb' : item) : null;
    if (art == null && paraN == null) {
      if (_isSame(same, ['같은항', '같은호', '동항', '동호']) || continued) {
        paraN = lastPara;
      } else if (same == null || _isSame(same, ['이항', '이호'])) {
        paraN = ctx.para;
      }
    }
    if (art == null && para == null && itemN == null && sub != null) {
      itemN = _isSame(same, ['같은호', '동호']) || continued ? lastItem : ctx.item;
    }

    if (m.start > pos) out.add(PlainSeg(text.substring(pos, m.start)));
    final matched = m.group(0)!;
    if (doc != null && known) {
      // 앞뒤 공백은 링크에서 뺀다
      final core = matched.trim();
      final lead = matched.indexOf(core);
      out.add(PlainSeg(matched.substring(0, lead)));
      out.add(LinkSeg(core, LinkTarget(doc, artKey, para: paraN, item: itemN, sub: sub)));
      out.add(PlainSeg(matched.substring(lead + core.length)));
    } else {
      out.add(PlainSeg(matched));
    }
    pos = m.end;
    prevEnd = m.end;

    hasLast = true;
    lastDoc = doc;
    lastKnown = known;
    lastArt = artKey;
    lastPara = paraN;
    lastItem = itemN;
  }
  if (pos < text.length) out.add(PlainSeg(text.substring(pos)));
  return out;
}
