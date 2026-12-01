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

  /// 거래소 규정: 같은 법령군의 규정·시행세칙 문서 id (있으면 "규정 제○조", "세칙 제○조"를 인용으로 본다)
  final String? regId;
  final String? detailId;

  /// 거래소 규정: 시장 이름("유가증권시장"). "상장규정"처럼 시장을 빼고 쓴 약칭을 같은 시장 규정으로 찾는다
  final String namePrefix;

  /// 「법령명」 → 문서 id (앱에 없으면 null)
  final String? Function(String name) resolveName;

  /// 문서 id → 그 법령군의 {kind: docId}
  final Map<String, String> Function(String docId) familyOf;

  /// 회계감사기준: 감사기준서 번호("315") → 문서 id (앱에 없으면 null)
  final String? Function(String no)? standardDocId;

  /// 회계기준: 문서 id("kifrs_1116", "kgaap_13")가 앱에 있으면 그대로, 없으면 null
  final String? Function(String docId)? existingDocId;

  const LinkContext({
    required this.docId,
    required this.kind,
    required this.articleKey,
    this.para,
    this.item,
    this.actId,
    this.decreeId,
    this.ruleId,
    this.regId,
    this.detailId,
    this.namePrefix = '',
    required this.resolveName,
    required this.familyOf,
    this.standardDocId,
    this.existingDocId,
  });
}

/// 회계감사기준 문서의 kind (models.dart의 ksaKind와 같다)
const ksaDocKind = '감사기준서';

/// 회계기준 문서의 kind (models.dart의 kasbKind와 같다)
const kasbDocKind = '회계기준서';

// ── 회계기준 인용
//   다른 기준서: "기업회계기준서 제1109호", "기업회계기준해석서 제2112호", "K-IFRS 제1116호",
//               "일반기업회계기준 제13장", (일반기업회계기준 안에서) "제27장", "재무보고를 위한 개념체계", "재무회계개념체계"
//   문단: "문단 22∼49", "문단 B3~B8", "문단 3⑸", "문단 13.6", "문단 실13.2", "문단 한2.1", "문단 1.2와 1.3"
final _kasbDocRe = RegExp(
    r'(?:기업회계기준(?:해석)?서|K-IFRS)\s*제\s*(\d{4})\s*호'
    r'|(일반기업회계기준\s*)?제\s*(\d{1,2})\s*장'
    r'|(재무보고를\s*위한\s*개념체계|재무회계개념체계)'
    r'|문단\s*(?=(?:한|실)?[A-Z]{0,2}\d)');
final _kasbNumRe = RegExp(r'((?:한|실)?[A-Z]{0,2}\d+(?:\.\d+)*[A-Z]?(?:의\d+)?)((?:[⑴-⒇]|\(\d{1,2}\))*)');
final _kasbRangeRe = RegExp(r'\s*[-–~∼～]\s*');
final _kasbJoinRe = RegExp(r'\s*(?:,|․|·|ㆍ|및|또는|과|와|그리고|부터|에서)\s*(?:문단\s*)?');
final _kasbFollowRe = RegExp(r'\s*(?:[‘“「"]\s*[^’”」"]{1,80}[’”」"]\s*)?(?:의\s*)?(문단\s*)(?=(?:한|실)?[A-Z]{0,2}\d)');

/// 회계기준 본문을 일반 글자 / 링크 조각으로 나눈다.
/// 문단 링크는 LinkTarget(문서, "p22" / "pB3" / "p13.6"), 기준서 링크는 (문서, "").
List<Segment> linkifyKasb(String text, LinkContext ctx) {
  final out = <Segment>[];
  var pos = 0;
  void plain(int end) {
    if (end > pos) out.add(PlainSeg(text.substring(pos, end)));
    pos = end;
  }

  void link(int start, int end, LinkTarget t) {
    plain(start);
    out.add(LinkSeg(text.substring(start, end), t));
    pos = end;
  }

  String? exists(String id) => ctx.existingDocId?.call(id);
  final inGaap = ctx.docId.startsWith('kgaap');

  int paragraphs(int start, String docId) {
    var i = start;
    while (true) {
      final m = _kasbNumRe.matchAsPrefix(text, i);
      if (m == null || m[1]!.isEmpty) break;
      final after = m.end < text.length ? text[m.end] : '';
      if ('조항호개년월일장절'.contains(after) && after.isNotEmpty) break;
      link(m.start, m.end, LinkTarget(docId, 'p${m[1]}'));
      i = m.end;
      final range = _kasbRangeRe.matchAsPrefix(text, i);
      if (range != null && _kasbNumRe.matchAsPrefix(text, range.end) != null) {
        i = range.end;
        continue;
      }
      final join = _kasbJoinRe.matchAsPrefix(text, i);
      if (join != null && _kasbNumRe.matchAsPrefix(text, join.end) != null) {
        i = join.end;
        continue;
      }
      break;
    }
    return i;
  }

  for (final m in _kasbDocRe.allMatches(text)) {
    if (m.start < pos) continue;
    String? docId;
    if (m[1] != null) {
      docId = exists('kifrs_${m[1]}');
    } else if (m[3] != null) {
      // "제13장"은 일반기업회계기준 안이거나 "일반기업회계기준 제13장"일 때만
      if (m[2] != null || inGaap) docId = exists('kgaap_${m[3]}');
    } else if (m[4] != null) {
      docId = exists(m[4]!.startsWith('재무회계') ? 'kgaap_cf' : 'kifrs_cf');
    } else {
      paragraphs(m.end, ctx.docId); // "문단 …" (이 기준서)
      continue;
    }
    if (docId == null) continue;
    link(m.start, m.end, LinkTarget(docId, ''));
    final follow = _kasbFollowRe.matchAsPrefix(text, m.end);
    if (follow != null) pos = paragraphs(follow.end, docId);
  }
  plain(text.length);
  return _merge(out);
}

// ── 회계감사기준 인용: "감사기준서 315", "감사기준서 315 문단 12", "문단 A12-A13", "문단 9, 12(g), 17", "보론 1"
final _ksaRe = RegExp(r'감사기준서\s*(\d{3,4})|문단\s*(?=A?\d)|보론\s*(\d+)');
final _ksaNumRe = RegExp(r'(A?)(\d+)((?:\([a-zivx가-힣]{1,4}\))*)');
final _ksaRangeRe = RegExp(r'\s*[-–~]\s*');
final _ksaJoinRe = RegExp(r'\s*(?:,|및|또는|과|와|그리고|부터|에서)\s*(?:문단\s*)?');
final _ksaFollowRe = RegExp(
    r'\s*(?:(?:“[^”]{1,80}”|"[^"]{1,80}"|「[^」]{1,80}」)\s*[-–—:]?\s*)?(?:의\s*)?(?:(문단\s*)(?=A?\d)|보론\s*(\d+))');

/// 회계감사기준 본문을 일반 글자 / 링크 조각으로 나눈다.
/// 문단 링크는 LinkTarget(문서, "p15" / "pA21"), 기준서 링크는 (문서, ""), 보론 링크는 (문서, "app1").
List<Segment> linkifyKsa(String text, LinkContext ctx) {
  final out = <Segment>[];
  var pos = 0; // 여기까지는 처리함
  void plain(int end) {
    if (end > pos) out.add(PlainSeg(text.substring(pos, end)));
    pos = end;
  }

  void link(int start, int end, LinkTarget t) {
    plain(start);
    out.add(LinkSeg(text.substring(start, end), t));
    pos = end;
  }

  /// start 위치부터 문단 번호 나열을 읽어 링크한다. 끝난 위치를 돌려준다.
  int paragraphs(int start, String docId) {
    var i = start;
    String? prefix; // "A12-13"처럼 뒤 번호에 A가 빠진 경우
    while (true) {
      final m = _ksaNumRe.matchAsPrefix(text, i);
      if (m == null) break;
      // "제5조", "3개" 같은 다른 숫자는 문단이 아니다
      final after = m.end < text.length ? text[m.end] : '';
      if (after == '조' || after == '항' || after == '호' || after == '개' || after == '년') break;
      final a = m[1]!.isNotEmpty ? 'A' : (prefix ?? '');
      prefix = a;
      link(m.start, m.end, LinkTarget(docId, 'p$a${m[2]}'));
      i = m.end;
      final range = _ksaRangeRe.matchAsPrefix(text, i);
      if (range != null && _ksaNumRe.matchAsPrefix(text, range.end) != null) {
        i = range.end;
        continue;
      }
      final join = _ksaJoinRe.matchAsPrefix(text, i);
      if (join != null && _ksaNumRe.matchAsPrefix(text, join.end) != null) {
        i = join.end;
        prefix = null;
        continue;
      }
      break;
    }
    return i;
  }

  for (final m in _ksaRe.allMatches(text)) {
    if (m.start < pos) continue;
    final no = m[1];
    if (no != null) {
      // 감사기준서 315 [의] [문단 12 | 보론 1]
      final docId = ctx.standardDocId?.call(no);
      if (docId == null) continue;
      link(m.start, m.end, LinkTarget(docId, ''));
      // 바로 뒤의 문단·보론은 그 기준서 것. "감사기준서 330 “제목” - 문단 28" 형식도 포함
      final follow = _ksaFollowRe.matchAsPrefix(text, m.end);
      if (follow != null) {
        if (follow[1] != null) {
          pos = paragraphs(follow.end, docId);
        } else {
          link(follow.start, follow.end, LinkTarget(docId, 'app${follow[2]}'));
        }
      }
      continue;
    }
    final app = m[2];
    if (app != null) {
      link(m.start, m.end, LinkTarget(ctx.docId, 'app$app'));
      continue;
    }
    paragraphs(m.end, ctx.docId);
  }
  plain(text.length);
  return _merge(out);
}

final _noteRe = RegExp(
  r'<[^<>]*\d{4}\s*\.\s*\d{1,2}\s*\.\s*\d{1,2}[^<>]*>'
  r'|\[(?:본조신설|전문개정|제목개정|종전|시행일|법률|대통령령|기획재정부령|타법개정)[^\[\]]*\]',
);

const _subLetters = '가나다라마바사아자차카타파하거너더러머버서어저처커터퍼허';

final _refRe = _makeRefRe(false);

/// 거래소 규정·시행세칙 안: "규정 제15조", "세칙 제3조", "이 규정 제2조"도 인용으로 본다
final _krxRefRe = _makeRefRe(true);

RegExp _makeRefRe(bool krx) => RegExp(
  // 법률 제12345호, 대통령령 제123호 같은 법령번호는 인용이 아니다
  r'(?<!(?:법률|대통령령|총리령|부령|기획재정부령|조례|규칙|규정|세칙)\s?)'
  r'(?:「(?<law>[^「」]+)」(?:\(이하[^()]*\))?\s?)?'
  r'(?:(?<![가-힣])(?<pre>같은\s?법\s?시행령|같은\s?법\s?시행규칙|같은\s?법|같은\s?영|같은\s?규칙'
  r'|동법\s?시행령|동법\s?시행규칙|동법|동령|동영'
  // 거래소 규정: "법 시행령"(자본시장법 시행령), "같은 규정", 그리고 "상장규정", "외부감사법" 같은 약칭(word)
  '${krx ? r'|같은\s?규정|이\s?규정|이\s?세칙|법\s?시행령|법\s?시행규칙|시행세칙|규정|세칙' : ''}'
  r'|이\s?법|이\s?영|이\s?규칙|법|영|규칙'
  '${krx ? r'|(?<word>[가-힣]{1,15}?(?:법|규정|세칙|시행령|시행규칙))(?=\s?제\s?\d)' : ''}'
  r')\s?)?'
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
  if (ctx.kind == ksaDocKind) return linkifyKsa(text, ctx);
  if (ctx.kind == kasbDocKind) return linkifyKasb(text, ctx);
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

/// 약칭 앞의 시장 이름 ("코스닥시장 상장규정")
final _marketRe = RegExp(r'(유가증권시장|코스닥시장|코넥스시장)\s?$');

/// 숫자 조 번호 바로 뒤 ("제1-4조의2" 다음)
final _brokenArtRe = RegExp(r'\d조(?:의\d+)?\s?$');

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
  final re = ctx.regId != null || ctx.detailId != null ? _krxRefRe : _refRe;
  for (final m in re.allMatches(text)) {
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
    // "제1-4조의2제5항"처럼 앞의 조 번호를 못 읽은 경우: 뒤의 항·호만 이 조문으로 잘못 잇지 않는다
    if (art == null && law == null && pre == null && same == null && _brokenArtRe.hasMatch(text.substring(0, m.start))) {
      prevEnd = -1;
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
        case '규정':
        case '이규정':
          doc = ctx.regId;
        case '같은규정':
          doc = lawMentioned ? lawDoc : ctx.regId;
        case '세칙':
        case '이세칙':
        case '시행세칙':
          doc = ctx.detailId;
        case '법시행령':
          doc = ctx.decreeId;
        case '법시행규칙':
          doc = ctx.ruleId;
        case _ when re == _krxRefRe && m.namedGroup('word') != null:
          // 약칭: "코스닥시장 상장규정" → 그 시장, "상장규정" → 같은 시장, "소득세법" → 앱의 법령, 그 밖("상법")은 앱에 없음
          final market = _marketRe.firstMatch(text.substring(0, m.start))?.group(1);
          doc = (market != null ? ctx.resolveName('$market $pre') : null) ??
              (market == null && ctx.namePrefix.isNotEmpty ? ctx.resolveName('${ctx.namePrefix} $pre') : null) ??
              (market == null ? ctx.resolveName(pre) : null);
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
