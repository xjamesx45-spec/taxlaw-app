import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 글자 크기 등 사용자 설정
class Settings {
  Settings._();
  static final instance = Settings._();

  final fontSize = ValueNotifier<double>(16);

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    fontSize.value = p.getDouble('fontSize') ?? 16;
  }

  Future<void> changeFontSize(double delta) async {
    fontSize.value = (fontSize.value + delta).clamp(12, 28);
    final p = await SharedPreferences.getInstance();
    await p.setDouble('fontSize', fontSize.value);
  }
}

String formatDate(String yyyymmdd) {
  if (yyyymmdd.length != 8) return yyyymmdd;
  return '${yyyymmdd.substring(0, 4)}.${yyyymmdd.substring(4, 6)}.${yyyymmdd.substring(6)}';
}
