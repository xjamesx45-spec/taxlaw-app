import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taxlaw_app/ai_search.dart';
import 'package:taxlaw_app/link_context.dart';
import 'package:taxlaw_app/linker.dart';
import 'package:taxlaw_app/models.dart';

import '../tool/collect_krx.dart' show parseKrxRule;

/// 유가증권시장·코스닥시장 (거래소 상장·공시규정 + 자본시장법) 데이터와 인용 링크 점검
void main() {
  late Catalog catalog;

  setUpAll(() {
    catalog = Catalog.fromJson(jsonDecode(File('assets/data/catalog.json').readAsStringSync()));
  });

  LawDoc load(String id) =>
      LawDoc.fromJson(jsonDecode(File('assets/data/${catalog.docById(id)!.file}').readAsStringSync()));

  List<String> links(String text, String docId) {
    final kind = catalog.docById(docId)!.kind;
    return [
      for (final s in linkify(text, catalogLinkContext(catalog, docId: docId, kind: kind, articleKey: '1'))
          .whereType<LinkSeg>())
        '${s.text}=${s.target}'
    ];
  }

  test('catalog: 시장별 세트 = 상장규정 · 공시규정 · 자본시장법', () {
    for (final (id, name) in [('kospi', '유가증권시장'), ('kosdaq', '코스닥시장')]) {
      final g = catalog.groupById(id)!;
      expect(g.name, name);
      expect(g.laws.map((l) => l.name),
          ['$name 상장규정', '$name 공시규정', '자본시장과 금융투자업에 관한 법률']);
      expect(g.laws[0].docs.map((d) => d.kind), ['규정', '시행세칙']);
      expect(g.laws[1].docs.map((d) => d.name), ['$name 공시규정', '$name 공시규정 시행세칙']);
      expect(g.laws[2].docs.map((d) => d.kind), ['법', '시행령', '시행규칙']);
      expect(g.laws[0].baseLaw, 'capital');
    }
    // 자본시장법은 두 세트에 함께 있지만 문서·법령군 목록에는 한 번만
    expect(catalog.allDocs.where((d) => d.id == 'capital_act').length, 1);
    expect(catalog.allFamilies.where((l) => l.id == 'capital').length, 1);
    // 묶음 순서: 세법, 회계감사기준, 회계기준 다음
    expect(catalog.groups.map((g) => g.id).toList().indexOf('kospi'), greaterThan(2));
  });

  test('규정 본문: 장·절, 조·항·호·목, 개정 표시, 출처. 부칙·별표는 없다', () {
    final d = load('kospi_listing_detail');
    expect(d.source, contains('한국거래소'));
    expect(d.units.whereType<Heading>().first.text, '제1장 총칙');
    final a = d.articles[d.indexOfKey('3')];
    expect(a.title, '명목회사의 기준');
    expect(a.paragraphs.map((p) => p.n), [1, 2, 3]);
    expect(a.paragraphs[0].items.length, 4);
    expect(a.paragraphs[0].items[2].subs.map((s) => s.n), ['가', '나', '다', '라']);
    expect(a.paragraphs[0].text, contains('<개정 2014. 6. 25.'));
    expect(d.articles.any((a) => a.title.contains('부칙')), isFalse);
    // 조의2
    expect(d.indexOfKey('4-2'), greaterThanOrEqualTo(0));
    for (final id in ['kospi_listing', 'kospi_disclosure', 'kosdaq_listing', 'kosdaq_disclosure_detail']) {
      expect(load(id).articles.length, greaterThan(40), reason: id);
    }
    expect(load('capital_act').articles.length, greaterThan(500));
  });

  test('본문 HTML 읽기: 목 아래 (1)(2)와 삭제 조문', () {
    const html = '<div id="innerbody"><p class="jang"><a>제1장&nbsp;총칙</a></p>'
        '<div id="1"><div class="Mjo" id="jo"><a name="bon1"><strong>제1조(목적)</strong></a>이 세칙은 목적을 정한다. <br></div></div>'
        '<div id="2"><div class="Mjo" id="jo"><a name="bon2"><strong>제2조(요건)</strong></a>① 다음 각 호를 말한다. '
        '<span class="jotag2"><a>&lt;개정 2019. 3. 20.&gt;</a></span><br>'
        '<div id="ho">1. 외국 회계법인 <br></div><div id="mok">가. 다음 요건 <br></div>'
        '<div id="dan">(1) 100개국 이상 <br></div><div id="dan">(2) 10만명 이상 <br></div>'
        '<div id="hang">② 거래소가 정한다. <br></div></div></div>'
        '<div id="3"><div class="Mjo" id="jo"><a><strong>제3조</strong></a>삭제 &lt;2009. 1. 28.&gt;<br></div></div>'
        '<p class="buchik_title">부칙</p><div id="jo"><strong>제1조(시행일)</strong> 이 세칙은 시행한다.</div></div>';
    final j = parseKrxRule(html, id: 't', name: '테스트 세칙', kind: '시행세칙');
    final units = j['units'] as List;
    expect(units.first, {'type': 'heading', 'text': '제1장 총칙'});
    expect(units.where((u) => u['type'] == 'article').length, 3); // 부칙 제1조는 빠진다
    expect(units[1]['body'], '이 세칙은 목적을 정한다.');
    final a2 = units[2];
    expect(a2['paragraphs'][0]['text'], '① 다음 각 호를 말한다. <개정 2019. 3. 20.>');
    expect(a2['paragraphs'][0]['items'][0]['subs'][0]['text'], '가. 다음 요건\n(1) 100개국 이상\n(2) 10만명 이상');
    expect(a2['paragraphs'][1]['n'], 2);
    expect(units[3]['body'], '삭제 <2009. 1. 28.>');
  });

  test('인용: 규정·세칙·법·영·법 시행령, 같은 시장의 약칭, 다른 시장, 앱에 없는 법', () {
    // 시행세칙 안의 "규정" = 상장규정, "법" = 자본시장법
    expect(links('규정 제15조제1항제1호에서 정하는', 'kospi_listing_detail'), ['규정 제15조제1항제1호=kospi_listing:15/1/1']);
    expect(links('법 제9조제15항제3호에 따른', 'kospi_listing_detail'), ['법 제9조제15항제3호=capital_act:9/15/3']);
    expect(links('법 시행령 제176조제2항', 'kospi_disclosure'), ['법 시행령 제176조제2항=capital_decree:176/2']);
    expect(links('법시행령 제6조제4항제14호다목', 'kospi_listing'), ['법시행령 제6조제4항제14호다목=capital_decree:6/4/14/다']);
    // 규정 안의 "세칙" = 그 규정의 시행세칙
    expect(links('세칙 제3조에서', 'kosdaq_listing'), ['세칙 제3조=kosdaq_listing_detail:3']);
    // 같은 시장의 다른 규정 약칭, 다른 시장
    expect(links('상장규정 제143조제1항제1호', 'kospi_disclosure'), ['상장규정 제143조제1항제1호=kospi_listing:143/1/1']);
    expect(links('공시규정 제2조제10항', 'kosdaq_listing_detail'), ['공시규정 제2조제10항=kosdaq_disclosure:2/10']);
    expect(links('코스닥시장 상장규정 제2조', 'kospi_listing'), ['상장규정 제2조=kosdaq_listing:2']);
    // 앱에 없는 법·규정은 링크하지 않는다 (이 규정의 제○조로 잘못 잇지 않는다)
    expect(links('상법 제342조의2제1항', 'kospi_listing_detail'), isEmpty);
    expect(links('외부감사법 제9조의2에 따라', 'kospi_listing_detail'), isEmpty);
    expect(links('업무규정 제20조의2제2항', 'kospi_listing'), isEmpty);
    expect(links('「금융투자업규정」 제3-26조제4항', 'kospi_listing_detail'), isEmpty);
    // 자본시장법 안에서는 예전처럼 같은 법
    expect(links('제159조제2항', 'capital_act'), ['제159조제2항=capital_act:159/2']);
    // 세법 안의 "규정"은 그대로 (거래소 규정 해석을 하지 않는다)
    expect(links('제19조의 규정', 'corp_act'), ['제19조=corp_act:19']);
  });

  test('AI 영역: 거래소 묶음 문서(자본시장법 포함)는 listing', () {
    expect(AiDomain.ofDoc(catalog.docById('kospi_listing')!), AiDomain.listing);
    expect(AiDomain.ofDoc(catalog.docById('capital_decree')!), AiDomain.listing);
    expect(AiDomain.ofDoc(catalog.docById('corp_act')!), AiDomain.tax);
    expect(AiDomain.listing.unit, '조문');
    final ids = {for (final m in catalog.allDocs) if (AiDomain.listing.contains(m)) m.id};
    expect(ids, containsAll(['kospi_listing', 'kosdaq_disclosure_detail', 'capital_act']));
    expect(ids.length, 11);
  });
}
