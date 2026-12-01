// Claude 프로젝트 등에 올릴 수 있도록 원문을 Markdown 글로 바꾼다 (PC 내보내기 화면에서 쓴다).
//
// 법령: "### 제19조의2(대손금의 손금불산입)" 아래 항·호·목
// 기준서: "### 전문가적 의구심 (문단 15)" 아래 번호 문단과 (a)(i)
// AI가 조문·문단 번호를 그대로 인용할 수 있도록 번호를 글 앞에 남긴다.

import 'dart:io';

import 'models.dart';

/// 내보내기 결과
class ExportResult {
  final String dir;
  final int files, chars;
  const ExportResult(this.dir, this.files, this.chars);
}

/// [baseFolder] 안에 날짜별 폴더를 만들고 범위별(또는 문서별) .md 파일과 프로젝트 지침 파일을 쓴다.
/// [scopes]: (범위 이름, 문서들)
Future<ExportResult> writeExport(
  String baseFolder,
  List<(String, List<LawDoc>)> scopes, {
  required bool stripNotes,
  required bool perDoc,
  String dataDate = '',
  DateTime? now,
}) async {
  final t = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final stamp = '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}';
  final sep = Platform.pathSeparator;
  final dir = Directory('$baseFolder$sep$stamp');
  await dir.create(recursive: true);
  var files = 0, chars = 0;
  Future<void> write(String name, String text) async {
    await File('${dir.path}$sep${safeFileName(name)}.md').writeAsString(text);
    files++;
    chars += text.length;
  }

  for (final (name, docs) in scopes) {
    if (perDoc) {
      for (final d in docs) {
        final docName = d.title.isEmpty || d.name.contains(d.title) ? d.name : '${d.name} ${d.title}';
        await write('$name - $docName', docToMarkdown(d, stripNotes: stripNotes));
      }
    } else {
      final b = StringBuffer('# $name\n\n');
      for (final d in docs) {
        b.write(docToMarkdown(d, stripNotes: stripNotes, headingLevel: 2));
        b.writeln();
      }
      await write(name, b.toString());
    }
  }
  await File('${dir.path}${sep}_프로젝트 지침(복사해서 붙여넣기).txt')
      .writeAsString(projectInstructions([for (final s in scopes) s.$1], dataDate));
  return ExportResult(dir.path, files, chars);
}

/// 개정 표시 "<개정 2018.12.24>", "[본조신설 2019.12.31]" 등 (linker.dart와 같은 규칙)
final _noteRe = RegExp(
  r'\s*<[^<>]*\d{4}\s*\.\s*\d{1,2}\s*\.\s*\d{1,2}[^<>]*>'
  r'|\s*\[(?:본조신설|전문개정|제목개정|종전|시행일|법률|대통령령|기획재정부령|타법개정)[^\[\]]*\]',
);

String _clean(String t, bool stripNotes) {
  var s = t.replaceAll(RegExp(r'\{\{img:\d+\}\}'), '[수식 그림]');
  if (stripNotes) s = s.replaceAll(_noteRe, '');
  return s.trim();
}

/// 문서 하나를 Markdown으로. [headingLevel]은 문서 제목의 # 수 (범위별로 묶을 때 2)
String docToMarkdown(LawDoc doc, {DocMeta? meta, bool stripNotes = true, int headingLevel = 1}) {
  final h = '#' * headingLevel;
  final b = StringBuffer();
  b.writeln('$h ${doc.name}${doc.title.isNotEmpty ? ' — ${doc.title}' : ''}');
  b.writeln();
  final info = <String>[
    if (doc.effectiveDate.isNotEmpty) '시행 ${_date(doc.effectiveDate)}',
    if (doc.source.isNotEmpty) '출처: ${doc.source}' else if (!doc.isStandard) '출처: 국가법령정보센터(법제처)',
  ];
  if (info.isNotEmpty) {
    b.writeln('> ${info.join(' · ')}');
    b.writeln();
  }
  for (final u in doc.units) {
    if (u is Heading) {
      b.writeln('$h# ${_clean(u.text, stripNotes)}');
      b.writeln();
      continue;
    }
    final a = u as Article;
    b.writeln('$h## ${doc.isStandard ? a.heading : '${doc.name} ${a.heading}'}');
    b.writeln();
    final body = _clean(a.body, stripNotes);
    if (body.isNotEmpty) {
      b.writeln(body);
      b.writeln();
    }
    for (final p in a.paragraphs) {
      final t = _clean(p.text, stripNotes);
      if (t.isNotEmpty) b.writeln(t);
      for (final it in p.items) {
        final i = _clean(it.text, stripNotes);
        if (i.isNotEmpty) b.writeln('  $i');
        for (final s in it.subs) {
          final st = _clean(s.text, stripNotes);
          if (st.isNotEmpty) b.writeln('    $st');
        }
      }
      if (t.isNotEmpty || p.items.isNotEmpty) b.writeln();
    }
  }
  return b.toString();
}

String _date(String d) =>
    d.length == 8 ? '${d.substring(0, 4)}.${d.substring(4, 6)}.${d.substring(6)}' : d;

/// 파일 이름에 쓸 수 없는 글자를 바꾼다
String safeFileName(String s) =>
    s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Claude 프로젝트 지침(Instructions)에 붙여 넣을 글
String projectInstructions(List<String> scopes, String dataDate) => '''
이 프로젝트의 지식 파일은 「실무 법규집」 앱에서 내보낸 법령·기준서 원문이다.
범위: ${scopes.join(', ')}${dataDate.isEmpty ? '' : ' (데이터 기준 $dataDate)'}

답변 규칙:
1. 지식 파일의 원문을 근거로 답한다. 원문에서 찾은 내용과 일반 지식(원문에 없는 내용)을 구분해서 쓴다.
2. 근거는 조문·문단 번호로 인용한다.
   - 법령: 「법인세법 시행령」 제44조의2제1항
   - 회계감사기준: 감사기준서 315 문단 12, 감사기준서 315 문단 A21
   - 회계기준: K-IFRS 제1116호 문단 22, 일반기업회계기준 제13장 문단 13.6, 재무보고를 위한 개념체계 문단 4.3
3. 법령은 시행일, 기준서는 개정 여부에 따라 달라질 수 있으므로 원문의 표현을 그대로 확인할 수 있게 핵심 문구를 인용한다.
4. 사용자가 쓴 실무 용어와 원문의 용어가 다르면 처음에 그 관계를 설명한다.
''';
