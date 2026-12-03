// tool/merge_sahifa.dart
//
// Replaces the Sahifa Sajjadiyya text in assets/data/duas.json with the
// ar.wikisource text (CC BY-SA 4.0) produced by tool/probe_sahifa.dart.
//
// Usage (project root), AFTER clean_duas.dart:
//   dart run tool/merge_sahifa.dart
// Output: tool/out/duas_merged.json + tool/out/sahifa_merge_report.txt
// The app asset is never touched; copy the output yourself after review.

import 'dart:convert';
import 'dart:io';

const kDuas = 'assets/data/duas.json';
const kWiki = 'tool/out/sahifa_wiki.json';
const kQuran = 'assets/data/quran.json';
const kOutJson = 'tool/out/duas_merged.json';
const kOutReport = 'tool/out/sahifa_merge_report.txt';

const kWikiId = 'wikisource-sahifa';
const kPageUrl =
    'https://ar.wikisource.org/wiki/%D8%A7%D9%84%D8%B5%D8%AD%D9%8A%D9%81%D8%A9_%D8%A7%D9%84%D8%B3%D8%AC%D8%A7%D8%AF%D9%8A%D8%A9';
const kHistoryUrl =
    'https://ar.wikisource.org/w/index.php?title=%D8%A7%D9%84%D8%B5%D8%AD%D9%8A%D9%81%D8%A9_%D8%A7%D9%84%D8%B3%D8%AC%D8%A7%D8%AF%D9%8A%D8%A9&action=history';

/// Duas that do not exist in the app yet: number -> (id, title).
const Map<int, (String, String)> kNewDuas = {
  37: ('37-acknowledging-shortcoming-in-thanksgiving',
  'دعاؤه إذا اعترف بالتقصير عن تأدية الشكر'),
  45: ('45-farewell-to-the-month-of-ramadan', 'دعاؤه في وداع شهر رمضان'),
};

// ---------------------------------------------------------------------------
// Text cleaning and line splitting
// ---------------------------------------------------------------------------

String _cleanText(String t) {
  final StringBuffer b = StringBuffer();
  for (final int r in t.runes) {
    if (r == 0x06CC) {
      b.writeCharCode(0x064A); // Persian yeh -> Arabic yeh
    } else if (r == 0x06A9) {
      b.writeCharCode(0x0643); // Persian kaf -> Arabic kaf
    } else if (r == 0x00A0) {
      b.write(' ');
    } else if (r == 0x0640 ||
        r == 0xFEFF ||
        (r >= 0x200C && r <= 0x200F) ||
        (r >= 0x202A && r <= 0x202E) ||
        (r >= 0x2066 && r <= 0x2069)) {
      continue; // tatweel, bidi marks, BOM
    } else {
      b.writeCharCode(r);
    }
  }
  String s = b.toString();
  // Paragraph numbers such as "8)" and stray parentheses.
  s = s.replaceAll(RegExp(r'\s*\d+\)\s*'), ' ');
  s = s.replaceAll(')', '').replaceAll('(', '');
  // Quran quotes: guillemets and ornate brackets -> { } (the reader colours them).
  s = s.replaceAllMapped(
    RegExp(r'\u00AB\s*(.*?)[.\s]*\u00BB'),
        (Match m) => '{${m[1]}}',
  );
  s = s
      .replaceAll(String.fromCharCode(0xFD3F), '{')
      .replaceAll(String.fromCharCode(0xFD3E), '}');
  // Attach a standalone waw to the next word: "وَ مِنْ" -> "وَمِنْ".
  s = s.replaceAllMapped(
    RegExp(r'(^|[\s\[{])(\u0648[\u064B-\u0652]?)\s+(?=\S)'),
        (Match m) => '${m[1]}${m[2]}',
  );
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Cuts a paragraph into reader lines at ، . ؟ (never inside { }).
/// Text in [ ] becomes a separate "note" line (a rubric, not the dua).
List<Map<String, dynamic>> _splitLines(String t) {
  final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
  final StringBuffer buf = StringBuffer();
  final StringBuffer note = StringBuffer();
  int depth = 0;
  bool inNote = false;

  void flush() {
    final String s = buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    buf.clear();
    if (RegExp(r'[\u0621-\u064A]').hasMatch(s)) {
      out.add(<String, dynamic>{'text': s});
    }
  }

  for (final int r in t.runes) {
    final String ch = String.fromCharCode(r);
    if (inNote) {
      if (ch == ']') {
        final String s = note.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
        if (s.isNotEmpty) out.add(<String, dynamic>{'text': s, 'kind': 'note'});
        note.clear();
        inNote = false;
      } else {
        note.write(ch);
      }
      continue;
    }
    if (ch == '[') {
      flush();
      inNote = true;
      continue;
    }
    if (ch == ']') continue; // stray closing bracket
    if (ch == '{') depth++;
    if (ch == '}' && depth > 0) depth--;
    buf.write(ch);
    if (depth == 0 && (ch == '،' || ch == '.' || ch == '؟')) flush();
  }
  flush();
  return out;
}

// ---------------------------------------------------------------------------
// Comparison helper (same idea as probe_sahifa.dart)
// ---------------------------------------------------------------------------

int _letter(int r) {
  const Map<int, int> map = <int, int>{
    0x06CC: 0x064A, 0x0649: 0x064A, 0x06A9: 0x0643,
    0x0622: 0x0627, 0x0623: 0x0627, 0x0625: 0x0627, 0x0671: 0x0627,
    0x0629: 0x0647, 0x06BE: 0x0647, 0x06C0: 0x0647, 0x06C1: 0x0647,
  };
  final int? m = map[r];
  if (m != null) return m;
  if ((r >= 0x0627 && r <= 0x063A) || (r >= 0x0641 && r <= 0x064A)) return r;
  return 0; // harakat, hamza seats, punctuation, digits
}

String _compact(String s) {
  final StringBuffer b = StringBuffer();
  for (final int r in s.runes) {
    final int l = _letter(r);
    if (l != 0) b.writeCharCode(l);
  }
  return b.toString();
}

// ---------------------------------------------------------------------------
// Dua 54: put the verses (from the in-app Tanzil text) after the rubric
// ---------------------------------------------------------------------------

/// One string per passage: Ayat al-Kursi, then Ikhlas, Falaq, Nas.
/// Each ayah is wrapped in { } so the reader colours it.
List<String> _kursiAndShortSurahs(Map<String, dynamic> quran) {
  final List<dynamic> surahs = quran['surahs'] as List<dynamic>;
  List<String> ayahs(int number) {
    final Map<String, dynamic> s = surahs[number - 1] as Map<String, dynamic>;
    if (s['number'] != number) throw StateError('Unexpected surah order');
    return (s['ayahs'] as List<dynamic>).cast<String>();
  }

  String group(List<String> a) => a.map((String v) => '{$v}').join(' ');

  return <String>[
    group(<String>[ayahs(2)[254]]), // Ayat al-Kursi (2:255)
    group(ayahs(112)),
    group(ayahs(113)),
    group(ayahs(114)),
  ];
}

List<Map<String, dynamic>> _addVerses(
    List<Map<String, dynamic>> lines,
    List<String> verses,
    ) {
  final String key = _compact('اقرأ آية الكرسي');
  for (int i = 0; i < lines.length; i++) {
    final String text = lines[i]['text'] as String;
    if (!_compact(text).contains(key)) continue;
    return <Map<String, dynamic>>[
      ...lines.sublist(0, i),
      <String, dynamic>{
        'text': text.replaceAll(RegExp(r'[،.\s]+$'), ''),
        'kind': 'note',
      },
      for (final String v in verses)
        <String, dynamic>{'text': v, 'kind': 'verse'},
      ...lines.sublist(i + 1),
    ];
  }
  throw StateError('Rubric "اقرأ آية الكرسي" not found in dua 54');
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

void main() {
  final Map<String, dynamic> data =
  jsonDecode(File(kDuas).readAsStringSync()) as Map<String, dynamic>;
  final Map<String, dynamic> wiki =
  jsonDecode(File(kWiki).readAsStringSync()) as Map<String, dynamic>;
  final Map<String, dynamic> quran =
  jsonDecode(File(kQuran).readAsStringSync()) as Map<String, dynamic>;

  final List<Map<String, dynamic>> duas =
  (data['duas'] as List<dynamic>).cast<Map<String, dynamic>>().toList();
  final List<String> verses = _kursiAndShortSurahs(quran);
  final StringBuffer report = StringBuffer();
  final Set<int> wikiNumbers = <int>{};
  int added = 0;

  for (final dynamic raw in wiki['duas'] as List<dynamic>) {
    final Map<String, dynamic> w = raw as Map<String, dynamic>;
    final int no = w['no'] as int;
    wikiNumbers.add(no);

    final String text =
    _cleanText((w['lines'] as List<dynamic>).cast<String>().join(' '));
    List<Map<String, dynamic>> lines = _splitLines(text);
    if (no == 54) lines = _addVerses(lines, verses);
    lines = <Map<String, dynamic>>[
      for (int i = 0; i < lines.length; i++)
        <String, dynamic>{'n': i + 1, ...lines[i]},
    ];

    final int idx = duas
        .indexWhere((d) => d['cat'] == 'sahifa' && d['order'] == no);

    if (idx >= 0) {
      final Map<String, dynamic> dua = duas[idx];
      final List<Map<String, dynamic>> old =
      (dua['lines'] as List<dynamic>).cast<Map<String, dynamic>>();
      final String fresh = _compact(
        lines
            .where((l) => l['kind'] != 'note')
            .map((l) => l['text'] as String)
            .join(' '),
      );
      final List<Map<String, dynamic>> missing = old.where((l) {
        final String c = _compact(l['text'] as String);
        if (c.length < 12) return false;
        return !fresh.contains(c.length > 30 ? c.substring(0, 30) : c);
      }).toList();

      report.writeln('== #$no ${dua['id']}: ${old.length} -> ${lines.length} lines'
          '${missing.isEmpty ? '' : ', ${missing.length} old lines to check'} ==');
      for (final Map<String, dynamic> l in missing) {
        report.writeln('  old line ${l['n']}: ${l['text']}');
      }
      dua['lines'] = lines;
      dua['source'] = kWikiId;
    } else {
      final (String, String)? meta = kNewDuas[no];
      if (meta == null) throw StateError('Dua $no is missing and has no title');
      final int prev = duas.lastIndexWhere(
            (d) => d['cat'] == 'sahifa' && (d['order'] as int) < no,
      );
      duas.insert(prev + 1, <String, dynamic>{
        'id': meta.$1,
        'cat': 'sahifa',
        'order': no,
        'title': meta.$2,
        'type': 'dua',
        'narrator': 'imam-sajjad',
        'source': kWikiId,
        'lines': lines,
      });
      added++;
      report.writeln('== #$no NEW ${meta.$1}: ${lines.length} lines ==');
    }
  }

  // Sahifa duas that the wiki page does not have (e.g. #55) leave the app.
  final List<Map<String, dynamic>> removed = duas
      .where((d) =>
  d['cat'] == 'sahifa' && !wikiNumbers.contains(d['order'] as int))
      .toList();
  for (final Map<String, dynamic> d in removed) {
    report.writeln('REMOVED: ${d['id']} (no source on the wiki page)');
  }
  duas.removeWhere((d) => removed.contains(d));

  data['duas'] = duas;
  data['sources'] = <String, dynamic>{
    kWikiId: <String, dynamic>{
      'title': 'الصحيفة السجادية - ويكي مصدر',
      'url': kPageUrl,
      'historyUrl': kHistoryUrl,
      'license': 'CC BY-SA 4.0',
      'licenseUrl': 'https://creativecommons.org/licenses/by-sa/4.0/',
      'fetchedAt': wiki['fetchedAt'],
      'changes': 'Cut into lines at punctuation; paragraph numbers and '
          'brackets removed; Quran verses of dua 54 taken from the Tanzil '
          'text bundled in the app.',
    },
    'tanzil': <String, dynamic>{
      'title': quran['source'],
      'url': 'https://tanzil.net',
    },
  };

  File(kOutJson).writeAsStringSync(jsonEncode(data));
  File(kOutReport).writeAsStringSync('\uFEFF${report.toString()}');
  print('Sahifa duas replaced/added: ${wikiNumbers.length} (new: $added), '
      'removed: ${removed.length}');
  print('Wrote $kOutJson and $kOutReport');
}