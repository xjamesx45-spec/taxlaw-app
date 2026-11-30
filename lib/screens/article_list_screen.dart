import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../reader.dart';
import '../repository.dart';
import '../settings.dart';
import 'article_screen.dart';

/// 조문 목록 (장·절 제목 + 조 번호·제목)
class ArticleListScreen extends StatefulWidget {
  final DocMeta meta;
  const ArticleListScreen({super.key, required this.meta});

  @override
  State<ArticleListScreen> createState() => _ArticleListScreenState();
}

class _ArticleListScreenState extends State<ArticleListScreen> {
  late final Future<LawDoc?> _doc = LawRepository.instance.loadDoc(widget.meta.id);

  @override
  Widget build(BuildContext context) {
    final meta = widget.meta;
    return Scaffold(
      appBar: AppBar(
        title: Text(meta.name),
        bottom: meta.effectiveDate.isEmpty
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(20),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('시행 ${formatDate(meta.effectiveDate)}',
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
    return ListView.builder(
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
        return ListTile(
          dense: true,
          selected: current != null && current.doc.id == doc.id && current.index == index,
          selectedTileColor: theme.colorScheme.secondaryContainer.withValues(alpha: 0.6),
          title: Text.rich(TextSpan(children: [
            TextSpan(text: a.label, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (a.title.isNotEmpty) TextSpan(text: '  ${a.title}'),
          ]), style: const TextStyle(fontSize: 16)),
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
