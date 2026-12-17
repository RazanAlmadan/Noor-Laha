// tool/extract_mafatih.dart
// Extracts the text of tool/source/mafatih.docx exactly as it is (no cleaning).
// Writes:
//   tool/out/mafatih_raw.txt    one line per paragraph (and per line break)
//   tool/out/mafatih_styles.tsv line, paragraph, in-table, paragraph style,
//                               character styles used on that line
// Run from the project root:  dart run tool/extract_mafatih.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const String kDocx = 'tool/source/mafatih.docx';
const String kRaw = 'tool/out/mafatih_raw.txt';
const String kStyles = 'tool/out/mafatih_styles.tsv';

/// Reads every file inside a zip archive (a .docx is a zip).
Map<String, List<int>> _unzip(Uint8List bytes) {
  final ByteData data = ByteData.sublistView(bytes);
  int u16(int o) => data.getUint16(o, Endian.little);
  int u32(int o) => data.getUint32(o, Endian.little);

  // The "end of central directory" record sits at the end of the file.
  int end = bytes.length - 22;
  while (end >= 0 && u32(end) != 0x06054b50) {
    end--;
  }
  if (end < 0) throw const FormatException('Not a zip file');

  final Map<String, List<int>> files = <String, List<int>>{};
  int p = u32(end + 16);
  for (int i = 0; i < u16(end + 10); i++) {
    final int method = u16(p + 10);
    final int size = u32(p + 20);
    final int nameLength = u16(p + 28);
    final int local = u32(p + 42);
    final String name = utf8.decode(bytes.sublist(p + 46, p + 46 + nameLength));
    final int start = local + 30 + u16(local + 26) + u16(local + 28);
    final Uint8List packed = bytes.sublist(start, start + size);
    if (method == 0) {
      files[name] = packed;
    } else if (method == 8) {
      files[name] = ZLibDecoder(raw: true).convert(packed);
    } else {
      throw FormatException('Unknown compression $method in $name');
    }
    p += 46 + nameLength + u16(p + 30) + u16(p + 32);
  }
  return files;
}

String _unescape(String s) {
  return s.replaceAllMapped(RegExp(r'&(#x?[0-9a-fA-F]+|[a-z]+);'), (Match m) {
    final String e = m[1]!;
    if (e.startsWith('#x')) {
      return String.fromCharCode(int.parse(e.substring(2), radix: 16));
    }
    if (e.startsWith('#')) {
      return String.fromCharCode(int.parse(e.substring(1)));
    }
    const Map<String, String> named = <String, String>{
      'amp': '&',
      'lt': '<',
      'gt': '>',
      'quot': '"',
      'apos': "'",
    };
    return named[e] ?? m[0]!;
  });
}

final RegExp _value = RegExp(r'w:val="([^"]*)"');

/// Style id -> readable style name, from word/styles.xml.
Map<String, String> _styleNames(String xml) {
  final RegExp style =
      RegExp(r'<w:style [^>]*w:styleId="([^"]*)"[^>]*>([\s\S]*?)</w:style>');
  final RegExp name = RegExp(r'<w:name w:val="([^"]*)"');
  return <String, String>{
    for (final Match m in style.allMatches(xml))
      m[1]!: _unescape(name.firstMatch(m[2]!)?[1] ?? m[1]!),
  };
}

void main() {
  final Map<String, List<int>> files = _unzip(File(kDocx).readAsBytesSync());
  final String xml = utf8.decode(files['word/document.xml']!);
  final Map<String, String> names =
      _styleNames(utf8.decode(files['word/styles.xml']!));

  final StringBuffer raw = StringBuffer();
  final StringBuffer styles =
      StringBuffer('line\tparagraph\ttable\tpStyle\trStyles\n');

  final StringBuffer text = StringBuffer();
  final Set<String> runStyles = <String>{};
  String paragraphStyle = '';
  int line = 0;
  int paragraph = 0;
  int tableDepth = 0;
  bool inText = false;
  int written = 0; // characters taken from <w:t>

  void endLine() {
    line++;
    raw.writeln(text);
    styles.writeln('$line\t$paragraph\t${tableDepth > 0 ? 1 : 0}\t'
        '$paragraphStyle\t${runStyles.join('|')}');
    text.clear();
    runStyles.clear();
  }

  // Walk through the XML: every token is either a tag or the text between tags.
  for (final Match m in RegExp(r'<[^>]*>|[^<]+').allMatches(xml)) {
    final String token = m[0]!;
    if (!token.startsWith('<')) {
      if (inText) {
        final String s = _unescape(token);
        written += s.length;
        text.write(s.replaceAll(RegExp(r'[\r\n\t]'), ' '));
      }
      continue;
    }
    final bool closing = token.startsWith('</');
    final bool selfClosing = token.endsWith('/>');
    final String tag =
        RegExp(r'^</?([^\s/>]+)').firstMatch(token)?[1] ?? '';
    final String val = _value.firstMatch(token)?[1] ?? '';

    switch (tag) {
      case 'w:p':
        if (!closing) {
          paragraph++;
          paragraphStyle = '';
        }
        if (closing || selfClosing) endLine();
      case 'w:t':
        inText = !closing && !selfClosing;
      case 'w:br':
        endLine();
      case 'w:tab':
        text.write(' ');
      case 'w:tbl':
        tableDepth += closing ? -1 : 1;
      case 'w:pStyle':
        paragraphStyle = names[val] ?? val;
      case 'w:rStyle':
        runStyles.add(names[val] ?? val);
    }
  }

  // Independent count, to make sure no text was left behind.
  final int expected = RegExp(r'<w:t(?: [^>]*)?>([^<]*)</w:t>')
      .allMatches(xml)
      .fold<int>(0, (int sum, Match m) => sum + _unescape(m[1]!).length);

  Directory('tool/out').createSync(recursive: true);
  File(kRaw).writeAsStringSync(raw.toString());
  File(kStyles).writeAsStringSync(styles.toString());

  final List<String> lines = const LineSplitter().convert(raw.toString());
  stdout.writeln('Paragraphs: $paragraph');
  stdout.writeln('Lines written: $line '
      '(empty: ${lines.where((String l) => l.trim().isEmpty).length})');
  stdout.writeln('Characters: $written of $expected '
      '(missing: ${expected - written})');
  stdout.writeln('Wrote $kRaw and $kStyles');
}
