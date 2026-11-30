import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taxlaw_app/ai_search.dart';
import 'package:taxlaw_app/models.dart';
import 'package:taxlaw_app/search.dart';

/// AI 질문 흐름을 가짜 AI 응답으로 점검한다 (실제 서버·인터넷 없이).
void main() {
  late Catalog catalog;
  late SearchIndex index;

  setUpAll(() {
    catalog = Catalog.fromJson(jsonDecode(File('assets/data/catalog.json').readAsStringSync()));
    index = SearchIndex([
      for (final m in catalog.allDocs)
        if (m.file.isNotEmpty)
          LawDoc.fromJson(jsonDecode(File('assets/data/${m.file}').readAsStringSync())),
    ]);
  });

  /// 정해 둔 응답을 차례로 돌려주고, 받은 요청을 기록하는 가짜 서버
  (AiPost, List<Map<String, dynamic>>) fake(List<Map<String, dynamic>> replies) {
    final calls = <Map<String, dynamic>>[];
    var i = 0;
    return ((body, _) async {
      calls.add(body);
      return replies[i++];
    }, calls);
  }

  List<String> refs(Map<String, dynamic> answerCall) =>
      [for (final s in answerCall['sources'] as List) s['ref'] as String];

  test('범위 "전체": AI가 회계감사기준으로 판단하면 기준서에서만 찾고, 문단 표기로 근거를 연결한다', () async {
    final (post, calls) = fake([
      {
        'domain': 'audit',
        'queries': ['핵심감사사항 결정', '유의적 감사인주의'],
        'articles': ['감사기준서 701 문단 9'],
      },
      {
        'answer': '핵심감사사항은 … 근거: 감사기준서 701 문단 9, 감사기준서 701 문단 10',
        'cited': ['감사기준서 701 문단 9', '감사기준서 701 문단 10'],
        'sufficient': true,
        'more_queries': [],
      },
    ]);
    final r = await askAiAnswer('KAM은 어떻게 정해?',
        index: index, catalog: catalog, onStep: (_) {}, post: post);

    expect(calls.first['domain'], 'auto');
    expect(r.domain, AiDomain.audit);
    expect(calls[1]['domain'], 'audit');
    expect(r.sources.every((h) => h.doc.isKsa), isTrue); // 세법 조문은 섞이지 않는다
    expect(refs(calls[1]).first, startsWith('감사기준서 701 「감사보고서 핵심감사사항 커뮤니케이션」'));
    expect(r.cited.map((h) => '${h.doc.name} ${h.article.label}'), contains('감사기준서 701 문단 9-10'));
    expect(r.cited.first.para, isNotNull); // 그 문단을 강조해서 연다
    expect(r.retries, 0);
  });

  test('답이 부족하면 AI가 준 다른 검색어로 더 찾아 다시 답한다 (최대 2번)', () async {
    final (post, calls) = fake([
      {'domain': 'audit', 'queries': ['계속기업'], 'articles': []},
      {'answer': '1차', 'cited': [], 'sufficient': false, 'more_queries': ['강조사항문단']},
      {'answer': '2차', 'cited': [], 'sufficient': false, 'more_queries': ['서면진술 계속기업']},
      {'answer': '3차', 'cited': [], 'sufficient': false, 'more_queries': ['의견거절']},
    ]);
    final steps = <String>[];
    final r = await askAiAnswer('계속기업 불확실성이 있으면 감사보고서에 뭘 써?',
        index: index, catalog: catalog, domain: AiDomain.audit, onStep: steps.add, post: post);

    expect(calls.length, 4); // 계획 1 + 답변 3 (추가 검색 2번에서 멈춤)
    expect(r.answer, '3차');
    expect(r.retries, 2);
    expect(r.sufficient, isFalse);
    expect(refs(calls[2]).length, greaterThan(refs(calls[1]).length)); // 더 찾은 원문을 함께 보냄
    expect(r.queries, containsAll(['계속기업', '강조사항문단', '서면진술 계속기업']));
    expect(steps.where((s) => s.contains('더 찾아')).length, 2);
  });

  test('충분하다고 하면 바로 끝낸다', () async {
    final (post, calls) = fake([
      {'queries': ['업무용승용차'], 'articles': ['법인세법 제27조의2']},
      {'answer': '답', 'cited': ['법인세법 제27조의2'], 'sufficient': true, 'more_queries': ['무시됨']},
    ]);
    final r = await askAiAnswer('법인차 비용 한도는?',
        index: index, catalog: catalog, domain: AiDomain.tax, onStep: (_) {}, post: post);
    expect(calls.length, 2);
    expect(r.domain, AiDomain.tax);
    expect(r.sources.every((h) => !h.doc.isKsa), isTrue);
    expect(r.cited.single.article.label, '제27조의2');
  });

  test('근거로 든 문단이 찾은 원문에 없으면(답과 원문 불일치) 그 문단을 찾아 넣고 다시 답한다', () async {
    final (post, calls) = fake([
      {'domain': 'audit', 'queries': ['외부조회'], 'articles': []},
      {
        'answer': '1차',
        'cited': ['감사기준서 580 문단 10'], // 처음 찾은 원문에 없는 문단
        'sufficient': true,
        'more_queries': [],
      },
      {'answer': '2차', 'cited': ['감사기준서 580 문단 10'], 'sufficient': true, 'more_queries': []},
    ]);
    final r = await askAiAnswer('조회서랑 확인서 차이?',
        index: index, catalog: catalog, onStep: (_) {}, post: post);
    expect(calls.length, 3);
    expect(r.answer, '2차');
    expect(r.retries, 1);
    expect(refs(calls[2]).any((s) => s.startsWith('감사기준서 580')), isTrue);
  });

  test('예전 서버처럼 domain·sufficient를 주지 않아도 세법으로 동작한다', () async {
    final (post, calls) = fake([
      {'queries': ['대손금'], 'articles': []},
      {'answer': '답', 'cited': [], 'more_queries': []},
    ]);
    final r = await askAiAnswer('대손금?', index: index, catalog: catalog, onStep: (_) {}, post: post);
    expect(r.domain, AiDomain.tax);
    expect(calls.length, 2);
  });

  test('인용 표기 해석: 세법 조문, 기준서 문단, 보론', () {
    expect(resolveCitation(index, catalog, '감사기준서 315 문단 A21')!.article.keys, contains('pA21'));
    expect(resolveCitation(index, catalog, '감사기준서 600 보론 2')!.article.label, '보론 2');
    expect(resolveCitation(index, catalog, '감사기준서 315'), isNull); // 문단 없이 기준서만은 너무 넓다
    expect(resolveCitation(index, catalog, '「법인세법 시행령」 제44조의2')!.doc.name, '법인세법 시행령');
  });

  test('회계기준: "전체"에서 AI가 accounting으로 판단하면 K-IFRS·일반기업회계기준에서만 찾는다', () async {
    final (post, calls) = fake([
      {
        'domain': 'accounting',
        'queries': ['사용권자산 최초 측정', '리스부채'],
        'articles': ['K-IFRS 제1116호 문단 23'],
      },
      {
        'answer': '사용권자산은 원가로 측정한다. 근거: K-IFRS 제1116호 문단 23, K-IFRS 제1116호 문단 24',
        'cited': ['K-IFRS 제1116호 문단 23', 'K-IFRS 제1116호 문단 24'],
        'sufficient': true,
        'more_queries': [],
      },
    ]);
    final r = await askAiAnswer('ROU자산은 처음에 얼마로 잡아?',
        index: index, catalog: catalog, onStep: (_) {}, post: post);
    expect(r.domain, AiDomain.accounting);
    expect(calls[1]['domain'], 'accounting');
    expect(r.sources.every((h) => h.doc.isKasb), isTrue);
    expect(refs(calls[1]).first, startsWith('K-IFRS 제1116호 「리스」'));
    expect(r.cited.first.doc.id, 'kifrs_1116');
    expect(r.cited.first.para, isNotNull);
  });

  test('인용 표기 해석: 회계기준', () {
    expect(resolveCitation(index, catalog, 'K-IFRS 제1116호 문단 B3')!.article.keys, contains('pB3'));
    expect(resolveCitation(index, catalog, '기업회계기준서 제1109호 문단 5.5.1')!.doc.id, 'kifrs_1109');
    expect(resolveCitation(index, catalog, '일반기업회계기준 제13장 문단 13.6')!.doc.id, 'kgaap_13');
    expect(resolveCitation(index, catalog, '재무보고를 위한 개념체계 문단 4.3')!.doc.id, 'kifrs_cf');
    expect(resolveCitation(index, catalog, '재무회계개념체계 문단 12')!.doc.id, 'kgaap_cf');
    expect(resolveCitation(index, catalog, 'K-IFRS 제1116호'), isNull);
  });
}
