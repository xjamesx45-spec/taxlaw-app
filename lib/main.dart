import 'package:material_ui/material_ui.dart';

import 'repository.dart';
import 'screens/wide_home_screen.dart';
import 'settings.dart';
import 'updater.dart';

Future<void> main(List<String> args) async {
  // Windows 앱 안 업데이트: 새 버전이 "설치 모드"로 실행된 경우 화면 없이 파일만 옮기고 끝난다
  if (await runWindowsInstallerIfRequested(args)) return;
  WidgetsFlutterBinding.ensureInitialized();
  await Settings.instance.load();
  await LawRepository.instance.init();
  runApp(const TaxLawApp());
}

class TaxLawApp extends StatelessWidget {
  const TaxLawApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2B4C7E);
    return MaterialApp(
      title: '실무 법규집',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: seed)),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark),
      ),
      home: const AppShell(),
    );
  }
}
