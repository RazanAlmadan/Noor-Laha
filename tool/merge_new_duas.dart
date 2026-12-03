// tool/merge_new_duas.dart
// Appends new dua entries (tool/out/new_duas.json) to assets/data/duas.json.
// Writes tool/out/duas_merged2.json; the app asset is never touched.
import 'dart:convert';
import 'dart:io';

const String kDuas = 'assets/data/duas.json';
const String kNew = 'tool/out/new_duas.json';
const String kOut = 'tool/out/duas_merged2.json';

void main() {
  final Map<String, dynamic> data =
  jsonDecode(File(kDuas).readAsStringSync()) as Map<String, dynamic>;
  final List<dynamic> duas = data['duas'] as List<dynamic>;
  final Set<String> ids =
  duas.map((dynamic d) => (d as Map<String, dynamic>)['id'] as String).toSet();

  final List<dynamic> added =
  jsonDecode(File(kNew).readAsStringSync()) as List<dynamic>;
  int count = 0;
  for (final dynamic d in added) {
    final Map<String, dynamic> dua = d as Map<String, dynamic>;
    if (ids.contains(dua['id'])) {
      print('skip (exists): ${dua['id']}');
      continue;
    }
    duas.add(dua);
    count++;
    print('added: ${dua['id']} (${(dua['lines'] as List<dynamic>).length} lines)');
  }

  // Record where the text came from; the credits screen will read this map.
  final Map<String, dynamic> sources =
      (data['sources'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  sources['wikishia-text'] = <String, dynamic>{
    'name': 'ويكي شيعة (صفحات النص)',
    'url': 'https://ar.wikishia.net',
    'license': 'غير معلن؛ النص قديم (أدعية مأثورة)',
    'fetchedAt': DateTime.now().toUtc().toIso8601String(),
    'changes': 'حُذف التطويل وعلامات الحواشي، وقُسّم النص إلى أسطر',
  };
  data['sources'] = sources;

  File(kOut).writeAsStringSync(jsonEncode(data));
  print('Added $count duas. Wrote $kOut');
}