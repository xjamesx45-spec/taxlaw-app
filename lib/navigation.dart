import 'package:material_ui/material_ui.dart';

import 'linker.dart';
import 'models.dart';
import 'reader.dart';
import 'repository.dart';
import 'screens/article_screen.dart';

/// 지금 읽고 있는 조문 기준으로 인용 해석에 필요한 정보를 만든다.
LinkContext makeLinkContext(LawDoc doc, Article article, {int? para, String? item}) {
  final catalog = LawRepository.instance.catalog;
  final meta = catalog.docById(doc.id);
  final family = meta == null ? null : catalog.familyOf(meta);
  return LinkContext(
    docId: doc.id,
    kind: doc.kind,
    articleKey: article.key,
    para: para,
    item: item,
    actId: family?.docOfKind('법')?.id,
    decreeId: family?.docOfKind('시행령')?.id,
    ruleId: family?.docOfKind('시행규칙')?.id,
    resolveName: (name) => catalog.docByName(name)?.id,
    familyOf: (id) {
      final m = catalog.docById(id);
      final f = m == null ? null : catalog.familyOf(m);
      return {for (final d in f?.docs ?? <DocMeta>[]) d.kind: d.id};
    },
    standardDocId: (no) => catalog.docById('ksa_$no')?.id,
    existingDocId: (id) => catalog.docById(id)?.id,
  );
}

/// 인용 링크를 눌렀을 때: 해당 조문 화면을 새로 연다 (뒤로가기로 복귀).
/// PC 두 칸 화면에서는 새 화면 대신 오른쪽 칸만 바꾼다.
Future<void> openTarget(BuildContext context, LinkTarget target) async {
  final reader = ReaderScope.maybeOf(context);
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final doc = await LawRepository.instance.loadDoc(target.docId);
  if (doc == null) {
    final name = LawRepository.instance.catalog.docById(target.docId)?.name ?? '해당 법령';
    messenger.showSnackBar(SnackBar(content: Text('$name 데이터가 아직 없습니다.')));
    return;
  }
  final index = doc.indexOfKey(target.articleKey);
  if (index < 0) {
    messenger.showSnackBar(
      SnackBar(content: Text('${doc.name}에서 해당 ${doc.isStandard ? '문단' : '조문'}을 찾을 수 없습니다.')),
    );
    return;
  }
  // 회계감사기준 문단 링크("p15")는 그 문단을 강조한다
  if (target.para == null && target.articleKey.startsWith('p')) {
    final n = doc.articles[index].paragraphOrdinal(target.articleKey.substring(1));
    if (n != null) target = LinkTarget(target.docId, target.articleKey, para: n);
  }
  if (reader != null) {
    // 오른쪽 본문 속 인용이면 왼쪽 목록도 따라가고, 왼쪽 AI 답변 속 인용이면 검색 화면을 그대로 둔다
    final inBody = context.mounted && InReaderPane.of(context);
    reader.open(doc, index,
        highlight: target, source: inBody ? ReaderSource.link : ReaderSource.search);
    return;
  }
  navigator.push(MaterialPageRoute(
    builder: (_) => ArticleScreen(doc: doc, initialIndex: index, highlight: target),
  ));
}
