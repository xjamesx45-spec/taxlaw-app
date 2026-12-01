import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taxlaw_app/export.dart';
import 'package:taxlaw_app/models.dart';

/// Claude 프로젝트용 내보내기: Markdown 변환과 파일 쓰기
void main() {
  LawDoc load(String id) => LawDoc.fromJson(jsonDecode(File('assets/data/$id.json').readAsStringSync()));

  test('법령: 조문 제목에 법령 이름을 붙이고, 개정 표시를 뺄 수 있다', () {
    final d = load('corp_act');
    final md = docToMarkdown(d);
    expect(md, startsWith('# 법인세법'));
    expect(md, contains('### 법인세법 제19조의2(대손금의 손금불산입)'));
    expect(md, contains('① 내국법인이 보유하고 있는 채권 중'));
    expect(md, isNot(contains('<개정 2018.12.24>')));
    expect(docToMarkdown(d, stripNotes: false), contains('<개정 2018.12.24>'));
    expect(md, isNot(contains('{{img:')));
  });

  test('기준서: 소제목과 문단 번호, 출처', () {
    final ksa = docToMarkdown(load('ksa_200'));
    expect(ksa, startsWith('# 감사기준서 200 — 독립된 감사인의'));
    expect(ksa, contains('### 전문가적 의구심 (문단 15)'));
    expect(ksa, contains('15. 감사인은'));
    expect(ksa, contains('출처: 한국공인회계사회'));

    final ifrs = docToMarkdown(load('kifrs_1116'));
    expect(ifrs, startsWith('# K-IFRS 제1116호 — 리스'));
    expect(ifrs, contains('### 사용권자산의 최초 측정 (문단 23~25)'));
    expect(ifrs, contains('23 리스이용자는'));
    expect(ifrs, contains('  ⑴ 리스부채의 최초 측정금액'));
  });

  test('파일 쓰기: 범위별 한 파일 + 지침 / 문서별', () async {
    final tmp = Directory.systemTemp.createTempSync('export_test');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final scopes = [
      ('K-IFRS', [load('kifrs_1116'), load('kifrs_1001')]),
      ('회계감사기준', [load('ksa_200')]),
    ];
    final at = DateTime(2026, 12, 1, 9, 5);
    final r = await writeExport(tmp.path, scopes, stripNotes: true, perDoc: false, dataDate: '2026.12.01', now: at);
    expect(r.dir, endsWith('20261201_0905'));
    expect(r.files, 2);
    final names = Directory(r.dir).listSync().map((f) => f.uri.pathSegments.last).toList()..sort();
    expect(names, ['K-IFRS.md', '_프로젝트 지침(복사해서 붙여넣기).txt', '회계감사기준.md']);
    final ifrs = File('${r.dir}/K-IFRS.md').readAsStringSync();
    expect(ifrs, startsWith('# K-IFRS'));
    expect(ifrs, contains('## K-IFRS 제1116호 — 리스'));
    expect(ifrs, contains('## K-IFRS 제1001호'));
    final guide = File('${r.dir}/_프로젝트 지침(복사해서 붙여넣기).txt').readAsStringSync();
    expect(guide, contains('K-IFRS, 회계감사기준'));
    expect(guide, contains('2026.12.01'));

    final r2 = await writeExport(tmp.path, scopes,
        stripNotes: true, perDoc: true, now: at.add(const Duration(minutes: 1)));
    expect(r2.files, 3);
    expect(File('${r2.dir}/K-IFRS - K-IFRS 제1116호 리스.md').existsSync(), isTrue);
  });

  test('파일 이름에 쓸 수 없는 글자를 바꾼다', () {
    expect(safeFileName('금융상품: 공시 / 표시?'), '금융상품_ 공시 _ 표시_');
  });
}
