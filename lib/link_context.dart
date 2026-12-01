import 'linker.dart';
import 'models.dart';

/// 목록(catalog)을 보고 인용 해석 정보를 만든다. 앱 화면·AI 답변·tool/check.dart가 함께 쓴다.
///  - 세법: 같은 법령군의 법/시행령/시행규칙
///  - 거래소 규정: "법"·"영"·"규칙"은 근거 법률(자본시장법), "규정"·"세칙"은 같은 법령군의 규정·시행세칙
LinkContext catalogLinkContext(
  Catalog catalog, {
  required String docId,
  required String kind,
  String articleKey = '',
  int? para,
  String? item,
}) {
  final meta = catalog.docById(docId);
  final family = meta == null ? null : catalog.familyOf(meta);
  final law = family != null && family.baseLaw.isNotEmpty ? catalog.familyById(family.baseLaw) : family;
  return LinkContext(
    docId: docId,
    kind: kind,
    articleKey: articleKey,
    para: para,
    item: item,
    actId: law?.docOfKind('법')?.id,
    decreeId: law?.docOfKind('시행령')?.id,
    ruleId: law?.docOfKind('시행규칙')?.id,
    regId: family?.docOfKind(krxRuleKind)?.id,
    detailId: family?.docOfKind(krxDetailKind)?.id,
    namePrefix: family != null && family.baseLaw.isNotEmpty ? (catalog.groupById(meta!.group)?.name ?? '') : '',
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
