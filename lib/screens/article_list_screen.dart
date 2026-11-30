import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../reader.dart';
import '../repository.dart';
import '../settings.dart';
import 'article_screen.dart';

/// 두 칸 화면 왼쪽 칸에 조문 목록을 띄우는 화면 (이름으로 맨 위 화면을 알아본다)
Route<void> articleListRoute(DocMeta meta) => MaterialPageRoute(
      settings: RouteSettings(name: listRouteName, arguments: meta.id),
      builder: (_) => ArticleListScreen(meta: meta),
    );

/// 조문 목록 (장·절 제목 + 조 번호·제목)
class ArticleListScreen extends StatefulWidget {
  final DocMeta meta;
  const ArticleListScreen({super.key, required this.meta});

  @override
  State<ArticleListScreen> createState() => _ArticleListScreenState();
}

class _ArticleListScreenState extends State<ArticleListScreen> {
  late final Future<LawDoc?> _doc = LawRepository.instance.loadDoc(widget.meta.id);
  final _scroll = ScrollController();
  final _selectedKey = GlobalKey();
  ReaderEntry? _lastEntry;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 두 칸 화면: 오른쪽 조문이 링크·검색·뒤로가기 등으로 바뀌면 목록에서 그 조문이 보이게 스크롤한다.
  /// 목록 항목 높이가 제각각이라, 평균 높이로 어림해 건너뛴 뒤 실제 위치로 맞춘다.
  Future<void> _reveal(int unitIndex, int count) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final ctx = _selectedKey.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(ctx,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
        if (!ctx.mounted) return;
        await Scrollable.ensureVisible(ctx,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        return;
      }
      if (!_scroll.hasClients) continue;
      final pos = _scroll.position;
      final avg = (pos.maxScrollExtent + pos.viewportDimension) / count;
      pos.jumpTo((unitIndex * avg - pos.viewportDimension * 0.3).clamp(0.0, pos.maxScrollExtent));
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = widget.meta;
    return Scaffold(
      appBar: AppBar(
        title: Text(meta.name),
        bottom: meta.effectiveDate.isEmpty && meta.title.isEmpty
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(20),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Text(
                      meta.title.isNotEmpty ? meta.title : '시행 ${formatDate(meta.effectiveDate)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              ),
      ),
      body: FutureBuilder<LawDoc?>(
        future: _doc,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text('불러오기 실패: ${snap.error}'));
          final doc = snap.data;
          if (doc == null) return const Center(child: Text('데이터가 아직 없습니다.'));
          return Column(
            children: [
              if (meta.sample) const SampleBanner(),
              if (doc.source.isNotEmpty) SourceNote(doc.source),
              Expanded(child: _list(context, doc)),
            ],
          );
        },
      ),
    );
  }

  Widget _list(BuildContext context, LawDoc doc) {
    final theme = Theme.of(context);
    final reader = ReaderScope.watch(context); // PC 두 칸 화면이면 오른쪽 칸에서 연다
    final current = reader?.current;
    if (current != null && current.doc.id == doc.id && !identical(current, _lastEntry)) {
      _lastEntry = current;
      if (reader!.lastSource != ReaderSource.list) {
        final unit = doc.units.indexWhere((u) => u is Article && u.key == current.article.key);
        if (unit >= 0) _reveal(unit, doc.units.length);
      }
    }
    return ListView.builder(
      controller: _scroll,
      itemCount: doc.units.length,
      itemBuilder: (context, i) {
        final u = doc.units[i];
        if (u is Heading) {
          return Container(
            color: theme.colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Text(u.text.trim(),
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
          );
        }
        final a = u as Article;
        final index = doc.indexOfKey(a.key);
        final selected = current != null && current.doc.id == doc.id && current.index == index;
        return ListTile(
          key: selected ? _selectedKey : null,
          dense: true,
          selected: selected,
          selectedTileColor: theme.colorScheme.secondaryContainer.withValues(alpha: 0.6),
          // 회계감사기준: 소제목이 먼저, 문단 번호는 아래에 작게
          title: doc.isStandard
              ? Text(a.title.isEmpty ? a.label : a.title, style: const TextStyle(fontSize: 16))
              : Text.rich(TextSpan(children: [
                  TextSpan(text: a.label, style: const TextStyle(fontWeight: FontWeight.bold)),
                  if (a.title.isNotEmpty) TextSpan(text: '  ${a.title}'),
                ]), style: const TextStyle(fontSize: 16)),
          subtitle: doc.isStandard && a.title.isNotEmpty && a.label.isNotEmpty ? Text(a.label) : null,
          onTap: () => reader != null
              ? reader.open(doc, index)
              : Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ArticleScreen(doc: doc, initialIndex: index),
                )),
        );
      },
    );
  }
}

/// 출처 표시 (회계감사기준)
class SourceNote extends StatelessWidget {
  final String source;
  const SourceNote(this.source, {super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: scheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Text('출처: $source',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
    );
  }
}

class SampleBanner extends StatelessWidget {
  const SampleBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: scheme.tertiaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Text('샘플 데이터입니다. 실제 조문과 다를 수 있습니다.',
          style: TextStyle(color: scheme.onTertiaryContainer, fontSize: 13)),
    );
  }
}
