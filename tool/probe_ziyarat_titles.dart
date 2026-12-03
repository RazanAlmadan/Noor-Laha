// tool/probe_ziyarat_titles.dart
// Lists page titles that start with "زيارة" / "الزيارة" on ar.wikishia and
// ar.wikisource (all namespaces) and writes tool/out/ziyarat_titles.txt.
import 'dart:convert';
import 'dart:io';

const List<(String, String)> kSites = [
  ('wikishia', 'https://ar.wikishia.net/w/api.php'),
  ('wikisource', 'https://ar.wikisource.org/w/api.php'),
];
const List<String> kPrefixes = ['زيارة', 'الزيارة'];
// Namespaces: 0 main, 3000 "text" on wikishia.
const List<int> kNamespaces = [0, 3000];

Future<dynamic> _get(HttpClient c, Uri u) async {
  final HttpClientRequest r = await c.getUrl(u);
  r.headers.set('User-Agent', 'NoorLahaApp/1.0 (personal project)');
  final HttpClientResponse res = await r.close();
  final String body = await res.transform(utf8.decoder).join();
  return jsonDecode(body);
}

Future<void> main() async {
  final HttpClient c = HttpClient();
  final StringBuffer out = StringBuffer();
  for (final (String site, String api) in kSites) {
    for (final int ns in kNamespaces) {
      for (final String prefix in kPrefixes) {
        final Uri u = Uri.parse(api).replace(queryParameters: {
          'action': 'query',
          'list': 'allpages',
          'apprefix': ns == 3000 ? 'نص:$prefix'.replaceFirst('نص:', '') : prefix,
          'apnamespace': '$ns',
          'aplimit': '500',
          'format': 'json',
        });
        try {
          final dynamic j = await _get(c, u);
          final List<dynamic> pages =
              (j['query']?['allpages'] as List<dynamic>?) ?? <dynamic>[];
          for (final dynamic p in pages) {
            out.writeln('$site\tns$ns\t${p['title']}');
          }
          print('$site ns$ns "$prefix": ${pages.length}');
        } catch (e) {
          print('$site ns$ns "$prefix": error $e');
        }
      }
    }
  }
  c.close();
  Directory('tool/out').createSync(recursive: true);
  File('tool/out/ziyarat_titles.txt').writeAsStringSync(out.toString());
  print('Wrote tool/out/ziyarat_titles.txt');
}