// 앱 안 업데이트: GitHub 릴리스(xjamesx45-spec/taxlaw-app)의 최신 버전을 확인하고,
// 안드로이드는 APK를 받아 설치 화면을 열고, Windows는 zip을 받아 앱을 닫고 파일을 바꾼 뒤 다시 실행한다.
// 새 버전 올리기는 tool/release.ps1.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'version.dart';

const releaseRepo = 'xjamesx45-spec/taxlaw-app';

/// 릴리스 파일 이름 (tool/release.ps1과 같게)
const androidAssetName = 'taxlaw-app-android-arm64.apk';
const windowsAssetName = 'taxlaw-app-windows.zip';

class AppRelease {
  final String version; // "1.2.0"
  final int build; // 3
  final String notes;
  final String? apkUrl, windowsUrl;
  final int apkSize, windowsSize;
  const AppRelease(this.version, this.build, this.notes,
      {this.apkUrl, this.windowsUrl, this.apkSize = 0, this.windowsSize = 0});

  bool get isNewer => build > appBuild;

  /// 이 기기에서 받을 파일
  String? get url => Platform.isAndroid ? apkUrl : (Platform.isWindows ? windowsUrl : null);
  int get size => Platform.isAndroid ? apkSize : windowsSize;
}

/// "v1.2.0+3" → ("1.2.0", 3)
(String, int)? parseTag(String tag) {
  final m = RegExp(r'^v?(\d+\.\d+\.\d+)\+(\d+)$').firstMatch(tag.trim());
  return m == null ? null : (m[1]!, int.parse(m[2]!));
}

/// GitHub API 응답(releases/latest) → AppRelease
AppRelease? releaseFromJson(Map<String, dynamic> j) {
  final v = parseTag((j['tag_name'] ?? '') as String);
  if (v == null) return null;
  String? url(String name) {
    for (final a in (j['assets'] as List? ?? [])) {
      if (a['name'] == name) return a['browser_download_url'] as String?;
    }
    return null;
  }

  int size(String name) {
    for (final a in (j['assets'] as List? ?? [])) {
      if (a['name'] == name) return (a['size'] ?? 0) as int;
    }
    return 0;
  }

  return AppRelease(v.$1, v.$2, ((j['body'] ?? '') as String).trim(),
      apkUrl: url(androidAssetName),
      windowsUrl: url(windowsAssetName),
      apkSize: size(androidAssetName),
      windowsSize: size(windowsAssetName));
}

/// 최신 릴리스. 인터넷이 안 되거나 릴리스가 없으면 null
Future<AppRelease?> fetchLatestRelease() async {
  try {
    final res = await http.get(
      Uri.parse('https://api.github.com/repos/$releaseRepo/releases/latest'),
      headers: {'accept': 'application/vnd.github+json'},
    ).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) return null;
    return releaseFromJson(jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
  } catch (_) {
    return null;
  }
}

class UpdateException implements Exception {
  final String message;
  UpdateException(this.message);
  @override
  String toString() => message;
}

/// 파일을 받는다. [onProgress]: 0~1
Future<File> _download(String url, File to, void Function(double) onProgress) async {
  final client = http.Client();
  try {
    final res = await client.send(http.Request('GET', Uri.parse(url)));
    if (res.statusCode != 200) throw UpdateException('내려받기 실패 (HTTP ${res.statusCode})');
    final total = res.contentLength ?? 0;
    await to.parent.create(recursive: true);
    final sink = to.openWrite();
    var got = 0;
    await for (final chunk in res.stream) {
      sink.add(chunk);
      got += chunk.length;
      if (total > 0) onProgress(got / total);
    }
    await sink.close();
    return to;
  } finally {
    client.close();
  }
}

const _channel = MethodChannel('taxlaw/update');

/// 안드로이드: 이 앱이 APK를 설치할 수 있는지 (처음에는 "이 출처 허용"을 켜야 한다)
Future<bool> canInstallApk() async => (await _channel.invokeMethod<bool>('canInstall')) ?? false;
Future<void> openInstallSettings() => _channel.invokeMethod('openInstallSettings');

/// 새 버전을 받아 설치한다.
/// 안드로이드: 설치 화면이 뜨면 끝 (사용자가 "설치"를 누른다).
/// Windows: 파일을 바꾸는 스크립트를 띄우고 앱을 닫는다 (스크립트가 다시 실행한다).
Future<void> downloadAndInstall(AppRelease r, void Function(double) onProgress) async {
  final url = r.url;
  if (url == null) throw UpdateException('이 기기용 파일이 릴리스에 없습니다.');
  final tmp = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}updates');
  if (Platform.isAndroid) {
    final apk = await _download(url, File('${tmp.path}/taxlaw-app-${r.version}.apk'), onProgress);
    await _channel.invokeMethod('installApk', {'path': apk.path});
    return;
  }
  if (Platform.isWindows) {
    final zip = await _download(url, File('${tmp.path}\\taxlaw-app-${r.version}.zip'), onProgress);
    final src = Directory('${tmp.path}\\taxlaw-app-${r.version}');
    if (src.existsSync()) src.deleteSync(recursive: true);
    extractZip(zip.readAsBytesSync(), src.path);
    final appDir = findAppFolder(src);
    if (appDir == null) throw UpdateException('받은 파일에서 taxlaw_app.exe를 찾지 못했습니다.');
    final dest = File(Platform.resolvedExecutable).parent.path;
    // 앱 폴더에 쓸 수 없으면(Program Files 등) 앱을 닫기 전에 알린다
    try {
      final probe = File('$dest\\.update_check');
      probe.writeAsStringSync('x');
      probe.deleteSync();
    } catch (_) {
      throw UpdateException('앱 폴더($dest)에 파일을 쓸 수 없어 자동 업데이트를 할 수 없습니다.\n'
          'GitHub 릴리스에서 zip을 받아 직접 풀어 주세요.');
    }
    // PowerShell 스크립트는 회사 PC의 실행 정책(그룹 정책)에 막힐 수 있어 배치 파일(cmd)을 쓴다.
    // 한글 경로는 배치 파일 안에 쓰지 않고 환경변수로 넘긴다 (cmd가 배치 파일을 코드 페이지 949로 읽기 때문)
    final script = File('${tmp.path}\\update.cmd');
    script.writeAsStringSync(windowsUpdateScript(pid).replaceAll('\n', '\r\n'));
    final log = windowsUpdateLog(tmp.path);
    if (log.existsSync()) log.deleteSync();
    await Process.start(
      'cmd.exe',
      ['/d', '/c', script.path],
      environment: {'TL_SRC': appDir.path, 'TL_DST': dest, 'TL_LOG': log.path},
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
  throw UpdateException('이 기기에서는 앱 안 업데이트를 쓸 수 없습니다.');
}

/// zip을 폴더에 푼다
void extractZip(List<int> bytes, String to) {
  for (final f in ZipDecoder().decodeBytes(bytes)) {
    final path = '$to${Platform.pathSeparator}${f.name.replaceAll('/', Platform.pathSeparator)}';
    if (f.isFile) {
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(f.content as List<int>);
    } else {
      Directory(path).createSync(recursive: true);
    }
  }
}

/// 푼 폴더에서 taxlaw_app.exe가 든 폴더 (zip 안에 "실무 법규집" 폴더가 하나 더 있다)
Directory? findAppFolder(Directory root) {
  if (File('${root.path}${Platform.pathSeparator}taxlaw_app.exe').existsSync()) return root;
  for (final d in root.listSync().whereType<Directory>()) {
    if (File('${d.path}${Platform.pathSeparator}taxlaw_app.exe').existsSync()) return d;
  }
  return null;
}

/// Windows 업데이트 기록 (실패했을 때 다음 실행에서 알려 주려고 남긴다)
File windowsUpdateLog(String tmpDir) => File('$tmpDir\\update.log');

/// 지난 업데이트 기록. 파일 바꾸기가 실패했으면 그 기록, 아니면 null
Future<String?> lastUpdateFailure() async {
  if (!Platform.isWindows) return null;
  try {
    final log = windowsUpdateLog('${(await getTemporaryDirectory()).path}\\updates');
    if (!log.existsSync()) return null;
    final text = utf8.decode(log.readAsBytesSync(), allowMalformed: true); // robocopy 출력은 코드 페이지 949
    return text.contains('copy ok') ? null : log.path;
  } catch (_) {
    return null;
  }
}

/// Windows: 앱이 닫히길 기다렸다가 새 파일로 바꾸고 다시 실행하는 배치 파일.
/// 경로는 환경변수 TL_SRC(새 파일), TL_DST(앱 폴더), TL_LOG(기록)로 받는다. 내용은 ASCII만 쓴다.
String windowsUpdateScript(int appPid) => '''
@echo off
echo update start> "%TL_LOG%"
set /a n=0
:wait
tasklist /FI "PID eq $appPid" /NH 2>nul | find " $appPid " >nul
if errorlevel 1 goto copy
set /a n+=1
if %n% geq 60 goto copy
ping -n 2 127.0.0.1 >nul
goto wait
:copy
ping -n 2 127.0.0.1 >nul
robocopy "%TL_SRC%" "%TL_DST%" /E /IS /IT /R:10 /W:1 /NP /NFL /NDL /NJH >> "%TL_LOG%"
if errorlevel 8 (echo copy failed>> "%TL_LOG%") else (echo copy ok>> "%TL_LOG%")
start "" "%TL_DST%\\taxlaw_app.exe"
''';
