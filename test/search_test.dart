import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taxlaw_app/models.dart';
import 'package:taxlaw_app/search.dart';

/// 실제 세법 데이터로 검색 동작을 확인한다.
void main() {
  late SearchIndex index;

  setUpAll(() {
    final catalog = Catalog.fromJson(jsonDecode(File('assets/data/catalog.json').readAsStringSync()));
    index = SearchIndex([
      for (final m in catalog.allDocs)
        if (m.file.isNotEmpty)
          LawDoc.fromJson(jsonDecode(File('assets/data/${m.file}').readAsStringSync())),
    ]);
  });

  String label(SearchHit h) => '${h.doc.name} ${h.article.label}';

  test('질의어 처리: 띄어쓰기, 조사, 동의어', () {
    expect(parseQuery('업무용 승용차의'), [
      ['업무용'],
      ['승용차의', '승용차'],
    ]);
    expect(termGroup('접대비'), ['접대비', '기업업무추진비']);
    expect(termGroup('대가'), ['대가']); // 2글자 미만으로 줄어드는 경우는 조사로 보지 않음
  });

  test('제목에 있는 조문이 위로', () {
    final hits = index.search(parseQuery('업무용승용차'));
    expect(hits, isNotEmpty);
    expect(label(hits.first), anyOf(contains('법인세법'), contains('소득세법')));
    expect(hits.first.article.title, contains('업무용승용차'));
  });

  test('옛 용어 "접대비"로 기업업무추진비 조문을 찾는다', () {
    final hits = index.search(parseQuery('접대비'));
    expect(hits.take(5).map((h) => h.article.title).join(','), contains('기업업무추진비'));
  });

  test('여러 단어는 모두 들어 있는 조문만, 하나라도 없으면 OR 검색', () {
    final and = index.search(parseQuery('대손금 손금불산입'));
    expect(and.map(label), contains('법인세법 제19조의2'));
    final or = index.search(parseQuery('대손금 없는단어xyz'), requireAll: false);
    expect(or, isNotEmpty);
    expect(index.search(parseQuery('대손금 없는단어xyz')), isEmpty);
  });

  test('조문 번호로 바로 찾기', () {
    expect(index.articleNumberHits('19의2').map(label), contains('법인세법 제19조의2'));
    final decree = index.articleNumberHits('법인세법 시행령 44조').map(label).toList();
    expect(decree, ['법인세법 시행령 제44조']);
    expect(index.articleNumberHits('시행령 44').every((h) => h.doc.kind == '시행령'), isTrue);
    expect(index.articleNumberHits('업무용승용차'), isEmpty);
  });

  test('미리보기는 검색어가 있는 항', () {
    final hit = index.search(parseQuery('구상채권')).firstWhere((h) => label(h) == '법인세법 제19조의2');
    expect(hit.snippet, contains('구상채권'));
    expect(hit.para, 2);
  });
}
