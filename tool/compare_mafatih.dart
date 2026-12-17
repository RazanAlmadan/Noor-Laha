// tool/compare_mafatih.dart
// Compares the LETTERS of the long duas in assets/data/duas.json with the
// Mafatih book text (tool/out/mafatih_raw.txt, a reference only).
// Harakat and the known spelling differences (ى/ي, ة/ه, hamza forms, spacing)
// are ignored; only missing, extra or different words are reported.
// Read-only: it never changes the app data.
//
//   dart run tool/compare_mafatih.dart                 summary only
//   dart run tool/compare_mafatih.dart --write         + tool/out report
//   dart run tool/compare_mafatih.dart --write=PATH    + report at PATH
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const String kDuas = 'assets/data/duas.json';
const String kBook = 'tool/out/mafatih_raw.txt';
const String kStyles = 'tool/out/mafatih_styles.tsv';
const String kReport = 'tool/out/mafatih_compare.txt';

const List<String> kIds = <String>[
  'dua-kumayl',
  'dua-nudbah',
  'dua-abu-hamza-thumali',
  'dua-tawassul',
  'dua-jawshan-kabir',
  'ziyarat-ashura',
  'ziyarat-warith',
  'dua-iftitah',
];

/// Words in a row used to find a dua inside the book.
const int kGram = 4;

/// A book-only piece longer than this is probably commentary, not a variant.
const int kLongPiece = 12;

/// A word whose last letter is a standalone ء.
final RegExp _finalHamza = RegExp('ء[ً-ٟ]*\$');

class Word {
  final String text; // as written
  final String key; // letters only, spelling unified
  final String alt; // same, but ئ counts as ي and ؤ as و
  final int line; // line number in its source
  final bool variant; // alternative reading written between ( )
  Word(this.text, this.key, this.alt, this.line, {this.variant = false});

  bool same(Word o) {
    if (key == o.key || alt == o.alt) return true;
    // The book file often drops a final ء ("شَيْءٍ" is stored as "شَيْ ٍ").
    if (_finalHamza.hasMatch(text) && key == '${o.key}ا') return true;
    if (_finalHamza.hasMatch(o.text) && o.key == '$keyا') return true;
    // A final alef written as ى or ا ("دنا" / "دنى").
    if (key.length != o.key.length || key.length < 3) return false;
    if (!text.contains('ى') && !o.text.contains('ى')) return false;
    final int n = key.length - 1;
    return key.substring(0, n) == o.key.substring(0, n) &&
        'اي'.contains(key[n]) &&
        'اي'.contains(o.key[n]);
  }
}

/// A run of Arabic letters, harakat and invisible joiners.
final RegExp _word = RegExp(
  '[ء-ٰٟ-ۓـ‌-‏]+',
);

/// In the book a zero-width non-joiner separates words, except before ء.
final RegExp _joiner = RegExp('‌(?![ً-ْ]*ء)');

/// A short piece between ( ) in the app is an alternative reading.
final RegExp _parens = RegExp(r'\([^()]*\)');

final RegExp _doubleAlef = RegExp('ا{2,}');

String _key(String w) {
  final StringBuffer b = StringBuffer();
  for (final int c in w.runes) {
    int out = c;
    if (c == 0x0649 || c == 0x06CC) out = 0x064A; // ى, Persian ye -> ي
    if (c == 0x0629 || c == 0x06C1 || c == 0x06BE) out = 0x0647; // ة -> ه
    if (c == 0x06A9) out = 0x0643; // Persian kaf
    // Every hamza form and alef wasla count as a plain alef.
    if ((c >= 0x0621 && c <= 0x0626) || (c >= 0x0671 && c <= 0x0673)) {
      out = 0x0627;
    }
    final bool letter = (out >= 0x0627 && out <= 0x063A) ||
        (out >= 0x0641 && out <= 0x064A) ||
        (out >= 0x0679 && out <= 0x06D3);
    if (letter) b.writeCharCode(out);
  }
  final String key = b.toString().replaceAll(_doubleAlef, 'ا');
  // "ابن" and "بن" are the same word.
  return key == 'ابن' ? 'بن' : key;
}

List<Word> _words(String text, int line, {bool variants = false}) {
  final String s = text.replaceAll(_joiner, ' ');
  final List<Match> pieces = <Match>[
    if (variants)
      for (final Match p in _parens.allMatches(s))
        if (_word.allMatches(p[0]!).length <= 4) p,
  ];
  final List<Word> out = <Word>[];
  String waw = ''; // a separate "و" belongs to the next word
  for (final Match m in _word.allMatches(s)) {
    final String raw = m[0]!;
    if (_key(raw) == 'و') {
      waw = '$waw$raw';
      continue;
    }
    final String full = '$waw$raw';
    final String key = _key(full);
    if (key.isEmpty) continue;
    final String alt = _key(
      full.replaceAll('ئ', 'ي').replaceAll('ؤ', 'و'),
    );
    out.add(Word(full, key, alt, line,
        variant: pieces.any((Match p) => m.start > p.start && m.end < p.end)));
    waw = '';
  }
  return out;
}

/// The book without footnotes, separators and page numbers.
List<Word> _bookWords() {
  final List<String> lines =
      const LineSplitter().convert(File(kBook).readAsStringSync());
  final List<String> styles =
      const LineSplitter().convert(File(kStyles).readAsStringSync());
  final List<Word> out = <Word>[];
  bool footnotes = false;
  for (int i = 0; i < lines.length; i++) {
    final String style = styles[i + 1].split('\t')[3];
    final String t = lines[i].trim();
    // A "_____" line starts the footnotes of a page; an empty line ends them.
    if (t.startsWith('___')) {
      footnotes = true;
      continue;
    }
    if (t.isEmpty) {
      footnotes = false;
      continue;
    }
    if (footnotes ||
        style == 'rfdFootnote0' ||
        style == 'rfdLine' ||
        style == 'rfdCenter' ||
        style.startsWith('toc')) {
      continue;
    }
    out.addAll(_words(t, i + 1));
  }
  return out;
}

/// The part of the book that shares the most word groups with [app].
(int, int)? _locate(
    List<Word> app, List<Word> book, Map<String, List<int>> index) {
  final List<(int, int)> hits = <(int, int)>[]; // (book pos, app pos)
  for (int i = 0; i + kGram <= app.length; i++) {
    final String g = app.sublist(i, i + kGram).map((Word w) => w.key).join(' ');
    for (final int p in index[g] ?? const <int>[]) {
      hits.add((p, i));
    }
  }
  if (hits.isEmpty) return null;
  hits.sort((a, b) => a.$1.compareTo(b.$1));

  final int window = (app.length * 1.4).round() + 50;
  final Map<int, int> inside = <int, int>{}; // app pos -> count in window
  int left = 0;
  int best = 0;
  int from = 0;
  int to = 0;
  for (int right = 0; right < hits.length; right++) {
    inside.update(hits[right].$2, (int n) => n + 1, ifAbsent: () => 1);
    while (hits[right].$1 - hits[left].$1 > window) {
      final int a = hits[left++].$2;
      if (inside[a] == 1) {
        inside.remove(a);
      } else {
        inside[a] = inside[a]! - 1;
      }
    }
    if (inside.length > best) {
      best = inside.length;
      from = hits[left].$1;
      to = hits[right].$1 + kGram;
    }
  }
  const int margin = 150;
  return (max(0, from - margin), min(book.length, to + margin));
}

/// One difference: app words [a0, a1) against book words [b0, b1).
class Diff {
  final int a0, a1, b0, b1;
  Diff(this.a0, this.a1, this.b0, this.b1);
}

/// Word by word alignment. The book may start before and end after the dua.
(List<Diff>, int, int) _align(List<Word> a, List<Word> b) {
  final int n = a.length;
  final int m = b.length;
  final Uint8List move = Uint8List((n + 1) * (m + 1)); // 0 diag, 1 up, 2 left
  Int32List prev = Int32List(m + 1); // free book prefix
  Int32List row = Int32List(m + 1);
  for (int i = 1; i <= n; i++) {
    row[0] = 2 * i;
    move[i * (m + 1)] = 1;
    for (int j = 1; j <= m; j++) {
      // A substitution costs less than a deletion plus an insertion, but more
      // than one of them, so the text around a dua is not paired with it.
      int cost = prev[j - 1] + (a[i - 1].same(b[j - 1]) ? 0 : 3);
      int how = 0;
      if (prev[j] + 2 < cost) {
        cost = prev[j] + 2;
        how = 1;
      }
      if (row[j - 1] + 2 < cost) {
        cost = row[j - 1] + 2;
        how = 2;
      }
      row[j] = cost;
      move[i * (m + 1) + j] = how;
    }
    final Int32List t = prev;
    prev = row;
    row = t;
  }

  int end = 0; // free book suffix
  for (int j = 1; j <= m; j++) {
    if (prev[j] < prev[end]) end = j;
  }

  final List<Diff> diffs = <Diff>[];
  int i = n;
  int j = end;
  int a1 = i;
  int b1 = j;
  bool open = false;
  void close() {
    if (open) diffs.add(Diff(i, a1, j, b1));
    open = false;
  }

  while (i > 0) {
    final int how = move[i * (m + 1) + j];
    if (how == 0 && j > 0 && a[i - 1].same(b[j - 1])) {
      close();
      i--;
      j--;
      continue;
    }
    if (!open) {
      a1 = i;
      b1 = j;
      open = true;
    }
    if (how == 0) {
      i--;
      j--;
    } else if (how == 1) {
      i--;
    } else {
      j--;
    }
  }
  close();
  return (diffs.reversed.toList(), j, end);
}

String _joined(List<Word> w) =>
    w.map((Word e) => e.key).join().replaceAll(_doubleAlef, 'ا');

String _show(List<Word> w, int from, int to) {
  final List<Word> part = w.sublist(from, to);
  if (part.length <= 25) return part.map((Word e) => e.text).join(' ');
  return '${part.take(10).map((Word e) => e.text).join(' ')} … '
      '${part.skip(part.length - 5).map((Word e) => e.text).join(' ')}';
}

void main(List<String> args) {
  String? reportPath;
  for (final String a in args) {
    if (a == '--write') reportPath = kReport;
    if (a.startsWith('--write=')) reportPath = a.substring(8);
  }

  final List<dynamic> duas = (jsonDecode(File(kDuas).readAsStringSync())
      as Map<String, dynamic>)['duas'] as List<dynamic>;
  final List<Word> book = _bookWords();
  final Map<String, List<int>> index = <String, List<int>>{};
  for (int i = 0; i + kGram <= book.length; i++) {
    final String g =
        book.sublist(i, i + kGram).map((Word w) => w.key).join(' ');
    (index[g] ??= <int>[]).add(i);
  }

  final StringBuffer report = StringBuffer();
  stdout.writeln('id | app words | matched | different | app only | '
      'book only | long book only | unique | readings skipped | book lines');

  for (final String id in kIds) {
    final Map<String, dynamic> dua = duas
        .cast<Map<String, dynamic>>()
        .firstWhere((Map<String, dynamic> d) => d['id'] == id);
    final List<Word> app = <Word>[
      for (final dynamic l in dua['lines'] as List<dynamic>)
        if (l['kind'] != 'note' && l['kind'] != 'heading')
          ..._words(l['text'] as String, l['n'] as int, variants: true),
    ];

    final (int, int)? place = _locate(app, book, index);
    if (place == null) {
      stdout.writeln('$id | not found in the book');
      continue;
    }
    final List<Word> part = book.sublist(place.$1, place.$2);
    final (List<Diff> all, int start, int end) = _align(app, part);

    // Same letters with other spacing ("يا ابن" / "يابن") is not a difference,
    // and neither is an alternative reading that the book does not repeat.
    int readings = 0;
    final List<Diff> diffs = <Diff>[];
    for (final Diff d in all) {
      final List<Word> mine = app.sublist(d.a0, d.a1);
      final String theirs = _joined(part.sublist(d.b0, d.b1));
      if (_joined(mine) == theirs) continue;
      if (_joined(mine.where((Word w) => !w.variant).toList()) == theirs) {
        readings++;
        continue;
      }
      diffs.add(d);
    }

    // Identical differences (a repeated refrain) are written once.
    final Map<String, List<Diff>> groups = <String, List<Diff>>{};
    for (final Diff d in diffs) {
      final String g = '${_joined(app.sublist(d.a0, d.a1))}|'
          '${_joined(part.sublist(d.b0, d.b1))}';
      (groups[g] ??= <Diff>[]).add(d);
    }

    int changed = 0;
    int appOnly = 0;
    int bookOnly = 0;
    int long = 0;
    final StringBuffer body = StringBuffer();
    for (final List<Diff> group in groups.values) {
      final Diff d = group.first;
      final int na = d.a1 - d.a0;
      final int nb = d.b1 - d.b0;
      final String type;
      if (na == 0 && nb > kLongPiece) {
        long += group.length;
        type = 'مقطع طويل في الكتاب فقط ($nb كلمة، قد يكون شرحاً)';
      } else if (na == 0) {
        bookOnly += group.length;
        type = 'في الكتاب فقط';
      } else if (nb == 0) {
        appOnly += group.length;
        type = 'في التطبيق فقط';
      } else {
        changed += group.length;
        type = 'مختلفة';
      }
      final int appLine = app[min(d.a0, app.length - 1)].line;
      final int bookLine = part[min(d.b0, part.length - 1)].line;
      body.writeln('[$type] سطر التطبيق $appLine | سطر الكتاب $bookLine');
      if (group.length > 1) {
        final String others = group
            .skip(1)
            .map((Diff e) => '${app[min(e.a0, app.length - 1)].line}')
            .join('، ');
        body.writeln(
            '  يتكرر ${group.length} مرة، وأيضاً في أسطر التطبيق: $others');
      }
      if (na > 0) body.writeln('  التطبيق: ${_show(app, d.a0, d.a1)}');
      if (nb > 0) body.writeln('  الكتاب : ${_show(part, d.b0, d.b1)}');
      body.writeln('  قبلها  : ${_show(app, max(0, d.a0 - 4), d.a0)}');
    }

    final int unmatched =
        diffs.fold<int>(0, (int s, Diff d) => s + d.a1 - d.a0);
    final int percent = ((app.length - unmatched) * 100 / app.length).round();
    final String range = '${part[min(start, part.length - 1)].line}-'
        '${part[max(0, end - 1)].line}';
    stdout.writeln('$id | ${app.length} | $percent% | $changed | $appOnly | '
        '$bookOnly | $long | ${groups.length} | $readings | $range');
    report
      ..writeln('==================== ${dua['title']} ($id)')
      ..writeln('كلمات التطبيق: ${app.length}، المتطابق: $percent%، '
          'أسطر الكتاب: $range')
      ..writeln('مختلفة: $changed، في التطبيق فقط: $appOnly، '
          'في الكتاب فقط: $bookOnly، مقاطع طويلة: $long')
      ..writeln('فروق غير مكررة: ${groups.length}، قراءات بديلة بين قوسين '
          'استُبعدت: $readings')
      ..writeln()
      ..writeln(body);
  }

  if (reportPath == null) {
    stdout.writeln('No file written (use --write).');
  } else {
    File(reportPath).writeAsStringSync('﻿$report');
    stdout.writeln('Wrote $reportPath');
  }
}
