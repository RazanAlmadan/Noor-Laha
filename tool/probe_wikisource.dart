// tool/probe_wikisource.dart
//
// Probes the Persian Wikisource transcription of "Mafatih al-Jinan"
// (1319 SH edition by Abbas Qummi) and checks which of OUR duas exist there.
//
// How it works:
//   1. Lists every page under the prefix "Mafatih al-Jinan/" (MediaWiki API).
//   2. Downloads the rendered text of each page (cached on disk).
//   3. For each dua in assets/data/duas.json, it searches the Wikisource
//      text using three "probes" (start / middle / end of our text) after
//      normalising both sides to bare Arabic letters (no harakat, no spaces,
//      Persian ye/kaf mapped to Arabic).
//   4. It also checks every line of our dua against the best matching page
//      to compute a coverage percentage and list the lines that differ.
//
// Run from the project root:  dart run tool/probe_wikisource.dart
//
// Outputs (tool/out/):
//   wiki_pages.csv     - every Wikisource page with its size
//   wiki_headings.csv  - candidate headings (lines that start with dua/ziyarat/munajat)
//   wiki_report.csv    - one row per dua of ours (status, page, coverage)
//   wiki_diffs.txt     - lines of our text that were NOT found in the best page
//
// This script only READS from Wikisource and writes into tool/out/.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

// ---------------------------------------------------------------- settings

/// Wikimedia asks for an identifying User-Agent. Put your email here.
const String kUserAgent =
    'NoorLahaResearch/1.0 (personal research; contact: razanalmadn@gmail.com)';

const String kHost = 'fa.wikisource.org';
const String kDuasJson = 'assets/data/duas.json';
const String kOutDir = 'tool/out';

/// Sahifa Sajjadiyya is a separate book, so it is not inside Mafatih.
/// Set to true if you still want it searched.
const bool kIncludeSahifa = false;

/// Number of letters used for each start/middle/end probe.
const int kProbeLen = 30;

/// A dua counts as "found OK" when this share of its lines is matched.
const double kOkCoverage = 0.90;

/// Page prefix, built from code points to avoid any typing problem:
/// "Mafatih al-Jinan/" in Persian script.
final String kPagePrefix = String.fromCharCodes(const [
  0x0645, 0x0641, 0x0627, 0x062A, 0x06CC, 0x062D, 0x20, // mafatih
  0x0627, 0x0644, 0x062C, 0x0646, 0x0627, 0x0646, 0x2F, // al-jinan/
]);

// ------------------------------------------------------------ normalisation

/// Maps one code point to a canonical bare Arabic letter, or 0 to drop it.
int _letter(int r) {
  switch (r) {
    case 0x06CC: // Persian ye
    case 0x0649: // alef maqsura
    case 0x0626: // hamza on ye
      return 0x064A;
    case 0x06A9: // Persian kaf
      return 0x0643;
    case 0x0622: // alef madda
    case 0x0623: // alef hamza above
    case 0x0625: // alef hamza below
    case 0x0671: // alef wasla
      return 0x0627;
    case 0x0629: // teh marbuta
    case 0x06BE: // heh doachashmee
    case 0x06C0: // heh with yeh above
    case 0x06C1: // heh goal
      return 0x0647;
    case 0x0624: // waw hamza
      return 0x0648;
  }
  // Basic Arabic letters only (no lone hamza, no tatweel, no harakat).
  if ((r >= 0x0627 && r <= 0x063A) || (r >= 0x0641 && r <= 0x064A)) return r;
  return 0;
}

bool _isSpaceLike(int r) =>
    r == 0x20 || r == 0x09 || r == 0x0A || r == 0x0D || r == 0xA0 || r == 0x200C;

/// Letters only, words separated by single spaces.
String _norm(String s) {
  final b = StringBuffer();
  var lastSpace = true;
  for (final r in s.runes) {
    final m = _letter(r);
    if (m != 0) {
      b.writeCharCode(m);
      lastSpace = false;
    } else if (_isSpaceLike(r)) {
      if (!lastSpace) {
        b.write(' ');
        lastSpace = true;
      }
    }
    // Everything else (harakat, digits, punctuation) is dropped silently.
  }
  return b.toString().trim();
}

/// Letters only, no spaces at all. Makes "wa al-hamdu" and "wal-hamdu" equal.
String _compact(String s) => _norm(s).replaceAll(' ', '');

final String _basmala = _compact('بسم الله الرحمن الرحيم');

final List<String> _markerPrefixes =
['دعا', 'زيارت', 'مناجات'].map(_norm).toList();

final Set<String> _titleStop = {
  'دعاء', 'دعای', 'زيارة', 'زیارت', 'مناجاة', 'مناجات',
  'في', 'من', 'عليه', 'السلام', 'الامام', 'امام',
}.map(_norm).toSet();

// -------------------------------------------------------------------- HTTP

final HttpClient _client = HttpClient()
  ..userAgent = kUserAgent
  ..connectionTimeout = const Duration(seconds: 20);

Future<Map<String, dynamic>> _getJson(Uri uri) async {
  for (var attempt = 1; attempt <= 4; attempt++) {
    try {
      final req = await _client.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 90));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        return jsonDecode(body) as Map<String, dynamic>;
      }
      stderr.writeln('HTTP ${res.statusCode} (attempt $attempt)');
    } catch (e) {
      stderr.writeln('Request failed (attempt $attempt): $e');
    }
    await Future<void>.delayed(Duration(seconds: 2 * attempt));
  }
  throw Exception('Giving up on $uri');
}

/// Lists all non-redirect pages under the Mafatih prefix.
Future<List<String>> _listPages() async {
  final titles = <String>[];
  String? cont;
  do {
    final params = <String, String>{
      'action': 'query',
      'list': 'allpages',
      'apprefix': kPagePrefix,
      'apfilterredir': 'nonredirects',
      'aplimit': '500',
      'format': 'json',
      'formatversion': '2',
    };
    if (cont != null) params['apcontinue'] = cont;
    final json = await _getJson(Uri.https(kHost, '/w/api.php', params));
    for (final p in (json['query']['allpages'] as List)) {
      titles.add(p['title'] as String);
    }
    cont = json['continue']?['apcontinue'] as String?;
  } while (cont != null);
  return titles;
}

/// Fetches the rendered page (transcluded proofread pages included).
Future<String> _fetchPageText(String title) async {
  final json = await _getJson(Uri.https(kHost, '/w/api.php', {
    'action': 'parse',
    'page': title,
    'prop': 'text',
    'format': 'json',
    'formatversion': '2',
    'disableeditsection': '1',
    'disablelimitreport': '1',
  }));
  if (json['error'] != null) {
    throw Exception('API error for "$title": ${json['error']}');
  }
  return _htmlToText(json['parse']['text'] as String);
}

String _htmlToText(String html) {
  var s = html;
  s = s.replaceAll(
      RegExp(r'<(script|style)[^>]*>.*?</\1>', dotAll: true, caseSensitive: false),
      ' ');
  s = s.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), ' ');
  s = s.replaceAll(
      RegExp(r'<br\s*/?>|</(p|div|li|h[1-6]|tr|dd|dt|blockquote)>',
          caseSensitive: false),
      '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = s.replaceAllMapped(RegExp(r'&#(x?)([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m[2]!, radix: m[1] == 'x' ? 16 : 10);
    return code == null ? '' : String.fromCharCode(code);
  });
  const named = {
    '&nbsp;': ' ', '&amp;': '&', '&lt;': '<', '&gt;': '>',
    '&quot;': '"', '&apos;': "'",
  };
  named.forEach((k, v) => s = s.replaceAll(k, v));
  return s.replaceAll('\r', '');
}

// ------------------------------------------------------------------- pages

class _Heading {
  const _Heading(this.raw, this.norm);
  final String raw;
  final String norm;
}

class _Page {
  _Page(this.title, this.text, this.compact, this.headings);

  final String title;
  final String text;
  final String compact;
  final List<_Heading> headings;

  factory _Page.build(String title, String text) {
    final headings = <_Heading>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.length > 110) continue;
      final n = _norm(trimmed);
      if (n.isEmpty) continue;
      final first = n.split(' ').first;
      if (_markerPrefixes.any((p) => first.startsWith(p))) {
        headings.add(_Heading(trimmed, n));
      }
    }
    return _Page(title, text, _compact(text), headings);
  }
}

String _hash(String s) {
  var h = 0x811C9DC5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16);
}

Future<_Page> _loadPage(String title) async {
  final cache = File('$kOutDir/wiki_cache/${_hash(title)}.txt');
  String text;
  if (cache.existsSync()) {
    final raw = cache.readAsStringSync();
    final nl = raw.indexOf('\n');
    text = nl < 0 ? '' : raw.substring(nl + 1);
  } else {
    text = await _fetchPageText(title);
    cache.writeAsStringSync('$title\n$text');
    await Future<void>.delayed(const Duration(milliseconds: 600));
  }
  return _Page.build(title, text);
}

// ---------------------------------------------------------------- analysis

class _Cov {
  _Cov(this.total, this.found, this.missing);
  final int total;
  final int found;
  final List<int> missing; // indexes into the dua's content lines
  double get ratio => total == 0 ? 0 : found / total;
}

/// Checks the start of every line of our dua against one page.
_Cov _coverage(List<String> comps, _Page page) {
  var total = 0;
  var found = 0;
  final missing = <int>[];
  for (var i = 0; i < comps.length; i++) {
    final c = comps[i];
    if (c.length < 12) continue;
    total++;
    final probe = c.substring(0, min(30, c.length));
    if (page.compact.contains(probe)) {
      found++;
    } else {
      missing.add(i);
    }
  }
  return _Cov(total, found, missing);
}

List<String> _makeProbes(String all) {
  if (all.isEmpty) return const [];
  if (all.length < 90) return [all];
  final mid = (all.length - kProbeLen) ~/ 2;
  return [
    all.substring(0, kProbeLen),
    all.substring(mid, mid + kProbeLen),
    all.substring(all.length - kProbeLen),
  ];
}

/// Distinctive words of a title (generic words like "dua" are removed).
List<String> _titleTokens(String title) {
  final out = <String>[];
  for (final t in _norm(title).split(' ')) {
    if (t.isEmpty) continue;
    final stripped = (t.startsWith('ال') && t.length > 4) ? t.substring(2) : t;
    if (_titleStop.contains(t) || _titleStop.contains(stripped)) continue;
    out.add(stripped);
  }
  return out;
}

String _csv(List<Object?> cells) => cells.map((c) {
  final s = '${c ?? ''}';
  return '"${s.replaceAll('"', '""')}"';
}).join(',');

// -------------------------------------------------------------------- main

Future<void> main() async {
  Directory('$kOutDir/wiki_cache').createSync(recursive: true);
  final bom = String.fromCharCode(0xFEFF);

  stdout.writeln('Listing pages under the Mafatih prefix...');
  final titles = await _listPages();
  stdout.writeln('Found ${titles.length} pages.');
  if (titles.isEmpty) {
    stderr.writeln('No pages found. Check your connection or the prefix.');
    exit(1);
  }

  final pages = <_Page>[];
  for (var i = 0; i < titles.length; i++) {
    stdout.writeln('[${i + 1}/${titles.length}] ${titles[i]}');
    pages.add(await _loadPage(titles[i]));
  }

  // ---- pages + headings files
  final pagesCsv = StringBuffer(bom)
    ..writeln(_csv(['page', 'raw_chars', 'arabic_letters', 'headings', 'note']));
  final headCsv = StringBuffer(bom)..writeln(_csv(['page', 'heading']));
  for (final p in pages) {
    pagesCsv.writeln(_csv([
      p.title,
      p.text.length,
      p.compact.length,
      p.headings.length,
      p.compact.length < 1500 ? 'SMALL-check if transcribed' : '',
    ]));
    for (final h in p.headings) {
      headCsv.writeln(_csv([p.title, h.raw]));
    }
  }
  File('$kOutDir/wiki_pages.csv').writeAsStringSync(pagesCsv.toString());
  File('$kOutDir/wiki_headings.csv').writeAsStringSync(headCsv.toString());

  // ---- compare with our duas
  final data = jsonDecode(File(kDuasJson).readAsStringSync())
  as Map<String, dynamic>;
  final duas = (data['duas'] as List).cast<Map<String, dynamic>>();

  final report = StringBuffer(bom)
    ..writeln(_csv([
      'id', 'cat', 'title', 'lines', 'status', 'probes(S/M/E)',
      'best_page', 'coverage_%', 'missing_lines', 'heading_hints',
    ]));
  final diffs = StringBuffer();
  final byStatus = <String, int>{};
  final byCat = <String, Map<String, int>>{};
  final notFound = <String>[];

  for (final dua in duas) {
    final id = dua['id'] as String;
    final cat = dua['cat'] as String;
    final title = dua['title'] as String;

    void count(String status) {
      byStatus[status] = (byStatus[status] ?? 0) + 1;
      final m = byCat.putIfAbsent(cat, () => <String, int>{});
      m[status] = (m[status] ?? 0) + 1;
    }

    // Content lines only (notes and headings are skipped).
    final texts = <String>[];
    final numbers = <Object?>[];
    for (final l in (dua['lines'] as List).cast<Map<String, dynamic>>()) {
      if (l['kind'] != null) continue;
      texts.add(l['text'] as String);
      numbers.add(l['n']);
    }

    if (cat == 'sahifa' && !kIncludeSahifa) {
      count('SKIP_SAHIFA');
      report.writeln(_csv([id, cat, title, texts.length, 'SKIP_SAHIFA',
        '', '', '', '', '']));
      continue;
    }

    final comps = [for (final t in texts) _compact(t)];
    if (comps.isNotEmpty && comps[0].startsWith(_basmala)) {
      comps[0] = comps[0].substring(_basmala.length);
    }
    final all = comps.join();
    final probes = _makeProbes(all);
    if (probes.isEmpty) {
      count('EMPTY');
      report.writeln(_csv([id, cat, title, texts.length, 'EMPTY',
        '', '', '', '', '']));
      continue;
    }

    // Which pages contain which probe.
    final pageHits = <int, int>{};
    for (var pi = 0; pi < pages.length; pi++) {
      var n = 0;
      for (final p in probes) {
        if (pages[pi].compact.contains(p)) n++;
      }
      if (n > 0) pageHits[pi] = n;
    }

    String status;
    var signature = '';
    String bestTitle = '';
    String covText = '';
    var missCount = 0;

    if (pageHits.isEmpty) {
      status = 'NOT_FOUND';
      signature = List.filled(probes.length, '-').join();
    } else {
      final candidates = pageHits.keys.toList()
        ..sort((a, b) => pageHits[b]!.compareTo(pageHits[a]!));
      int bestIdx = candidates.first;
      _Cov? bestCov;
      for (final ci in candidates.take(4)) {
        final cov = _coverage(comps, pages[ci]);
        if (bestCov == null ||
            pageHits[ci]! > pageHits[bestIdx]! ||
            (pageHits[ci] == pageHits[bestIdx] && cov.ratio > bestCov.ratio)) {
          bestIdx = ci;
          bestCov = cov;
        }
      }
      final best = pages[bestIdx];
      bestTitle = best.title;
      final cov = bestCov!;
      covText = (cov.ratio * 100).toStringAsFixed(0);
      missCount = cov.missing.length;

      const letters = ['S', 'M', 'E'];
      final sig = StringBuffer();
      for (var i = 0; i < probes.length; i++) {
        final ch = probes.length == 1 ? 'S' : letters[i];
        sig.write(best.compact.contains(probes[i]) ? ch : '-');
      }
      signature = sig.toString();

      final allHit = !signature.contains('-');
      if (allHit && cov.ratio >= kOkCoverage) {
        status = 'FOUND_OK';
      } else if (allHit) {
        status = 'FOUND_DIFF';
      } else {
        status = 'PARTIAL';
      }

      if (cov.missing.isNotEmpty) {
        diffs.writeln('[$id] $title  |  $bestTitle  |  coverage $covText%');
        for (final mi in cov.missing.take(10)) {
          final t = texts[mi];
          diffs.writeln('   line ${numbers[mi]}: '
              '${t.substring(0, min(90, t.length))}');
        }
        if (cov.missing.length > 10) {
          diffs.writeln('   ... and ${cov.missing.length - 10} more');
        }
        diffs.writeln();
      }
    }

    // Heading hints help when the text itself was not matched.
    var hints = '';
    if (status != 'FOUND_OK') {
      final tokens = _titleTokens(title);
      if (tokens.isNotEmpty) {
        final found = <String>[];
        for (final p in pages) {
          for (final h in p.headings) {
            if (tokens.every((t) => h.norm.contains(t))) {
              found.add('${p.title} :: ${h.raw}');
              if (found.length >= 2) break;
            }
          }
          if (found.length >= 2) break;
        }
        hints = found.join(' | ');
      }
    }

    count(status);
    if (status == 'NOT_FOUND') notFound.add('$title ($cat)');
    report.writeln(_csv([id, cat, title, texts.length, status, signature,
      bestTitle, covText, missCount, hints]));
  }

  File('$kOutDir/wiki_report.csv').writeAsStringSync(report.toString());
  File('$kOutDir/wiki_diffs.txt').writeAsStringSync(diffs.toString());

  // ---- console summary
  stdout.writeln('\n===== Summary =====');
  stdout.writeln('Wikisource pages: ${pages.length}, '
      'total letters: ${pages.fold<int>(0, (a, p) => a + p.compact.length)}');
  stdout.writeln('Our duas: ${duas.length}');
  byStatus.forEach((k, v) => stdout.writeln('  $k: $v'));
  stdout.writeln('\nBy category:');
  byCat.forEach((cat, m) => stdout.writeln('  $cat: $m'));
  if (notFound.isNotEmpty) {
    stdout.writeln('\nNOT_FOUND (${notFound.length}):');
    for (final n in notFound) {
      stdout.writeln('  - $n');
    }
  }
  stdout.writeln('\nFiles written to $kOutDir/');
}