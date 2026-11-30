// tool/clean_duas.dart
//
// Cleans the raw duas.pro data produced by tool/fetch_duas.dart and writes
// the final asset used by the app.
//
// Usage (from the project root):  dart run tool/clean_duas.dart
// Input : tool/duas_raw.json     (never modified)
// Output: assets/data/duas.json  (cleaned, categorised)

import 'dart:convert';
import 'dart:io';

const kInput = 'tool/duas_raw.json';
const kOutput = 'assets/data/duas.json';

/// Nudbah has many alternative readings in parentheses, e.g. "( ناهش )".
/// Set to true to strip them from that dua only.
const kStripNudbahVariants = false;

// ---------------------------------------------------------------------------
// 1) Character tables (code points, so no invisible characters in this file)
// ---------------------------------------------------------------------------

/// Removed completely: tatweel, bidi marks, joiners, BOM.
const _dropChars = <int>{
  0x0640,
  0x200C, 0x200D, 0x200E, 0x200F,
  0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
  0x2066, 0x2067, 0x2068, 0x2069,
  0xFEFF,
};

/// One code point replaced by one or more code points.
const _mapChars = <int, List<int>>{
  // Persian letters -> Arabic letters
  0x06CC: [0x064A],
  0x06A9: [0x0643],
  0x06C1: [0x0647],
  0x06BE: [0x0647],
  // Presentation forms of the harakat -> normal harakat
  0xFE70: [0x064B], 0xFE71: [0x064B],
  0xFE72: [0x064C],
  0xFE74: [0x064D],
  0xFE76: [0x064E], 0xFE77: [0x064E],
  0xFE78: [0x064F], 0xFE79: [0x064F],
  0xFE7A: [0x0650], 0xFE7B: [0x0650],
  0xFE7C: [0x0651], 0xFE7D: [0x0651],
  0xFE7E: [0x0652], 0xFE7F: [0x0652],
  // Presentation forms of letters
  0xFB50: [0x0671],
  0xFDF2: [0x0627, 0x0644, 0x0644, 0x0647], // Allah ligature
  0xFEF7: [0x0644, 0x0623],
  // No-break space -> space
  0x00A0: [0x20],
  // Latin comma / semicolon -> Arabic
  0x002C: [0x060C],
  0x003B: [0x061B],
  // Ornate Quran brackets -> plain braces, so all verses look the same
  0xFD3F: [0x007B],
  0xFD3E: [0x007D],
};

// ---------------------------------------------------------------------------
// 2) Manual fixes found by reading the data
// ---------------------------------------------------------------------------

/// Applied everywhere after the automatic cleaning.
const _globalFixes = <List<String>>[
  ['شَيٍْء', 'شَيْءٍ'], // wrong tanween/sukun order in Kumayl
];

/// Applied to one line only. Key = "slug#originalLineNumber".
const _lineFixes = <String, List<List<String>>>{
  '7-when-faced-with-worrisome-task#11': [
    ['الْمَفzَعُ', 'الْمَفْزَعُ'],
  ],
  '29-his-supplication-when-his-provision-was-stinted#6': [
    ['MIN', 'مِنْ'],
  ],
  '47-his-supplication-on-the-day-of-arafah#386': [
    ['Sُبُوغَ', 'سُبُوغَ'],
  ],
  'dua-eid-maghrib-isha#14': [
    ['100', 'مائة'],
  ],
};

/// Explanations, not text to recite.
const _noteLines = <String>{
  'dua-arafat#182',
  'dua-arafat#654',
  'dua-arafat#670',
};

/// Headings inside a ziyarah.
const _headingLines = <String>{
  'ziyarat-laylatul-qadr#32',
  'ziyarat-laylatul-qadr#38',
  'ziyarat-laylatul-qadr#47',
};

/// Same text as a numbered Sahifa dua, so we keep only the Sahifa copy.
const _dropSlugs = <String>{
  'dua-makaramakhlaq', // = Sahifa 20
  'dua-tawba', // = Sahifa 31
};

// ---------------------------------------------------------------------------
// 3) Categories, order, titles
// ---------------------------------------------------------------------------

const kCategories = <List<String>>[
  ['famous', 'الأدعية المشهورة'],
  ['weekday', 'أدعية أيام الأسبوع'],
  ['ramadan', 'شهر رمضان'],
  ['eid', 'العيد'],
  ['munajat', 'المناجاة'],
  ['sahifa', 'الصحيفة السجادية'],
  ['other', 'أدعية متنوعة'],
  ['ziyarat', 'الزيارات'],
];

/// Position in each list = display order.
const _famous = <String>[
  'dua-kumayl', 'dua-tawassul', 'dua-aahad', 'dua-nudbah',
  'dua-abu-hamza-thumali', 'dua-jawshan-kabir', 'dua-jawshan-sagheer',
  'dua-hadithkisa', 'dua-iftitah', 'dua-mashlool', 'dua-arafat',
  'dua-mujeer', 'dua-noor', 'dua-baha', 'dua-hujjat',
];
const _weekday = <String>[
  'dua-saturday', 'dua-sunday', 'dua-monday', 'dua-tuesday',
  'dua-wednesday', 'dua-thursday', 'dua-friday',
];
const _ramadanExtra = <String>['dua-iftar', 'dua-tasbih-suhoor'];
const _eid = <String>[
  'dua-eid-takbirat', 'dua-qunoot-eid', 'dua-eid-maghrib-isha',
];
const _munajat = <String>['dua-munajat-ali-kufa', 'dua-munajat-taibeen'];
const _ziyaratOrder = <String>[
  'ziyarat-ashura', 'ziyarat-aal-yaseen', 'ziyarat-aminallah-imam-ali',
  'ziyarat-warith', 'ziyarat-laylatul-qadr', 'ziyarat-imam-hussayn-eid',
  'ziyarat-fatima-zahra', 'ziyarat-ladykhadija', 'ziyarat-saturday',
  'ziyarat-sunday', 'ziyarat-monday', 'ziyarat-tuesday',
  'ziyarat-wednesday', 'ziyarat-thursday', 'ziyarat-friday',
];

/// Sahifa duas whose slug has no leading number.
const _sahifaUnnumbered = <String, int>{
  'blessings-on-bearers-of-throne-and-angels': 3,
  'blessings-on-followers-and-attestors-to-prophets': 4,
  'prayer-for-people-under-guardianship': 5,
};

const _ramadanDays = <String>[
  'الأول', 'الثاني', 'الثالث', 'الرابع', 'الخامس', 'السادس', 'السابع',
  'الثامن', 'التاسع', 'العاشر', 'الحادي عشر', 'الثاني عشر', 'الثالث عشر',
  'الرابع عشر', 'الخامس عشر', 'السادس عشر', 'السابع عشر', 'الثامن عشر',
  'التاسع عشر', 'العشرون', 'الحادي والعشرون', 'الثاني والعشرون',
  'الثالث والعشرون', 'الرابع والعشرون', 'الخامس والعشرون',
  'السادس والعشرون', 'السابع والعشرون', 'الثامن والعشرون',
  'التاسع والعشرون', 'الثلاثون',
];

/// Final titles (no tashkeel, so the list looks uniform and search is easy).
/// Slugs not listed keep their original title after automatic cleaning.
const _titles = <String, String>{
  'dua-kumayl': 'دعاء كميل',
  'dua-tawassul': 'دعاء التوسل',
  'dua-aahad': 'دعاء العهد',
  'dua-nudbah': 'دعاء الندبة',
  'dua-abu-hamza-thumali': 'دعاء أبي حمزة الثمالي',
  'dua-jawshan-kabir': 'دعاء الجوشن الكبير',
  'dua-jawshan-sagheer': 'دعاء الجوشن الصغير',
  'dua-hadithkisa': 'حديث الكساء',
  'dua-iftitah': 'دعاء الافتتاح',
  'dua-mashlool': 'دعاء المشلول',
  'dua-arafat': 'دعاء عرفة (الإمام الحسين ع)',
  'dua-mujeer': 'دعاء المجير',
  'dua-noor': 'دعاء النور',
  'dua-baha': 'دعاء البهاء',
  'dua-hujjat': 'دعاء الحجة (عج)',
  'dua-saturday': 'دعاء يوم السبت',
  'dua-sunday': 'دعاء يوم الأحد',
  'dua-monday': 'دعاء يوم الاثنين',
  'dua-tuesday': 'دعاء يوم الثلاثاء',
  'dua-wednesday': 'دعاء يوم الأربعاء',
  'dua-thursday': 'دعاء يوم الخميس',
  'dua-friday': 'دعاء يوم الجمعة',
  'dua-iftar': 'دعاء الإفطار',
  'dua-tasbih-suhoor': 'تسبيح السحور',
  'dua-eid-takbirat': 'تكبيرات العيد',
  'dua-qunoot-eid': 'قنوت صلاة العيد',
  'dua-eid-maghrib-isha': 'دعاء ليلة العيد (يا ذا المن والطول)',
  'dua-munajat-ali-kufa': 'مناجاة الإمام علي (ع)',
  'dua-munajat-taibeen': 'مناجاة التائبين',
  'dua-nabi-idris': 'دعاء النبي إدريس (ع)',
  'dua-ya-mafzai': 'دعاء يا مفزعي',
  'dua-ya-uddati': 'دعاء يا عدتي',
  'dua-allahhuma-adhkil-ala': 'دعاء إدخال السرور على أهل القبور',
  'dua-ya-aliyu-ya-azeem': 'دعاء يا علي يا عظيم',
  'dua-allahuma-arzukni': 'دعاء اللهم ارزقني حج بيتك الحرام',
  'dua-wahda': 'دعاء الوحدة',
  'dua-al-hajj': 'دعاء طلب الحاجة',
  'dua-amaal-quran': 'دعاء رفع المصاحف',
  // Sahifa: typos / unclear titles in the source
  'blessings-on-bearers-of-throne-and-angels':
  'الصلاة على حملة العرش وكل ملك مقرب',
  'blessings-on-followers-and-attestors-to-prophets':
  'الصلاة على أتباع الرسل ومصدقيهم',
  'prayer-for-people-under-guardianship': 'دعاؤه لنفسه وأهل ولايته',
  '2-blessings-upon-gods-messenger': 'الصلاة على محمد وآله',
  '8-seeking-refuge-from-hateful-things':
  'دعاؤه في الاستعاذة من مكاره الأخلاق',
  '10-seeking-asylum-with-god': 'دعاؤه في اللجأ إلى الله تعالى',
  '18-when-perils-were-repelled-or-requests-quickly-granted':
  'دعاؤه إذا دفع عنه ما يحذر أو عجل له مطلبه',
  '22-his-supplication-in-hardship-effor-and-diffult-affairs':
  'دعاؤه عند الشدة والجهد وتعسر الأمور',
  '55-one-of-his-glorifications': 'من تسبيحه عليه السلام',
  '47-his-supplication-on-the-day-of-arafah': 'دعاؤه في يوم عرفة',
  // Ziyarat
  'ziyarat-ashura': 'زيارة عاشوراء',
  'ziyarat-aal-yaseen': 'زيارة آل ياسين',
  'ziyarat-aminallah-imam-ali': 'زيارة أمين الله',
  'ziyarat-warith': 'زيارة وارث',
  'ziyarat-laylatul-qadr': 'زيارة ليلة القدر',
  'ziyarat-imam-hussayn-eid': 'زيارة الإمام الحسين (ع) في العيد',
  'ziyarat-fatima-zahra': 'زيارة السيدة فاطمة الزهراء (ع)',
  'ziyarat-ladykhadija': 'زيارة السيدة خديجة (ع)',
  'ziyarat-saturday': 'زيارة يوم السبت',
  'ziyarat-sunday': 'زيارة يوم الأحد',
  'ziyarat-monday': 'زيارة يوم الاثنين',
  'ziyarat-tuesday': 'زيارة يوم الثلاثاء',
  'ziyarat-wednesday': 'زيارة يوم الأربعاء',
  'ziyarat-thursday': 'زيارة يوم الخميس',
  'ziyarat-friday': 'زيارة يوم الجمعة',
};

// ---------------------------------------------------------------------------
// 4) Cleaning functions
// ---------------------------------------------------------------------------

String _c(int code) => String.fromCharCode(code);

// Harakat (064B-0652) + superscript alef (0670).
final _marks = RegExp('[${_c(0x064B)}-${_c(0x0652)}${_c(0x0670)}]');
final _letters = RegExp('[${_c(0x0621)}-${_c(0x064A)}]');
final _dupMarks = RegExp('([${_c(0x064B)}-${_c(0x0652)}])\\1+');
final _spaces = RegExp(r'\s+');
final _spaceBeforePunct = RegExp(r'\s+([،؛.:!؟])');
final _spaceInParens = RegExp(r'\(\s+|\s+\)');
final _parenVariant = RegExp(r'\s*\([^()]*\)');

String _mapText(String input) {
  final b = StringBuffer();
  for (final r in input.runes) {
    if (_dropChars.contains(r)) continue;
    final m = _mapChars[r];
    if (m != null) {
      b.write(String.fromCharCodes(m));
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

String _tidy(String s) {
  s = s.replaceAllMapped(_dupMarks, (m) => m[1]!);
  s = s.replaceAll(_spaces, ' ');
  s = s.replaceAllMapped(_spaceBeforePunct, (m) => m[1]!);
  return s.trim();
}

String cleanLine(String raw, {bool stripVariants = false}) {
  var s = _mapText(raw);
  if (stripVariants) s = s.replaceAll(_parenVariant, '');
  s = s.replaceAllMapped(
    _spaceInParens,
        (m) => m[0]!.contains('(') ? '(' : ')',
  );
  s = _tidy(s);
  for (final f in _globalFixes) {
    s = s.replaceAll(f[0], f[1]);
  }
  return s;
}

String cleanTitle(String raw) {
  var s = _tidy(_mapText(raw).replaceAll(_marks, ''));
  s = s.replaceFirst(RegExp(r'^د\s*(?=دعاؤه)'), ''); // "ددعاؤه" -> "دعاؤه"
  return s;
}

/// Characters we expect inside a cleaned line (anything else is reported).
bool _isExpected(int r) {
  if (r >= 0x0621 && r <= 0x064A) return true; // letters
  if (r >= 0x064B && r <= 0x0652) return true; // harakat
  if (r == 0x0670 || r == 0x0671 || r == 0x0656) return true;
  if (r >= 0x0660 && r <= 0x0669) return true; // Arabic digits
  if (r == 0x20 || r == 0xFD3E || r == 0xFD3F) return true;
  return '،؛؟.:!-()[]{}"“”«»…'.runes.contains(r);
}

// ---------------------------------------------------------------------------
// 5) Main
// ---------------------------------------------------------------------------

void main() {
  final raw = jsonDecode(File(kInput).readAsStringSync(encoding: utf8))
  as Map<String, dynamic>;
  final rawDuas = (raw['duas'] as List).cast<Map<String, dynamic>>();

  // slug -> (category, order)
  final place = <String, (String, int)>{};
  for (var i = 0; i < _famous.length; i++) {
    place[_famous[i]] = ('famous', i);
  }
  for (var i = 0; i < _weekday.length; i++) {
    place[_weekday[i]] = ('weekday', i);
  }
  for (var i = 0; i < _ramadanExtra.length; i++) {
    place[_ramadanExtra[i]] = ('ramadan', 100 + i);
  }
  for (var i = 0; i < _eid.length; i++) {
    place[_eid[i]] = ('eid', i);
  }
  for (var i = 0; i < _munajat.length; i++) {
    place[_munajat[i]] = ('munajat', i);
  }
  for (var i = 0; i < _ziyaratOrder.length; i++) {
    place[_ziyaratOrder[i]] = ('ziyarat', i);
  }

  final notes = <String>[];
  final titleChanges = <String>[];
  final dropped = <String>[];
  final unexpected = <String, String>{};
  final out = <Map<String, dynamic>>[];
  var extra = 0;

  for (final d in rawDuas) {
    final slug = d['slug'] as String;
    if (_dropSlugs.contains(slug)) {
      dropped.add('$slug (${d['title']})');
      continue;
    }

    // --- category and order ---
    String cat;
    int order;
    final ramadan = RegExp(r'^dua-ramadan-(\d+)$').firstMatch(slug);
    final numbered = RegExp(r'^(\d+)-').firstMatch(slug);
    if (ramadan != null) {
      cat = 'ramadan';
      order = int.parse(ramadan[1]!);
    } else if (numbered != null && d['type'] == 'dua') {
      cat = 'sahifa';
      order = int.parse(numbered[1]!);
    } else if (_sahifaUnnumbered.containsKey(slug)) {
      cat = 'sahifa';
      order = _sahifaUnnumbered[slug]!;
    } else if (place.containsKey(slug)) {
      cat = place[slug]!.$1;
      order = place[slug]!.$2;
    } else if (d['type'] == 'ziyarat') {
      cat = 'ziyarat';
      order = 100 + extra++;
    } else {
      cat = 'other';
      order = extra++;
    }

    // --- title ---
    final oldTitle = d['title'] as String;
    String title;
    if (_titles.containsKey(slug)) {
      title = _titles[slug]!;
    } else if (ramadan != null) {
      title = 'دعاء اليوم ${_ramadanDays[order - 1]} من شهر رمضان';
    } else {
      title = cleanTitle(oldTitle);
    }
    if (title != oldTitle) titleChanges.add('$oldTitle  ->  $title');

    // --- lines ---
    final lines = <Map<String, dynamic>>[];
    for (final l in (d['lines'] as List).cast<Map<String, dynamic>>()) {
      final key = '$slug#${l['n']}';
      var text = cleanLine(
        l['text'] as String,
        stripVariants: kStripNudbahVariants && slug == 'dua-nudbah',
      );
      for (final f in _lineFixes[key] ?? const <List<String>>[]) {
        if (!text.contains(f[0])) {
          notes.add('WARNING: fix not applied at $key: "${f[0]}"');
        }
        text = text.replaceAll(f[0], f[1]);
      }
      // A line with no Arabic letter (for example "*") is a separator.
      if (!_letters.hasMatch(text)) {
        notes.add('dropped separator line $key: "$text"');
        continue;
      }
      final line = <String, dynamic>{'text': text};
      if (l['kind'] == 'INSTRUCTION' || _noteLines.contains(key)) {
        line['kind'] = 'note';
      } else if (_headingLines.contains(key)) {
        line['kind'] = 'heading';
      }
      if (l['repeat'] != null) line['repeat'] = l['repeat'];
      lines.add(line);
    }
    for (var i = 0; i < lines.length; i++) {
      lines[i] = {'n': i + 1, ...lines[i]}; // renumber after dropping
      for (final r in (lines[i]['text'] as String).runes) {
        if (!_isExpected(r)) {
          unexpected.putIfAbsent(_c(r), () => '$slug#${i + 1}');
        }
      }
    }

    final item = <String, dynamic>{
      'id': slug,
      'cat': cat,
      'order': order,
      'title': title,
      'type': d['type'],
    };
    if (d['narrator'] != null) item['narrator'] = d['narrator'];
    item['lines'] = lines;
    out.add(item);
  }

  // Category order, then dua order.
  final catIndex = {
    for (var i = 0; i < kCategories.length; i++) kCategories[i][0]: i,
  };
  out.sort((a, b) {
    final c = catIndex[a['cat']]!.compareTo(catIndex[b['cat']]!);
    return c != 0 ? c : (a['order'] as int).compareTo(b['order'] as int);
  });

  File(kOutput)
    ..createSync(recursive: true)
    ..writeAsStringSync(
      jsonEncode({
        'source': raw['source'],
        'sourceUrl': raw['sourceUrl'],
        'fetchedAt': raw['fetchedAt'],
        'cleanedAt': DateTime.now().toUtc().toIso8601String(),
        'categories': [
          for (final c in kCategories) {'id': c[0], 'title': c[1]},
        ],
        'duas': out,
      }),
      encoding: utf8,
    );

  // ------------------------------- report ---------------------------------
  final totalLines =
  out.fold<int>(0, (s, d) => s + (d['lines'] as List).length);
  stdout.writeln('Saved ${out.length} texts, $totalLines lines -> $kOutput');

  stdout.writeln('\nPer category:');
  for (final c in kCategories) {
    stdout.writeln(
      '  ${c[1]}: ${out.where((d) => d['cat'] == c[0]).length}',
    );
  }

  stdout.writeln('\nDropped duplicates:');
  for (final s in dropped) {
    stdout.writeln('  $s');
  }

  stdout.writeln('\nTitles changed: ${titleChanges.length}');
  for (final s in titleChanges) {
    stdout.writeln('  $s');
  }

  final sahifa = out
      .where((d) => d['cat'] == 'sahifa')
      .map((d) => d['order'] as int)
      .toSet();
  final days = out
      .where((d) => d['cat'] == 'ramadan' && (d['order'] as int) <= 30)
      .map((d) => d['order'] as int)
      .toSet();
  stdout.writeln(
    '\nSahifa missing: ${[for (var i = 1; i <= 55; i++) if (!sahifa.contains(i)) i]}',
  );
  stdout.writeln(
    'Ramadan days missing: ${[for (var i = 1; i <= 30; i++) if (!days.contains(i)) i]}',
  );

  stdout.writeln('\nLow tashkeel (< 60%):');
  for (final d in out) {
    var letters = 0, marks = 0;
    for (final l in d['lines'] as List) {
      final t = l['text'] as String;
      letters += _letters.allMatches(t).length;
      marks += _marks.allMatches(t).length;
    }
    final ratio = letters == 0 ? 0 : marks / letters;
    if (ratio < 0.6) {
      stdout.writeln('  ${d['title']}: ${(ratio * 100).round()}%');
    }
  }

  stdout.writeln('\nUnexpected characters left: ${unexpected.length}');
  unexpected.forEach((ch, where) {
    stdout.writeln(
      '  U+${ch.runes.first.toRadixString(16).toUpperCase()} "$ch" at $where',
    );
  });

  stdout.writeln('\nNotes:');
  for (final s in notes) {
    stdout.writeln('  $s');
  }
}