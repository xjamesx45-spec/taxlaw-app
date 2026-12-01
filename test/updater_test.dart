import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taxlaw_app/updater.dart';
import 'package:taxlaw_app/version.dart';

/// 앱 안 업데이트: 버전 판단, 릴리스 정보, Windows 파일 교체 준비
void main() {
  test('pubspec 버전과 version.dart가 같다', () {
    final m = RegExp(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)', multiLine: true)
        .firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(m[1], appVersion);
    expect(int.parse(m[2]!), appBuild);
  });

  test('태그 해석', () {
    expect(parseTag('v1.2.0+3'), ('1.2.0', 3));
    expect(parseTag('1.2.0+3'), ('1.2.0', 3));
    expect(parseTag('v1.2.0'), isNull);
  });

  test('릴리스 정보: 파일 주소·크기, 새 버전 판단', () {
    Map<String, dynamic> rel(String tag) => jsonDecode(jsonEncode({
          'tag_name': tag,
          'body': '회계기준 추가\n앱 안 업데이트',
          'assets': [
            {'name': androidAssetName, 'browser_download_url': 'https://x/a.apk', 'size': 2000},
            {'name': windowsAssetName, 'browser_download_url': 'https://x/w.zip', 'size': 3000},
          ],
        })) as Map<String, dynamic>;
    final newer = releaseFromJson(rel('v9.0.0+${appBuild + 1}'))!;
    expect(newer.isNewer, isTrue);
    expect(newer.apkUrl, 'https://x/a.apk');
    expect(newer.windowsUrl, 'https://x/w.zip');
    expect(newer.notes, startsWith('회계기준 추가'));
    expect(newer.url, Platform.isWindows ? 'https://x/w.zip' : isNotNull);
    expect(releaseFromJson(rel('v$appVersion+$appBuild'))!.isNewer, isFalse);
    expect(releaseFromJson(rel('latest')), isNull);
  });

  test('Windows: zip을 풀어 taxlaw_app.exe가 든 폴더를 찾는다 (한글 폴더 포함)', () {
    final tmp = Directory.systemTemp.createTempSync('upd');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final a = Archive()
      ..addFile(ArchiveFile.bytes('실무 법규집/taxlaw_app.exe', utf8.encode('exe')))
      ..addFile(ArchiveFile.bytes('실무 법규집/data/app.so', utf8.encode('so')));
    extractZip(ZipEncoder().encode(a), '${tmp.path}${Platform.pathSeparator}out');
    final app = findAppFolder(Directory('${tmp.path}${Platform.pathSeparator}out'))!;
    expect(app.path, endsWith('실무 법규집'));
    expect(File('${app.path}${Platform.pathSeparator}data${Platform.pathSeparator}app.so').existsSync(), isTrue);
  });

  test('Windows 설치 모드: 한글·따옴표 폴더로 복사, 옛 앱이 파일을 쥐고 있으면 풀릴 때까지 기다린다', () async {
    if (!Platform.isWindows) return;
    final tmp = Directory.systemTemp.createTempSync('upd');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final src = Directory('${tmp.path}\\new\\실무 법규집')..createSync(recursive: true);
    final dst = Directory("${tmp.path}\\it's 실무 법규집")..createSync(recursive: true);
    File('${src.path}\\taxlaw_app.exe').writeAsStringSync('v2');
    Directory('${src.path}\\data\\flutter_assets').createSync(recursive: true);
    File('${src.path}\\data\\app.so').writeAsStringSync('new');
    File('${src.path}\\data\\flutter_assets\\a.json').writeAsStringSync('{}');
    File('${dst.path}\\taxlaw_app.exe').writeAsStringSync('v1');
    Directory('${dst.path}\\data').createSync();
    File('${dst.path}\\data\\app.so').writeAsStringSync('old');

    // 옛 앱이 실행 중인 것처럼 파일을 잠가 두었다가 잠시 뒤 푼다
    final lock = File('${dst.path}\\data\\app.so').openSync(mode: FileMode.append)..lockSync();
    Future<void>.delayed(const Duration(milliseconds: 300), () => lock.closeSync());

    final log = File('${tmp.path}\\update.log');
    final ok = await installAppFiles(src.path, dst.path, log: log, wait: const Duration(milliseconds: 100));
    expect(ok, isTrue);
    expect(File('${dst.path}\\taxlaw_app.exe').readAsStringSync(), 'v2');
    expect(File('${dst.path}\\data\\app.so').readAsStringSync(), 'new');
    expect(File('${dst.path}\\data\\flutter_assets\\a.json').existsSync(), isTrue);
    expect(log.readAsStringSync(), contains('copy ok'));
  });

  test('설치 모드 인자가 없으면 평소처럼 앱을 띄운다', () async {
    expect(await runWindowsInstallerIfRequested(const []), isFalse);
    expect(await runWindowsInstallerIfRequested(const ['--log', 'x']), isFalse);
  });
}
