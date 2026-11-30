// Word(docx) 문서를 문단 목록으로 읽는다. 자동 번호(1., A1., (a), (i) …)는
// numbering.xml 규칙대로 계산해서 붙인다. 회계감사기준 수집기(collect_ksa.dart)에서 쓴다.
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// 문서 속 문단 하나
class DocxPara {
  final String style; // 스타일 id
  final String styleName; // 스타일 이름 (예: "heading 1", "문단A")
  final String? label; // 자동 번호 (예: "15", "A21", "(a)"). 글머리표·번호 없음이면 null
  final bool bullet; // 글머리표 목록
  final int? level; // 번호 수준 (0부터)
  final String text;
  final bool table; // 표의 한 행을 " | "로 이어 붙인 것
  final String? numId; // 번호 정의 id (점검용)

  const DocxPara(this.style, this.styleName, this.label, this.bullet, this.level, this.text,
      {this.table = false, this.numId});

  @override
  String toString() => '[$styleName${numId != null ? ' #$numId' : ''}${label != null ? ' $label' : ''}${bullet ? ' •' : ''}] $text';
}

class _Style {
  final String? basedOn, name, numId;
  final int? ilvl;
  _Style(this.basedOn, this.name, this.numId, this.ilvl);
}

class _Level {
  final int start;
  final String fmt, text;
  final int? restart;
  _Level(this.start, this.fmt, this.text, this.restart);
}

class _Num {
  final String abstractId;
  final Map<int, int> startOverride;
  _Num(this.abstractId, this.startOverride);
}

const _w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';

String? _attr(XmlElement? e, String name) => e?.getAttribute(name, namespaceUri: _w);
XmlElement? _child(XmlElement? e, String name) =>
    e?.childElements.where((c) => c.localName == name).firstOrNull;


List<DocxPara> readDocx(List<int> bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  XmlDocument part(String name) {
    final f = zip.findFile(name);
    if (f == null) return XmlDocument.parse('<x/>');
    return XmlDocument.parse(utf8.decode(f.content as List<int>));
  }

  // 스타일: 상속 관계와 번호 설정
  final styles = <String, _Style>{};
  for (final s in part('word/styles.xml').findAllElements('style', namespaceUri: _w)) {
    final id = _attr(s, 'styleId');
    if (id == null) continue;
    final numPr = _child(_child(s, 'pPr'), 'numPr');
    styles[id] = _Style(
      _attr(_child(s, 'basedOn'), 'val'),
      _attr(_child(s, 'name'), 'val'),
      _attr(_child(numPr, 'numId'), 'val'),
      int.tryParse(_attr(_child(numPr, 'ilvl'), 'val') ?? ''),
    );
  }

  // 번호 정의
  final abstracts = <String, Map<int, _Level>>{};
  final nums = <String, _Num>{};
  final numbering = part('word/numbering.xml');
  for (final a in numbering.findAllElements('abstractNum', namespaceUri: _w)) {
    final levels = <int, _Level>{};
    for (final l in a.childElements.where((c) => c.localName == 'lvl')) {
      levels[int.parse(_attr(l, 'ilvl')!)] = _Level(
        int.tryParse(_attr(_child(l, 'start'), 'val') ?? '') ?? 1,
        _attr(_child(l, 'numFmt'), 'val') ?? 'decimal',
        _attr(_child(l, 'lvlText'), 'val') ?? '',
        int.tryParse(_attr(_child(l, 'lvlRestart'), 'val') ?? ''),
      );
    }
    abstracts[_attr(a, 'abstractNumId')!] = levels;
  }
  for (final n in numbering.findAllElements('num', namespaceUri: _w)) {
    final overrides = <int, int>{};
    for (final o in n.childElements.where((c) => c.localName == 'lvlOverride')) {
      final start = int.tryParse(_attr(_child(o, 'startOverride'), 'val') ?? '');
      if (start != null) overrides[int.parse(_attr(o, 'ilvl')!)] = start;
    }
    nums[_attr(n, 'numId')!] = _Num(_attr(_child(n, 'abstractNumId'), 'val')!, overrides);
  }

  // 스타일 상속을 따라 번호 설정 찾기
  (String?, int?) styleNum(String? id) {
    String? numId;
    int? ilvl;
    for (var depth = 0; id != null && depth < 20; depth++) {
      final s = styles[id];
      if (s == null) break;
      numId ??= s.numId;
      ilvl ??= s.ilvl;
      id = s.basedOn;
    }
    return (numId, ilvl);
  }

  // 번호 세기. 같은 추상 번호(abstractNum)를 쓰는 목록은 계수를 함께 쓴다.
  // 시작 번호 재지정(startOverride)은 그 번호가 처음 쓰일 때, 그때 쓰인 수준과 그 아래 수준에만 적용한다.
  // (하위 목록 (a)(b)에서 처음 쓰인 번호가 상위 문단 번호를 1로 되돌리지 않게. 회계감사기준 전문의
  //  목차 문단 범위·본문 상호 인용과 대조해서 Word 표시와 가장 잘 맞는 규칙으로 정했다)
  final counters = <String, List<int?>>{};
  final usedNums = <String>{};
  String? numberFor(String numId, int ilvl) {
    final n = nums[numId];
    if (n == null) return null;
    final levels = abstracts[n.abstractId];
    if (levels == null) return null;
    final c = counters.putIfAbsent(n.abstractId, () => List<int?>.filled(9, null));
    if (usedNums.add(numId)) {
      n.startOverride.forEach((l, start) {
        if (l < ilvl) return;
        c[l] = start - 1;
        for (var k = l + 1; k < 9; k++) {
          c[k] = null;
        }
      });
    }
    final lvl = levels[ilvl];
    if (lvl == null) return null;
    c[ilvl] = (c[ilvl] ?? lvl.start - 1) + 1;
    for (var k = ilvl + 1; k < 9; k++) {
      final restart = levels[k]?.restart;
      if (restart == null || restart > 0) c[k] = null;
    }
    if (lvl.fmt == 'bullet' || lvl.fmt == 'none') return null;
    return lvl.text.replaceAllMapped(RegExp(r'%(\d)'), (m) {
      final k = int.parse(m[1]!) - 1;
      final kl = levels[k];
      return _format(c[k] ?? kl?.start ?? 1, kl?.fmt ?? 'decimal');
    });
  }

  String runText(XmlElement p) {
    final b = StringBuffer();
    for (final e in p.descendantElements) {
      if (e.ancestorElements.any((a) => a.localName == 'del')) continue;
      switch (e.localName) {
        case 't':
          // 위 첨자(손으로 넣은 각주 번호 등)는 본문에서 뺀다
          final vert = _attr(_child(_child(e.parentElement, 'rPr'), 'vertAlign'), 'val');
          if (vert == 'superscript') continue;
          b.write(e.innerText);
        case 'tab':
          if (e.parentElement?.localName == 'r') b.write(' ');
        case 'br':
          b.write('\n');
        case 'drawing' || 'pict':
          b.write('[그림]');
      }
    }
    return b.toString().replaceAll(RegExp(r'[  ]{2,}'), ' ').trim();
  }

  final out = <DocxPara>[];

  DocxPara? paragraph(XmlElement p) {
    final pPr = _child(p, 'pPr');
    final style = _attr(_child(pPr, 'pStyle'), 'val') ?? '';
    final numPr = _child(pPr, 'numPr');
    var (numId, ilvl) = styleNum(style);
    final pNum = _attr(_child(numPr, 'numId'), 'val');
    final pLvl = int.tryParse(_attr(_child(numPr, 'ilvl'), 'val') ?? '');
    if (pNum != null) numId = pNum;
    if (pLvl != null) ilvl = pLvl;
    String? label;
    var bullet = false;
    final text = runText(p);
    // 구역 나누기만 있는 빈 문단은 번호를 세지 않는다 (목차의 문단 범위와 맞춰 확인함)
    final sectionBreakOnly = text.isEmpty && _child(pPr, 'sectPr') != null;
    if (numId != null && numId != '0' && !sectionBreakOnly) {
      ilvl ??= 0;
      label = numberFor(numId, ilvl);
      final lvl = abstracts[nums[numId]?.abstractId]?[ilvl];
      bullet = lvl?.fmt == 'bullet';
    } else {
      ilvl = null;
    }
    return DocxPara(style, styles[style]?.name ?? style, label, bullet, ilvl, text, numId: numId);
  }

  void walk(XmlElement parent) {
    for (final e in parent.childElements) {
      switch (e.localName) {
        case 'p':
          final para = paragraph(e);
          if (para != null) out.add(para);
        case 'tbl':
          // 표의 행 → 칸 → 문단 (번호는 문서 순서대로 센다)
          final rows = [
            for (final row in e.findAllElements('tr', namespaceUri: _w))
              [
                for (final cell in row.childElements.where((c) => c.localName == 'tc'))
                  [for (final p in cell.findAllElements('p', namespaceUri: _w)) paragraph(p)!]
              ]
          ];
          // 번호 문단이 든 표는 본문을 2단으로 배치한 것이므로 표를 풀어 일반 문단으로 읽는다
          final layout = rows.any((r) => r.any((c) => c.any((p) =>
              p.label != null && p.level == 0 && (p.styleName == '문단' || p.styleName == '문단A'))));
          for (final r in rows) {
            if (layout) {
              for (final c in r) {
                out.addAll(c);
              }
              continue;
            }
            final cells = [
              for (final c in r)
                c
                    .map((para) => [if (para.label != null) para.label!, if (para.bullet) '•', para.text]
                        .join(' ')
                        .trim())
                    .where((t) => t.isNotEmpty)
                    .join(' ')
            ];
            if (cells.any((c) => c.isNotEmpty)) {
              out.add(DocxPara('table', 'table', null, false, null, cells.join(' | '), table: true));
            }
          }
        case 'sdt':
          final content = _child(e, 'sdtContent');
          if (content != null) walk(content);
      }
    }
  }

  final body = part('word/document.xml').findAllElements('body', namespaceUri: _w).first;
  walk(body);
  return out;
}

String _format(int n, String fmt) {
  switch (fmt) {
    case 'lowerLetter':
      return _letters(n).toLowerCase();
    case 'upperLetter':
      return _letters(n);
    case 'lowerRoman':
      return _roman(n).toLowerCase();
    case 'upperRoman':
      return _roman(n);
    case 'ganada':
      const g = '가나다라마바사아자차카타파하';
      return n >= 1 && n <= g.length ? g[n - 1] : '$n';
    case 'decimalEnclosedCircle':
      return n >= 1 && n <= 20 ? String.fromCharCode(0x2460 + n - 1) : '$n';
    default:
      return '$n';
  }
}

String _letters(int n) {
  var s = '';
  while (n > 0) {
    n--;
    s = String.fromCharCode(65 + n % 26) + s;
    n ~/= 26;
  }
  return s;
}

String _roman(int n) {
  const v = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
  const r = ['M', 'CM', 'D', 'CD', 'C', 'XC', 'L', 'XL', 'X', 'IX', 'V', 'IV', 'I'];
  final b = StringBuffer();
  for (var i = 0; i < v.length; i++) {
    while (n >= v[i]) {
      b.write(r[i]);
      n -= v[i];
    }
  }
  return b.toString();
}
