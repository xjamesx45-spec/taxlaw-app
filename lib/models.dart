// 앱에서 쓰는 데이터 구조.
// 수집 스크립트(tool/collect.dart)가 법제처 API 응답을 이 형식으로 바꿔 저장한다.

const kindOrder = ['법', '시행령', '시행규칙'];

/// 전체 목록: 분류(세법 등) → 법령군(법인세법 등) → 문서(법/시행령/시행규칙)
class Catalog {
  final String updatedAt;
  final List<Group> groups;

  Catalog({required this.updatedAt, required this.groups});

  factory Catalog.fromJson(Map<String, dynamic> j) => Catalog(
        updatedAt: (j['updatedAt'] ?? '') as String,
        groups: [for (final g in (j['groups'] as List? ?? [])) Group.fromJson(g)],
      );

  Map<String, dynamic> toJson() => {
        'updatedAt': updatedAt,
        'groups': [for (final g in groups) g.toJson()],
      };

  Iterable<DocMeta> get allDocs sync* {
    for (final g in groups) {
      for (final l in g.laws) {
        yield* l.docs;
      }
    }
  }

  DocMeta? docById(String id) {
    for (final d in allDocs) {
      if (d.id == id) return d;
    }
    return null;
  }

  /// 「소득세법 시행령」 같은 법령명으로 문서를 찾는다 (띄어쓰기 무시).
  DocMeta? docByName(String name) {
    final key = name.replaceAll(RegExp(r'\s'), '');
    for (final d in allDocs) {
      if (d.name.replaceAll(RegExp(r'\s'), '') == key) return d;
    }
    return null;
  }

  LawFamily? familyOf(DocMeta doc) {
    for (final g in groups) {
      for (final l in g.laws) {
        if (l.id == doc.family) return l;
      }
    }
    return null;
  }
}

class Group {
  final String id;
  final String name;
  final List<LawFamily> laws;

  Group({required this.id, required this.name, required this.laws});

  factory Group.fromJson(Map<String, dynamic> j) => Group(
        id: j['id'] as String,
        name: j['name'] as String,
        laws: [for (final l in (j['laws'] as List? ?? [])) LawFamily.fromJson(l, j['id'] as String)],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'laws': [for (final l in laws) l.toJson()],
      };
}

class LawFamily {
  final String id;
  final String name;
  final List<DocMeta> docs;

  LawFamily({required this.id, required this.name, required this.docs});

  factory LawFamily.fromJson(Map<String, dynamic> j, String groupId) {
    final id = j['id'] as String;
    final docs = [for (final d in (j['docs'] as List? ?? [])) DocMeta.fromJson(d, id)];
    docs.sort((a, b) => kindOrder.indexOf(a.kind).compareTo(kindOrder.indexOf(b.kind)));
    return LawFamily(id: id, name: j['name'] as String, docs: docs);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'docs': [for (final d in docs) d.toJson()],
      };

  DocMeta? docOfKind(String kind) {
    for (final d in docs) {
      if (d.kind == kind) return d;
    }
    return null;
  }
}

class DocMeta {
  final String id;
  final String name;
  final String kind; // 법 / 시행령 / 시행규칙
  final String family;
  final String file; // 비어 있으면 아직 데이터 없음
  final String version; // 법령일련번호(MST). 바뀌면 개정된 것
  final String effectiveDate; // 시행일자 yyyymmdd
  final bool sample;

  DocMeta({
    required this.id,
    required this.name,
    required this.kind,
    required this.family,
    required this.file,
    required this.version,
    required this.effectiveDate,
    required this.sample,
  });

  factory DocMeta.fromJson(Map<String, dynamic> j, String family) => DocMeta(
        id: j['id'] as String,
        name: j['name'] as String,
        kind: j['kind'] as String,
        family: family,
        file: (j['file'] ?? '') as String,
        version: (j['version'] ?? '') as String,
        effectiveDate: (j['effectiveDate'] ?? '') as String,
        sample: (j['sample'] ?? false) as bool,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind,
        'file': file,
        'version': version,
        'effectiveDate': effectiveDate,
        if (sample) 'sample': true,
      };
}

/// 한 법령 문서(예: 법인세법 시행령)의 본문
class LawDoc {
  final String id;
  final String name;
  final String kind;
  final String effectiveDate;
  final String promulgationDate;
  final List<Object> units; // Heading 또는 Article
  final List<Article> articles;
  final Map<String, int> _index;

  LawDoc({
    required this.id,
    required this.name,
    required this.kind,
    required this.effectiveDate,
    required this.promulgationDate,
    required this.units,
  })  : articles = units.whereType<Article>().toList(),
        _index = {} {
    for (var i = 0; i < articles.length; i++) {
      _index[articles[i].key] = i;
    }
  }

  factory LawDoc.fromJson(Map<String, dynamic> j) => LawDoc(
        id: j['id'] as String,
        name: j['name'] as String,
        kind: j['kind'] as String,
        effectiveDate: (j['effectiveDate'] ?? '') as String,
        promulgationDate: (j['promulgationDate'] ?? '') as String,
        units: [
          for (final u in (j['units'] as List? ?? []))
            if (u['type'] == 'heading') Heading(u['text'] as String) else Article.fromJson(u),
        ],
      );

  /// 조문 키("19", "19-2")로 위치를 찾는다. 없으면 -1.
  int indexOfKey(String key) => _index[key] ?? -1;
}

class Heading {
  final String text;
  Heading(this.text);
}

class Article {
  final int no;
  final int branch; // 제19조의2 → 2
  final String title;
  final String body; // 항이 없는 조문의 본문, 또는 "다음 각 호와 같다" 같은 머리말
  final List<Paragraph> paragraphs;

  Article({
    required this.no,
    required this.branch,
    required this.title,
    required this.body,
    required this.paragraphs,
  });

  factory Article.fromJson(Map<String, dynamic> j) => Article(
        no: j['no'] as int,
        branch: (j['branch'] ?? 0) as int,
        title: (j['title'] ?? '') as String,
        body: (j['body'] ?? '') as String,
        paragraphs: [for (final p in (j['paragraphs'] as List? ?? [])) Paragraph.fromJson(p)],
      );

  String get key => articleKey(no, branch);
  String get label => branch > 0 ? '제$no조의$branch' : '제$no조';
  String get heading => title.isEmpty ? label : '$label($title)';
}

String articleKey(int no, int branch) => branch > 0 ? '$no-$branch' : '$no';

class Paragraph {
  final int? n; // ① → 1. 번호 없는 항이면 null
  final String text;
  final List<Item> items;

  Paragraph({required this.n, required this.text, required this.items});

  factory Paragraph.fromJson(Map<String, dynamic> j) => Paragraph(
        n: j['n'] as int?,
        text: (j['text'] ?? '') as String,
        items: [for (final i in (j['items'] as List? ?? [])) Item.fromJson(i)],
      );
}

class Item {
  final String n; // "1", "1의2"
  final String text;
  final List<SubItem> subs;

  Item({required this.n, required this.text, required this.subs});

  factory Item.fromJson(Map<String, dynamic> j) => Item(
        n: (j['n'] ?? '') as String,
        text: (j['text'] ?? '') as String,
        subs: [for (final s in (j['subs'] as List? ?? [])) SubItem.fromJson(s)],
      );
}

class SubItem {
  final String n; // "가"
  final String text;

  SubItem({required this.n, required this.text});

  factory SubItem.fromJson(Map<String, dynamic> j) =>
      SubItem(n: (j['n'] ?? '') as String, text: (j['text'] ?? '') as String);
}
