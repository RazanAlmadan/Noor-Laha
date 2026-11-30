// tool/probe_sahifa.dart
// Fetches the Sahifa Sajjadiyya from ar.wikisource and compares it with
// our assets/data/duas.json. Read-only: it never modifies the app data.
import 'dart:convert';
import 'dart:io';

const kPage = 'الصحيفة السجادية';
// Put a real contact email here (Wikimedia asks for it).
const kUserAgent = 'NoorLahaTool/1.0 (contact: razanalmadn@gmail.com)';
const kOurs = 'assets/data/duas.json';
const kOutDir = 'tool/out';

Future<Map<String, dynamic>> _getJson(Map<String, String> q) async {
  final uri = Uri.https('ar.wikisource.org', '/w/api.php', {
    ...q,
    'format': 'json',
    'formatversion': '2',
  });
  final client = HttpClient()..userAgent = kUserAgent;
  try {
    final req = await client.getUrl(uri);
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}: $body');
    }
    return jsonDecode(body) as Map<String, dynamic>;
  } finally {
    client.close();
  }
}

String _htmlToText(String html) {
  var s = html.replaceAll(RegExp(r'<(script|style)[\s\S]*?</\1>'), '');
  s = s.replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</li>|</h[1-6]>'), '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&#160;', ' ')
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
  s = s.replaceAllMapped(
    RegExp(r'&#(\d+);'),
        (m) => String.fromCharCode(int.parse(m[1]!)),
  );
  return s;
}

// Maps a code unit to a bare Arabic letter, or 0 to drop it
// (harakat, tatweel, punctuation, digits, Latin).
int _letter(int r) {
  const map = {
    0x06CC: 0x064A, 0x0649: 0x064A, 0x06A9: 0x0643,
    0x0622: 0x0627, 0x0623: 0x0627, 0x0625: 0x0627, 0x0671: 0x0627,
    0x0629: 0x0647, 0x06BE: 0x0647, 0x06C0: 0x0647, 0x06C1: 0x0647,
  };
  final m = map[r];
  if (m != null) return m;
  // Hamza seats (ؤ ئ ء) are dropped so spelling variants compare equal.
  if ((r >= 0x0627 && r <= 0x063A) || (r >= 0x0641 && r <= 0x064A)) return r;
  return 0;
}

String _compact(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    final l = _letter(r);
    if (l != 0) b.writeCharCode(l);
  }
  return b.toString();
}

class WikiDua {
  WikiDua(this.head);
  final String head;
  final List<String> body = [];
  String get compact => _compact(body.join(' '));
}

Future<void> main() async {
  Directory(kOutDir).createSync(recursive: true);

  // 1) Sub-pages (to know if the text is split across pages).
  final subs = await _getJson({
    'action': 'query',
    'list': 'allpages',
    'apprefix': kPage,
    'aplimit': '100',
  });
  final titles = ((subs['query']['allpages']) as List)
      .map((e) => (e as Map)['title'])
      .toList();
  print('Pages starting with "$kPage": ${titles.length}');
  for (final t in titles) {
    print('  $t');
  }

  // 2) Main page text.
  final parsed = await _getJson({
    'action': 'parse',
    'page': kPage,
    'prop': 'text',
    'redirects': '1',
  });
  final text = _htmlToText(parsed['parse']['text'] as String);
  final lines = text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  print('Text lines on main page: ${lines.length}');

  // 3) Split into duas at lines like "الدعاء الاول: ...".
  // Matches "الدعاء ..." plus the Persian-yeh variants "الدعای ..." and
  // "دعای الدعاء ..." used by three headings on the page.
  final headRe = RegExp(r'^(?:دعای\s+)?الدع(?:اء|ای)\s');
  final wiki = <WikiDua>[];
  for (final l in lines) {
    if (headRe.hasMatch(l)) {
      wiki.add(WikiDua(l));
    } else if (wiki.isNotEmpty) {
      wiki.last.body.add(l);
    }
  }
  print('Duas found by heading pattern: ${wiki.length}');

  for (final w in wiki) {
    if (!w.head.contains(':')) print('  no-colon heading: ${w.head}');
  }

  // 4) Our Sahifa duas.
  final ours = (jsonDecode(File(kOurs).readAsStringSync())['duas'] as List)
      .cast<Map<String, dynamic>>()
      .map((d) => <String, dynamic>{...d, 'slug': d['slug'] ?? d['id']})
      .where((d) => d['cat'] == 'sahifa' || d['book'] == 'sahifa-sadschadiyya')
      .toList();
  print('Our Sahifa duas: ${ours.length}');

  List<String> ourLines(Map<String, dynamic> d) => [
    for (final l in d['lines'] as List)
      if ((l as Map)['kind'] == null) _compact(l['text'] as String),
  ].where((c) => c.length >= 12).toList();

  double coverage(List<String> mine, String wikiCompact) {
    if (mine.isEmpty) return 0;
    var hit = 0;
    for (final c in mine) {
      final probe = c.length > 30 ? c.substring(0, 30) : c;
      if (wikiCompact.contains(probe)) hit++;
    }
    return hit / mine.length;
  }

  final usedOurs = <String>{};
  final csv = StringBuffer('\uFEFFwiki_no,wiki_head,wiki_letters,'
      'our_slug,our_title,coverage_pct,our_lines\n');
  final diffs = StringBuffer();

  for (var i = 0; i < wiki.length; i++) {
    final w = wiki[i];
    final wc = w.compact;
    Map<String, dynamic>? best;
    var bestCov = 0.0;
    for (final d in ours) {
      final cov = coverage(ourLines(d), wc);
      if (cov > bestCov) {
        bestCov = cov;
        best = d;
      }
    }
    final head = w.head.length > 60 ? w.head.substring(0, 60) : w.head;
    if (best == null || bestCov < 0.5) {
      csv.writeln('${i + 1},"${head.replaceAll('"', '')}",${wc.length},,,0,0');
      continue;
    }
    usedOurs.add(best['slug'] as String);
    final mine = ourLines(best);
    csv.writeln('${i + 1},"${head.replaceAll('"', '')}",${wc.length},'
        '${best['slug']},"${(best['title'] as String).replaceAll('"', '')}",'
        '${(bestCov * 100).round()},${mine.length}');

    if (bestCov < 1.0) {
      diffs.writeln('== wiki #${i + 1} vs ${best['slug']} ==');
      var shown = 0;
      for (final l in best['lines'] as List) {
        if ((l as Map)['kind'] != null) continue;
        final c = _compact(l['text'] as String);
        if (c.length < 12) continue;
        final probe = c.length > 30 ? c.substring(0, 30) : c;
        if (!wc.contains(probe) && shown < 10) {
          diffs.writeln('  line ${l['n']}: ${l['text']}');
          shown++;
        }
      }
    }
  }

  final unmatched =
  ours.where((d) => !usedOurs.contains(d['slug'])).toList();
  final pageCompact = _compact(lines.join(' '));
  print('Our duas with no 1:1 block: ${unmatched.length}');
  for (final d in unmatched) {
    final cov = (coverage(ourLines(d), pageCompact) * 100).round();
    print('  ${d['slug']}  ${d['title']}  -> found anywhere on page: $cov%');
  }
  final duaWord = _compact('الدعاء');
  print('Lines near "الدعاء" that were NOT split as headings:');
  for (final l in lines) {
    final head = l.length > 40 ? l.substring(0, 40) : l;
    if (_compact(head).contains(duaWord) && !headRe.hasMatch(l)) {
      print('  ${l.length > 90 ? l.substring(0, 90) : l}');
    }
  }

  // Dump the split wiki duas (plus revision id for attribution)
  // so the merge step can read them.
  File('$kOutDir/sahifa_wiki.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'page': kPage,
      'revid': parsed['parse']['revid'],
      'fetchedAt': DateTime.now().toUtc().toIso8601String(),
      'duas': [
        for (var i = 0; i < wiki.length; i++)
          {'no': i + 1, 'head': wiki[i].head, 'lines': wiki[i].body},
      ],
    }),
  );

  File('$kOutDir/sahifa_report.csv').writeAsStringSync(csv.toString());
  File('$kOutDir/sahifa_diffs.txt').writeAsStringSync(diffs.toString());
  print('Wrote $kOutDir/sahifa_report.csv and sahifa_diffs.txt');
}