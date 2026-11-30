// 한글(HWP 5.0) 문서를 문단 목록으로 읽는다. 회계기준 수집기(collect_kasb.dart)에서 쓴다.
//
// HWP 5.0 = OLE 복합 문서. BodyText/Section0, Section1 … 스트림에 (보통 압축된) 레코드가 들어 있고,
// 문단 글자는 PARA_TEXT 레코드(UTF-16)에 있다. 표는 칸마다 문단 목록이 이어진다.
// 각주·미주·머리말·꼬리말 안의 문단은 본문이 아니므로 뺀다.
import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

/// 문서 속 문단 하나
class HwpPara {
  final String text;
  final int styleId; // 문단 스타일 번호 (DocInfo의 스타일 목록 순서)
  final String styleName;
  final bool table; // 표의 한 행 (칸은 " | "로 구분)
  const HwpPara(this.text, this.styleId, this.styleName, {this.table = false});

  @override
  String toString() => '[$styleName${table ? ' 표' : ''}] $text';
}

class HwpException implements Exception {
  final String message;
  HwpException(this.message);
  @override
  String toString() => message;
}

// ── OLE 복합 문서(CFB) ──

class _Cfb {
  final ByteData _d;
  final Uint8List bytes;
  late final int _sectorSize, _miniSectorSize, _miniCutoff;
  late final List<int> _fat, _miniFat;
  late final List<_Entry> entries;
  late final Uint8List _miniStream;

  _Cfb(this.bytes) : _d = ByteData.sublistView(bytes) {
    if (bytes.length < 512 || _d.getUint32(0, Endian.little) != 0xE011CFD0) {
      throw HwpException('HWP(OLE) 파일이 아닙니다');
    }
    _sectorSize = 1 << _d.getUint16(30, Endian.little);
    _miniSectorSize = 1 << _d.getUint16(32, Endian.little);
    final dirStart = _d.getUint32(48, Endian.little);
    _miniCutoff = _d.getUint32(56, Endian.little);
    final miniFatStart = _d.getUint32(60, Endian.little);
    var difatStart = _d.getUint32(68, Endian.little);
    final difatCount = _d.getUint32(72, Endian.little);

    // FAT 섹터 목록 (헤더의 109개 + DIFAT 섹터)
    final fatSectors = <int>[];
    for (var i = 0; i < 109; i++) {
      final s = _d.getUint32(76 + i * 4, Endian.little);
      if (s < 0xFFFFFFFA) fatSectors.add(s);
    }
    for (var n = 0; n < difatCount && difatStart < 0xFFFFFFFA; n++) {
      final off = _off(difatStart);
      final per = _sectorSize ~/ 4 - 1;
      for (var i = 0; i < per; i++) {
        final s = _d.getUint32(off + i * 4, Endian.little);
        if (s < 0xFFFFFFFA) fatSectors.add(s);
      }
      difatStart = _d.getUint32(off + per * 4, Endian.little);
    }
    _fat = [
      for (final s in fatSectors)
        for (var i = 0; i < _sectorSize ~/ 4; i++) _d.getUint32(_off(s) + i * 4, Endian.little)
    ];

    final dir = _chain(dirStart, _fat, null);
    entries = [
      for (var i = 0; i + 128 <= dir.length; i += 128) _Entry.parse(ByteData.sublistView(dir, i, i + 128))
    ];
    final mf = miniFatStart < 0xFFFFFFFA ? _chain(miniFatStart, _fat, null) : Uint8List(0);
    final mfd = ByteData.sublistView(mf);
    _miniFat = [for (var i = 0; i + 4 <= mf.length; i += 4) mfd.getUint32(i, Endian.little)];
    final root = entries.first;
    _miniStream = root.start < 0xFFFFFFFA ? _chain(root.start, _fat, root.size) : Uint8List(0);
  }

  int _off(int sector) => (sector + 1) * _sectorSize;

  Uint8List _chain(int start, List<int> fat, int? size, {bool mini = false}) {
    final out = BytesBuilder(copy: false);
    final unit = mini ? _miniSectorSize : _sectorSize;
    var s = start;
    var guard = 0;
    while (s < 0xFFFFFFFA && guard++ < 1 << 22) {
      final off = mini ? s * unit : _off(s);
      final end = off + unit;
      final src = mini ? _miniStream : bytes;
      if (end > src.length) break;
      out.add(Uint8List.sublistView(src, off, end));
      if (s >= fat.length) break;
      s = fat[s];
    }
    final all = out.takeBytes();
    return size == null || size >= all.length ? all : Uint8List.sublistView(all, 0, size);
  }

  /// "BodyText/Section0" 같은 경로의 스트림
  Uint8List? stream(String path) {
    var parent = entries.first;
    _Entry? found;
    for (final name in path.split('/')) {
      found = _findChild(parent, name);
      if (found == null) return null;
      parent = found;
    }
    final e = found!;
    final mini = e.size < _miniCutoff;
    return _chain(e.start, mini ? _miniFat : _fat, e.size, mini: mini);
  }

  _Entry? _findChild(_Entry parent, String name) {
    // 자식들은 빨강-검정 트리. 그냥 전부 훑는다
    final seen = <int>{};
    _Entry? walk(int id) {
      if (id >= entries.length || !seen.add(id)) return null;
      final e = entries[id];
      if (e.name == name) return e;
      return walk(e.left) ?? walk(e.right);
    }

    return walk(parent.child);
  }
}

class _Entry {
  final String name;
  final int type, left, right, child, start, size;
  _Entry(this.name, this.type, this.left, this.right, this.child, this.start, this.size);

  factory _Entry.parse(ByteData d) {
    final len = d.getUint16(64, Endian.little);
    final units = <int>[for (var i = 0; i + 1 < len - 1 && i < 64; i += 2) d.getUint16(i, Endian.little)];
    return _Entry(
      String.fromCharCodes(units),
      d.getUint8(66),
      d.getUint32(68, Endian.little),
      d.getUint32(72, Endian.little),
      d.getUint32(76, Endian.little),
      d.getUint32(116, Endian.little),
      d.getUint32(120, Endian.little),
    );
  }
}

// ── HWP 레코드 ──

const _tagBegin = 0x10;
const _tagStyle = _tagBegin + 26; // DocInfo: 스타일
const _tagParaHeader = _tagBegin + 50;
const _tagParaText = _tagBegin + 51;
const _tagCtrlHeader = _tagBegin + 55;
const _tagListHeader = _tagBegin + 56;

class _Rec {
  final int tag, level;
  final Uint8List data;
  _Rec(this.tag, this.level, this.data);
}

List<_Rec> _records(Uint8List b) {
  final d = ByteData.sublistView(b);
  final out = <_Rec>[];
  var i = 0;
  while (i + 4 <= b.length) {
    final h = d.getUint32(i, Endian.little);
    i += 4;
    var size = (h >> 20) & 0xFFF;
    if (size == 0xFFF) {
      if (i + 4 > b.length) break;
      size = d.getUint32(i, Endian.little);
      i += 4;
    }
    if (i + size > b.length) break;
    out.add(_Rec(h & 0x3FF, (h >> 10) & 0x3FF, Uint8List.sublistView(b, i, i + size)));
    i += size;
  }
  return out;
}

Uint8List _inflate(Uint8List b, bool compressed) =>
    compressed ? Uint8List.fromList(ZLibDecoder(raw: true).convert(b)) : b;

/// PARA_TEXT(UTF-16) → 글자. 제어 문자는 탭·줄바꿈·공백만 살리고 나머지는 건너뛴다.
String _paraText(Uint8List data) {
  final d = ByteData.sublistView(data);
  final units = <int>[];
  var i = 0;
  while (i + 2 <= data.length) {
    final c = d.getUint16(i, Endian.little);
    if (c >= 32) {
      units.add(c);
      i += 2;
      continue;
    }
    // 1~23 중 확장·인라인 제어는 8글자(16바이트) 차지
    const ext = {1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23};
    if (ext.contains(c)) {
      if (c == 9) units.add(0x20); // 탭
      i += 16;
      continue;
    }
    if (c == 10) units.add(0x0A);
    if (c == 24 || c == 30 || c == 31) units.add(0x20); // 하이픈·묶음 빈칸·고정폭 빈칸
    i += 2;
  }
  return String.fromCharCodes(units);
}

/// HWP 문서를 문단 목록으로 읽는다.
List<HwpPara> readHwp(List<int> fileBytes) {
  final cfb = _Cfb(fileBytes is Uint8List ? fileBytes : Uint8List.fromList(fileBytes));
  final header = cfb.stream('FileHeader');
  if (header == null || header.length < 40) throw HwpException('HWP 파일 머리가 없습니다');
  final props = ByteData.sublistView(header).getUint32(36, Endian.little);
  if (props & 2 != 0) throw HwpException('암호가 걸린 HWP입니다');
  if (props & 4 != 0) throw HwpException('배포용 HWP는 읽을 수 없습니다');
  final compressed = props & 1 != 0;

  // 스타일 이름 (DocInfo)
  final styleNames = <String>[];
  final docInfo = cfb.stream('DocInfo');
  if (docInfo != null) {
    for (final r in _records(_inflate(docInfo, compressed))) {
      if (r.tag != _tagStyle || r.data.length < 2) continue;
      final d = ByteData.sublistView(r.data);
      final n = d.getUint16(0, Endian.little);
      final units = [for (var i = 0; i < n && 2 + i * 2 + 1 < r.data.length; i++) d.getUint16(2 + i * 2, Endian.little)];
      styleNames.add(String.fromCharCodes(units));
    }
  }

  final out = <HwpPara>[];
  for (var s = 0;; s++) {
    final sec = cfb.stream('BodyText/Section$s');
    if (sec == null) break;
    final recs = _records(_inflate(sec, compressed));

    int? skipAbove; // 이 수준보다 깊은 레코드는 건너뜀 (각주 등)
    // 표: 칸 문단을 모아 행으로
    int? tableLevel;
    var cellRow = 0;
    final rows = <int, List<String>>{};
    final cellText = StringBuffer();
    var styleId = 0;
    var inCell = false;

    void flushCell() {
      if (!inCell) return;
      (rows[cellRow] ??= []).add(cellText.toString().trim());
      cellText.clear();
      inCell = false;
    }

    void flushTable() {
      flushCell();
      for (final r in (rows.keys.toList()..sort())) {
        final cells = rows[r]!;
        if (cells.any((c) => c.isNotEmpty)) {
          out.add(HwpPara(cells.join(' | '), -1, 'table', table: true));
        }
      }
      rows.clear();
      tableLevel = null;
    }

    for (final r in recs) {
      if (skipAbove != null) {
        if (r.level > skipAbove) continue;
        skipAbove = null;
      }
      if (tableLevel != null && r.level <= tableLevel!) flushTable();

      switch (r.tag) {
        case _tagCtrlHeader:
          final id = r.data.length >= 4
              ? String.fromCharCodes(r.data.sublist(0, 4).reversed)
              : '';
          if (const {'fn  ', 'en  ', 'head', 'foot', 'tcmt', 'atno', 'nwno', 'pgnp'}.contains(id)) {
            skipAbove = r.level;
          } else if (id == 'tbl ' && tableLevel == null) {
            tableLevel = r.level;
          }
        case _tagListHeader when tableLevel != null:
          flushCell();
          // 칸 정보: 문단 수(2) + 속성(4) + 열(2) + 행(2)
          final d = ByteData.sublistView(r.data);
          cellRow = r.data.length >= 10 ? d.getUint16(8, Endian.little) : cellRow;
          inCell = true;
        case _tagParaHeader:
          styleId = r.data.length >= 11 ? r.data[10] : 0;
        case _tagParaText:
          final t = _paraText(r.data).replaceAll(RegExp(r'[  ]{2,}'), ' ').trim();
          if (tableLevel != null) {
            if (t.isNotEmpty) {
              if (cellText.isNotEmpty) cellText.write(' ');
              cellText.write(t);
            }
          } else if (t.isNotEmpty) {
            out.add(HwpPara(t, styleId, styleId < styleNames.length ? styleNames[styleId] : '$styleId'));
          }
      }
    }
    if (tableLevel != null) flushTable();
  }
  return out;
}

/// 점검용: 스타일 이름 목록
List<String> hwpStreams(List<int> bytes) =>
    _Cfb(Uint8List.fromList(bytes)).entries.map((e) => e.name).toList();

// utf8 은 디버그 출력에서 쓴다
final hwpUtf8 = utf8;
