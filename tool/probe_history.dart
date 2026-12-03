// tool/probe_history.dart
// Read-only: prints the OLDEST revisions (who, when, edit comment, size) of
// key pages on ar.wikisource and ar.wikishia, to see who added each text
// first and where they say it came from.
import 'dart:convert';
import 'dart:io';

const kUserAgent = 'NoorLahaTool/1.0 (contact: razanalmadn@gmail.com)';
const kOutDir = 'tool/out';

// host -> page titles to inspect
const Map<String, List<String>> kPages = <String, List<String>>{
  'ar.wikisource.org': <String>[
    'الصحيفة السجادية',
    'دعاء كميل',
    'دعاء أبي حمزة الثمالي',
    'دعاء عرفة',
    'دعاء الجوشن الكبير',
    'دعاء التوسل',
  ],
  'ar.wikishia.net': <String>[
    'نص:الدعاء 1 الصحيفة السجادية',
    'نص:الدعاء 1 من الصحيفة السجادية',
    'نص:دعاء كميل',
    'نص:دعاء أبي حمزة الثمالي',
    'نص:دعاء الإمام الحسين يوم عرفة',
    'نص:دعاء الجوشن الكبير',
    'نص:دعاء التوسل',
  ],
};

Future<Map<String, dynamic>?> _get(String host, Map<String, String> q) async {
  for (final String path in <String>['/w/api.php', '/api.php']) {
    final Uri uri = Uri.https(host, path, <String, String>{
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
        return jsonDecode(body) as Map<String, dynamic>;
      }
    } catch (_) {
      // try the next path
    } finally {
      client.close();
    }
  }
  return null;
}

Future<void> main() async {
  Directory(kOutDir).createSync(recursive: true);
  final StringBuffer out = StringBuffer();
  void log(String s) {
    print(s);
    out.writeln(s);
  }

  for (final MapEntry<String, List<String>> e in kPages.entries) {
    for (final String title in e.value) {
      log('=== ${e.key} :: $title');
      final Map<String, dynamic>? j = await _get(e.key, <String, String>{
        'action': 'query',
        'prop': 'revisions',
        'titles': title,
        'rvlimit': '6',
        'rvdir': 'newer', // oldest first
        'rvprop': 'user|timestamp|comment|size|tags',
        'redirects': '1',
      });
      final List<dynamic>? pages =
      j == null ? null : (j['query']?['pages'] as List<dynamic>?);
      if (pages == null || pages.isEmpty) {
        log('  (no answer)');
        continue;
      }
      final Map<String, dynamic> page = pages.first as Map<String, dynamic>;
      if (page['missing'] == true) {
        log('  (page missing)');
        continue;
      }
      final List<dynamic> revs =
          (page['revisions'] as List<dynamic>?) ?? <dynamic>[];
      for (final dynamic r in revs) {
        final Map<String, dynamic> m = r as Map<String, dynamic>;
        log('  ${m['timestamp']} | ${m['user']} | ${m['size']} bytes | '
            '${m['comment']}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  File('$kOutDir/page_history.txt').writeAsStringSync(out.toString());
  print('Wrote page_history.txt in $kOutDir');
}