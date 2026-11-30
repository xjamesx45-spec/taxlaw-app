import 'package:material_ui/material_ui.dart';

import '../linker.dart';
import '../models.dart';
import '../navigation.dart';
import '../repository.dart';
import '../settings.dart';
import '../widgets/law_text.dart';
import 'article_list_screen.dart';

/// 조문 화면. 한 조의 모든 항·호·목을 한 화면에 보여주고, 좌우로 넘기면 앞뒤 조로 이동.
class ArticleScreen extends StatefulWidget {
  final LawDoc doc;
  final int initialIndex;
  final LinkTarget? highlight; // 인용 링크로 들어왔을 때 강조할 항·호

  const ArticleScreen({super.key, required this.doc, required this.initialIndex, this.highlight});

  @override
  State<ArticleScreen> createState() => _ArticleScreenState();
}

class _ArticleScreenState extends State<ArticleScreen> {
  late final PageController _pages = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.doc;
    final article = doc.articles[_index];
    final sample = LawRepository.instance.catalog.docById(doc.id)?.sample ?? false;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(doc.name, style: Theme.of(context).textTheme.bodySmall),
            Text(article.label.isEmpty ? article.title : article.label),
          ],
        ),
        actions: [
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
        ],
      ),
      body: Column(
        children: [
          if (sample) const SampleBanner(),
          Expanded(
            child: ValueListenableBuilder<double>(
              valueListenable: Settings.instance.fontSize,
              builder: (context, size, _) => PageView.builder(
                controller: _pages,
                itemCount: doc.articles.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) => ArticleView(
                  doc: doc,
                  article: doc.articles[i],
                  fontSize: size,
                  highlight: i == widget.initialIndex ? widget.highlight : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ArticleView extends StatefulWidget {
  final LawDoc doc;
  final Article article;
  final double fontSize;
  final LinkTarget? highlight;

  const ArticleView({
    super.key,
    required this.doc,
    required this.article,
    required this.fontSize,
    this.highlight,
  });

  @override
  State<ArticleView> createState() => _ArticleViewState();
}

class _ArticleViewState extends State<ArticleView> {
  final _targetKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.highlight?.para != null || widget.highlight?.item != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _targetKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              alignment: 0.15, duration: const Duration(milliseconds: 250));
        }
      });
    }
  }

  bool _isTarget(int? para, [String? item, String? sub]) {
    final h = widget.highlight;
    if (h == null || (h.para == null && h.item == null)) return false;
    // 번호 없는 항 아래의 "제N호"처럼 항이 지정되지 않은 경우엔 항 비교를 건너뛴다
    if (h.para != null && h.para != para) return false;
    return h.item == item && h.sub == sub;
  }

  bool _keyUsed = false;

  Widget _block(Widget child, bool target, {double indent = 0}) {
    final scheme = Theme.of(context).colorScheme;
    final useKey = target && !_keyUsed;
    if (useKey) _keyUsed = true;
    return Container(
      key: useKey ? _targetKey : null,
      margin: EdgeInsets.only(left: indent, bottom: 6),
      padding: target ? const EdgeInsets.all(6) : EdgeInsets.zero,
      decoration: target
          ? BoxDecoration(
              color: scheme.secondaryContainer.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(6),
            )
          : null,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    _keyUsed = false;
    final a = widget.article;
    final theme = Theme.of(context);
    final style = TextStyle(fontSize: widget.fontSize, height: 1.6, color: theme.colorScheme.onSurface);

    final children = <Widget>[
      Text(a.heading,
          style: TextStyle(fontSize: widget.fontSize + 3, fontWeight: FontWeight.bold, height: 1.4)),
      const SizedBox(height: 12),
      if (a.body.isNotEmpty)
        _block(LawText(a.body, linkContext: makeLinkContext(widget.doc, a), style: style), false),
    ];

    for (final p in a.paragraphs) {
      if (p.text.isNotEmpty) {
        children.add(_block(
          LawText(p.text, linkContext: makeLinkContext(widget.doc, a, para: p.n), style: style),
          _isTarget(p.n),
        ));
      }
      for (final it in p.items) {
        children.add(_block(
          LawText(it.text,
              linkContext: makeLinkContext(widget.doc, a, para: p.n, item: it.n), style: style),
          _isTarget(p.n, it.n),
          indent: 14,
        ));
        for (final s in it.subs) {
          children.add(_block(
            LawText(s.text,
                linkContext: makeLinkContext(widget.doc, a, para: p.n, item: it.n), style: style),
            _isTarget(p.n, it.n, s.n),
            indent: 28,
          ));
        }
      }
    }
    if (widget.doc.source.isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Text('출처: ${widget.doc.source}',
            style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
      ));
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
      child: SelectionArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      ),
    );
  }
}
