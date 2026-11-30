import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'models.dart';

/// AI(Gemini)가 질문을 법령 용어 검색어로 바꾼 결과.
class AiSuggestion {
  final List<String> keywords;

  /// AI가 짐작한 조문 ("법인세법 시행령 제44조"). 앱에 실제로 있는지는 따로 확인한다.
  final List<String> articles;

  AiSuggestion(this.keywords, this.articles);
}

class AiSearchException implements Exception {
  final String message;
  AiSearchException(this.message);
  @override
  String toString() => message;
}

Future<AiSuggestion> askAi(String question) async {
  if (aiSearchUrl.isEmpty) {
    throw AiSearchException('AI 검색이 아직 설정되지 않았습니다.\n일반 검색을 이용해 주세요.');
  }
  http.Response res;
  try {
    res = await http
        .post(
          Uri.parse(aiSearchUrl),
          headers: {'content-type': 'application/json', 'x-app-token': aiSearchToken},
          body: jsonEncode({'q': question}),
        )
        .timeout(const Duration(seconds: 25));
  } on TimeoutException {
    throw AiSearchException('AI 응답이 너무 늦습니다. 잠시 후 다시 시도해 주세요.');
  } catch (_) {
    throw AiSearchException('AI 검색을 사용할 수 없습니다.\n인터넷 연결을 확인해 주세요.');
  }
  if (res.statusCode == 429) {
    throw AiSearchException('AI 검색 사용 한도를 넘었습니다.\n잠시 후(또는 내일) 다시 시도하거나 일반 검색을 이용해 주세요.');
  }
  if (res.statusCode != 200) {
    throw AiSearchException('AI 검색을 사용할 수 없습니다. (오류 ${res.statusCode})');
  }
  try {
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    List<String> strs(dynamic v) =>
        [for (final x in (v as List? ?? [])) if (x is String && x.trim().isNotEmpty) x.trim()];
    final s = AiSuggestion(strs(j['keywords']), strs(j['articles']));
    if (s.keywords.isEmpty && s.articles.isEmpty) {
      throw AiSearchException('AI가 검색어를 찾지 못했습니다. 다르게 질문해 보세요.');
    }
    return s;
  } on AiSearchException {
    rethrow;
  } catch (_) {
    throw AiSearchException('AI 응답을 이해하지 못했습니다. 다시 시도해 주세요.');
  }
}

/// "법인세법 시행령 제44조의2" → (문서 id, 조문 키). 앱에 없는 법령이면 null.
(String, String)? resolveArticleName(String s, Catalog catalog) {
  final m = RegExp(r'^\s*(.+?)\s*제\s*(\d+)\s*조(?:\s*의\s*(\d+))?').firstMatch(s);
  if (m == null) return null;
  final doc = catalog.docByName(m.group(1)!.replaceAll(RegExp(r'[「」]'), ''));
  if (doc == null) return null;
  return (doc.id, articleKey(int.parse(m.group(2)!), int.tryParse(m.group(3) ?? '') ?? 0));
}
