import 'package:flutter_test/flutter_test.dart';
import 'package:taxlaw_app/linker.dart';

const _names = {
  '법인세법': 'corp_act',
  '법인세법시행령': 'corp_decree',
  '법인세법시행규칙': 'corp_rule',
  '소득세법': 'income_act',
  '소득세법시행령': 'income_decree',
};

LinkContext ctx({String doc = 'corp_decree', String kind = '시행령', String art = '19', int? para = 2, String? item}) =>
    LinkContext(
      docId: doc,
      kind: kind,
      articleKey: art,
      para: para,
      item: item,
      actId: 'corp_act',
      decreeId: 'corp_decree',
      ruleId: 'corp_rule',
      resolveName: (n) => _names[n.replaceAll(' ', '')],
      familyOf: (id) => id.startsWith('income')
          ? {'법': 'income_act', '시행령': 'income_decree'}
          : {'법': 'corp_act', '시행령': 'corp_decree', '시행규칙': 'corp_rule'},
    );

/// 링크만 "텍스트=>대상" 형태로 뽑는다
List<String> links(String text, [LinkContext? c]) => [
      for (final s in linkify(text, c ?? ctx()))
        if (s is LinkSeg) '${s.text}=>${s.target}',
    ];

void main() {
  test('같은 법령 안의 조·항·호', () {
    expect(links('제19조제2항제3호에 따른 손비'), ['제19조제2항제3호=>corp_decree:19/2/3']);
    expect(links('제19조의2제1항'), ['제19조의2제1항=>corp_decree:19-2/1']);
    expect(links('제1항에 따라'), ['제1항=>corp_decree:19/1']);
  });

  test('항 없이 호만 쓰면 지금 항의 호', () {
    expect(links('제2호에 해당하는', ctx(para: 3)), ['제2호=>corp_decree:19/3/2']);
  });

  test('시행령의 "법", 시행규칙의 "영"', () {
    expect(links('법 제19조제1항에 따른'), ['법 제19조제1항=>corp_act:19/1']);
    expect(links('영 제42조제1항제1호', ctx(doc: 'corp_rule', kind: '시행규칙')),
        ['영 제42조제1항제1호=>corp_decree:42/1/1']);
  });

  test('같은 조·같은 항은 직전 인용을 따른다', () {
    expect(links('법 제19조제1항 및 같은 조 제3항'),
        ['법 제19조제1항=>corp_act:19/1', '같은 조 제3항=>corp_act:19/3']);
    expect(links('법 제19조의2제2항 및 같은 항 제1호'),
        ['법 제19조의2제2항=>corp_act:19-2/2', '같은 항 제1호=>corp_act:19-2/2/1']);
  });

  test('다른 법령 「」', () {
    expect(links('「소득세법」 제20조제1항'), ['「소득세법」 제20조제1항=>income_act:20/1']);
    expect(links('「소득세법 시행령」 제38조'), ['「소득세법 시행령」 제38조=>income_decree:38']);
    // 앱에 없는 법령은 링크하지 않는다
    expect(links('「상법」 제462조'), isEmpty);
  });

  test('같은 법은 직전 「」 법령', () {
    expect(links('「소득세법」에 따른 소득으로서 같은 법 제20조에 따른'),
        ['같은 법 제20조=>income_act:20']);
    expect(links('「상법」에 따른 것으로서 같은 법 제5조'), isEmpty);
  });

  test('목', () {
    expect(links('제2호가목에 따른'), ['제2호가목=>corp_decree:19/2/2/가']);
    expect(links('제19조제1항제2호 나목'), ['제19조제1항제2호 나목=>corp_decree:19/1/2/나']);
  });

  test('링크가 아닌 것', () {
    expect(links('법률 제12345호로 개정된'), isEmpty);
    expect(links('별지 제2호서식에 따른'), isEmpty);
    expect(links('세법 및 항목과 과목'), isEmpty);
    expect(links('제3자에게'), isEmpty);
  });

  test('개정 표시는 따로 분리', () {
    final segs = linkify('손금에 산입한다. <개정 2018. 12. 24., 2020. 12. 22.>', ctx());
    expect(segs.last, isA<NoteSeg>());
    expect(segs.first.text, '손금에 산입한다. ');
  });

  test('링크 사이 글자는 그대로 보존', () {
    const t = '법 제19조제1항 및 제2항을 적용할 때 「상법」 제5조와 같은 조 제1항';
    expect(linkify(t, ctx()).map((s) => s.text).join(), t);
  });

  test('나열은 앞 인용의 조·법령을 이어받는다 (실제 조문에서 발견)', () {
    expect(links('제60조제3항, 제6항, 제8항 및 제9항', ctx(art: '76-17')), [
      '제60조제3항=>corp_decree:60/3',
      '제6항=>corp_decree:60/6',
      '제8항=>corp_decree:60/8',
      '제9항=>corp_decree:60/9',
    ]);
    expect(links('제46조제2항부터 제4항까지'), ['제46조제2항=>corp_decree:46/2', '제4항=>corp_decree:46/4']);
    expect(links('제74조제3항 내지 제6항'), ['제74조제3항=>corp_decree:74/3', '제6항=>corp_decree:74/6']);
    expect(links('법 제46조제2항제4호 또는 제47조제3항제3호'),
        ['법 제46조제2항제4호=>corp_act:46/2/4', '제47조제3항제3호=>corp_act:47/3/3']);
    expect(links('「소득세법」 제20조, 제21조 및 제22조'), [
      '「소득세법」 제20조=>income_act:20',
      '제21조=>income_act:21',
      '제22조=>income_act:22',
    ]);
    // 앱에 없는 법령의 나열은 모두 링크하지 않는다
    expect(links('「상법」 제852조 및 제853조'), isEmpty);
    expect(links('「민법」 제1000조, 제1001조, 제1003조 및 제1004조'), isEmpty);
  });

  test('나열이 아니면 지금 조문 기준', () {
    expect(links('법 제19조에 따른 손비 중 제2항에 해당하는 것'),
        ['법 제19조=>corp_act:19', '제2항=>corp_decree:19/2']);
  });

  test('목 나열, 까지/후단 뒤 나열, (이하 "법") 표기', () {
    expect(links('제73조제2호가목 및 나목', ctx(art: '75', para: 2)),
        ['제73조제2호가목=>corp_decree:73/2/가', '나목=>corp_decree:73/2/나']);
    expect(links('「소득세법」 제48조제8항부터 제11항까지, 제78조제5항제3호, 같은 조 제10항'), [
      '「소득세법」 제48조제8항=>income_act:48/8',
      '제11항=>income_act:48/11',
      '제78조제5항제3호=>income_act:78/5/3',
      '같은 조 제10항=>income_act:78/10',
    ]);
    expect(links('법 제44조의2제1항 후단, 제44조의3제2항'),
        ['법 제44조의2제1항=>corp_act:44-2/1', '제44조의3제2항=>corp_act:44-3/2']);
    expect(links('「법인세법」(이하 "법"이라 한다) 제53조제2항', ctx(doc: 'corp_rule', kind: '시행규칙')),
        ['「법인세법」(이하 "법"이라 한다) 제53조제2항=>corp_act:53/2']);
  });

  test('앱에 없는 법령 뒤의 같은 조 / 같은 영 / 동법', () {
    expect(links('「자본시장법」 제9조제18항 및 같은 조 제19항제1호'), isEmpty);
    expect(links('「국세기본법 시행령」 제25조제1항과 같은 영 제25조의3'), isEmpty);
    expect(links('「소득세법」에 따른 소득으로서 동법 제20조'), ['동법 제20조=>income_act:20']);
  });
}
