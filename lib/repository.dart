import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'config.dart';
import 'models.dart';
import 'search.dart';

/// 법령 데이터 보관소.
/// 1) 폰에 받아둔 최신 데이터 → 2) 앱에 들어 있는 데이터 순서로 읽는다.
/// 업데이트는 catalog.json(수 KB)만 먼저 받아 버전이 바뀐 법령만 내려받는다.
class LawRepository {
  LawRepository._();
  static final instance = LawRepository._();

  late Directory _dir;
  late Catalog catalog;
  final _docs = <String, LawDoc>{};
  Future<SearchIndex>? _index;

  /// 전체 법령 검색 색인 (처음 한 번만 만든다. 법령이 업데이트되면 다시 만든다)
  Future<SearchIndex> searchIndex() => _index ??= () async {
        final docs = <LawDoc>[];
        for (final m in catalog.allDocs) {
          final d = await loadDoc(m.id);
          if (d != null) docs.add(d);
        }
        return SearchIndex(docs);
      }();

  Future<void> init() async {
    final base = await getApplicationSupportDirectory();
    _dir = Directory('${base.path}/lawdata');
    await _dir.create(recursive: true);
    catalog = await _loadLocalCatalog();
  }

  /// 위젯 테스트용: 앱 저장소 대신 임시 폴더와 주어진 목록을 쓴다.
  void initForTest(Directory dir, Catalog value) {
    _dir = dir;
    catalog = value;
  }

  /// 위젯 테스트용: 검색 색인을 다음에 다시 만들게 한다.
  void resetSearchIndexForTest() => _index = null;

  File _cacheFile(String name) => File('${_dir.path}/$name');

  Future<Catalog> _bundledCatalog() async =>
      Catalog.fromJson(jsonDecode(await rootBundle.loadString('assets/data/catalog.json')));

  Future<Catalog> _loadLocalCatalog() async {
    final cached = _cacheFile('catalog.json');
    if (await cached.exists()) {
      try {
        // 예전에 받아 둔 목록 + 앱에 새로 들어온 묶음
        return Catalog.fromJson(jsonDecode(await cached.readAsString()))
            .withGroupsFrom(await _bundledCatalog());
      } catch (_) {
        // 손상된 캐시는 무시하고 기본 데이터 사용
      }
    }
    return Catalog.fromJson(jsonDecode(await rootBundle.loadString('assets/data/catalog.json')));
  }

  /// 문서 본문을 읽는다. 데이터가 없으면 null.
  Future<LawDoc?> loadDoc(String id) async {
    final hit = _docs[id];
    if (hit != null) return hit;
    final meta = catalog.docById(id);
    if (meta == null || meta.file.isEmpty) return null;

    String? raw;
    final cached = _cacheFile(meta.file);
    if (await cached.exists()) {
      raw = await cached.readAsString();
    } else {
      try {
        raw = await rootBundle.loadString('assets/data/${meta.file}');
      } catch (_) {
        return null;
      }
    }
    final doc = LawDoc.fromJson(jsonDecode(raw));
    _docs[id] = doc;
    return doc;
  }

  /// 서버에서 개정된 법령만 받아온다. 받은 법령 이름 목록을 돌려준다.
  /// 주소가 설정되지 않았으면 null.
  Future<List<String>?> checkForUpdates() async {
    if (remoteDataBaseUrl.isEmpty) return null;
    final res = await http
        .get(Uri.parse('$remoteDataBaseUrl/catalog.json'))
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('목록을 받지 못했습니다 (HTTP ${res.statusCode})');
    }
    final remoteText = utf8.decode(res.bodyBytes);
    final remote = Catalog.fromJson(jsonDecode(remoteText));

    final updated = <String>[];
    for (final doc in remote.allDocs) {
      if (doc.file.isEmpty) continue;
      final local = catalog.docById(doc.id);
      final hasFile = await _cacheFile(doc.file).exists() ||
          (local != null && local.version == doc.version && local.file == doc.file);
      if (local != null && local.version == doc.version && hasFile) continue;

      final r = await http
          .get(Uri.parse('$remoteDataBaseUrl/${doc.file}'))
          .timeout(const Duration(seconds: 60));
      if (r.statusCode != 200) continue;
      final text = utf8.decode(r.bodyBytes);
      LawDoc.fromJson(jsonDecode(text)); // 깨진 파일은 저장하지 않도록 먼저 읽어본다
      await _cacheFile(doc.file).writeAsString(text);
      _docs.remove(doc.id);
      updated.add(doc.name);
    }

    await _cacheFile('catalog.json').writeAsString(remoteText);
    // 서버 목록에 아직 없는 묶음(앱에만 든 것)은 그대로 둔다
    catalog = remote.withGroupsFrom(catalog);
    if (updated.isNotEmpty) _index = null;
    return updated;
  }
}
