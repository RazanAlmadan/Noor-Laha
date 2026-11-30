import 'dart:convert';
import 'dart:io';

// One-time script: downloads the Arabic text of the duas and ziyarat from
// the duas.pro API and saves it in assets/data/duas.json.
//
// Run from the project folder:   dart run tool/fetch_duas.dart
//
// Only the Arabic text is taken: no translations, audio, images or
// descriptions.

// ---------- Settings ----------

// The API address. If the script cannot reach it, take the right address
// from the API documentation (the Postman link in the project's README).
const String kBaseUrl = 'https://dhreftlcbkiqbsprhjqh.supabase.co/functions/v1';

// Which kinds of texts to download.
const List<String> kTypes = <String>['dua', 'ziyarat'];

const int kPageSize = 200;

// A pause between requests, so the server is not overloaded.
const Duration kDelay = Duration(seconds: 1);

const String kOutput = 'tool/duas_raw.json';

// Titles that are missing from the API's Arabic data, filled in by hand.
const Map<String, String> kTitleFixes = <String, String>{
  '20-makaerumul-akhlaq-noble-traits': 'دعاء مكارم الأخلاق',
};

final HttpClient _client = HttpClient()
  ..connectionTimeout = const Duration(seconds: 15);

// Reads one JSON answer. It tries three times before giving up.
Future<Map<String, dynamic>> _getJson(
    String path,
    Map<String, String> query,
    ) async {
  final Uri uri = Uri.parse('$kBaseUrl/$path').replace(
    queryParameters: query.isEmpty ? null : query,
  );

  for (int attempt = 1; attempt <= 3; attempt++) {
    try {
      final HttpClientRequest request = await _client.getUrl(uri);
      final HttpClientResponse response =
      await request.close().timeout(const Duration(seconds: 30));
      final String body = await response.transform(utf8.decoder).join();

      if (response.statusCode == 200) {
        return jsonDecode(body) as Map<String, dynamic>;
      }
      stderr.writeln('HTTP ${response.statusCode} for $uri');
    } catch (e) {
      stderr.writeln('Attempt $attempt failed for $uri: $e');
    }
    await Future<void>.delayed(Duration(seconds: 2 * attempt));
  }
  throw Exception('Could not read $uri');
}

Future<void> main() async {
  try {
    await _run();
  } finally {
    _client.close(force: true);
  }
}

Future<void> _run() async {
  // 1) The code of the Arabic language.
  final Map<String, dynamic> languagesBody =
  await _getJson('languages', <String, String>{});
  final List<dynamic> languages =
      languagesBody['data'] as List<dynamic>? ?? <dynamic>[];

  String? arabic;
  for (final dynamic raw in languages) {
    final Map<String, dynamic> language = raw as Map<String, dynamic>;
    final String code = '${language['code']}';
    final String name = '${language['name_in_en']}'.toLowerCase();
    if (code == 'ar' || name == 'arabic') {
      arabic = code;
      break;
    }
  }
  if (arabic == null) {
    stderr.writeln('The Arabic language was not found. Languages: $languages');
    exit(1);
  }
  stdout.writeln('Arabic language code: $arabic');

  // 2) The list of texts of each kind.
  final Map<String, Map<String, dynamic>> found =
  <String, Map<String, dynamic>>{};
  final List<String> problems = <String>[];

  for (final String type in kTypes) {
    int page = 1;
    int totalPages = 1;
    int totalCount = 0;
    int added = 0;

    while (page <= totalPages) {
      final Map<String, dynamic> body = await _getJson('duas', <String, String>{
        'languages': arabic,
        'types': type,
        'size': '$kPageSize',
        'page': '$page',
      });

      final List<dynamic> items = body['data'] as List<dynamic>? ?? <dynamic>[];
      final Map<String, dynamic>? pagination =
      body['pagination'] as Map<String, dynamic>?;
      totalPages = (pagination?['totalPages'] as num?)?.toInt() ?? 1;
      totalCount = (pagination?['totalCount'] as num?)?.toInt() ?? 0;

      for (final dynamic raw in items) {
        final Map<String, dynamic> item = raw as Map<String, dynamic>;
        final String slug = item['slug'] as String;
        if (found.containsKey(slug)) continue;
        found[slug] = <String, dynamic>{'slug': slug, 'type': type};
        added++;
      }

      stdout.writeln('List "$type": page $page of $totalPages');
      page++;
      await Future<void>.delayed(kDelay);
    }

    if (added != totalCount) {
      problems.add('Type "$type": the server says $totalCount texts, '
          'but $added were collected (a page may have repeated or skipped one).');
    }
  }

  stdout.writeln('Texts found: ${found.length}');

  // 3) The Arabic lines of each text.
  final List<Map<String, dynamic>> duas = <Map<String, dynamic>>[];
  int index = 0;

  for (final MapEntry<String, Map<String, dynamic>> entry in found.entries) {
    index++;
    final String slug = entry.key;
    stdout.writeln('[$index/${found.length}] $slug');

    try {
      final Map<String, dynamic> body = await _getJson(
        'duas/${Uri.encodeComponent(slug)}',
        <String, String>{'languages': arabic},
      );
      final Map<String, dynamic> data = body['data'] as Map<String, dynamic>;
      final Map<String, dynamic> titles =
          (data['title'] as Map<String, dynamic>?) ?? <String, dynamic>{};

      final List<Map<String, dynamic>> lines = <Map<String, dynamic>>[];
      for (final dynamic rawLine in (data['lines'] as List<dynamic>? ?? <dynamic>[])) {
        final Map<String, dynamic> line = rawLine as Map<String, dynamic>;

        // The Arabic text of this line.
        Map<String, dynamic>? ar;
        for (final dynamic t in (line['translations'] as List<dynamic>? ?? <dynamic>[])) {
          final Map<String, dynamic> translation = t as Map<String, dynamic>;
          if (translation['language'] == arabic) {
            ar = translation;
            break;
          }
        }

        final String text = ((ar?['text'] as String?) ?? '').trim();
        if (text.isEmpty) continue;

        final Object? section = ar?['section_title'];
        lines.add(<String, dynamic>{
          'n': line['line_number'],
          'text': text,
          if (section != null && '$section'.trim().isNotEmpty)
            'section': '$section'.trim(),
          if (line['begin_of_section'] == true) 'start': true,
          if (line['repetitions_number'] != null)
            'repeat': line['repetitions_number'],
          if (line['type'] != null) 'kind': line['type'],
        });
      }

      if (lines.isEmpty) {
        problems.add('$slug: no Arabic text, skipped.');
        continue;
      }

      String title = ((titles[arabic] as String?) ?? '').trim();
      if (title.isEmpty) title = kTitleFixes[slug] ?? '';
      if (title.isEmpty) {
        problems.add('$slug: no Arabic title (the slug is used instead).');
        title = slug;
      }

      duas.add(<String, dynamic>{
        'slug': slug,
        'type': entry.value['type'],
        'title': title,
        'narrator': data['narrator'],
        'book': data['book'],
        'tags': data['tags'] ?? <dynamic>[],
        'lines': lines,
      });
    } catch (e) {
      problems.add('$slug: failed ($e).');
    }

    await Future<void>.delayed(kDelay);
  }

  // 4) Save the file.
  final Map<String, dynamic> output = <String, dynamic>{
    'source': 'duas.pro',
    'sourceUrl': 'https://duas.pro',
    'fetchedAt': DateTime.now().toUtc().toIso8601String(),
    'duas': duas,
  };

  final File file = File(kOutput);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(jsonEncode(output));

  // 5) The report.
  final int totalLines =
  duas.fold<int>(0, (sum, d) => sum + (d['lines'] as List<dynamic>).length);
  stdout.writeln('');
  stdout.writeln('Saved ${duas.length} texts and $totalLines lines '
      'in $kOutput (${(file.lengthSync() / 1024).round()} KB).');
  for (final String type in kTypes) {
    final int count = duas.where((d) => d['type'] == type).length;
    stdout.writeln('  $type: $count');
  }
  if (problems.isEmpty) {
    stdout.writeln('No problems.');
  } else {
    stdout.writeln('Problems (${problems.length}):');
    for (final String p in problems) {
      stdout.writeln('  - $p');
    }
  }
}