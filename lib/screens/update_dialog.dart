import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../updater.dart';
import '../version.dart';

/// 앱 새 버전 받기·설치 창
class UpdateDialog extends StatefulWidget {
  final AppRelease release;
  const UpdateDialog({super.key, required this.release});

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> with WidgetsBindingObserver {
  double? _progress; // 받는 중이면 0~1
  String? _error;
  bool _needPermission = false; // 안드로이드: "이 출처 허용"이 꺼져 있음
  bool _installerOpened = false;

  String? _lastFailure; // Windows: 지난번 파일 바꾸기가 실패한 기록 파일

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    lastUpdateFailure().then((p) {
      if (mounted && p != null) setState(() => _lastFailure = p);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 설정 화면에서 허용을 켜고 돌아오면 다시 확인
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _needPermission) _start();
  }

  Future<void> _start() async {
    setState(() {
      _error = null;
      _needPermission = false;
    });
    try {
      if (Platform.isAndroid && !await canInstallApk()) {
        setState(() => _needPermission = true);
        return;
      }
      setState(() => _progress = 0);
      await downloadAndInstall(widget.release, (p) {
        if (mounted) setState(() => _progress = p);
      });
      // 안드로이드는 여기서 설치 화면이 떠 있다 (Windows는 앱이 닫힌다)
      if (mounted) {
        setState(() {
          _progress = null;
          _installerOpened = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _progress = null;
          _error = e is UpdateException ? e.message : '업데이트 실패: $e';
        });
      }
    }
  }

  String _mb(int bytes) => bytes <= 0 ? '' : ' (${(bytes / 1024 / 1024).toStringAsFixed(1)}MB)';

  @override
  Widget build(BuildContext context) {
    final r = widget.release;
    final scheme = Theme.of(context).colorScheme;
    final busy = _progress != null;
    return AlertDialog(
      title: Text('새 버전 ${r.version}'),
      content: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('지금 쓰는 버전: $appVersion', style: TextStyle(color: scheme.onSurfaceVariant)),
          if (r.notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(r.notes),
          ],
          const SizedBox(height: 12),
          if (busy) ...[
            LinearProgressIndicator(value: _progress == 0 ? null : _progress),
            const SizedBox(height: 6),
            Text('받는 중… ${((_progress ?? 0) * 100).round()}%'),
          ],
          if (_needPermission)
            Text('처음 한 번은 이 앱에서 설치할 수 있도록 허용해야 합니다.\n'
                '"설정 열기" → "이 출처 허용"을 켜고 돌아오면 이어서 받습니다.'),
          if (_installerOpened && Platform.isAndroid)
            const Text('설치 화면에서 "업데이트"(또는 "설치")를 누르세요.\n'
                'Play 프로텍트 경고가 뜨면 "무시하고 설치"를 누르면 됩니다.'),
          if (Platform.isWindows && !busy && _error == null)
            Text('받은 뒤 앱이 잠시 닫혔다가 새 버전으로 다시 열립니다.',
                style: TextStyle(color: scheme.onSurfaceVariant)),
          if (_lastFailure != null && !busy) ...[
            const SizedBox(height: 8),
            Text('지난번 업데이트에서 파일을 바꾸지 못했습니다. 다시 시도해도 안 되면 GitHub 릴리스에서 zip을 받아 '
                '앱 폴더에 덮어 풀어 주세요.\n기록: $_lastFailure',
                style: TextStyle(color: scheme.error)),
          ],
          if (_error != null) Text(_error!, style: TextStyle(color: scheme.error)),
        ]),
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.of(context).pop(), child: const Text('나중에')),
        if (_needPermission)
          FilledButton(onPressed: openInstallSettings, child: const Text('설정 열기'))
        else
          FilledButton(
            onPressed: busy ? null : _start,
            child: Text(_installerOpened ? '다시 열기' : '받아서 업데이트${_mb(r.size)}'),
          ),
      ],
    );
  }
}
