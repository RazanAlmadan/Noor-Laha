import 'dart:async';

import 'package:flutter/material.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/app_colors.dart';
import '../core/app_settings.dart';
import '../core/arabic_text.dart';
import '../core/audio_download_all.dart';
import '../core/duas_data.dart';
import '../core/reader_settings.dart';

// A dua is "long" from this many lines: it gets the resume banner.
const int _kLongDua = 60;

// Do not offer to resume if the user stopped near the top.
const int _kMinResumeIndex = 3;

// Paragraph building: where one paragraph ends and the next one starts.
const int _kSoftBreakLength = 200; // may end at a comma after this length
const int _kHardBreakLength = 420; // always ends after this length

// One block shown on the screen.
class _Block {
  final String text;

  // null = paragraph, 'note' = instruction, 'heading' = section title,
  // 'basmala' = the Basmala on its own line.
  final String? kind;

  // Set when the line is repeated several times (shown alone with a badge).
  final int? repeat;

  // The paragraph cut into pieces; true marks a piece that is a Quran verse.
  final List<(String, bool)> segments;

  const _Block({
    required this.text,
    this.kind,
    this.repeat,
    this.segments = const [],
  });
}

// Keeps only the Arabic letters and spaces (used to recognize the Basmala).
final RegExp _notLetters = RegExp('[^ء-ي ]');

bool _isBasmala(String text) {
  final String s = normalizeArabic(text).replaceAll(_notLetters, '').trim();
  return s == 'بسم الله الرحمن الرحيم';
}

// Text inside { } is always a verse. Text inside ( ) is a verse only when it
// has five words or more, so "(عليه السلام)" stays normal.
final RegExp _quoted = RegExp(r'\{[^}]*\}|\([^()]*\)');
final RegExp _spaces = RegExp(r'\s+');

List<(String, bool)> _splitVerses(String text) {
  final List<(String, bool)> out = [];
  int pos = 0;

  for (final Match m in _quoted.allMatches(text)) {
    final String piece = m[0]!;
    final int words =
        piece.split(_spaces).where((w) => w.length > 1).length;
    final bool isVerse = piece.startsWith('{') || words >= 5;
    if (!isVerse) continue;

    if (m.start > pos) out.add((text.substring(pos, m.start), false));
    out.add((piece, true));
    pos = m.end;
  }

  if (pos < text.length) out.add((text.substring(pos), false));
  return out;
}

// True while a bracket is still open, so a verse is never cut in the middle.
bool _insideQuote(String s) {
  final int open = '{'.allMatches(s).length + '('.allMatches(s).length;
  final int close = '}'.allMatches(s).length + ')'.allMatches(s).length;
  return open > close && s.length < 1200;
}

// Joins the source lines into paragraphs, like a printed prayer book.
List<_Block> _buildBlocks(List<DuaLine> lines) {
  final List<_Block> blocks = [];
  final StringBuffer buffer = StringBuffer();

  void flush() {
    if (buffer.isEmpty) return;
    final String text = buffer.toString();
    blocks.add(_Block(text: text, segments: _splitVerses(text)));
    buffer.clear();
  }

  for (final DuaLine line in lines) {
    // The Basmala always stands alone.
    if (line.kind == null && line.repeat == null && _isBasmala(line.text)) {
      flush();
      blocks.add(_Block(text: line.text, kind: 'basmala'));
      continue;
    }

    // Notes, headings, verses and repeated lines stand alone too.
    if (line.kind != null || line.repeat != null) {
      flush();
      blocks.add(_Block(
        text: line.text,
        kind: line.kind,
        repeat: line.repeat,
        // A 'verse' line is drawn as a paragraph whose pieces are coloured.
        segments: line.kind == 'verse' ? _splitVerses(line.text) : const [],
      ));
      continue;
    }

    if (buffer.isNotEmpty) buffer.write(' ');
    buffer.write(line.text);

    final String trimmed = line.text.trimRight();
    final String last = trimmed.isEmpty ? '' : trimmed[trimmed.length - 1];
    final int length = buffer.length;

    final bool sentenceEnd = last.isNotEmpty && '.؟!'.contains(last);
    final bool softEnd = length >= _kSoftBreakLength &&
        last.isNotEmpty &&
        '،؛'.contains(last);
    final bool wantBreak =
        sentenceEnd || softEnd || length >= _kHardBreakLength;

    if (wantBreak && !_insideQuote(buffer.toString())) flush();
  }
  flush();

  return blocks;
}

// Reads one dua or ziyarah: justified paragraphs, a settings button, a
// favorite heart, and a resume banner for long texts.
class DuaReaderScreen extends StatefulWidget {
  final Dua dua;

  const DuaReaderScreen({super.key, required this.dua});

  @override
  State<DuaReaderScreen> createState() => _DuaReaderScreenState();
}

class _DuaReaderScreenState extends State<DuaReaderScreen>
    with WidgetsBindingObserver {
  final ItemScrollController _scroll = ItemScrollController();
  final ItemPositionsListener _positions = ItemPositionsListener.create();

  // Built once, so the paragraphs do not change while reading.
  late final List<_Block> _blocks = _buildBlocks(widget.dua.lines);

  int _savedIndex = 0;
  bool _showResume = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Keep the screen on while reading, when the user turned it on.
    keepScreenOnNotifier.addListener(_syncWakelock);
    _syncWakelock();
    unawaited(_loadPosition());
  }

  @override
  void dispose() {
    _savePosition();
    WidgetsBinding.instance.removeObserver(this);
    keepScreenOnNotifier.removeListener(_syncWakelock);
    // Let the screen sleep normally again (unless a download needs it).
    if (fullQuranDownloadNotifier.value == null) {
      unawaited(WakelockPlus.disable().catchError((Object _) {}));
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _savePosition();
  }

  void _syncWakelock() {
    unawaited(
      WakelockPlus.toggle(
        enable: keepScreenOnNotifier.value ||
            fullQuranDownloadNotifier.value != null,
      ).catchError((Object _) {}),
    );
  }

  Future<void> _loadPosition() async {
    final int index = await loadDuaPosition(widget.dua.id);
    if (!mounted) return;

    final bool worthResuming = widget.dua.lines.length >= _kLongDua &&
        index >= _kMinResumeIndex &&
        index < _blocks.length;
    if (worthResuming) {
      setState(() {
        _savedIndex = index;
        _showResume = true;
      });
    }
  }

  // The first block that is visible on the screen.
  int _currentIndex() {
    final Iterable<ItemPosition> visible =
    _positions.itemPositions.value.where((p) => p.itemTrailingEdge > 0);
    if (visible.isEmpty) return 0;
    return visible.map((p) => p.index).reduce((a, b) => a < b ? a : b);
  }

  void _savePosition() {
    final int index = _currentIndex();
    // The banner is still waiting and the user never scrolled: keep the old
    // position, so closing the screen does not erase it.
    if (_showResume && index == 0) return;
    unawaited(saveDuaPosition(widget.dua.id, index));
  }

  void _resume() {
    _scroll.scrollTo(
      index: _savedIndex,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
    setState(() => _showResume = false);
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.colors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const _DuaSettingsSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final Dua dua = widget.dua;

    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        backgroundColor: colors.background,
        foregroundColor: colors.title,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          dua.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: colors.title,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        actions: [
          ValueListenableBuilder<List<String>>(
            valueListenable: favoriteDuasNotifier,
            builder: (context, favs, _) {
              final bool isFavorite = favs.contains(dua.id);
              return IconButton(
                tooltip: isFavorite ? 'إزالة من المفضلة' : 'إضافة إلى المفضلة',
                onPressed: () => toggleFavoriteDua(dua.id),
                icon: Icon(
                  isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: colors.accent,
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'إعدادات القراءة',
            onPressed: _openSettings,
            icon: Icon(Icons.text_fields_rounded, color: colors.accent),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_showResume) _buildResumeBanner(),
          Expanded(
            child: ListenableBuilder(
              listenable:
              Listenable.merge([duaFontSizeNotifier, readerFontNotifier]),
              builder: (context, _) {
                final double size = duaFontSizeNotifier.value;
                final String family = fontFamilyOf(readerFontNotifier.value);

                return ScrollablePositionedList.builder(
                  itemScrollController: _scroll,
                  itemPositionsListener: _positions,
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
                  itemCount: _blocks.length,
                  itemBuilder: (context, i) => _BlockView(
                    block: _blocks[i],
                    fontSize: size,
                    fontFamily: family,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // First words of the paragraph where the user stopped.
  String _resumePreview() {
    final List<String> words = _blocks[_savedIndex]
        .text
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final String start = words.take(6).join(' ');
    return words.length > 6 ? '$start…' : start;
  }

  Widget _buildResumeBanner() {
    final colors = context.colors;

    // Swipe it to either side to dismiss it, like the "من البداية" button.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Dismissible(
        key: const ValueKey('resume_banner'),
        direction: DismissDirection.horizontal,
        onDismissed: (_) => setState(() => _showResume = false),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'توقفت عند',
                      style: TextStyle(color: colors.mutedText, fontSize: 12),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _resumePreview(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: fontFamilyOf(readerFontNotifier.value),
                        fontSize: 17,
                        color: colors.title,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _resume,
                child: Text('متابعة', style: TextStyle(color: colors.accent)),
              ),
              TextButton(
                onPressed: () => setState(() => _showResume = false),
                child: Text('من البداية',
                    style: TextStyle(color: colors.mutedText)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Verse color: soft green on dark, deep green on light. Change it here.
Color _verseColor(BuildContext context) {
  return Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF7FD6A0)
      : const Color(0xFF2E7D4F);
}

// Draws one block by its kind: paragraph, note, heading, or Basmala.
class _BlockView extends StatelessWidget {
  final _Block block;
  final double fontSize;
  final String fontFamily;

  const _BlockView({
    required this.block,
    required this.fontSize,
    required this.fontFamily,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    switch (block.kind) {
      case 'basmala':
        return Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 18),
          child: Text(
            block.text,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: fontFamily,
              fontSize: fontSize + 2,
              height: 1.9,
              color: colors.title,
            ),
          ),
        );

      case 'heading':
        return Padding(
          padding: const EdgeInsets.only(top: 22, bottom: 8),
          child: Text(
            block.text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.title,
              fontSize: 18,
              fontWeight: FontWeight.bold,
              height: 1.6,
            ),
          ),
        );

      case 'note':
        return Container(
          // Note scales with the dua font size, like the repeat badge.
          margin: EdgeInsets.symmetric(vertical: fontSize * 0.4),
          padding: EdgeInsets.all(fontSize * 0.5),
          decoration: BoxDecoration(
            color: colors.softSurface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            block.text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.bodyText,
              // Half of the dua font size, never smaller than 14.
              fontSize: (fontSize * 0.55).clamp(14.0, 30.0),
              height: 1.7,
            ),
          ),
        );

      default:
        final bool repeated = block.repeat != null;
        final TextStyle base = TextStyle(
          fontFamily: fontFamily,
          fontSize: fontSize,
          height: 1.9,
          color: colors.bodyText,
        );
        final TextStyle verse = base.copyWith(color: _verseColor(context));

        // Repeated lines have no pieces: they are one plain text.
        final List<(String, bool)> pieces =
        block.segments.isEmpty ? [(block.text, false)] : block.segments;

        return Padding(
          // Repeated lines get a bigger gap below so the badge clearly
          // belongs to the line above it, not the line below.
          padding: EdgeInsets.only(
            bottom: repeated ? fontSize
                * 0.9 : 14,
          ),
          child: Column(
            children: [
              SizedBox(
                width: double.infinity,
                child: Text.rich(
                  TextSpan(
                    style: base,
                    children: [
                      for (final (String text, bool isVerse) in pieces)
                        TextSpan(text: text, style: isVerse ? verse : null),
                    ],
                  ),
                  textDirection: TextDirection.rtl,
                  // Repeated lines are short, so they are centered.
                  textAlign: repeated ? TextAlign.center : TextAlign.justify,
                ),
              ),
              if (repeated)
                Container(
                  // Badge scales with the dua font size (base = 12 at size 24).
                  margin: EdgeInsets.only(top: fontSize * 0.4),
                  padding: EdgeInsets.symmetric(
                    horizontal: fontSize * 0.5,
                    vertical: fontSize * 0.17,
                  ),
                  decoration: BoxDecoration(
                    color: colors.softSurface,
                    borderRadius: BorderRadius.circular(fontSize * 0.5),
                  ),
                  child: Text(
                    'يُكرَّر ${toArabicDigits(block.repeat!)} مرات',
                    style: TextStyle(
                      color: colors.title,
                      // Half of the dua font size, never smaller than 12.
                      fontSize: (fontSize * 0.5).clamp(12.0, 28.0),
                    ),
                  ),
                ),
            ],
          ),
        );
    }
  }
}

// Opened by the "Aa" button: font and text size, with a preview.
// The font choice is shared with the Quran reader; the size is separate.
class _DuaSettingsSheet extends StatelessWidget {
  const _DuaSettingsSheet();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    final ButtonStyle segmentStyle = SegmentedButton.styleFrom(
      foregroundColor: colors.mutedText,
      selectedForegroundColor: colors.title,
      selectedBackgroundColor: colors.softSurface,
    );

    Widget label(String text) {
      return Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(
          text,
          style: TextStyle(
            color: colors.mutedText,
            fontSize: 13,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: ListenableBuilder(
          listenable: Listenable.merge([
            readerFontNotifier,
            duaFontSizeNotifier,
          ]),
          builder: (context, _) {
            final ReaderFont font = readerFontNotifier.value;
            final double size = duaFontSizeNotifier.value;

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'إعدادات القراءة',
                  style: TextStyle(
                    color: colors.title,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                label('الخط'),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ReaderFont>(
                    style: segmentStyle,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ReaderFont.amiriQuran,
                        label: Text('أميري'),
                      ),
                      ButtonSegment(
                        value: ReaderFont.scheherazade,
                        label: Text('شهرزاد'),
                      ),
                    ],
                    selected: {font},
                    onSelectionChanged: (s) => setReaderFont(s.first),
                  ),
                ),

                label('حجم الخط'),
                Center(
                  child: Text(
                    'اللَّهُمَّ صَلِّ عَلَى مُحَمَّدٍ وَآلِ مُحَمَّدٍ',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: fontFamilyOf(font),
                      fontSize: size,
                      height: 1.9,
                      color: colors.bodyText,
                    ),
                  ),
                ),
                Row(
                  children: [
                    IconButton.filledTonal(
                      tooltip: 'تصغير',
                      onPressed: size > kDuaMinFontSize
                          ? () => setDuaFontSize(size - 2)
                          : null,
                      icon: const Icon(Icons.remove_rounded),
                    ),
                    Expanded(
                      child: Slider(
                        value: size,
                        min: kDuaMinFontSize,
                        max: kDuaMaxFontSize,
                        divisions: 13,
                        activeColor: colors.accent,
                        onChanged: setDuaFontSize,
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'تكبير',
                      onPressed: size < kDuaMaxFontSize
                          ? () => setDuaFontSize(size + 2)
                          : null,
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}