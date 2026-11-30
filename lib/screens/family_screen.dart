import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'article_list_screen.dart';
import 'home_screen.dart';

/// 세법 → 법인세법 / 소득세법 / 부가가치세법 / 상증세법
class FamilyScreen extends StatelessWidget {
  final Group group;
  const FamilyScreen({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(group.name)),
      body: ListView(
        children: [
          for (final law in group.laws)
            ListTile(
              title: Text(law.name, style: const TextStyle(fontSize: 18)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => KindScreen(family: law))),
            ),
        ],
      ),
    );
  }
}

/// 법인세법 → 법 / 시행령 / 시행규칙
class KindScreen extends StatelessWidget {
  final LawFamily family;
  const KindScreen({super.key, required this.family});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(family.name)),
      body: ListView(
        children: [
          for (final d in family.docs)
            // 회계감사기준: "감사기준서 200" + 기준서 제목
            if (d.title.isNotEmpty)
              ListTile(
                title: Text(d.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(d.title),
                enabled: d.file.isNotEmpty,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(articleListRoute(d)),
              )
            else
            ListTile(
              title: Text(d.kind, style: const TextStyle(fontSize: 18)),
              subtitle: Text('${d.name}\n${docSubtitle(d)}'),
              isThreeLine: true,
              enabled: d.file.isNotEmpty,
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context)
                  .push(articleListRoute(d)),
            ),
        ],
      ),
    );
  }
}
