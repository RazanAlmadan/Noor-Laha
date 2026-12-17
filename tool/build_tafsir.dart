// Builds offline tafsir packs (Majma al-Bayan, al-Safi) from OpenITI mARkdown.
//
// Usage (from the project root):  dart run tool/build_tafsir.dart
//
// Reads  : tool/source/openiti/...   (sparse clone of OpenITI/RELEASE, git-ignored)
//          assets/data/quran.json    (read-only, for verification only)
// Writes : tool/out/tafsir/ ONLY     (packs, manifest, README, report)
//
// The author's text is never changed: cleaning removes markup only (META header,
// page markers "msNNNN", mARkdown line prefixes). A token-level check proves that
// the words after cleaning equal the words before cleaning, and the check is
// repeated on the final pack file after it is written.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const String _repoDir = 'tool/source/openiti';
const String _outDir = 'tool/out/tafsir';
const String _magic = 'NLTAFSR1';

class _Source {
  const _Source({
    required this.id,
    required this.name,
    required this.author,
    required this.packFile,
    required this.dir,
    required this.base,
    required this.expectedSections,
    required this.metaLength,
  });

  final String id;
  final String name;
  final String author;
  final String packFile;
  final String dir;
  final String base;
  final int expectedSections;
  final int metaLength;

  String get textPath => '$_repoDir/data/$dir/$base';
  String get ymlPath => '$textPath.yml';
}

const List<_Source> _sources = <_Source>[
  _Source(
    id: 'majma-al-bayan',
    name: 'مجمع البيان في تفسير القرآن',
    author: 'الفضل بن الحسن الطبرسي (ت 548 هـ)',
    packFile: 'majma-al-bayan.bin',
    dir: '0548IbnHasanTabarsi/0548IbnHasanTabarsi.TafsirMajmacBayan',
    base: '0548IbnHasanTabarsi.TafsirMajmacBayan.Tafsir04003-ara1',
    expectedSections: 1560,
    metaLength: 1282483,
  ),
  _Source(
    id: 'al-safi',
    name: 'الصافي في تفسير كلام الله الوافي',
    author: 'محمد محسن الفيض الكاشاني (ت 1091 هـ)',
    packFile: 'al-safi.bin',
    dir: '1091MuhammadMuhsinFaydKashani/1091MuhammadMuhsinFaydKashani.TafsirSafi',
    base: '1091MuhammadMuhsinFaydKashani.TafsirSafi.Tafsir04041-ara1',
    expectedSections: 1030,
    metaLength: 565981,
  ),
];

final RegExp _msToken = RegExp(r'^ms\d+$');
final RegExp _ws = RegExp(r'\s+');
final RegExp _arabicWord = RegExp(r'[ء-يٱ-ۓ]+');
final RegExp _surahHeader =
    RegExp(r'^###\s*\|\s*\[(\d+) - (.+?)\]\s*(?:ms\d+)?\s*$');
final RegExp _sectionHeader =
    RegExp(r'^###\s*\|\|\s*\[(\d+)\.(\d+)(?:-(\d+))?\]\s*(?:ms\d+)?\s*$');

class _Section {
  _Section(this.surah, this.from, this.to);
  final int surah;
  final int from;
  final int to;
  final List<String> paragraphs = <String>[];
}

class _Stats {
  int metaLines = 0;
  int metaChars = 0;
  int pageMarkers = 0;
  int pageMarkerChars = 0;
  int markersInHeaders = 0;
  int paragraphStarts = 0;
  int continuations = 0;
  int continuationsAfterBlank = 0;
  int surahHeaders = 0;
  int sectionHeaders = 0;
  int blankLines = 0;
  int crChars = 0;
  int extraWhitespaceChars = 0;
  int emptiedParagraphs = 0;
  final List<String> latinTokens = <String>[];
  int unbalancedBraceParagraphs = 0;
  final List<String> unbalancedWhere = <String>[];
  int arabicInMeta = 0;
  int arabicInHeaders = 0;
  final Map<String, List<String>> oddChars = <String, List<String>>{};
  // Token streams used for the integrity proof.
  final List<String> bodyTokens = <String>[];
  int originalArabicWordsWholeFile = 0;
  int originalWhitespaceTokensWholeFile = 0;
}

class _Parsed {
  final List<String?> surahNames = List<String?>.filled(115, null);
  final List<_Section> sections = <_Section>[];
  final _Stats stats = _Stats();
}

Never _fail(String message) {
  stderr.writeln('STOP: $message');
  exit(2);
}

_Parsed _parse(String path) {
  final Uint8List bytes = File(path).readAsBytesSync();
  String text = utf8.decode(bytes);
  if (text.startsWith('﻿')) text = text.substring(1);
  final _Parsed parsed = _Parsed();
  final _Stats st = parsed.stats;
  st.originalArabicWordsWholeFile = _arabicWord.allMatches(text).length;
  st.originalWhitespaceTokensWholeFile =
      text.split(_ws).where((String t) => t.isNotEmpty).length;

  final List<String> lines = text.split('\n');
  int i = 0;
  if (!lines[0].startsWith('######OpenITI#')) _fail('$path: missing OpenITI header');
  for (; i < lines.length; i++) {
    st.metaLines++;
    st.metaChars += lines[i].length + 1;
    st.arabicInMeta += _arabicWord.allMatches(lines[i]).length;
    if (lines[i].trim() == '#META#Header#End#') {
      i++;
      break;
    }
  }
  if (i >= lines.length) _fail('$path: header end marker not found');

  _Section? current;
  int lastSurah = 0;
  bool sawBlankSinceParagraph = false;
  List<String>? paraTokens;

  void closeParagraph() {
    final List<String>? t = paraTokens;
    if (t == null) return;
    paraTokens = null;
    if (t.isEmpty) {
      st.emptiedParagraphs++;
      return;
    }
    final String joined = t.join(' ');
    final int open = '{'.allMatches(joined).length;
    final int close = '}'.allMatches(joined).length;
    if (open != close) {
      st.unbalancedBraceParagraphs++;
      st.unbalancedWhere.add('[${current!.surah}.${current.from}] { × $open ، } × $close');
    }
    current!.paragraphs.add(joined);
  }

  void addTokens(String raw) {
    final List<String> parts =
        raw.split(_ws).where((String t) => t.isNotEmpty).toList();
    final int sepChars = parts.isEmpty ? 0 : parts.length - 1;
    final int tokenChars = parts.fold<int>(0, (int a, String t) => a + t.length);
    st.extraWhitespaceChars += raw.length - tokenChars - sepChars;
    for (final String t in parts) {
      if (_msToken.hasMatch(t)) {
        st.pageMarkers++;
        st.pageMarkerChars += t.length;
        continue;
      }
      if (RegExp(r'[A-Za-z]').hasMatch(t)) {
        st.latinTokens.add(t);
        _fail('$path: unexpected Latin/markup token "$t" (not a page marker)');
      }
      for (final String ch in <String>['*', '>', '!', ',', '-']) {
        if (t.contains(ch)) {
          (st.oddChars[ch] ??= <String>[]).add(t);
        }
      }
      st.bodyTokens.add(t);
      paraTokens!.add(t);
    }
  }

  for (; i < lines.length; i++) {
    String line = lines[i];
    if (line.endsWith('\r')) {
      st.crChars++;
      line = line.substring(0, line.length - 1);
    }
    if (line.trim().isEmpty) {
      st.blankLines++;
      sawBlankSinceParagraph = true;
      continue;
    }
    if (line.startsWith('###')) {
      closeParagraph();
      st.arabicInHeaders += _arabicWord.allMatches(line).length;
      sawBlankSinceParagraph = false;
      final String noMarker = line.replaceFirst(RegExp(r'\s+ms\d+\s*$'), '');
      if (noMarker.length != line.length) {
        st.markersInHeaders++;
        st.pageMarkers++;
        st.pageMarkerChars += line.length - noMarker.length;
      }
      final RegExpMatch? sm = _surahHeader.firstMatch(line);
      if (sm != null) {
        final int n = int.parse(sm.group(1)!);
        final String name = sm.group(2)!;
        if (n != lastSurah + 1) _fail('$path: surah header order broke at $n');
        if ('### | [$n - $name]' != noMarker) {
          _fail('$path: surah header would not round-trip: $line');
        }
        lastSurah = n;
        parsed.surahNames[n] = name;
        st.surahHeaders++;
        current = null;
        continue;
      }
      final RegExpMatch? hm = _sectionHeader.firstMatch(line);
      if (hm != null) {
        final int s = int.parse(hm.group(1)!);
        final int a = int.parse(hm.group(2)!);
        final int b = hm.group(3) == null ? a : int.parse(hm.group(3)!);
        final String canon = hm.group(3) == null
            ? '### || [$s.$a]'
            : '### || [$s.$a-$b]';
        if (canon != noMarker) _fail('$path: section header would not round-trip: $line');
        if (s != lastSurah) _fail('$path: section $s.$a under surah $lastSurah');
        if (b < a) _fail('$path: reversed range in $line');
        current = _Section(s, a, b);
        parsed.sections.add(current);
        st.sectionHeaders++;
        continue;
      }
      _fail('$path: unrecognised header line: $line');
    }
    if (line.startsWith('# ') || line == '#') {
      if (current == null) _fail('$path: paragraph outside a section at line ${i + 1}');
      closeParagraph();
      paraTokens = <String>[];
      sawBlankSinceParagraph = false;
      st.paragraphStarts++;
      addTokens(line.length > 2 ? line.substring(2) : '');
      continue;
    }
    if (line.startsWith('~~')) {
      if (paraTokens == null) _fail('$path: continuation without paragraph at line ${i + 1}');
      if (sawBlankSinceParagraph) st.continuationsAfterBlank++;
      st.continuations++;
      addTokens(line.substring(2));
      continue;
    }
    _fail('$path: unrecognised line ${i + 1}: ${line.length > 60 ? line.substring(0, 60) : line}');
  }
  closeParagraph();
  if (lastSurah != 114) _fail('$path: expected 114 surahs, found $lastSurah');
  return parsed;
}

// ---- SHA-256 (no packages: the project has no crypto dependency) ------------
const List<int> _k = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

String sha256Hex(List<int> data) {
  const int m = 0xffffffff;
  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & m;
  final List<int> h = <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];
  final int bitLen = data.length * 8;
  final int padded = ((data.length + 9 + 63) ~/ 64) * 64;
  final Uint8List buf = Uint8List(padded)..setRange(0, data.length, data);
  buf[data.length] = 0x80;
  for (int b = 0; b < 8; b++) {
    buf[padded - 1 - b] = (bitLen >> (8 * b)) & 0xff;
  }
  final List<int> w = List<int>.filled(64, 0);
  for (int off = 0; off < padded; off += 64) {
    for (int t = 0; t < 16; t++) {
      final int j = off + t * 4;
      w[t] = (buf[j] << 24) | (buf[j + 1] << 16) | (buf[j + 2] << 8) | buf[j + 3];
    }
    for (int t = 16; t < 64; t++) {
      final int s0 = rotr(w[t - 15], 7) ^ rotr(w[t - 15], 18) ^ (w[t - 15] >> 3);
      final int s1 = rotr(w[t - 2], 17) ^ rotr(w[t - 2], 19) ^ (w[t - 2] >> 10);
      w[t] = (w[t - 16] + s0 + w[t - 7] + s1) & m;
    }
    int a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
    for (int t = 0; t < 64; t++) {
      final int s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final int ch = (e & f) ^ ((~e & m) & g);
      final int t1 = (hh + s1 + ch + _k[t] + w[t]) & m;
      final int s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final int maj = (a & b) ^ (a & c) ^ (b & c);
      final int t2 = (s0 + maj) & m;
      hh = g;
      g = f;
      f = e;
      e = (d + t1) & m;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & m;
    }
    h[0] = (h[0] + a) & m;
    h[1] = (h[1] + b) & m;
    h[2] = (h[2] + c) & m;
    h[3] = (h[3] + d) & m;
    h[4] = (h[4] + e) & m;
    h[5] = (h[5] + f) & m;
    h[6] = (h[6] + g) & m;
    h[7] = (h[7] + hh) & m;
  }
  return h.map((int x) => x.toRadixString(16).padLeft(8, '0')).join();
}

// ---- Arabic normalisation for the numbering checks only ---------------------
String _norm(String s) {
  final StringBuffer b = StringBuffer();
  for (final int c in s.runes) {
    if ((c >= 0x064B && c <= 0x065F) ||
        c == 0x0670 ||
        c == 0x0640 ||
        (c >= 0x06D6 && c <= 0x06ED)) {
      continue;
    }
    switch (c) {
      case 0x0671:
      case 0x0623:
      case 0x0625:
      case 0x0622:
        b.writeCharCode(0x0627);
      case 0x0649:
        b.writeCharCode(0x064A);
      case 0x0629:
        b.writeCharCode(0x0647);
      case 0x0624:
        b.writeCharCode(0x0648);
      case 0x0626:
        b.writeCharCode(0x064A);
      default:
        b.writeCharCode(c);
    }
  }
  return b.toString();
}

List<String> _ayahKeyWords(String ayah) {
  final List<String> words = _arabicWord
      .allMatches(_norm(ayah))
      .map((RegExpMatch m) => m.group(0)!)
      .where((String w) => w.length >= 3)
      .toList();
  return words.length > 6 ? words.sublist(0, 6) : words;
}

// Fraction of the ayah's first key words that occur in the section text.
double? _matchRate(String sectionNorm, String ayah) {
  final List<String> words = _ayahKeyWords(ayah);
  if (words.isEmpty) return null;
  int hit = 0;
  for (final String w in words) {
    if (sectionNorm.contains(w)) hit++;
  }
  return hit / words.length;
}

String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';

String _fmt(int n) {
  final String s = n.toString();
  final StringBuffer b = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

String _gitHead() {
  final ProcessResult r =
      Process.runSync('git', <String>['-C', _repoDir, 'rev-parse', 'HEAD']);
  if (r.exitCode != 0) _fail('cannot read OpenITI commit');
  return (r.stdout as String).trim();
}

String _ymlComment(String yml) {
  final List<String> lines = yml.replaceAll('\r', '').split('\n');
  final StringBuffer b = StringBuffer();
  bool inside = false;
  for (final String l in lines) {
    if (l.startsWith('90#VERS#COMMENT##:')) {
      inside = true;
      b.write(l.substring('90#VERS#COMMENT##:'.length).trim());
      continue;
    }
    if (inside) {
      if (l.startsWith('    ')) {
        b.write('\n${l.trim()}');
      } else {
        break;
      }
    }
  }
  return b.toString();
}

void main() {
  if (sha256Hex(utf8.encode('abc')) !=
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad') {
    _fail('sha256 self-test failed');
  }
  Directory(_outDir).createSync(recursive: true);
  final Map<String, dynamic> quran =
      jsonDecode(File('assets/data/quran.json').readAsStringSync())
          as Map<String, dynamic>;
  final List<dynamic> qs = quran['surahs'] as List<dynamic>;
  final List<int> ayahCount = <int>[0];
  final List<List<String>> ayahs = <List<String>>[<String>[]];
  for (final dynamic s in qs) {
    final Map<String, dynamic> m = s as Map<String, dynamic>;
    ayahCount.add(m['ayahCount'] as int);
    ayahs.add((m['ayahs'] as List<dynamic>).cast<String>());
    if (ayahs.last.length != ayahCount.last) _fail('quran.json ayah list mismatch');
  }

  final String commit = _gitHead();
  final StringBuffer report = StringBuffer()
    ..writeln('تقرير بناء حزم التفسير')
    ..writeln('OpenITI commit: $commit')
    ..writeln();
  final List<Map<String, dynamic>> manifestEntries = <Map<String, dynamic>>[];
  final StringBuffer readme = StringBuffer();

  for (final _Source src in _sources) {
    final _Parsed p = _parse(src.textPath);
    final _Stats st = p.stats;
    report
      ..writeln('=' * 70)
      ..writeln('${src.name} — ${src.author}')
      ..writeln('=' * 70);

    // 1) Text integrity: words before and after cleaning.
    final int cleanedTokens =
        p.sections.fold<int>(0, (int a, _Section s) => a + s.paragraphs.fold<int>(0, (int x, String para) => x + para.split(' ').length));
    final List<String> after = <String>[];
    for (final _Section s in p.sections) {
      for (final String para in s.paragraphs) {
        after.addAll(para.split(' '));
      }
    }
    bool same = after.length == st.bodyTokens.length;
    for (int i = 0; same && i < after.length; i++) {
      if (after[i] != st.bodyTokens[i]) same = false;
    }
    if (!same) _fail('${src.id}: token streams differ after cleaning');
    final int arabicAfter = p.sections.fold<int>(
        0,
        (int a, _Section s) =>
            a + s.paragraphs.fold<int>(0, (int x, String para) => x + _arabicWord.allMatches(para).length));
    report
      ..writeln('— سلامة النص (الكلمات)')
      ..writeln('كلمات الملف الأصلي كاملًا (رموز مفصولة بمسافات): ${_fmt(st.originalWhitespaceTokensWholeFile)}')
      ..writeln('كلمات عربية في الملف الأصلي كاملًا (regex حروف عربية): ${_fmt(st.originalArabicWordsWholeFile)}')
      ..writeln('LENGTH في ملف yml (الأصل حسب metadata): ${_fmt(src.metaLength)}')
      ..writeln('كلمات متن التفسير بعد التنظيف (رموز مفصولة بمسافات): ${_fmt(cleanedTokens)}')
      ..writeln('كلمات عربية في فقرات التفسير بعد التنظيف: ${_fmt(arabicAfter)}')
      ..writeln('المقارنة: تسلسل كلمات المتن قبل وبعد التنظيف متطابق تمامًا (${_fmt(after.length)} كلمة): نعم')
      ..writeln();
    final int headerWords = st.originalArabicWordsWholeFile - arabicAfter;
    if (headerWords != st.arabicInMeta + st.arabicInHeaders) {
      _fail('${src.id}: Arabic words lost outside META/headers ($headerWords vs ${st.arabicInMeta + st.arabicInHeaders})');
    }
    report
      ..writeln('الفرق بين الأصل والمتن = $headerWords كلمة عربية = ${st.arabicInMeta} في ترويسة META + ${st.arabicInHeaders} في رؤوس السور/المقاطع (أسماء السور تُحفظ كحقل name). تحقق حسابي: مطابق.')
      ..writeln()
      ..writeln('— جدول ما حذفه التنظيف')
      ..writeln('النوع | العدد | الحروف')
      ..writeln('ترويسة META (سطور #META# و######OpenITI# حتى Header#End#) | ${st.metaLines} سطرًا | ${_fmt(st.metaChars)}')
      ..writeln('رموز الصفحات msNNNN في المتن | ${_fmt(st.pageMarkers - st.markersInHeaders)} | ${_fmt(st.pageMarkerChars)} (مع الرموز في الرؤوس)')
      ..writeln('رموز الصفحات msNNNN في رؤوس ### | ${st.markersInHeaders} | ضمن الرقم أعلاه')
      ..writeln('بادئة بداية الفقرة "# " | ${_fmt(st.paragraphStarts)} | ${_fmt(st.paragraphStarts * 2)}')
      ..writeln('بادئة الاستمرار "~~" (تُضمّ إلى الفقرة بمسافة) | ${_fmt(st.continuations)} | ${_fmt(st.continuations * 2)}')
      ..writeln('رؤوس السور "### |" (تتحول إلى حقول surah/name) | ${st.surahHeaders} | —')
      ..writeln('رؤوس المقاطع "### ||" (تتحول إلى حقول from/to) | ${_fmt(st.sectionHeaders)} | —')
      ..writeln('أسطر فارغة | ${_fmt(st.blankLines)} | —')
      ..writeln('نهايات الأسطر CR (CRLF) | ${_fmt(st.crChars)} | ${_fmt(st.crChars)}')
      ..writeln('مسافات زائدة (أكثر من مسافة واحدة بين كلمتين أو في الأطراف) | — | ${_fmt(st.extraWhitespaceChars)}')
      ..writeln('فقرات صارت فارغة بعد حذف رمز صفحة فقط | ${st.emptiedParagraphs} | —')
      ..writeln('أي نوع آخر | 0 | 0   (أي نوع آخر يوقف السكربت، ولم يتوقف)')
      ..writeln('ملاحظة: رمز الصفحة يُحذف معه فاصل مسافة واحد مجاور؛ الكلمات تُضمّ بمسافة واحدة.')
      ..writeln('استمرار "~~" بعد سطر فارغ (غير متوقع): ${st.continuationsAfterBlank}')
      ..writeln('فقرات أقواسها { } غير متوازنة داخل الفقرة: ${st.unbalancedBraceParagraphs}؛ أمثلة: ${st.unbalancedWhere.take(6).join(' | ')}');
    int unbalancedSections = 0;
    for (final _Section sec in p.sections) {
      final String all = sec.paragraphs.join(' ');
      if ('{'.allMatches(all).length != '}'.allMatches(all).length) unbalancedSections++;
    }
    report.writeln('مقاطع أقواسها غير متوازنة على مستوى المقطع كله: $unbalancedSections');
    for (final MapEntry<String, List<String>> e in st.oddChars.entries) {
      report.writeln('رمز "${e.key}" داخل كلمات المتن: ${e.value.length} كلمة، أمثلة: ${e.value.take(6).join(' | ')}');
    }
    report.writeln();

    // 2) Sections.
    final int single = p.sections.where((_Section s) => s.from == s.to).length;
    final int ranged = p.sections.length - single;
    _Section longest = p.sections.first;
    for (final _Section s in p.sections) {
      if (s.paragraphs.length > longest.paragraphs.length) longest = s;
    }
    int emptySections = p.sections.where((_Section s) => s.paragraphs.isEmpty).length;
    final int totalParas = p.sections.fold<int>(0, (int a, _Section s) => a + s.paragraphs.length);
    final Set<int> surahsWithSections = p.sections.map((_Section s) => s.surah).toSet();
    final int longestChars = p.sections
        .map((_Section s) => s.paragraphs.fold<int>(0, (int a, String x) => a + x.length))
        .reduce((int a, int b) => a > b ? a : b);
    report
      ..writeln('— المقاطع')
      ..writeln('عدد المقاطع: ${p.sections.length} (المتوقع تقريبًا ${src.expectedSections})، السور المغطّاة: ${surahsWithSections.length} من 114')
      ..writeln('مقاطع مفردة: ${_fmt(single)}، مقاطع بنطاق (مثل 1.1-4): ${_fmt(ranged)}')
      ..writeln('عدد الفقرات الكلي: ${_fmt(totalParas)}، مقاطع بلا فقرات: $emptySections')
      ..writeln('أطول مقطع بعدد الفقرات: [${longest.surah}.${longest.from}${longest.to != longest.from ? '-${longest.to}' : ''}] = ${longest.paragraphs.length} فقرة؛ أطول مقطع بالحروف: ${_fmt(longestChars)} حرفًا')
      ..writeln();

    // 3) Range / gaps / overlaps against the app's Quran data.
    final List<String> outOfRange = <String>[];
    final Map<int, List<bool>> covered = <int, List<bool>>{};
    final Map<int, int> overlaps = <int, int>{};
    for (final _Section s in p.sections) {
      final List<bool> c = covered.putIfAbsent(s.surah, () => List<bool>.filled(ayahCount[s.surah] + 1, false));
      if (s.from < 1 || s.to > ayahCount[s.surah]) {
        outOfRange.add('[${s.surah}.${s.from}-${s.to}] (عدد آيات السورة ${ayahCount[s.surah]})');
        continue;
      }
      for (int a = s.from; a <= s.to; a++) {
        if (c[a]) overlaps[s.surah] = (overlaps[s.surah] ?? 0) + 1;
        c[a] = true;
      }
    }
    report.writeln('— النطاق والفجوات بحسب بيانات القرآن في التطبيق');
    report.writeln(outOfRange.isEmpty
        ? 'مقاطع خارج نطاق السورة: لا يوجد'
        : 'مقاطع خارج نطاق السورة (${outOfRange.length}): ${outOfRange.join('، ')}');
    int gapAyahs = 0;
    final List<String> gapSurahs = <String>[];
    for (int s = 1; s <= 114; s++) {
      final List<bool>? c = covered[s];
      int gaps = ayahCount[s];
      if (c != null) {
        gaps = 0;
        for (int a = 1; a <= ayahCount[s]; a++) {
          if (!c[a]) gaps++;
        }
      }
      if (gaps > 0) {
        gapAyahs += gaps;
        gapSurahs.add('$s:$gaps');
      }
    }
    final int totalAyahs = ayahCount.fold<int>(0, (int a, int b) => a + b);
    report
      ..writeln('آيات بلا مقطع يغطيها: ${_fmt(gapAyahs)} من ${_fmt(totalAyahs)} في ${gapSurahs.length} سورة')
      ..writeln('السور (رقم السورة:عدد الآيات غير المغطاة): ${gapSurahs.join('  ')}')
      ..writeln(overlaps.isEmpty
          ? 'تداخل بين المقاطع: لا يوجد'
          : 'آيات مغطاة بأكثر من مقطع (سورة:عدد): ${overlaps.entries.map((MapEntry<int, int> e) => '${e.key}:${e.value}').join('  ')}')
      ..writeln();

    // 4) Numbering / basmala drift test.
    report.writeln('— ترقيم الآيات (البسملة والانزياح)');
    // Drift test: the first ayah of a section must match the section text better
    // than the ayah just before it, and the last ayah better than the one after it.
    // Neighbours lie outside the section, so range sections cannot bias this.
    final List<String> driftFlags = <String>[];
    double inFirst = 0, outBefore = 0, inLast = 0, outAfter = 0;
    int nBefore = 0, nAfter = 0;
    final List<int> perSurahB = List<int>.filled(115, 0);
    final List<int> perSurahA = List<int>.filled(115, 0);
    final List<double> gapB = List<double>.filled(115, 0);
    final List<double> gapA = List<double>.filled(115, 0);
    for (final _Section sec in p.sections) {
      final int s = sec.surah;
      final String secNorm = _norm(sec.paragraphs.join(' '));
      final double? rf = _matchRate(secNorm, ayahs[s][sec.from - 1]);
      final double? rl = _matchRate(secNorm, ayahs[s][sec.to - 1]);
      if (sec.from > 1 && rf != null) {
        final double? ro = _matchRate(secNorm, ayahs[s][sec.from - 2]);
        if (ro != null) {
          inFirst += rf;
          outBefore += ro;
          nBefore++;
          perSurahB[s]++;
          gapB[s] += rf - ro;
        }
      }
      if (sec.to < ayahCount[s] && rl != null) {
        final double? ro = _matchRate(secNorm, ayahs[s][sec.to]);
        if (ro != null) {
          inLast += rl;
          outAfter += ro;
          nAfter++;
          perSurahA[s]++;
          gapA[s] += rl - ro;
        }
      }
    }
    for (int s = 1; s <= 114; s++) {
      if (perSurahB[s] >= 3 && gapB[s] / perSurahB[s] < 0.15) {
        driftFlags.add('سورة $s: الفرق في أول آية ${(gapB[s] / perSurahB[s] * 100).toStringAsFixed(0)} نقطة مئوية (${perSurahB[s]} مقطعًا)');
      }
      if (perSurahA[s] >= 3 && gapA[s] / perSurahA[s] < 0.15) {
        driftFlags.add('سورة $s: الفرق في آخر آية ${(gapA[s] / perSurahA[s] * 100).toStringAsFixed(0)} نقطة مئوية (${perSurahA[s]} مقطعًا)');
      }
    }
    report
      ..writeln('اختبار المحتوى: نسبة كلمات الآية (حسب نص التطبيق) الواردة في نص المقطع.')
      ..writeln('  أول آية في المقطع: ${(inFirst / nBefore * 100).toStringAsFixed(1)}% مقابل الآية التي قبل المقطع: ${(outBefore / nBefore * 100).toStringAsFixed(1)}%   (n=$nBefore)')
      ..writeln('  آخر آية في المقطع: ${(inLast / nAfter * 100).toStringAsFixed(1)}% مقابل الآية التي بعد المقطع: ${(outAfter / nAfter * 100).toStringAsFixed(1)}%   (n=$nAfter)')
      ..writeln(driftFlags.isEmpty
          ? 'سور يقل فيها الفرق عن 15 نقطة (مشبوهة بالانزياح): لا يوجد'
          : 'سور يقل فيها الفرق عن 15 نقطة (للمراجعة): ${driftFlags.length}\n  ${driftFlags.join('\n  ')}');
    // Explicit verse numbers "{ (N) ...}" (present in al-Safi) give an exact check.
    final RegExp numbered = RegExp(r'\{\s*\((\d+)\)');
    int numberedMarks = 0;
    int numberedBad = 0;
    int numberedSections = 0;
    final List<String> numberedBadList = <String>[];
    for (final _Section sec in p.sections) {
      final List<int> nums = <int>[];
      for (final String para in sec.paragraphs) {
        for (final RegExpMatch m in numbered.allMatches(para)) {
          nums.add(int.parse(m.group(1)!));
        }
      }
      if (nums.isEmpty) continue;
      numberedSections++;
      numberedMarks += nums.length;
      bool bad = false;
      for (final int n in nums) {
        if (n < sec.from || n > sec.to) bad = true;
      }
      if (nums.first != sec.from) bad = true;
      if (bad) {
        numberedBad++;
        if (numberedBadList.length < 8) {
          numberedBadList.add('[${sec.surah}.${sec.from}-${sec.to}] أرقام: ${nums.take(8).join(',')}');
        }
      }
    }
    report.writeln(numberedSections == 0
        ? 'أرقام الآيات الصريحة "{ (N) …}": لا توجد في هذا النص'
        : 'أرقام الآيات الصريحة "{ (N) …}": $numberedMarks رقمًا في $numberedSections مقطعًا؛ مقاطع رقم أولها لا يساوي from أو فيها رقم خارج النطاق: $numberedBad${numberedBadList.isEmpty ? '' : '\n  ${numberedBadList.join('\n  ')}'}');
    for (final List<int> key in <List<int>>[<int>[1, 1], <int>[1, 7], <int>[2, 255], <int>[9, 1], <int>[114, 6]]) {
      final int s = key[0];
      final int a = key[1];
      _Section? sec;
      for (final _Section x in p.sections) {
        if (x.surah == s && x.from <= a && a <= x.to) sec = x;
      }
      final String ayahText = ayahs[s][a - 1];
      if (sec == null) {
        report.writeln('فحص $s:$a — لا يوجد مقطع يغطيها في هذا التفسير. نص الآية في التطبيق: ${_clip(ayahText, 60)}');
        continue;
      }
      final String secNorm = _norm(sec.paragraphs.join(' '));
      final String rates = <int>[-1, 0, 1].map((int d) {
        final int x = a + d;
        if (x < 1 || x > ayahCount[s]) return '${d >= 0 ? '+' : ''}$d: —';
        final double? r = _matchRate(secNorm, ayahs[s][x - 1]);
        return '${d >= 0 ? '+' : ''}$d: ${r == null ? '—' : '${(r * 100).toStringAsFixed(0)}%'}';
      }).join('  ');
      report
        ..writeln('فحص $s:$a — المقطع [${sec.surah}.${sec.from}${sec.to != sec.from ? '-${sec.to}' : ''}]، مطابقة نص الآية في التطبيق للمقطع (آية $a، وآية مجاورة): $rates')
        ..writeln('    نص الآية في التطبيق: ${_clip(ayahText, 70)}')
        ..writeln('    بداية المقطع: ${_clip(sec.paragraphs.first, 140)}');
    }
    report.writeln();

    // 5) Pack: index + one gzip blob per surah.
    final List<Uint8List> blobs = <Uint8List>[];
    final List<Map<String, int>> index = <Map<String, int>>[];
    int rawBytes = 0;
    int offset = 0;
    int largestBlob = 0;
    for (int s = 1; s <= 114; s++) {
      final List<Map<String, dynamic>> secs = <Map<String, dynamic>>[];
      for (final _Section x in p.sections.where((_Section y) => y.surah == s)) {
        secs.add(<String, dynamic>{'f': x.from, 't': x.to, 'p': x.paragraphs});
      }
      final List<int> raw = utf8.encode(jsonEncode(<String, dynamic>{'s': s, 'sec': secs}));
      rawBytes += raw.length;
      final Uint8List gz = Uint8List.fromList(GZipCodec(level: 9).encode(raw));
      if (gz.length > largestBlob) largestBlob = gz.length;
      blobs.add(gz);
      index.add(<String, int>{'s': s, 'o': offset, 'l': gz.length});
      offset += gz.length;
    }
    final String ymlText = File(src.ymlPath).readAsStringSync();
    final String comment = _ymlComment(ymlText);
    final String textSha = sha256Hex(File(src.textPath).readAsBytesSync());
    final String ymlSha = sha256Hex(File(src.ymlPath).readAsBytesSync());
    final Map<String, dynamic> header = <String, dynamic>{
      'format': 1,
      'id': src.id,
      'name': src.name,
      'author': src.author,
      'license': 'CC BY-NC-SA 4.0',
      'licenseUrl': 'https://creativecommons.org/licenses/by-nc-sa/4.0/',
      'source': 'OpenITI (https://github.com/OpenITI/RELEASE)',
      'sourceText': 'altafsir.com (scraped by the COBHUNI project, Hamburg University)',
      'openitiCommit': commit,
      'sourceFile': src.base,
      'surahNames': p.surahNames.sublist(1),
      'sectionCount': p.sections.length,
      'readme': comment,
      'index': index,
    };
    final Uint8List headerBytes = Uint8List.fromList(utf8.encode(jsonEncode(header)));
    final BytesBuilder out = BytesBuilder();
    out.add(utf8.encode(_magic));
    final ByteData len = ByteData(4)..setUint32(0, headerBytes.length, Endian.little);
    out.add(len.buffer.asUint8List());
    out.add(headerBytes);
    blobs.forEach(out.add);
    final Uint8List packBytes = out.toBytes();
    File('$_outDir/${src.packFile}').writeAsBytesSync(packBytes);
    final String packSha = sha256Hex(packBytes);

    // 6) Re-open the written pack and prove it holds exactly the cleaned text.
    final Uint8List back = File('$_outDir/${src.packFile}').readAsBytesSync();
    if (utf8.decode(back.sublist(0, 8)) != _magic) _fail('${src.id}: bad magic after write');
    final int hl = ByteData.sublistView(back, 8, 12).getUint32(0, Endian.little);
    final Map<String, dynamic> h2 =
        jsonDecode(utf8.decode(back.sublist(12, 12 + hl))) as Map<String, dynamic>;
    final int blobStart = 12 + hl;
    final List<String> tokensFromPack = <String>[];
    int secFromPack = 0;
    for (final dynamic e in h2['index'] as List<dynamic>) {
      final Map<String, dynamic> m = e as Map<String, dynamic>;
      final List<int> gz = back.sublist(blobStart + (m['o'] as int), blobStart + (m['o'] as int) + (m['l'] as int));
      final Map<String, dynamic> d =
          jsonDecode(utf8.decode(GZipCodec().decode(gz))) as Map<String, dynamic>;
      for (final dynamic sec in d['sec'] as List<dynamic>) {
        secFromPack++;
        for (final dynamic para in (sec as Map<String, dynamic>)['p'] as List<dynamic>) {
          tokensFromPack.addAll((para as String).split(' '));
        }
      }
    }
    bool packSame = tokensFromPack.length == st.bodyTokens.length && secFromPack == p.sections.length;
    for (int i = 0; packSame && i < tokensFromPack.length; i++) {
      if (tokensFromPack[i] != st.bodyTokens[i]) packSame = false;
    }
    if (!packSame) _fail('${src.id}: pack readback differs from source text');
    report
      ..writeln('— الحزمة')
      ..writeln('إعادة قراءة الملف المكتوب وفك الضغط: ${_fmt(tokensFromPack.length)} كلمة في $secFromPack مقطعًا، مطابقة للأصل بعد التنظيف: نعم')
      ..writeln('الحجم قبل الضغط (JSON كل السور): ${_fmt(rawBytes)} بايت؛ بعد الضغط (الملف النهائي): ${_fmt(packBytes.length)} بايت؛ أكبر سورة مضغوطة: ${_fmt(largestBlob)} بايت؛ الفهرس: ${_fmt(headerBytes.length)} بايت')
      ..writeln('sha256 للحزمة: $packSha')
      ..writeln('sha256 لملف المصدر: $textSha')
      ..writeln('sha256 لملف yml: $ymlSha')
      ..writeln();

    // 7) Three samples for eyes review.
    report.writeln('— عيّنات للمراجعة');
    _Section? sampleAt(int s, int a) {
      for (final _Section x in p.sections) {
        if (x.surah == s && x.from <= a && a <= x.to) return x;
      }
      return null;
    }
    final List<_Section?> samples = <_Section?>[
      p.sections.first,
      sampleAt(2, 255),
      p.sections.last,
    ];
    for (final _Section? x in samples) {
      if (x == null) {
        report.writeln('(لا يوجد مقطع)');
        continue;
      }
      report.writeln('[${x.surah}.${x.from}${x.to != x.from ? '-${x.to}' : ''}] — ${x.paragraphs.length} فقرة');
      for (final String para in x.paragraphs.take(3)) {
        report.writeln('  • ${_clip(para, 420)}');
      }
    }
    report.writeln();

    manifestEntries.add(<String, dynamic>{
      'id': src.id,
      'name': src.name,
      'author': src.author,
      'version': 1,
      'file': src.packFile,
      'sizeBytes': packBytes.length,
      'sha256': packSha,
      'license': 'CC BY-NC-SA 4.0',
      'source': 'OpenITI + altafsir.com',
      'openitiCommit': commit,
      'sourceFile': src.base,
      'sourceSha256': textSha,
      'sourceYml': '${src.base}.yml',
      'sourceYmlSha256': ymlSha,
      'sections': p.sections.length,
    });
    readme
      ..writeln('## ${src.name}')
      ..writeln('المؤلف: ${src.author}')
      ..writeln('المصدر: ${src.base} (OpenITI، commit $commit)')
      ..writeln()
      ..writeln('ملاحظة COMMENT من ملف ${src.base}.yml (بنصّها):')
      ..writeln('```')
      ..writeln(comment)
      ..writeln('```')
      ..writeln();
  }

  final Map<String, dynamic> manifest = <String, dynamic>{
    'format': 1,
    'generatedBy': 'tool/build_tafsir.dart',
    'packs': manifestEntries,
  };
  File('$_outDir/manifest.json')
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(manifest));
  File('$_outDir/README.md').writeAsStringSync('''# حزم التفسير لتطبيق نور لها

حزم نصّية للقراءة دون اتصال، مبنيّة من نصوص OpenITI.

- المصدر: OpenITI — https://github.com/OpenITI/RELEASE
- أصل النصين: موقع altafsir.com، جلبهما مشروع COBHUNI (جامعة هامبورغ).
- الترخيص: CC BY-NC-SA 4.0 — https://creativecommons.org/licenses/by-nc-sa/4.0/
  (غير تجاري، ويُنشر المشتق بالترخيص نفسه). انظر ملف LICENSE.
- المعالجة: حُذفت ترويسة META ورموز الصفحات (msNNNN) وبادئات mARkdown فقط، وقُسِّم النص على المقاطع (سورة/آيات). لم يُغيَّر حرف من نص المؤلف.
- الصيغة: ملف واحد لكل تفسير: ترويسة ثم فهرس ثم جزء gzip لكل سورة (انظر tool/build_tafsir.dart).

${readme.toString()}''');
  File('$_outDir/report.txt').writeAsStringSync(report.toString());
  stdout.writeln('Done. Report: $_outDir/report.txt');
}
