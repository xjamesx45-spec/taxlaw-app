// AI 질문 기능을 PC에서 시험한다 (앱과 같은 코드·같은 데이터·같은 서버 사용).
// 실행: dart --define=AI_SEARCH_TOKEN=<확인값> tool/ask.dart "연금충당부채는 세법상 어떻게 처리돼?"
import 'dart:convert';
import 'dart:io';

import '../lib/ai_search.dart';
import '../lib/models.dart';
import '../lib/search.dart';

Future<void> main(List<String> args) async {
  final root = File(Platform.script.toFilePath()).parent.parent.path;
  final catalog = Catalog.fromJson(jsonDecode(File('$root/assets/data/catalog.json').readAsStringSync()));
  final index = SearchIndex([
    for (final m in catalog.allDocs)
      if (m.file.isNotEmpty)
        LawDoc.fromJson(jsonDecode(File('$root/assets/data/${m.file}').readAsStringSync())),
  ]);
  for (final q in args) {
    final sw = Stopwatch()..start();
    stdout.writeln('\n==== $q');
    try {
      final r = await askAiAnswer(q, index: index, catalog: catalog, onStep: (s) => stdout.writeln('  · $s'));
      stdout.writeln('검색어: ${r.queries.join(' | ')}');
      stdout.writeln('읽은 조문: ${r.sources.map((h) => '${h.doc.name} ${h.article.label}').join(', ')}');
      stdout.writeln('근거 조문: ${r.cited.map((h) => '${h.doc.name} ${h.article.label}').join(', ')}');
      stdout.writeln('--- 답변 (${sw.elapsed.inSeconds}초)\n${r.answer}');
    } on AiSearchException catch (e) {
      stdout.writeln('오류: ${e.message}');
    }
  }
}
