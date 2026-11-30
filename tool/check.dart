// 받은 데이터 점검: 조문 구조와 인용 링크가 실제 조문을 가리키는지 확인한다.
// 실행: dart tool/check.dart [문서id 조문키]   예) dart tool/check.dart corp_act 19-2
import 'dart:convert';
import 'dart:io';

import '../lib/linker.dart';
import '../lib/models.dart';

final _dir = '${File(Platform.script.toFilePath()).parent.parent.path}/assets/data';

void main(List<String> args) {
  final catalog = Catalog.fromJson(jsonDecode(File('$_dir/catalog.json').readAsStringSync()));
  final docs = <String, LawDoc>{
    for (final m in catalog.allDocs)
      if (m.file.isNotEmpty && File('$_dir/${m.file}').existsSync())
        m.id: LawDoc.fromJson(jsonDecode(File('$_dir/${m.file}').readAsStringSync())),
  };

  LinkContext ctxFor(LawDoc doc, Article a, int? para, String? item) {
    final f = catalog.familyOf(catalog.docById(doc.id)!)!;
    return LinkContext(
      docId: doc.id,
      kind: doc.kind,
      articleKey: a.key,
      para: para,
      item: item,
      actId: f.docOfKind('법')?.id,
      decreeId: f.docOfKind('시행령')?.id,
      ruleId: f.docOfKind('시행규칙')?.id,
      resolveName: (n) => catalog.docByName(n)?.id,
      familyOf: (id) {
        final ff = catalog.familyOf(catalog.docById(id)!)!;
        return {for (final d in ff.docs) d.kind: d.id};
      },
      standardDocId: (no) => catalog.docById('ksa_$no')?.id,
      existingDocId: (id) => catalog.docById(id)?.id,
    );
  }

  if (args.length == 2) {
    final doc = docs[args[0]]!;
    final a = doc.articles[doc.indexOfKey(args[1])];
    print(a.heading);
    if (a.body.isNotEmpty) print('[본문] ${a.body}');
    for (final p in a.paragraphs) {
      print('[항 ${p.n}] ${p.text}');
      for (final s in linkify(p.text, ctxFor(doc, a, p.n, null)).whereType<LinkSeg>()) {
        print('      → ${s.text} = ${s.target}');
      }
      for (final it in p.items) {
        print('   [호 ${it.n}] ${it.text}');
        for (final s in linkify(it.text, ctxFor(doc, a, p.n, it.n)).whereType<LinkSeg>()) {
          print('      → ${s.text} = ${s.target}');
        }
        for (final sb in it.subs) {
          print('      [목 ${sb.n}] ${sb.text}');
        }
      }
    }
    return;
  }

  var links = 0, broken = 0;
  final brokenSamples = <String>[];
  for (final doc in docs.values) {
    var empty = 0;
    for (final a in doc.articles) {
      if (a.body.isEmpty && a.paragraphs.every((p) => p.text.isEmpty && p.items.isEmpty)) empty++;
      void check(String text, int? para, String? item) {
        for (final s in linkify(text, ctxFor(doc, a, para, item)).whereType<LinkSeg>()) {
          links++;
          final t = docs[s.target.docId];
          if (t == null) continue;
          final idx = t.indexOfKey(s.target.articleKey);
          var ok = idx >= 0;
          if (ok && s.target.para != null) {
            final art = t.articles[idx];
            ok = art.paragraphs.any((p) => p.n == s.target.para) ||
                (s.target.para == 1 && art.paragraphs.every((p) => p.n == null));
          }
          if (!ok) {
            broken++;
            if (brokenSamples.length < 400) {
              final i = text.indexOf(s.text); brokenSamples.add("${doc.name} ${a.label}: ...${text.substring(i - 45 < 0 ? 0 : i - 45, i)}【${s.text}】 → ${s.target}");
            }
          }
        }
      }

      check(a.body, null, null);
      for (final p in a.paragraphs) {
        check(p.text, p.n, null);
        for (final it in p.items) {
          check(it.text, p.n, it.n);
          for (final sb in it.subs) {
            check(sb.text, p.n, it.n);
          }
        }
      }
    }
    print('${doc.name}: 조문 ${doc.articles.length}개, 내용 없는 조문 $empty개');
  }
  print('\n인용 링크 $links개 중 대상 조문을 못 찾은 것 $broken개');
  brokenSamples.forEach(print);
}
