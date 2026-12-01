// 앱에서 쓰는 데이터 구조.
// 수집 스크립트(tool/collect.dart)가 법제처 API 응답을 이 형식으로 바꿔 저장한다.

const kindOrder = ['법', '시행령', '시행규칙', '규정', '시행세칙'];

/// 한국거래소 규정(상장규정·공시규정)과 그 시행세칙의 kind
const krxRuleKind = '규정';
const krxDetailKind = '시행세칙';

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

  /// [other]에만 있는 묶음(예: 앱에 새로 들어왔지만 서버 목록에는 아직 없는 회계기준)을 덧붙인다.
  Catalog withGroupsFrom(Catalog other) {
    final ids = {for (final g in groups) g.id};
    final extra = other.groups.where((g) => !ids.contains(g.id)).toList();
    return extra.isEmpty ? this : Catalog(updatedAt: updatedAt, groups: [...groups, ...extra]);
  }

  /// 모든 문서 (자본시장법처럼 두 묶음에 함께 든 문서는 한 번만)
  Iterable<DocMeta> get allDocs sync* {
    final seen = <String>{};
    for (final g in groups) {
      for (final l in g.laws) {
        for (final d in l.docs) {
          if (seen.add(d.id)) yield d;
        }
      }
    }
  }

  /// 모든 법령군 (두 묶음에 함께 든 법령군은 한 번만)
  List<LawFamily> get allFamilies {
    final seen = <String>{};
    return [
      for (final g in groups)
        for (final l in g.laws)
          if (seen.add(l.id)) l
    ];
  }

  LawFamily? familyById(String id) {
    for (final l in allFamilies) {
      if (l.id == id) return l;
    }
    return null;
  }

  Group? groupById(String id) {
    for (final g in groups) {
      if (g.id == id) return g;
    }
    return null;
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

  /// 거래소 규정: 근거 법률의 법령군 id ("capital" = 자본시장법). 규정 속 "법", "영"이 가리키는 곳
  final String baseLaw;

  LawFamily({required this.id, required this.name, required this.docs, this.baseLaw = ''});

  factory LawFamily.fromJson(Map<String, dynamic> j, String groupId) {
    final id = j['id'] as String;
    final docs = [for (final d in (j['docs'] as List? ?? [])) DocMeta.fromJson(d, id, group: groupId)];
    // 법 → 시행령 → 시행규칙 순. 같은 kind(감사기준서 등)는 파일에 적힌 순서를 지킨다 (Dart sort는 안정 정렬이 아님)
    final order = {for (var i = 0; i < docs.length; i++) docs[i]: i};
    docs.sort((a, b) {
      final c = kindOrder.indexOf(a.kind).compareTo(kindOrder.indexOf(b.kind));
      return c != 0 ? c : order[a]!.compareTo(order[b]!);
    });
    return LawFamily(id: id, name: j['name'] as String, docs: docs, baseLaw: (j['baseLaw'] ?? '') as String);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (baseLaw.isNotEmpty) 'baseLaw': baseLaw,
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
  final String title; // 회계감사기준: 기준서 제목 (name은 "감사기준서 200")
  final String group; // 처음 나오는 묶음 id (tax, audit, accounting, kospi, kosdaq)

  DocMeta({
    this.group = '',
    required this.id,
    required this.name,
    required this.kind,
    required this.family,
    required this.file,
    required this.version,
    required this.effectiveDate,
    required this.sample,
    this.title = '',
  });

  factory DocMeta.fromJson(Map<String, dynamic> j, String family, {String group = ''}) => DocMeta(
        group: group,
        id: j['id'] as String,
        name: j['name'] as String,
        kind: j['kind'] as String,
        family: family,
        file: (j['file'] ?? '') as String,
        version: (j['version'] ?? '') as String,
        effectiveDate: (j['effectiveDate'] ?? '') as String,
        sample: (j['sample'] ?? false) as bool,
        title: (j['title'] ?? '') as String,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind,
        'file': file,
        'version': version,
        'effectiveDate': effectiveDate,
        if (sample) 'sample': true,
        if (title.isNotEmpty) 'title': title,
      };
}

/// 회계감사기준(감사기준서) 문서의 kind
const ksaKind = '감사기준서';

/// 회계기준(K-IFRS, 일반기업회계기준, 각 개념체계) 문서의 kind
const kasbKind = '회계기준서';

/// 한 법령 문서(예: 법인세법 시행령)의 본문
class LawDoc {
  final String id;
  final String name;
  final String kind;
  final String effectiveDate;
  final String promulgationDate;
  final String title; // 회계감사기준: 기준서 제목
  final String source; // 출처 표시 (회계감사기준)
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
    this.title = '',
    this.source = '',
  })  : articles = units.whereType<Article>().toList(),
        _index = {} {
    for (var i = 0; i < articles.length; i++) {
      _index[articles[i].key] = i;
      for (final k in articles[i].keys) {
        _index.putIfAbsent(k, () => i);
      }
    }
  }

  factory LawDoc.fromJson(Map<String, dynamic> j) => LawDoc(
        id: j['id'] as String,
        name: j['name'] as String,
        kind: j['kind'] as String,
        effectiveDate: (j['effectiveDate'] ?? '') as String,
        promulgationDate: (j['promulgationDate'] ?? '') as String,
        title: (j['title'] ?? '') as String,
        source: (j['source'] ?? '') as String,
        units: [
          for (final u in (j['units'] as List? ?? []))
            if (u['type'] == 'heading') Heading(u['text'] as String) else Article.fromJson(u),
        ],
      );

  bool get isKsa => kind == ksaKind;
  bool get isKasb => kind == kasbKind;

  /// 문단 번호로 된 기준서(회계감사기준·회계기준). 조문 대신 소제목·문단 단위로 보여 준다
  bool get isStandard => isKsa || isKasb;

  /// 조문 키("19", "19-2")로 위치를 찾는다. 회계감사기준은 문단 키("p15", "pA21")·보론 키("app1")도 된다.
  /// 빈 키는 첫 조문. 없으면 -1.
  int indexOfKey(String key) => key.isEmpty ? (articles.isEmpty ? -1 : 0) : _index[key] ?? -1;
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

  /// 회계감사기준: 목록에 보일 이름("문단 1-2", "보론 1")과 위치 키("s3"), 문단 키("p15", "pA21") 등
  final String? customLabel;
  final String? customKey;
  final List<String> keys;

  Article({
    required this.no,
    required this.branch,
    required this.title,
    required this.body,
    required this.paragraphs,
    this.customLabel,
    this.customKey,
    this.keys = const [],
  });

  factory Article.fromJson(Map<String, dynamic> j) => Article(
        no: (j['no'] ?? 0) as int,
        branch: (j['branch'] ?? 0) as int,
        title: (j['title'] ?? '') as String,
        body: (j['body'] ?? '') as String,
        paragraphs: [for (final p in (j['paragraphs'] as List? ?? [])) Paragraph.fromJson(p)],
        customLabel: j['label'] as String?,
        customKey: j['key'] as String?,
        keys: [for (final k in (j['keys'] as List? ?? [])) k as String],
      );

  String get key => customKey ?? articleKey(no, branch);
  String get label => customLabel ?? (branch > 0 ? '제$no조의$branch' : '제$no조');
  String get heading {
    if (customLabel != null) {
      if (title.isEmpty) return label;
      return label.isEmpty ? title : '$title ($label)';
    }
    return title.isEmpty ? label : '$label($title)';
  }

  /// 회계감사기준 문단 id("15", "A21")가 있는 항의 순번(Paragraph.n). 없으면 null
  int? paragraphOrdinal(String id) {
    for (final p in paragraphs) {
      if (p.id == id) return p.n;
    }
    return null;
  }
}

String articleKey(int no, int branch) => branch > 0 ? '$no-$branch' : '$no';

class Paragraph {
  final int? n; // ① → 1. 번호 없는 항이면 null
  final String text;
  final List<Item> items;
  final String? id; // 회계감사기준 문단 번호 ("15", "A21")

  Paragraph({required this.n, required this.text, required this.items, this.id});

  factory Paragraph.fromJson(Map<String, dynamic> j) => Paragraph(
        n: j['n'] as int?,
        text: (j['text'] ?? '') as String,
        items: [for (final i in (j['items'] as List? ?? [])) Item.fromJson(i)],
        id: j['id'] as String?,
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
