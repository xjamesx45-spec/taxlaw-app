import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../repository.dart';
import '../settings.dart';
import '../reader.dart';
import '../updater.dart';
import '../version.dart';
import 'export_screen.dart';
import 'family_screen.dart';
import 'search_screen.dart';
import 'update_dialog.dart';

/// 첫 화면: 세법 (나중에 회계감사기준, IFRS 추가)
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final repo = LawRepository.instance;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    // 앱을 켤 때마다 조용히 개정 여부 확인
    WidgetsBinding.instance.addPostFrameCallback((_) => _update(silent: true));
  }

  Future<void> _update({bool silent = false}) async {
    if (_checking) return;
    setState(() => _checking = true);
    final messenger = ScaffoldMessenger.of(context);
    String? msg;
    try {
      final updated = await repo.checkForUpdates();
      if (updated == null) {
        if (!silent) msg = '업데이트 주소가 아직 설정되지 않았습니다.';
      } else if (updated.isEmpty) {
        if (!silent) msg = '이미 최신 법령입니다.';
      } else {
        msg = '개정 반영: ${updated.join(', ')}';
      }
    } catch (e) {
      if (!silent) msg = '업데이트 확인 실패: 인터넷 연결을 확인해 주세요.';
    }
    // 앱 새 버전 (GitHub 릴리스)
    final release = await fetchLatestRelease();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _release = release != null && release.isNewer && release.url != null ? release : null;
    });
    if (!silent && _release == null && release != null) {
      msg = '${msg ?? '이미 최신 법령입니다.'}\n앱도 최신 버전입니다 ($appVersion).';
    }
    if (msg != null) messenger.showSnackBar(SnackBar(content: Text(msg)));
  }

  AppRelease? _release; // 받을 수 있는 앱 새 버전

  Widget _updateCard(AppRelease r) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
        child: ListTile(
          leading: Icon(Icons.system_update, color: scheme.onPrimaryContainer),
          title: Text('새 버전 ${r.version}이 있습니다', style: TextStyle(color: scheme.onPrimaryContainer)),
          subtitle: Text('지금 $appVersion · 눌러서 업데이트',
              style: TextStyle(color: scheme.onPrimaryContainer.withValues(alpha: 0.8))),
          onTap: () => showDialog<void>(context: context, builder: (_) => UpdateDialog(release: r)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = repo.catalog;
    return Scaffold(
      appBar: AppBar(
        title: const Text('실무 법규집'),
        actions: [
          // PC 전용: Claude 프로젝트에 올릴 원문 파일 만들기
          if (isDesktop)
            IconButton(
              tooltip: 'Claude 프로젝트용 내보내기',
              icon: const Icon(Icons.save_alt),
              onPressed: () => Navigator.of(context, rootNavigator: true)
                  .push(MaterialPageRoute(builder: (_) => const ExportScreen())),
            ),
          IconButton(
            tooltip: '업데이트 확인',
            onPressed: _checking ? null : () => _update(),
            icon: _checking
                ? const SizedBox(
                    width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        children: [
          if (_release != null) _updateCard(_release!),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: InkWell(
              borderRadius: BorderRadius.circular(28),
              // 두 칸 화면에서는 왼쪽 칸에 검색, 결과 조문은 오른쪽 칸에 뜬다
              onTap: () => Navigator.of(context).push(searchRoute()),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(28),
                ),
                child: Row(children: [
                  const Icon(Icons.search),
                  const SizedBox(width: 12),
                  Text('조문 검색 · AI 검색',
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ]),
              ),
            ),
          ),
          for (final g in catalog.groups)
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: Text(g.name, style: const TextStyle(fontSize: 18)),
              subtitle: Text(g.laws.length == 1 && g.laws.first.name == g.name
                  ? '${g.laws.first.docs.first.kind} ${g.laws.first.docs.length}개'
                  // "유가증권시장 상장규정" → "상장규정"
                  : g.laws.map((l) => l.name.startsWith('${g.name} ') ? l.name.substring(g.name.length + 1) : l.name).join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              // 법령이 하나뿐인 묶음(회계감사기준)은 바로 문서 목록으로
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(
                      builder: (_) => g.laws.length == 1
                          ? KindScreen(family: g.laws.first)
                          : FamilyScreen(group: g)))
                  .then((_) => setState(() {})),
            ),
          if (catalog.updatedAt.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '데이터 기준: ${catalog.updatedAt}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

String docSubtitle(DocMeta d) {
  if (d.file.isEmpty) return '데이터 준비 중';
  final parts = <String>[
    if (d.effectiveDate.isNotEmpty) '시행 ${formatDate(d.effectiveDate)}',
    if (d.sample) '샘플',
  ];
  return parts.join(' · ');
}
