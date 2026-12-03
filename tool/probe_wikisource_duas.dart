// tool/probe_wikisource_duas.dart
// Reads the dua pages from ar.wikisource (category "أدعية") and compares
// each one with our duas.json (every category except the Sahifa).
// Read-only. Outputs go to tool/out/.
import 'dart:convert';
import 'dart:io';

const kUserAgent = 'NoorLahaTool/1.0 (contact: you@example.com)';
const kOurs = 'assets/data/duas.json';
const kOutDir = 'tool/out';

const List<String> kTitles = <String>[
  'دعاء أبي حمزة الثمالي',
  'دعاء البهاء',
  'دعاء التوسل',
  'دعاء الجوشن الصغير',
  'دعاء الجوشن الكبير',
  'دعاء المجير',
  'دعاء النبي محمد عليه السلام بعدما خذلته ثقيف',
  'دعاء عرفة',
  'دعاء كميل',
];

Future<Map<String, dynamic>> _getJson(Map<String, String> q) async {
  final Uri uri = Uri.https('ar.wikisource.org', '/w/api.php', <String, String>{
    ...q,
    'format': 'json',
    'formatversion': '2',
  });
  final HttpClient client = HttpClient()..userAgent = kUserAgent;
  try {
    final HttpClientRequest req = await client.getUrl(uri);
    final HttpClientResponse res = await req.close();
    final String body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}: $body');
    }
    return jsonDecode(body) as Map<String, dynamic>;
  } finally {
    client.close();
  }
}

String _htmlToText(String html) {
  String s = html.replaceAll(RegExp(r'<(script|style)[\s\S]*?</\1>'), '');
  s = s.replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</li>|</h[1-6]>'), '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&#160;', ' ')
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
  return s.replaceAllMapped(
    RegExp(r'&#(\d+);'),
        (Match m) => String.fromCharCode(int.parse(m[1]!)),
  );
}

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

Future<void> main() async {
  Directory(kOutDir).createSync(recursive: true);

  final List<Map<String, dynamic>> ours =
  ((jsonDecode(File(kOurs).readAsStringSync())
  as Map<String, dynamic>)['duas'] as List<dynamic>)
      .cast<Map<String, dynamic>>()
      .where((d) => d['cat'] != 'sahifa')
      .toList();

  final StringBuffer csv = StringBuffer(
      '\uFEFFwiki_title,wiki_letters,wiki_lines,our_id,our_title,coverage_pct,our_lines\n');
  final StringBuffer diffs = StringBuffer();
  final List<Map<String, dynamic>> dump = <Map<String, dynamic>>[];

  for (final String title in kTitles) {
    final Map<String, dynamic> j = await _getJson(<String, String>{
      'action': 'parse',
      'page': title,
      'prop': 'text',
      'redirects': '1',
    });
    if (j['parse'] == null) {
      print('MISSING: $title');
      csv.writeln('"$title",0,0,,,0,0');
      continue;
    }
    final String text = _htmlToText(j['parse']['text'] as String);
    final List<String> lines = text
        .split('\n')
        .map((String l) => l.trim())
        .where((String l) => l.isNotEmpty)
        .toList();
    final String page = _compact(lines.join(' '));
    dump.add(<String, dynamic>{'title': title, 'lines': lines});

    Map<String, dynamic>? best;
    double bestCov = 0;
    List<Map<String, dynamic>> bestMissing = <Map<String, dynamic>>[];
    int bestTotal = 0;
    for (final Map<String, dynamic> d in ours) {
      final List<Map<String, dynamic>> mine = (d['lines'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .where((l) => l['kind'] == null)
          .where((l) => _compact(l['text'] as String).length >= 12)
          .toList();
      if (mine.isEmpty) continue;
      final List<Map<String, dynamic>> missing = mine.where((l) {
        final String c = _compact(l['text'] as String);
        return !page.contains(c.length > 30 ? c.substring(0, 30) : c);
      }).toList();
      final double cov = 1 - missing.length / mine.length;
      if (cov > bestCov) {
        bestCov = cov;
        best = d;
        bestMissing = missing;
        bestTotal = mine.length;
      }
    }

    final String t = title.replaceAll('"', '');
    if (best == null || bestCov < 0.5) {
      csv.writeln('"$t",${page.length},${lines.length},,,0,0');
      continue;
    }
    csv.writeln('"$t",${page.length},${lines.length},${best['id']},'
        '"${(best['title'] as String).replaceAll('"', '')}",'
        '${(bestCov * 100).round()},$bestTotal');
    if (bestMissing.isNotEmpty) {
      diffs.writeln('== $title vs ${best['id']} ==');
      for (final Map<String, dynamic> l in bestMissing.take(12)) {
        diffs.writeln('  line ${l['n']}: ${l['text']}');
      }
    }
  }

  File('$kOutDir/wikisource_duas_report.csv').writeAsStringSync(csv.toString());
  File('$kOutDir/wikisource_duas_diffs.txt').writeAsStringSync(diffs.toString());
  File('$kOutDir/wikisource_duas.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
      'fetchedAt': DateTime.now().toUtc().toIso8601String(),
      'pages': dump,
    }),
  );
  print('Wrote wikisource_duas_report.csv, wikisource_duas_diffs.txt and '
      'wikisource_duas.json in $kOutDir');
}