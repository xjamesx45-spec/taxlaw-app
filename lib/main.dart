import 'package:material_ui/material_ui.dart';

import 'repository.dart';
import 'screens/wide_home_screen.dart';
import 'settings.dart';

Future<void> main() async {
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
