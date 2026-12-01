import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/services.dart' show HardwareKeyboard, KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../ai_search.dart';
import '../linker.dart';
import '../models.dart';
import '../repository.dart';
import '../search.dart';
import '../widgets/law_text.dart';
import '../reader.dart';
import 'article_screen.dart';

enum SearchMode { normal, ai }

/// 검색 화면 (두 칸 화면에서는 왼쪽 칸에 뜨고, 이름으로 알아본다)
Route<void> searchRoute() => MaterialPageRoute(
      settings: const RouteSettings(name: searchRouteName),
      builder: (_) => const SearchScreen(),
    );

/// 검색 화면: 일반 검색(폰 안, 무료) / AI 검색(Gemini가 검색어를 만들어 줌)
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  final _repo = LawRepository.instance;
  late final Future<SearchIndex> _index = _repo.searchIndex();

  SearchMode _mode = SearchMode.normal;
  String? _family; // 검색 범위: 법령군 id 또는 "g:묶음id". null = 전체
  String? _group; // 첫 줄에서 고른 묶음
  Timer? _debounce;
  bool _busy = false;

  // 결과
  List<SearchHit> _hits = [];
  List<TermGroup> _groups = [];
  bool _partial = false; // 모든 단어가 들어간 조문이 없어 일부만 일치하는 결과
  String? _searched;
  String? _step; // AI 진행 상황

  // AI 질문: 대화처럼 이어서 묻는다
  final _turns = <AiTurn>[];
  String? _pendingQ; // 답을 기다리는 질문
  final _aiInput = TextEditingController();
  final _chatScroll = ScrollController();

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _aiInput.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScroll.hasClients) {
        _chatScroll.animateTo(_chatScroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  /// 검색 범위 칩: 법령군 하나, 또는 여러 법령군 묶음 전체("유가증권시장" = 상장·공시규정 + 자본시장법)
  List<_Scope> get _scopes {
    final out = <_Scope>[];
    final seen = <String>{};
    for (final g in _repo.catalog.groups) {
      if (g.laws.length > 1) {
        out.add(_Scope('g:${g.id}', g.name, [for (final l in g.laws) ...l.docs], [for (final l in g.laws) l.name]));
      }
      for (final l in g.laws) {
        if (seen.add(l.id)) out.add(_Scope(l.id, l.name, l.docs, [l.name]));
      }
    }
    return out;
  }

  _Scope? get _scope => _family == null ? null : _scopes.where((s) => s.id == _family).firstOrNull;

  Set<String>? get _docIds {
    final s = _scope;
    return s == null ? null : {for (final d in s.docs) d.id};
  }

  void _onChanged(String _) {
    if (_mode != SearchMode.normal) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _run);
  }

  Future<void> _run() async {
    final q = _controller.text.trim();
    if (q.isEmpty) {
      setState(() {
        _hits = [];
        _searched = null;
      });
      return;
    }
    if (_mode == SearchMode.ai) return;
    final index = await _index;
    final groups = parseQuery(q);
    final numberHits = index.articleNumberHits(q, docIds: _docIds);
    var hits = index.search(groups, docIds: _docIds);
    var partial = false;
    if (hits.isEmpty && groups.length > 1) {
      hits = index.search(groups, requireAll: false, docIds: _docIds);
      partial = hits.isNotEmpty;
    }
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _hits = [...numberHits, ...hits];
      _partial = partial;
      _searched = q;
    });
  }

  /// AI에게 묻는다. 앞 대화가 있으면 이어서 묻는 질문으로 보낸다.
  Future<void> _ask() async {
    final q = _aiInput.text.trim();
    if (q.isEmpty || _busy) return;
    _aiInput.clear();
    setState(() {
      _busy = true;
      _step = '준비 중…';
      _pendingQ = q;
    });
    _scrollToEnd();
    try {
      final index = await _index;
      final scope = _scope;
      final r = await askAiAnswer(
        q,
        index: index,
        catalog: _repo.catalog,
        docIds: _docIds,
        scopeNames: scope == null ? const [] : scope.familyNames,
        // 범위를 고르면 그 영역, "전체"면 AI가 질문을 보고 세법/회계감사기준/회계기준/상장·공시규정을 정한다
        domain: scope == null || scope.docs.isEmpty ? null : AiDomain.ofDoc(scope.docs.first),
        history: List.of(_turns),
        onStep: (s) {
          if (mounted) setState(() => _step = s);
        },
      );
      if (!mounted) return;
      setState(() => _turns.add(AiTurn(q, r)));
      _scrollToEnd();
    } on AiSearchException catch (e) {
      if (!mounted) return;
      if (_aiInput.text.isEmpty) _aiInput.text = q; // 다시 보낼 수 있게 질문을 돌려놓는다
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('AI 검색'),
          content: Text(e.message),
          actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('확인'))],
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _step = null;
          _pendingQ = null;
        });
      }
    }
  }

  void _open(SearchHit h) {
    final highlight = h.para != null || h.item != null
        ? LinkTarget(h.doc.id, h.article.key, para: h.para, item: h.item)
        : null;
    // 두 칸 화면: 검색 결과는 왼쪽에 두고 조문은 오른쪽 칸에 연다
    final reader = ReaderScope.maybeOf(context);
    if (reader != null) {
      reader.open(h.doc, h.articleIndex, highlight: highlight, source: ReaderSource.search);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ArticleScreen(doc: h.doc, initialIndex: h.articleIndex, highlight: highlight),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ai = _mode == SearchMode.ai;
    return Scaffold(
      appBar: ai
          ? AppBar(
              title: const Text('AI 질문'),
              actions: [
                if (_turns.isNotEmpty && !_busy)
                  IconButton(
                    tooltip: '새 대화',
                    icon: const Icon(Icons.add_comment_outlined),
                    onPressed: () => setState(_turns.clear),
                  ),
              ],
            )
          : AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          focusNode: ReaderScope.maybeOf(context)?.searchFocus, // PC: Ctrl+F로 다시 커서
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _onChanged,
          onSubmitted: (_) => _run(),
          decoration: InputDecoration(
            hintText: ai ? '질문 입력 후 검색 (예: 연금충당부채 세무처리)' : '단어 또는 조문 번호 (예: 대손금, 19의2)',
            border: InputBorder.none,
          ),
        ),
        actions: [
          if (_controller.text.isNotEmpty)
            IconButton(
              tooltip: '지우기',
              icon: const Icon(Icons.clear),
              onPressed: () {
                _controller.clear();
                _run();
                setState(() {});
              },
            ),
          IconButton(tooltip: '검색', icon: const Icon(Icons.search), onPressed: _run),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: SegmentedButton<SearchMode>(
              segments: const [
                ButtonSegment(
                    value: SearchMode.normal, icon: Icon(Icons.search), label: Text('일반 검색')),
                ButtonSegment(
                    value: SearchMode.ai, icon: Icon(Icons.auto_awesome), label: Text('AI 질문')),
              ],
              selected: {_mode},
              // AI 대화는 일반 검색으로 갔다 와도 남아 있다 ("새 대화"로 지운다)
              onSelectionChanged: _busy
                  ? null
                  : (s) {
                      setState(() => _mode = s.first);
                      if (_mode == SearchMode.normal) _run();
                    },
            ),
          ),
          _familyFilter(),
          if (_busy) const LinearProgressIndicator(),
          if (ai) ...[
            Expanded(child: _chat(scheme)),
            _inputBar(scheme),
          ] else
          Expanded(
            child: FutureBuilder<SearchIndex>(
              future: _index,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('법령을 불러오는 중…'),
                    ]),
                  );
                }
                if (snap.hasError) return Center(child: Text('불러오기 실패: ${snap.error}'));
                return _results(scheme);
              },
            ),
          ),
        ],
      ),
    );
  }

  /// 검색 범위: 첫 줄은 묶음(세법, 회계감사기준 …), 법령이 여럿인 묶음을 고르면 둘째 줄에 "세법 전체", "법인세법" …
  Widget _familyFilter() {
    final groups = _repo.catalog.groups;
    final group = _group == null ? null : groups.where((g) => g.id == _group).firstOrNull;
    void pick(String? group, String? scope) {
      setState(() {
        _group = group;
        _family = scope;
      });
      if (_mode == SearchMode.normal) _run();
    }

    return Column(mainAxisSize: MainAxisSize.min, children: [
      ScopeChipBar(
        key: const ValueKey('groupChips'),
        children: [
          ChoiceChip(label: const Text('전체'), selected: _group == null, onSelected: (_) => pick(null, null)),
          for (final g in groups)
            ChoiceChip(
              label: Text(g.name),
              selected: _group == g.id,
              // 법령이 하나뿐인 묶음(회계감사기준)은 바로 그 법령, 여럿이면 묶음 전체부터
              onSelected: (_) => pick(g.id, g.laws.length > 1 ? 'g:${g.id}' : g.laws.first.id),
            ),
        ],
      ),
      if (group != null && group.laws.length > 1)
        ScopeChipBar(
          key: ValueKey('lawChips-${group.id}'),
          children: [
            ChoiceChip(
              label: Text('${group.name} 전체'),
              selected: _family == 'g:${group.id}',
              onSelected: (_) => pick(group.id, 'g:${group.id}'),
            ),
            for (final l in group.laws)
              ChoiceChip(
                // "유가증권시장 상장규정" → "상장규정"
                label: Text(l.name.startsWith('${group.name} ') ? l.name.substring(group.name.length + 1) : l.name),
                selected: _family == l.id,
                onSelected: (_) => pick(group.id, l.id),
              ),
          ],
        ),
    ]);
  }

  Widget _results(ColorScheme scheme) {
    if (_searched == null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          '단어로 조문을 찾습니다. 띄어쓰기는 무시합니다.\n'
          '예) 업무용승용차, 대손금 손금불산입, 접대비\n\n'
          '조문 번호로도 찾을 수 있습니다.\n'
          '예) 19의2, 시행령 44, 법인세법 시행규칙 10조',
          style: TextStyle(color: scheme.onSurfaceVariant, height: 1.6),
        ),
      );
    }
    final children = <Widget>[];
    {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(
          _hits.isEmpty
              ? '검색 결과가 없습니다.'
              : '${_hits.length}건${_hits.length >= 200 ? ' 이상' : ''}'
                  '${_partial ? ' · 모든 단어가 들어간 조문이 없어 일부 단어만 일치하는 결과입니다' : ''}',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
        ),
      ));
    }
    children.addAll(_hits.map((h) => _tile(h, scheme)));
    return ListView(children: children);
  }

  /// AI 대화: 질문 → 답변 → 근거 조문이 차례로 쌓인다
  Widget _chat(ColorScheme scheme) {
    if (_turns.isEmpty && _pendingQ == null) {
      return ListView(padding: const EdgeInsets.all(24), children: [
        Text(
          'AI가 질문을 바탕으로 조문·기준서 문단을 찾아 읽고, 원문을 근거로 답합니다.\n'
          '답을 받은 뒤 이어서 물어볼 수 있습니다.\n\n'
          '예) 임원 퇴직금은 얼마까지 비용으로 인정돼?\n'
          '예) 리스이용자는 사용권자산을 어떻게 측정해?\n'
          '예) 코스닥 상장사가 감사의견 한정을 받으면 상장폐지야?\n\n'
          'AI 답변은 틀릴 수 있으니 근거 원문을 꼭 확인하세요.',
          style: TextStyle(color: scheme.onSurfaceVariant, height: 1.6),
        ),
      ]);
    }
    return ListView(
      key: const ValueKey('aiChat'),
      controller: _chatScroll,
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        for (final t in _turns) ...[
          _questionBubble(t.question, scheme),
          _answerCard(t.answer, scheme),
          ..._turnSources(t.answer, scheme),
        ],
        if (_pendingQ != null) ...[
          _questionBubble(_pendingQ!, scheme),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(children: [
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Expanded(child: Text(_step ?? '', style: TextStyle(color: scheme.onSurfaceVariant))),
            ]),
          ),
        ],
      ],
    );
  }

  Widget _questionBubble(String q, ColorScheme scheme) => Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.fromLTRB(48, 16, 12, 0),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SelectableText(q, style: TextStyle(fontSize: 15, height: 1.5, color: scheme.onPrimaryContainer)),
        ),
      );

  /// 답변 아래: 근거 조문, 그리고 접어 둔 "함께 읽은 조문"·AI 검색어
  List<Widget> _turnSources(AiAnswer r, ColorScheme scheme) {
    final cited = {for (final c in r.cited) '${c.doc.id}|${c.articleIndex}'};
    final others = [
      for (final s in r.sources)
        if (!cited.contains('${s.doc.id}|${s.articleIndex}')) s
    ];
    final unit = r.domain.isStandard ? '문단' : '조문';
    return [
      if (r.cited.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('근거 $unit ${r.cited.length}건',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: scheme.onSurfaceVariant)),
        ),
        for (final h in r.cited) _tile(h, scheme),
      ],
      if (others.isNotEmpty || r.queries.isNotEmpty)
        ExpansionTile(
          dense: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          title: Text('AI가 함께 읽은 $unit ${others.length}건',
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          children: [
            if (r.queries.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('AI 검색어', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                  for (final k in r.queries) Chip(label: Text(k), visualDensity: VisualDensity.compact),
                ]),
              ),
            for (final h in others) _tile(h, scheme),
          ],
        ),
    ];
  }

  /// 아래쪽 질문 칸: 내용에 맞춰 늘어나고(최대 6줄), Enter로 보내고 Shift+Enter로 줄을 바꾼다
  Widget _inputBar(ColorScheme scheme) {
    final reader = ReaderScope.maybeOf(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(24),
          ),
          padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Focus(
                onKeyEvent: (node, e) {
                  final enter = e.logicalKey == LogicalKeyboardKey.enter ||
                      e.logicalKey == LogicalKeyboardKey.numpadEnter;
                  if (e is KeyDownEvent && enter && !HardwareKeyboard.instance.isShiftPressed) {
                    _ask();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  key: const ValueKey('aiInput'),
                  controller: _aiInput,
                  focusNode: reader?.searchFocus, // PC: Ctrl+F로 커서
                  autofocus: true,
                  minLines: 1,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(
                    hintText: _turns.isEmpty ? '질문을 입력하세요' : '이어서 질문하기',
                    helperText: isDesktop ? 'Enter 보내기 · Shift+Enter 줄바꿈' : null,
                    helperStyle: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                    border: InputBorder.none,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: IconButton.filled(
                tooltip: '보내기',
                icon: const Icon(Icons.arrow_upward),
                onPressed: _busy ? null : _ask,
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _answerCard(AiAnswer r, ColorScheme scheme) {
    final catalog = _repo.catalog;
    final answer = r.answer;
    // 답변 속 「법령명」 제○조, "감사기준서 315 문단 12", "K-IFRS 제1116호 문단 22" 표기를 눌러 이동할 수 있게 한다
    final domain = r.domain;
    final audit = domain.isStandard; // 문단 단위 기준서
    final ctx = LinkContext(
      docId: answerDocId,
      kind: switch (domain) {
        AiDomain.audit => ksaKind,
        AiDomain.accounting => kasbKind,
        AiDomain.tax || AiDomain.listing => '',
      },
      articleKey: '',
      standardDocId: (no) => catalog.docById('ksa_$no')?.id,
      existingDocId: (id) => catalog.docById(id)?.id,
      resolveName: (n) => catalog.docByName(n)?.id,
      familyOf: (id) {
        final m = catalog.docById(id);
        final f = m == null ? null : catalog.familyOf(m);
        return {for (final d in f?.docs ?? const []) d.kind: d.id};
      },
    );
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      // 흰 바탕 + 얇은 테두리 (색 바탕은 글자 대비가 떨어진다)
      color: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.auto_awesome, size: 18, color: scheme.primary),
                const SizedBox(width: 6),
                Text('AI 답변', style: TextStyle(fontWeight: FontWeight.bold, color: scheme.primary)),
              ]),
              const SizedBox(height: 10),
              ...answerLines(answer, ctx, scheme),
              const SizedBox(height: 10),
              if (r.retries > 0 || !r.sufficient)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                      [
                        if (r.retries > 0) '근거가 부족해 ${r.retries}번 더 찾아 보완한 답변입니다.',
                        if (!r.sufficient) '찾은 원문만으로는 충분히 답하지 못했습니다.',
                      ].join(' '),
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ),
              Text(
                  'AI 답변은 틀릴 수 있습니다. 아래 근거 ${audit ? '문단' : '조문'} 원문을 꼭 확인하세요.',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }


  Widget _tile(SearchHit h, ColorScheme scheme) {
    final a = h.article;
    return ListTile(
      onTap: () => _open(h),
      title: Text.rich(TextSpan(children: [
        TextSpan(text: '${h.doc.name} ', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
        TextSpan(text: a.label, style: const TextStyle(fontWeight: FontWeight.bold)),
        if (a.title.isNotEmpty) TextSpan(text: ' ${a.title}'),
      ])),
      subtitle: _highlighted(h.snippet, scheme),
    );
  }

  Widget _highlighted(String text, ColorScheme scheme) {
    final alts = _groups.expand((g) => g).toList();
    if (alts.isEmpty) return Text(text, maxLines: 3, overflow: TextOverflow.ellipsis);
    final re = spacedPattern(alts);
    final spans = <TextSpan>[];
    var pos = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > pos) spans.add(TextSpan(text: text.substring(pos, m.start)));
      spans.add(TextSpan(
        text: m.group(0),
        style: TextStyle(
          backgroundColor: scheme.tertiaryContainer,
          color: scheme.onTertiaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ));
      pos = m.end;
    }
    if (pos < text.length) spans.add(TextSpan(text: text.substring(pos)));
    return Text.rich(TextSpan(children: spans), maxLines: 3, overflow: TextOverflow.ellipsis);
  }
}

/// 검색 범위 (법령군 하나 또는 묶음 전체)
class _Scope {
  final String id; // 법령군 id 또는 "g:묶음id"
  final String name;
  final List<DocMeta> docs;
  final List<String> familyNames;
  const _Scope(this.id, this.name, this.docs, this.familyNames);
}

/// 검색 범위 칩 한 줄. 손가락으로 밀거나, PC에서는 마우스로 끌기·휠·양쪽 화살표로 좌우로 옮긴다.
/// 고른 칩이 바뀌면 그 칩이 보이게 옮겨 온다.
class ScopeChipBar extends StatefulWidget {
  final List<Widget> children;
  const ScopeChipBar({super.key, required this.children});

  @override
  State<ScopeChipBar> createState() => _ScopeChipBarState();
}

class _ScopeChipBarState extends State<ScopeChipBar> {
  final _scroll = ScrollController();
  final _keys = <GlobalKey>[];
  int? _selected;
  bool _canLeft = false, _canRight = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _updateArrows(ScrollMetrics m) {
    final l = m.pixels > 1, r = m.pixels < m.maxScrollExtent - 1;
    if (l != _canLeft || r != _canRight) {
      setState(() {
        _canLeft = l;
        _canRight = r;
      });
    }
  }

  void _page(int dir) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final to = (p.pixels + dir * p.viewportDimension * 0.7).clamp(0.0, p.maxScrollExtent);
    _scroll.animateTo(to, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    while (_keys.length < widget.children.length) {
      _keys.add(GlobalKey());
    }
    final sel = widget.children.indexWhere((c) => c is ChoiceChip && c.selected);
    if (sel >= 0 && sel != _selected) {
      final first = _selected == null;
      _selected = sel;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _keys[sel].currentContext;
        if (ctx != null && ctx.mounted) {
          Scrollable.ensureVisible(ctx,
              alignment: 0.5, duration: first ? Duration.zero : const Duration(milliseconds: 200));
        }
      });
    }
    final list = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        _updateArrows(n.metrics);
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          _updateArrows(n.metrics);
          return false;
        },
        child: ScrollConfiguration(
          // PC: 마우스로 끌어서도 옮긴다
          behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: Listener(
            // PC: 세로 휠을 가로 이동으로
            onPointerSignal: (e) {
              if (e is PointerScrollEvent && _scroll.hasClients && e.scrollDelta.dy != 0) {
                final p = _scroll.position;
                _scroll.jumpTo((p.pixels + e.scrollDelta.dy).clamp(0.0, p.maxScrollExtent));
              }
            },
            child: ListView(
              key: const ValueKey('scopeChips'),
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (var i = 0; i < widget.children.length; i++)
                  Padding(
                    key: _keys[i],
                    padding: const EdgeInsets.only(right: 6),
                    child: widget.children[i],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      height: 44,
      child: !isDesktop ? list : Row(children: [_arrow(-1, _canLeft), Expanded(child: list), _arrow(1, _canRight)]),
    );
  }

  /// 더 옮길 곳이 있을 때만 보이는 화살표 (PC)
  Widget _arrow(int dir, bool can) => SizedBox(
        width: 32,
        child: can
            ? IconButton(
                tooltip: dir < 0 ? '앞 범위' : '뒤 범위',
                padding: EdgeInsets.zero,
                icon: Icon(dir < 0 ? Icons.chevron_left : Icons.chevron_right),
                onPressed: () => _page(dir),
              )
            : null,
      );
}

/// AI 답변에서 근거만 적힌 줄인지 ("「부가가치세법」 제2조제1호", "K-IFRS 제1116호 문단 23", "감사기준서 701 문단 9")
bool isCitationLine(String line) {
  final t = line.trim().replaceFirst(RegExp(r'^근거\s*:\s*'), '');
  if (t.endsWith('다.') || t.endsWith('요.') || t.length > 160) return false;
  return RegExp(r'^(「[^」]+」\s*제\s*\d|K-IFRS|기업회계기준(해석)?서|일반기업회계기준|감사기준서\s*\d|재무보고를\s*위한\s*개념체계|재무회계개념체계)')
      .hasMatch(t);
}
/// AI 답변을 줄 단위로 그린다. 본문 줄은 크게, 바로 아래 근거 줄(「법령」 제○조, K-IFRS … 문단 …)은 작게 들여서.
List<Widget> answerLines(String answer, LinkContext ctx, ColorScheme scheme) {
  final body = TextStyle(fontSize: 15.5, height: 1.6, color: scheme.onSurface);
  final cite = TextStyle(fontSize: 13.5, height: 1.5, color: scheme.onSurfaceVariant);
  final out = <Widget>[];
  for (final raw in answer.split('\n')) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) {
      if (out.isNotEmpty && out.last is! SizedBox) out.add(const SizedBox(height: 10));
      continue;
    }
    if (isCitationLine(line)) {
      out.add(Padding(
        padding: const EdgeInsets.only(left: 14, top: 2),
        child: LawText(line.trim().replaceFirst(RegExp(r'^근거\s*:\s*'), ''), linkContext: ctx, style: cite),
      ));
    } else {
      out.add(LawText(line, linkContext: ctx, style: body));
    }
  }
  while (out.isNotEmpty && out.last is SizedBox) {
    out.removeLast();
  }
  return out;
}
