// tool/probe_wikishia.dart
// Read-only probe of ar.wikishia.net: prints the site's declared license,
// lists every page under the "نص:" prefix/namespace, and downloads the
// dua pages for COMPARISON ONLY (nothing here goes into the app).
import 'dart:convert';
import 'dart:io';

const kUserAgent = 'NoorLahaTool/1.0 (contact: you@example.com)';
const kHost = 'ar.wikishia.net';
const kOutDir = 'tool/out';


// The API path differs between MediaWiki installs; try both.
const List<String> kApiPaths = <String>['/api.php', '/w/api.php'];
String? _apiPath;

// Exact page titles to download (taken from wikishia_titles.txt).
const List<String> kWanted = <String>[
  'نص:دعاء كميل',
  'نص:دعاء أبي حمزة الثمالي',
  'نص:دعاء البهاء',
  'نص:دعاء التوسل',
  'نص:دعاء الجوشن الصغير',
  'نص:دعاء الجوشن الكبير',
  'نص:الجوشن الكبير',
  'نص:دعاء المجير',
  'نص:دعاء الإمام الحسين يوم عرفة',
  'نص:دعاء الإمام السجاد يوم عرفة',
  'نص:دعاء الافتتاح',
  'نص:دعاء الندبة',
  'نص:دعاء السمات',
  'نص:دعاء الصباح',
  'نص:دعاء العهد',
  'نص:دعاء العديلة',
  'نص:دعاء العشرات',
  'نص:دعاء الفرج',
  'نص:دعاء علقمة',
  'نص:دعاء مكارم الأخلاق',
  'نص:دعاء أم داوود',
  'نص:أعمال أم داوود',
  'نص:دعاء المشلول',
  'نص:دعاء يا من أرجوه',
  'نص:دعاء يا من أرجوه لكل خير',
  'نص:دعاء رجب',
  'نص:دعاء شهر رجب',
  'نص:دعا شهر رجب',
  'نص:دعاء يستشير',
  'نص:أدعية شهر رمضان المبارك',
  'نص:أدعية أيام شهر رمضان المبارك',
  'نص:دعاء الإمام الصادق (ع) في وداع شهر رمضان',
  'نص:المناجاة الشعبانية',
  'نص:الصلوات الشعبانية',
  'نص:حديث الكساء',
  'نص:زيارة عاشوراء',
  'نص:زيارة وارث',
  'نص:زيارة آل ياسين',
  'نص:زيارة آل يس',
  'نص:زيارة أمين الله',
  'نص:زيارة الأربعين',
  'نص:زيارة الناحية المقدسة',
  'نص:الزيارة الجامعة الكبيرة',
  'نص:الزيارة الرجبية للإمام الحسين عليه السلام',
  'نص:زيارة الشهداء',
  'نص:مناجاة التائبين',
  'نص:مناجاة الشاكين',
  'نص:مناجاة الخائفين',
  'نص:مناجاة الراجين',
  'نص:مناجاة الراغبين',
  'نص:مناجاة الشاكرين',
  'نص:مناجاة المطيعين',
  'نص:مناجاة المريدين',
  'نص:مناجاة المحبين',
  'نص:مناجاة المتوسلين',
  'نص:مناجاة الذاكرين',
  'نص:مناجاة المعتصمين',
  'نص:مناجاة الزاهدين',
  'نص:مناجاة العارفين',
  'نص:مناجاة المفتقرين',
];

Future<Map<String, dynamic>?> _get(Map<String, String> q) async {
  final List<String> paths =
  _apiPath != null ? <String>[_apiPath!] : kApiPaths;
  for (final String p in paths) {
    final Uri uri = Uri.https(kHost, p, <String, String>{
      ...q,
      'format': 'json',
      'formatversion': '2',
    });
    final HttpClient client = HttpClient()..userAgent = kUserAgent;
    try {
      final HttpClientRequest req = await client.getUrl(uri);
      final HttpClientResponse res = await req.close();
      final String body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200 && body.trimLeft().startsWith('{')) {
        _apiPath = p;
        return jsonDecode(body) as Map<String, dynamic>;
      }
      stderr.writeln('$p -> HTTP ${res.statusCode}');
    } catch (e) {
      stderr.writeln('$p -> $e');
    } finally {
      client.close();
    }
  }
  return null;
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

Future<void> main() async {
  Directory(kOutDir).createSync(recursive: true);

  // 1) Site info: the declared license and the namespaces.
  final Map<String, dynamic>? info = await _get(<String, String>{
    'action': 'query',
    'meta': 'siteinfo',
    'siprop': 'rightsinfo|namespaces|general',
  });
  if (info == null) {
    print('Could not reach the wikishia API (see messages above).');
    exit(1);
  }
  final Map<String, dynamic> q = info['query'] as Map<String, dynamic>;
  final Map<String, dynamic> rights =
      (q['rightsinfo'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  print('Declared license text: ${rights['text']}');
  print('Declared license url : ${rights['url']}');

  // Is "نص" a real namespace on this wiki?
  int? nsId;
  final Map<String, dynamic> namespaces =
      (q['namespaces'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  for (final dynamic v in namespaces.values) {
    final Map<String, dynamic> ns = v as Map<String, dynamic>;
    if (ns['name'] == 'نص') nsId = ns['id'] as int;
  }
  print('Namespace "نص": ${nsId ?? "none (using title prefix instead)"}');

  // 2) List all pages under it.
  final List<String> titles = <String>[];
  String? cont;
  do {
    final Map<String, dynamic>? j = await _get(<String, String>{
      'action': 'query',
      'list': 'allpages',
      'aplimit': '500',
      'apnamespace': '${nsId ?? 0}',
      if (nsId == null) 'apprefix': 'نص:',
      if (cont != null) 'apcontinue': cont,
    });
    if (j == null) break;
    final List<dynamic> pages =
        (j['query']['allpages'] as List<dynamic>?) ?? <dynamic>[];
    for (final dynamic p in pages) {
      titles.add((p as Map<String, dynamic>)['title'] as String);
    }
    final Map<String, dynamic>? c = j['continue'] as Map<String, dynamic>?;
    cont = c == null ? null : c['apcontinue'] as String?;
  } while (cont != null);
  File('$kOutDir/wikishia_titles.txt').writeAsStringSync(titles.join('\n'));
  print('Pages found: ${titles.length}');

  // 3) Download only the titles we asked for (skip any that don't exist).
  final Set<String> existing = titles.toSet();
  final List<String> chosen =
  kWanted.where((String t) => existing.contains(t)).toList();
  for (final String t in kWanted) {
    if (!existing.contains(t)) print('NOT ON SITE: $t');
  }

  // 4) Download each page.
  final List<Map<String, dynamic>> dump = <Map<String, dynamic>>[];
  for (final String title in chosen) {
    final Map<String, dynamic>? j = await _get(<String, String>{
      'action': 'parse',
      'page': title,
      'prop': 'text|revid',
      'redirects': '1',
    });
    if (j == null || j['parse'] == null) {
      print('MISSING: $title');
      continue;
    }
    final Map<String, dynamic> parse = j['parse'] as Map<String, dynamic>;
    final List<String> lines = _htmlToText(parse['text'] as String)
        .split('\n')
        .map((String l) => l.trim())
        .where((String l) => l.isNotEmpty)
        .toList();
    dump.add(<String, dynamic>{
      'title': title,
      'revid': parse['revid'],
      'lines': lines,
    });
    print('OK: $title (${lines.length} lines)');
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  File('$kOutDir/wikishia_duas.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
      'fetchedAt': DateTime.now().toUtc().toIso8601String(),
      'license': rights,
      'pages': dump,
    }),
  );
  print('Wrote wikishia_titles.txt and wikishia_duas.json in $kOutDir');
}