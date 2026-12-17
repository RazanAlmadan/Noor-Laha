// tool/merge_new_duas.dart
// Merges tool/out/new_duas.json (or the file given as the first argument) into
// assets/data/duas.json: new ids are appended, existing wikishia-text entries
// are replaced (mafatih only by mafatih), others are skipped.
// Writes tool/out/duas_merged2.json (or the second argument, inside tool/out/);
// the app asset is never touched.
import 'dart:convert';
import 'dart:io';

const String kDuas = 'assets/data/duas.json';
const String kNew = 'tool/out/new_duas.json';
const String kOut = 'tool/out/duas_merged2.json';

void main(List<String> args) {
  final String input = args.isEmpty ? kNew : args.first;
  final String output = args.length > 1 ? args[1] : kOut;
  final String normalized = output.replaceAll(r'\', '/').toLowerCase();
  if (!normalized.startsWith('tool/out/') || normalized.contains('..')) {
    print('Refused: the output must be inside tool/out/ ($output)');
    exitCode = 64;
    return;
  }
  final Map<String, dynamic> data =
  jsonDecode(File(kDuas).readAsStringSync()) as Map<String, dynamic>;
  final List<dynamic> duas = data['duas'] as List<dynamic>;

  final List<dynamic> incoming =
  jsonDecode(File(input).readAsStringSync()) as List<dynamic>;
  int added = 0;
  int replaced = 0;
  for (final dynamic d in incoming) {
    final Map<String, dynamic> dua = d as Map<String, dynamic>;
    final int lines = (dua['lines'] as List<dynamic>).length;
    final int index = duas.indexWhere(
          (dynamic e) => (e as Map<String, dynamic>)['id'] == dua['id'],
    );

    if (index < 0) {
      duas.add(dua);
      added++;
      print('added: ${dua['id']} ($lines lines)');
      continue;
    }

    // Only wikishia texts may be overwritten, and mafatih by a newer mafatih.
    final Map<String, dynamic> old = duas[index] as Map<String, dynamic>;
    final bool sameMafatih =
        old['source'] == 'mafatih' && dua['source'] == 'mafatih';
    if (old['source'] != 'wikishia-text' && !sameMafatih) {
      print('skip (other source): ${dua['id']}');
      continue;
    }

    duas[index] = dua; // same place in the list
    replaced++;
    print('replaced: ${dua['id']} '
        '(${(old['lines'] as List<dynamic>).length} -> $lines lines)');
  }

  // Record where the text came from; the credits screen will read this map.
  final Map<String, dynamic> sources =
      (data['sources'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  // Only the sources present in the merged file are updated.
  final Set<dynamic> used = incoming
      .map((dynamic d) => (d as Map<String, dynamic>)['source'])
      .toSet();
  if (used.contains('wikishia-text')) {
    sources['wikishia-text'] = <String, dynamic>{
      'name': 'ويكي شيعة (صفحات النص)',
      'url': 'https://ar.wikishia.net',
      'license': 'غير معلن؛ النص قديم (أدعية مأثورة)',
      'fetchedAt': DateTime.now().toUtc().toIso8601String(),
      'changes': 'حُذف التطويل وعلامات الحواشي، وقُسّم النص إلى أسطر',
    };
  }
  if (used.contains('mafatih')) {
    sources['mafatih'] = <String, dynamic>{
      'name': 'مفاتيح الجنان (الشيخ عباس القمي)',
      'url': '',
      'license': 'المتن الأصلي قديم (ت 1941)',
      'fetchedAt': DateTime.now().toUtc().toIso8601String(),
      'changes': 'نُقل النص من نسخة مطبوعة مشكولة وقُسّم إلى أسطر',
    };
  }
  data['sources'] = sources;

  File(output).writeAsStringSync(jsonEncode(data));
  print('Added $added, replaced $replaced. Wrote $output');
}