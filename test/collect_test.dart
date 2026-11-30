import 'package:flutter_test/flutter_test.dart';
import 'package:taxlaw_app/models.dart';

import '../tool/collect.dart' show normalize;

void main() {
  test('법제처 응답 형태(문자열/배열/객체 혼합)를 앱 형식으로 변환', () {
    final raw = {
      '법령': {
        '기본정보': {'법령명_한글': '법인세법', '시행일자': '20250101', '공포일자': '20241231'},
        '조문': {
          '조문단위': [
            {'조문여부': '전문', '조문내용': '      제1장 총칙'},
            {
              '조문여부': '조문', '조문번호': '1', '조문제목': '목적',
              '조문내용': '제1조(목적) 이 법은 법인세를 공정하게 과세한다.',
            },
            {
              '조문여부': '조문', '조문번호': '19', '조문가지번호': '2', '조문제목': '대손금의 손금불산입',
              '조문내용': '제19조의2(대손금의 손금불산입)',
              '항': [
                {
                  '항번호': '①',
                  '항내용': '① 대손금은 손금에 산입한다. <개정 2019.2.12><img src="http://www.law.go.kr/flDownload.do?flSeq=40461269"  alt="img40461269" >\n'
                      '┌────┐\n│ 환산내용연수 = (A 또는 B) × 12 │\n└────┘\n</img>',
                },
                {
                  '항번호': '②', '항내용': ['② 다음 각 호의 채권에는 적용하지 아니한다.'],
                  '호': [
                    {'호번호': '1.', '호내용': '1. 구상채권'},
                    {
                      '호번호': '2.', '호내용': '2. 가지급금',
                      '목': {'목번호': '가.', '목내용': [['가. 업무무관 가지급금']]},
                    },
                  ],
                },
              ],
            },
            {
              '조문여부': '조문', '조문번호': '2', '조문제목': '정의',
              '조문내용': '제2조(정의) 용어의 뜻은 다음과 같다.',
              '항': {'호': {'호번호': '1의2.', '호내용': '1의2. "내국법인"이란'}},
            },
          ],
        },
      },
    };

    final doc = LawDoc.fromJson(normalize(raw, 'corp_act', '법'));
    expect(doc.name, '법인세법');
    expect(doc.effectiveDate, '20250101');
    expect(doc.units.first, isA<Heading>());
    expect(doc.articles.length, 3);

    final a1 = doc.articles[0];
    expect(a1.body, '이 법은 법인세를 공정하게 과세한다.');
    expect(a1.paragraphs, isEmpty);

    final a = doc.articles[doc.indexOfKey('19-2')];
    expect(a.label, '제19조의2');
    expect(a.body, '');
    expect(a.paragraphs.map((p) => p.n), [1, 2]);
    // <img>와 글자로 그린 표는 그림 표시로 바뀐다
    expect(a.paragraphs[0].text, '① 대손금은 손금에 산입한다. <개정 2019.2.12>\n{{img:40461269}}');
    expect(a.paragraphs[1].items.map((i) => i.n), ['1', '2']);
    expect(a.paragraphs[1].items[1].subs.single.n, '가');
    expect(a.paragraphs[1].items[1].subs.single.text, '가. 업무무관 가지급금');

    final a2 = doc.articles[doc.indexOfKey('2')];
    expect(a2.body, '용어의 뜻은 다음과 같다.');
    expect(a2.paragraphs.single.n, isNull);
    expect(a2.paragraphs.single.items.single.n, '1의2');
  });
}
