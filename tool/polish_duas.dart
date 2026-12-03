// tool/polish_duas.dart
// Fixes a known typing slip in the dua texts: the kasra sits on the alef
// instead of the next letter ("أَعْمَاِلي" -> "أَعْمَالِي",
// "وَهَدَاِني" -> "وَهَدَانِي").
// Reads assets/data/duas.json, writes tool/out/duas_polished.json.
import 'dart:convert';
import 'dart:io';

const String kIn = 'assets/data/duas.json';
const String kOut = 'tool/out/duas_polished.json';

const String _harakat = '\u064B\u064C\u064D\u064E\u064F\u0650\u0651\u0652\u0670';
const String _kasra = '\u0650';
// A word that STARTS with one of these is a prefix + a hamza typed as
// "alef + kasra" (e.g. "لاِنَّ"), which is a different convention: skip it.
const String _prefixLetters = 'وبلك';

bool _isLetter(String c) {
  final int u = c.codeUnitAt(0);
  return u >= 0x0621 && u <= 0x064A;
}

bool _isHarakat(String c) => _harakat.contains(c);

/// Moves a misplaced kasra from the alef to the letter after it, only when
/// that letter carries no mark of its own (so legit "إِنَّ"-style forms stay).
String _fixWord(String w) {
  final List<String> ch = w.split('');
  final StringBuffer out = StringBuffer();
  int letters = 0;
  String? first;
  int i = 0;
  while (i < ch.length) {
    final String c = ch[i];
    if (_isLetter(c)) {
      first ??= c;
      final bool slip = c == 'ا' &&
          letters >= 1 &&
          i + 2 < ch.length &&
          ch[i + 1] == _kasra &&
          _isLetter(ch[i + 2]) &&
          (i + 3 >= ch.length || !_isHarakat(ch[i + 3])) &&
          !(letters == 1 && _prefixLetters.contains(first));
      if (slip) {
        out
          ..write('ا')
          ..write(ch[i + 2])
          ..write(_kasra);
        letters += 2;
        i += 3;
        continue;
      }
      letters++;
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

void main() {
  final Map<String, dynamic> data =
  jsonDecode(File(kIn).readAsStringSync()) as Map<String, dynamic>;
  int changes = 0;
  for (final dynamic d in data['duas'] as List<dynamic>) {
    final Map<String, dynamic> dua = d as Map<String, dynamic>;
    for (final dynamic l in dua['lines'] as List<dynamic>) {
      final Map<String, dynamic> line = l as Map<String, dynamic>;
      final String before = line['text'] as String;
      final String after = before.split(' ').map(_fixWord).join(' ');
      if (after != before) {
        changes++;
        print('${dua['id']} #${line['n']}: $before  ->  $after');
        line['text'] = after;
      }
    }
  }
  Directory('tool/out').createSync(recursive: true);
  File(kOut).writeAsStringSync(jsonEncode(data));
  print('Lines changed: $changes. Wrote $kOut');
}