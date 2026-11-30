import 'package:material_ui/material_ui.dart';

import '../reader.dart';
import '../repository.dart';
import '../settings.dart';
import 'article_list_screen.dart';
import 'article_screen.dart';
import 'home_screen.dart';

/// 첫 화면 선택: 넓은 PC 창이면 두 칸 화면, 아니면 기존 폰 화면
class AppShell extends StatelessWidget {
  const AppShell({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) =>
          useWideLayout(c.maxWidth) ? const WideHomeScreen() : const HomeScreen(),
    );
  }
}

/// PC 두 칸 화면: 왼쪽은 법령·조문 목록(기존 화면을 그대로 넘겨 가며 사용), 오른쪽은 조문 본문.
class WideHomeScreen extends StatefulWidget {
  const WideHomeScreen({super.key});

  @override
  State<WideHomeScreen> createState() => _WideHomeScreenState();
}

class _WideHomeScreenState extends State<WideHomeScreen> {
  static const listWidth = 360.0;
  final _reader = ReaderController();

  @override
  void dispose() {
    _reader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ReaderScope(
      controller: _reader,
      child: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: listWidth,
              child: ClipRect(
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => const HomeScreen()),
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            const Expanded(child: ReaderPane()),
          ],
        ),
      ),
    );
  }
}

/// 오른쪽 칸: 조문 본문 + 뒤로/앞으로 + 앞뒤 조 이동
class ReaderPane extends StatelessWidget {
  const ReaderPane({super.key});

  @override
  Widget build(BuildContext context) {
    final reader = ReaderScope.watch(context)!;
    final entry = reader.current;
    final theme = Theme.of(context);

    if (entry == null) {
      return Scaffold(
        body: Center(
          child: Text('왼쪽 목록에서 조문을 고르세요.',
              style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
      );
    }

    final doc = entry.doc;
    final article = entry.article;
    final sample = LawRepository.instance.catalog.docById(doc.id)?.sample ?? false;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 104,
        leading: Row(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 4),
          IconButton(
            tooltip: '뒤로',
            icon: const Icon(Icons.arrow_back),
            onPressed: reader.canBack ? reader.back : null,
          ),
          IconButton(
            tooltip: '앞으로',
            icon: const Icon(Icons.arrow_forward),
            onPressed: reader.canForward ? reader.forward : null,
          ),
        ]),
        titleSpacing: 8,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(doc.name, style: theme.textTheme.bodySmall),
            Text(article.label),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '이전 조',
            icon: const Icon(Icons.chevron_left),
            onPressed: entry.index > 0 ? () => reader.step(-1) : null,
          ),
          IconButton(
            tooltip: '다음 조',
            icon: const Icon(Icons.chevron_right),
            onPressed: entry.index < doc.articles.length - 1 ? () => reader.step(1) : null,
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: '글자 작게',
            icon: const Icon(Icons.text_decrease),
            onPressed: () => Settings.instance.changeFontSize(-1),
          ),
          IconButton(
            tooltip: '글자 크게',
            icon: const Icon(Icons.text_increase),
            onPressed: () => Settings.instance.changeFontSize(1),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          if (sample) const SampleBanner(),
          Expanded(
            child: ValueListenableBuilder<double>(
              valueListenable: Settings.instance.fontSize,
              builder: (context, size, _) => ArticleView(
                key: ObjectKey(entry),
                doc: doc,
                article: article,
                fontSize: size,
                highlight: entry.highlight,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
