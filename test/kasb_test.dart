import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taxlaw_app/linker.dart';
import 'package:taxlaw_app/models.dart';
import 'package:taxlaw_app/search.dart';

/// 회계기준(K-IFRS, 일반기업회계기준, 각 개념체계) 데이터와 인용 링크 점검
void main() {
  late Catalog catalog;
  late Map<String, LawDoc> docs;

  setUpAll(() {
    catalog = Catalog.fromJson(jsonDecode(File('assets/data/catalog.json').readAsStringSync()));
    docs = {
      for (final m in catalog.allDocs)
        if (m.kind == kasbKind)
          m.id: LawDoc.fromJson(jsonDecode(File('assets/data/${m.file}').readAsStringSync())),
    };
  });

  LinkContext ctx(String docId) => LinkContext(
        docId: docId,
        kind: kasbKind,
        articleKey: '',
        resolveName: (_) => null,
        familyOf: (_) => {},
        existingDocId: (id) => docs.containsKey(id) ? id : null,
      );

  List<String> links(String text, [String docId = 'kifrs_1116']) => [
        for (final s in linkify(text, ctx(docId)).whereType<LinkSeg>())
          '${s.text}=${s.target.docId}:${s.target.articleKey}'
      ];

  test('catalog: 회계기준 묶음에 검색 범위 4개', () {
    final g = catalog.groups.firstWhere((g) => g.id == 'accounting');
    expect(g.laws.map((l) => l.name),
        ['K-IFRS', 'K-IFRS 개념체계', '일반기업회계기준', '재무회계개념체계']);
    expect(g.laws[0].docs.length, greaterThan(55)); // 기준서 + 해석서
    expect(g.laws[1].docs.single.name, '재무보고를 위한 개념체계');
    expect(g.laws[2].docs.length, greaterThan(30)); // 제1~33장 + 시행일
    expect(g.laws[3].docs.single.name, '재무회계개념체계');
    expect(docs['kifrs_1116']!.title, '리스');
    expect(docs['kgaap_13']!.name, '일반기업회계기준 제13장');
    expect(docs['kifrs_1116']!.source, contains('한국회계기준원'));
  });

  test('본문·부록 문단이 들어 있고, 적용사례·결론도출근거는 빠져 있다', () {
    final d = docs['kifrs_1116']!;
    for (final id in ['1', '22', 'B3', 'C1', 'C21', '한2.1']) {
      expect(d.indexOfKey('p$id'), greaterThanOrEqualTo(0), reason: id);
    }
    expect(d.indexOfKey('pIE1'), -1);
    expect(d.indexOfKey('pBC1'), -1);
    // 여러 단계 번호 (제1109호)
    expect(docs['kifrs_1109']!.indexOfKey('p5.5.1'), greaterThanOrEqualTo(0));
    expect(docs['kifrs_1109']!.indexOfKey('pB5.5.1'), greaterThanOrEqualTo(0));
    // 부록 B 안의 "적용사례" 소제목에서 끊기지 않는다 (제1110호)
    expect(docs['kifrs_1110']!.indexOfKey('pB80'), greaterThanOrEqualTo(0));
    // 일반기업회계기준 본문과 실무지침
    expect(docs['kgaap_13']!.indexOfKey('p13.6'), greaterThanOrEqualTo(0));
    expect(docs['kgaap_13']!.indexOfKey('p실13.2'), greaterThanOrEqualTo(0));
    // 개념체계
    expect(docs['kifrs_cf']!.indexOfKey('p4.3'), greaterThanOrEqualTo(0));
    expect(docs['kgaap_cf']!.indexOfKey('p12'), greaterThanOrEqualTo(0));
    // 저작권 안내·위원 명단은 본문이 아니다
    final all = d.articles.expand((a) => a.paragraphs).map((p) => p.text).join('\n');
    expect(all, isNot(contains('Westferry')));
    expect(all, isNot(contains('위원장')));
  });

  test('인용 링크: 문단, 범위, 다른 기준서, 일반기업회계기준 장, 개념체계', () {
    expect(links('(문단 B3~B8)'), ['B3=kifrs_1116:pB3', 'B8=kifrs_1116:pB8']);
    expect(links('문단 22∼49의 요구사항'), ['22=kifrs_1116:p22', '49=kifrs_1116:p49']);
    expect(links('문단 3⑸에서'), ['3⑸=kifrs_1116:p3']);
    expect(links('기업회계기준서 제1109호 문단 5.5.1에 따라'),
        ['기업회계기준서 제1109호=kifrs_1109:', '5.5.1=kifrs_1109:p5.5.1']);
    expect(links('기업회계기준서 제1041호 ‘농림어업’의 적용범위'), ['기업회계기준서 제1041호=kifrs_1041:']);
    expect(links('제27장 ‘특수활동’ 문단 27.3', 'kgaap_13'),
        ['제27장=kgaap_27:', '27.3=kgaap_27:p27.3']);
    expect(links('제27장 ‘특수활동’', 'kifrs_1116'), isEmpty); // K-IFRS 안의 "제27장"은 일반기업회계기준이 아니다
    expect(links('일반기업회계기준 제13장 문단 13.6', 'kifrs_1116'),
        ['일반기업회계기준 제13장=kgaap_13:', '13.6=kgaap_13:p13.6']);
    expect(links('문단 16A․16B나 문단 16C'),
        ['16A=kifrs_1116:p16A', '16B=kifrs_1116:p16B', '16C=kifrs_1116:p16C']);
    expect(links("'재무보고를 위한 개념체계' 문단 4.3"), contains('재무보고를 위한 개념체계=kifrs_cf:'));
    expect(links('20X1년 3월'), isEmpty);
  });

  test('본문 인용이 대부분 실제 문단을 가리킨다', () {
    var total = 0, ok = 0;
    for (final d in docs.values) {
      for (final a in d.articles) {
        for (final p in a.paragraphs) {
          for (final t in [p.text, ...p.items.map((i) => i.text)]) {
            for (final s in linkify(t, ctx(d.id)).whereType<LinkSeg>()) {
              total++;
              final target = docs[s.target.docId];
              if (target != null && target.indexOfKey(s.target.articleKey) >= 0) ok++;
            }
          }
        }
      }
    }
    expect(total, greaterThan(10000));
    // 남는 것은 대부분 삭제된 문단을 가리키는 개정 이력 문장이다
    expect(ok / total, greaterThan(0.97), reason: '$ok / $total');
  });

  test('서버 목록에 없는 묶음은 앱에 든 것을 유지한다', () {
    final serverOnlyTax = Catalog(
        updatedAt: 'x', groups: catalog.groups.where((g) => g.id == 'tax').toList());
    final merged = serverOnlyTax.withGroupsFrom(catalog);
    expect(merged.groups.map((g) => g.id), containsAll(['tax', 'audit', 'accounting']));
    expect(merged.groups.first.id, 'tax');
    expect(identical(catalog.withGroupsFrom(serverOnlyTax), catalog), isTrue);
  });

  test('검색: 회계기준 문단을 찾는다', () {
    final index = SearchIndex(docs.values.toList());
    final hits = index.search(parseQuery('사용권자산 측정'));
    expect(hits, isNotEmpty);
    expect(hits.take(5).any((h) => h.doc.id == 'kifrs_1116'), isTrue);
  });
}
