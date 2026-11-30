import 'package:flutter/services.dart' show SystemNavigator;
import 'package:material_ui/material_ui.dart';

import '../reader.dart';
import '../repository.dart';
import '../settings.dart';
import 'article_list_screen.dart';
import 'article_screen.dart';
import 'home_screen.dart';

/// 첫 화면 선택: 넓은 PC 창·펼친 폴드면 두 칸 화면, 아니면 기존 폰 화면
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  // 폴드를 접었다 펴도 읽던 조문을 잃지 않도록 화면 밖에 둔다
  final _reader = ReaderController();
  bool? _wasWide;

  @override
  void dispose() {
    _reader.dispose();
    super.dispose();
  }

  /// 두 칸 화면에서 읽던 조문이 있으면, 폴드를 접어 한 칸이 될 때 그 조문 화면을 연다.
  void _carryToNarrow() {
    final entry = _reader.current;
    if (entry == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ArticleScreen(doc: entry.doc, initialIndex: entry.index),
      ));
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final wide = useWideLayout(c.biggest);
      if (_wasWide == true && !wide) _carryToNarrow();
      _wasWide = wide;
      return wide ? WideHomeScreen(reader: _reader) : const HomeScreen();
    });
  }
}

/// 두 칸 화면: 왼쪽은 법령·조문 목록(기존 화면을 그대로 넘겨 가며 사용), 오른쪽은 조문 본문.
class WideHomeScreen extends StatefulWidget {
  final ReaderController reader;
  const WideHomeScreen({super.key, required this.reader});

  @override
  State<WideHomeScreen> createState() => _WideHomeScreenState();
}

class _WideHomeScreenState extends State<WideHomeScreen> {
  final _listNav = GlobalKey<NavigatorState>();

  /// 안드로이드 뒤로 버튼: 오른쪽 칸 기록 → 왼쪽 목록 순서로 되돌리고, 더 없으면 앱을 닫는다.
  void _onBack() {
    final reader = widget.reader;
    if (reader.canBack) {
      reader.back();
    } else if (_listNav.currentState?.canPop() ?? false) {
      _listNav.currentState!.pop();
    } else {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _onBack();
        },
        child: ReaderScope(
          controller: widget.reader,
          child: Scaffold(
            body: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: listPaneWidth(c.maxWidth),
                  child: ClipRect(
                    child: Navigator(
                      key: _listNav,
                      onGenerateRoute: (_) =>
                          MaterialPageRoute(builder: (_) => const HomeScreen()),
                    ),
                  ),
                ),
                const VerticalDivider(width: 1),
                const Expanded(child: ReaderPane()),
              ],
            ),
          ),
        ),
      );
    });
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
          // 폴드는 칸이 좁아 앞뒤 조 버튼 대신 좌우로 밀어서 넘긴다
          if (isDesktop) ...[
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
          ],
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
              builder: (context, size, _) {
                final view = ArticleView(
                  key: ObjectKey(entry),
                  doc: doc,
                  article: article,
                  fontSize: size,
                  highlight: entry.highlight,
                );
                if (isDesktop) return view;
                // 폴드: 폰 화면처럼 좌우로 밀어서 앞뒤 조로 넘긴다
                return GestureDetector(
                  onHorizontalDragEnd: (d) {
                    final v = d.primaryVelocity ?? 0;
                    if (v.abs() < 300) return;
                    reader.step(v < 0 ? 1 : -1);
                  },
                  child: view,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
