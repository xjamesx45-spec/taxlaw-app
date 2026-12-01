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

  test('Windows 교체 스크립트: 따옴표가 든 경로도 안전하게', () {
    final s = windowsUpdateScript(1234, r"C:\tmp\new", r"C:\Users\it's me\실무 법규집");
    expect(s, contains('Wait-Process -Id 1234'));
    expect(s, contains(r"'C:\Users\it''s me\실무 법규집'"));
    expect(s, contains("Join-Path 'C:\\tmp\\new' '*'"));
    expect(s, contains('taxlaw_app.exe'));
  });
}
