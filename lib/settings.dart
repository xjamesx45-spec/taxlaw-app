import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 글자 크기 등 사용자 설정
class Settings {
  Settings._();
  static final instance = Settings._();

  static const defaultFontSize = 16.0;
  final fontSize = ValueNotifier<double>(defaultFontSize);

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    fontSize.value = p.getDouble('fontSize') ?? defaultFontSize;
  }

  Future<void> changeFontSize(double delta) => setFontSize(fontSize.value + delta);

  /// 글자 크기를 바꾸고 저장한다 (12~28)
  Future<void> setFontSize(double size) async {
    fontSize.value = size.clamp(12, 28).toDouble();
    final p = await SharedPreferences.getInstance();
    await p.setDouble('fontSize', fontSize.value);
  }

  Future<void> resetFontSize() => setFontSize(defaultFontSize);
}

String formatDate(String yyyymmdd) {
  if (yyyymmdd.length != 8) return yyyymmdd;
  return '${yyyymmdd.substring(0, 4)}.${yyyymmdd.substring(4, 6)}.${yyyymmdd.substring(6)}';
}
