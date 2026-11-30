import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../reader.dart';
import '../repository.dart';
import '../settings.dart';
import 'article_list_screen.dart';
import 'article_screen.dart';
import 'home_screen.dart';
import 'search_screen.dart';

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
  final _top = TopRouteObserver();

  @override
  void initState() {
    super.initState();
    widget.reader.addListener(_followInList);
    if (isDesktop) HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    widget.reader.removeListener(_followInList);
    if (isDesktop) HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  String? get _topName => _top.top?.settings.name;

  /// 오른쪽 칸이 다른 법령으로 넘어가면 왼쪽도 그 법령의 조문 목록을 보여 준다.
  /// (같은 법령이면 목록이 알아서 해당 조문까지 스크롤한다)
  void _followInList() {
    final reader = widget.reader;
    final entry = reader.current;
    final nav = _listNav.currentState;
    if (entry == null || nav == null) return;
    final source = reader.lastSource;
    if (source == ReaderSource.list) return;
    final name = _topName;
    if (name == listRouteName && _top.top!.settings.arguments == entry.doc.id) return;
    // 검색 화면은 본문 속 인용을 눌렀을 때만 덮는다 (뒤로 가면 검색 결과로 돌아온다)
    if (name == searchRouteName && source != ReaderSource.link) return;
    final meta = LawRepository.instance.catalog.docById(entry.doc.id);
    if (meta == null) return;
    final route = articleListRoute(meta);
    if (name == listRouteName) {
      nav.pushReplacement(route);
    } else {
      nav.push(route);
    }
  }

  /// PC 단축키. 포커스 위치와 상관없이 받는다.
  bool _onKey(KeyEvent e) {
    if (e is KeyUpEvent) return false;
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false; // 대화상자 등이 위에 있음
    final kb = HardwareKeyboard.instance;
    final key = e.logicalKey;
    final reader = widget.reader;
    final settings = Settings.instance;
    final repeat = e is KeyRepeatEvent;

    if (kb.isControlPressed && !kb.isAltPressed) {
      if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.numpadAdd ||
          key == LogicalKeyboardKey.add) {
        settings.changeFontSize(1);
        return true;
      }
      if (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract) {
        settings.changeFontSize(-1);
        return true;
      }
      if (repeat) return false;
      if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
        settings.resetFontSize();
        return true;
      }
      if (key == LogicalKeyboardKey.keyF) {
        openSearch();
        return true;
      }
    }
    if (kb.isAltPressed && !kb.isControlPressed) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        reader.back();
        return true;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        reader.forward();
        return true;
      }
    }
    if (key == LogicalKeyboardKey.escape && !repeat && _topName == searchRouteName) {
      _listNav.currentState?.pop();
      return true;
    }
    return false;
  }

  /// 왼쪽 칸에 검색 화면을 띄우고 검색창에 커서를 둔다. 이미 열려 있으면 그 화면으로.
  void openSearch() {
    final nav = _listNav.currentState;
    if (nav == null) return;
    if (_top.has(searchRouteName)) {
      nav.popUntil((r) => r.settings.name == searchRouteName);
      widget.reader.searchFocus.requestFocus();
    } else {
      nav.push(searchRoute());
    }
  }

  /// 마우스 휠 + Ctrl: 글자 크기 (스크롤은 [CtrlWheelPhysics]가 막는다)
  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !HardwareKeyboard.instance.isControlPressed) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (event) {
      final dy = (event as PointerScrollEvent).scrollDelta.dy;
      if (dy != 0) Settings.instance.changeFontSize(dy < 0 ? 1 : -1);
    });
  }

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
      Widget body = PopScope(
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
                      observers: [_top],
                      onGenerateRoute: (_) =>
                          MaterialPageRoute(builder: (_) => const HomeScreen()),
                    ),
                  ),
                ),
                const VerticalDivider(width: 1),
                const Expanded(child: InReaderPane(child: ReaderPane())),
              ],
            ),
          ),
        ),
      );
      if (isDesktop) {
        // Ctrl+휠은 스크롤 대신 글자 크기
        body = Listener(
          onPointerSignal: _onPointerSignal,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
                physics: CtrlWheelPhysics(
                    parent: ScrollConfiguration.of(context).getScrollPhysics(context))),
            child: body,
          ),
        );
      }
      return body;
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
            Text(article.label.isEmpty ? article.title : article.label),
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
