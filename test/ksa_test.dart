import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taxlaw_app/linker.dart';
import 'package:taxlaw_app/models.dart';
import 'package:taxlaw_app/search.dart';

/// 회계감사기준(감사기준서) 데이터와 인용 링크 점검
void main() {
  late Catalog catalog;
  late Map<String, LawDoc> docs;

  setUpAll(() {
    catalog = Catalog.fromJson(jsonDecode(File('assets/data/catalog.json').readAsStringSync()));
    docs = {
      for (final m in catalog.allDocs)
        if (m.kind == ksaKind)
          m.id: LawDoc.fromJson(jsonDecode(File('assets/data/${m.file}').readAsStringSync())),
    };
  });

  LinkContext ctx(String docId) => LinkContext(
        docId: docId,
        kind: ksaKind,
        articleKey: '',
        resolveName: (_) => null,
        familyOf: (_) => {},
        standardDocId: (no) => docs.containsKey('ksa_$no') ? 'ksa_$no' : null,
      );

  List<String> links(String text, [String docId = 'ksa_200']) => [
        for (final s in linkify(text, ctx(docId)).whereType<LinkSeg>())
          '${s.text}=${s.target.docId}:${s.target.articleKey}'
      ];

  test('catalog: 회계감사기준 묶음과 감사기준서 36개', () {
    final g = catalog.groups.firstWhere((g) => g.id == 'audit');
    expect(g.name, '회계감사기준');
    expect(docs.length, greaterThanOrEqualTo(30));
    expect(docs['ksa_200']!.name, '감사기준서 200');
    expect(docs['ksa_315']!.title, '중요왜곡표시위험의 식별과 평가');
    expect(docs['ksa_200']!.source, contains('한국공인회계사회'));
  });

  test('문단 번호가 1부터, A1부터 빠짐없이 이어진다 (목차 범위와 대조해 맞춘 번호)', () {
    for (final d in docs.values) {
      final main = <int>[], a = <int>[];
      for (final art in d.articles) {
        for (final p in art.paragraphs) {
          final id = p.id;
          if (id == null) continue;
          if (id.startsWith('A')) {
            a.add(int.parse(id.substring(1)));
          } else {
            main.add(int.parse(id));
          }
        }
      }
      expect(main.first, 1, reason: d.name);
      expect(main, List.generate(main.length, (i) => i + 1), reason: '${d.name} 본문 문단');
      if (a.isNotEmpty) {
        expect(a, List.generate(a.length, (i) => i + 1), reason: '${d.name} A문단');
      }
    }
    // 목차와 대조한 대표값
    int last(String id, bool isA) => docs[id]!
        .articles
        .expand((x) => x.paragraphs)
        .where((p) => p.id != null && p.id!.startsWith('A') == isA)
        .length;
    expect(last('ksa_200', false), 24);
    expect(last('ksa_200', true), 83);
    expect(last('ksa_315', false), 38);
    expect(last('ksa_600', false), 50);
    expect(last('ksa_701', false), 18);
    expect(last('ksa_720', true), 59);
  });

  test('문단 키로 해당 소제목(조문)을 찾는다', () {
    final d = docs['ksa_200']!;
    final i = d.indexOfKey('pA21');
    expect(i, greaterThanOrEqualTo(0));
    expect(d.articles[i].title, contains('전문가적 의구심'));
    expect(d.articles[i].paragraphOrdinal('A21'), 1);
    expect(d.indexOfKey(''), 0);
  });

  test('인용 링크: 문단, 범위, 나열, 다른 기준서, 보론', () {
    expect(links('(문단 A12- A13 참조)'), ['A12=ksa_200:pA12', 'A13=ksa_200:pA13']);
    expect(links('문단 14 또는 문단 15의 상황'), ['14=ksa_200:p14', '15=ksa_200:p15']);
    expect(links('문단 9, 12(g), 17 참조'), ['9=ksa_200:p9', '12(g)=ksa_200:p12', '17=ksa_200:p17']);
    expect(links('감사기준서 315 문단 12에 따라'), ['감사기준서 315=ksa_315:', '12=ksa_315:p12']);
    expect(links('감사기준서 315의 문단 A5'), ['감사기준서 315=ksa_315:', 'A5=ksa_315:pA5']);
    expect(links('감사기준서 330 “평가된 위험에 대한 감사인의 대응” - 문단 28'),
        ['감사기준서 330=ksa_330:', '28=ksa_330:p28']);
    expect(links('이 감사기준서 보론 1 참조'), ['보론 1=ksa_200:app1']);
    expect(links('감사기준서 999는 없다'), isEmpty);
    expect(links('공인회계사법 제21조'), isEmpty); // 세법식 인용은 회계감사기준 안에서 링크하지 않는다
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
    expect(total, greaterThan(2000));
    expect(ok / total, greaterThan(0.99), reason: '$ok / $total');
  });

  test('검색: 회계감사기준도 함께 찾는다', () {
    final index = SearchIndex(docs.values.toList());
    final hits = index.search(parseQuery('전문가적 의구심'));
    expect(hits, isNotEmpty);
    expect(hits.first.doc.kind, ksaKind);
  });
}
