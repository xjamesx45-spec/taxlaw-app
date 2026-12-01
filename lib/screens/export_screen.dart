import 'dart:io';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../export.dart';
import '../models.dart';
import '../repository.dart';

/// PC 전용: 법령·기준서 원문을 Markdown 파일로 내보내 Claude 프로젝트 지식으로 올리기 쉽게 한다.
class ExportScreen extends StatefulWidget {
  /// 테스트에서 저장 폴더를 바꿀 때
  final String? initialFolder;
  const ExportScreen({super.key, this.initialFolder});

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _Scope {
  final Group group;
  final LawFamily family;
  bool selected = false;
  int chars = 0; // 미리 계산한 글자 수 (개정 표시 포함 여부에 따라 다시 계산)
  _Scope(this.group, this.family);
  String get name => family.name;
}

class _ExportScreenState extends State<ExportScreen> {
  final _repo = LawRepository.instance;
  // 두 묶음에 함께 든 법령군(자본시장법)은 처음 묶음에만 보인다
  late final List<_Scope> _scopes = () {
    final seen = <String>{};
    return [
      for (final g in _repo.catalog.groups)
        for (final l in g.laws)
          if (l.docs.any((d) => d.file.isNotEmpty) && seen.add(l.id)) _Scope(g, l)
    ];
  }();
  final _folder = TextEditingController();
  final _docs = <String, LawDoc>{};
  bool _loading = true;
  bool _stripNotes = true;
  bool _perDoc = false; // false: 범위별 한 파일, true: 문서별 파일
  bool _busy = false;
  String? _resultDir;
  int _resultFiles = 0;
  int _resultChars = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _folder.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    var base = widget.initialFolder;
    if (base == null) {
      try {
        base = '${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}실무 법규집 내보내기';
      } catch (_) {
        base = '';
      }
    }
    _folder.text = base;
    for (final s in _scopes) {
      for (final m in s.family.docs) {
        final d = await _repo.loadDoc(m.id);
        if (d != null) _docs[m.id] = d;
      }
    }
    _recount();
    if (mounted) setState(() => _loading = false);
  }

  void _recount() {
    for (final s in _scopes) {
      s.chars = 0;
      for (final m in s.family.docs) {
        final d = _docs[m.id];
        if (d != null) s.chars += docToMarkdown(d, stripNotes: _stripNotes).length;
      }
    }
  }

  List<_Scope> get _selected => _scopes.where((s) => s.selected).toList();
  int get _selectedChars => _selected.fold(0, (n, s) => n + s.chars);

  String _amount(int chars) => chars >= 10000 ? '약 ${(chars / 10000).toStringAsFixed(chars >= 100000 ? 0 : 1)}만 자' : '$chars자';

  Future<void> _export() async {
    final sel = _selected;
    if (sel.isEmpty || _folder.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _resultDir = null;
    });
    try {
      final r = await writeExport(
        _folder.text.trim(),
        [
          for (final s in sel)
            (
              s.name,
              [
                for (final m in s.family.docs)
                  if (_docs[m.id] != null) _docs[m.id]!
              ]
            )
        ],
        stripNotes: _stripNotes,
        perDoc: _perDoc,
        dataDate: _repo.catalog.updatedAt,
      );
      setState(() {
        _resultDir = r.dir;
        _resultFiles = r.files;
        _resultChars = r.chars;
      });
    } catch (e) {
      setState(() => _error = '내보내기 실패: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String target) async {
    try {
      await Process.run('explorer.exe', [target]);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Claude 프로젝트용 내보내기')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Text(
                  '고른 범위의 원문을 Markdown 파일로 저장합니다. 저장한 파일을 claude.ai의 프로젝트 → 지식(Project knowledge)에 '
                  '끌어다 놓고, 함께 만든 "프로젝트 지침"을 프로젝트 지침(Instructions)에 붙여 넣으면 '
                  'Claude가 원문을 근거로 조문·문단 번호를 들어 답합니다.\n'
                  '범위를 너무 많이 넣으면 Claude가 일부만 찾아 읽게 되므로, 질문할 주제에 필요한 범위만 고르는 것이 좋습니다.',
                  style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
                ),
                const SizedBox(height: 12),
                for (final g in _repo.catalog.groups) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 4),
                    child: Text(g.name, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
                  ),
                  for (final s in _scopes.where((s) => s.group == g))
                    CheckboxListTile(
                      dense: true,
                      value: s.selected,
                      onChanged: (v) => setState(() => s.selected = v ?? false),
                      title: Text(s.name),
                      subtitle: Text('문서 ${s.family.docs.length}개 · ${_amount(s.chars)}'),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                ],
                const Divider(height: 32),
                SwitchListTile(
                  value: _stripNotes,
                  onChanged: (v) => setState(() {
                    _stripNotes = v;
                    _recount();
                  }),
                  title: const Text('개정 표시 빼기'),
                  subtitle: const Text('<개정 2018.12.24> 같은 표시를 빼서 분량을 줄입니다'),
                ),
                ListTile(
                  title: const Text('파일 나누기'),
                  trailing: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('범위별 한 파일')),
                      ButtonSegment(value: true, label: Text('문서별')),
                    ],
                    selected: {_perDoc},
                    onSelectionChanged: (v) => setState(() => _perDoc = v.first),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _folder,
                  decoration: const InputDecoration(
                    labelText: '저장할 폴더 (안에 날짜별 폴더를 만듭니다)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  FilledButton.icon(
                    onPressed: _busy || _selected.isEmpty ? null : _export,
                    icon: _busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.save_alt),
                    label: Text(_selected.isEmpty
                        ? '범위를 고르세요'
                        : '내보내기 (${_selected.length}개 범위, ${_amount(_selectedChars)})'),
                  ),
                ]),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!, style: TextStyle(color: scheme.error)),
                  ),
                if (_resultDir != null) _result(scheme),
              ],
            ),
    );
  }

  Widget _result(ColorScheme scheme) {
    final guide = projectInstructions([for (final s in _selected) s.name], _repo.catalog.updatedAt);
    return Card(
      margin: const EdgeInsets.only(top: 16),
      color: scheme.secondaryContainer.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('파일 $_resultFiles개를 저장했습니다 (${_amount(_resultChars)})',
              style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          SelectableText(_resultDir!, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          const Text('1) 폴더를 열어 .md 파일들을 Claude 프로젝트의 지식에 끌어다 놓습니다.\n'
              '2) "지침 복사"를 눌러 프로젝트 지침(Instructions)에 붙여 넣습니다.'),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              onPressed: () => _open(_resultDir!),
              icon: const Icon(Icons.folder_open),
              label: const Text('폴더 열기'),
            ),
            OutlinedButton.icon(
              onPressed: () => _open('https://claude.ai/projects'),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Claude 프로젝트 열기'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: guide));
                if (mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('프로젝트 지침을 복사했습니다.')));
                }
              },
              icon: const Icon(Icons.copy),
              label: const Text('지침 복사'),
            ),
          ]),
        ]),
      ),
    );
  }
}
