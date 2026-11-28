import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/arabic_text.dart';
import '../core/saved_items.dart';
import '../core/audio_downloads.dart';
import 'download_all_sheet.dart';
import 'download_sheet.dart';
import '../data/quran_data.dart';
import 'reader_screen.dart';

// Surah list with a search box. Data comes from assets/data/quran.json.
class QuranScreen extends StatefulWidget {
  const QuranScreen({super.key});

  @override
  State<QuranScreen> createState() => _QuranScreenState();
}

class _QuranScreenState extends State<QuranScreen> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  // Created once, so rebuilding the screen does not reload the data.
  late final Future<QuranData> _future = QuranRepository.instance.load();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // Matches by surah name (ignoring diacritics), number, or English name.
  List<Surah> _filter(List<Surah> all) {
    final String q = normalizeArabic(_query.trim()).toLowerCase();
    if (q.isEmpty) return all;

    return all.where((s) {
      return normalizeArabic(s.name).contains(q) ||
          s.number.toString() == q ||
          s.transliteration.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: FutureBuilder<QuranData>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'تعذر تحميل المصحف\n${snapshot.error}',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.mutedText),
                  ),
                ),
              );
            }
            if (!snapshot.hasData) {
              return Center(
                child: CircularProgressIndicator(color: colors.accent),
              );
            }

            final QuranData data = snapshot.data!;
            final List<Surah> shown = _filter(data.surahs);

            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'المصحف الشريف',
                              style: TextStyle(
                                color: colors.title,
                                fontSize: 26,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          FullQuranDownloadButton(data: data),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _search,
                        onChanged: (v) => setState(() => _query = v),
                        style: TextStyle(color: colors.bodyText),
                        decoration: InputDecoration(
                          hintText: 'ابحث عن سورة',
                          hintStyle: TextStyle(color: colors.mutedText),
                          prefixIcon:
                          Icon(Icons.search_rounded, color: colors.accent),
                          filled: true,
                          fillColor: colors.card,
                          contentPadding:
                          const EdgeInsets.symmetric(vertical: 14),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide(color: colors.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide:
                            BorderSide(color: colors.accent, width: 1.4),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: shown.isEmpty
                      ? Center(
                    child: Text(
                      'لا توجد نتائج',
                      style: TextStyle(color: colors.mutedText),
                    ),
                  )
                      : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final Surah surah = shown[i];
                      return _SurahTile(
                        surah: surah,
                        data: data,
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ReaderScreen(
                                data: data,
                                // Open on the page where this surah starts.
                                initialPage: data.pageOf(surah.number, 1),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// One row in the surah list: number badge, name, type + ayah count, and the
// favorite heart. It shows a bookmark with a count if the surah has bookmarks.
class _SurahTile extends StatelessWidget {
  final Surah surah;
  final QuranData data;
  final VoidCallback onTap;

  const _SurahTile({
    required this.surah,
    required this.data,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final String type = surah.isMeccan ? 'مكية' : 'مدنية';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: colors.card,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.border.withValues(alpha: 0.8)),
            ),
            // Rebuilds only this row when favorites or bookmarks change.
            child: ListenableBuilder(
              listenable: Listenable.merge([
                favoriteSurahsNotifier,
                bookmarksNotifier,
              ]),
              builder: (context, _) {
                final bool isFavorite =
                favoriteSurahsNotifier.value.contains(surah.number);
                final int bookmarkCount = bookmarkCountOfSurah(surah.number);

                return Row(
                  children: [
                    // Number badge (on the right in RTL).
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.softSurface,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        toArabicDigits(surah.number),
                        style: TextStyle(
                          color: colors.accent,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),

                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'سورة ${surah.name}',
                            style: TextStyle(
                              color: colors.title,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  '$type · ${toArabicDigits(surah.ayahCount)} آية',
                                  style: TextStyle(
                                    color: colors.mutedText,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              // Bookmark icon + how many bookmarks in this surah.
                              if (bookmarkCount > 0) ...[
                                const SizedBox(width: 10),
                                Icon(
                                  Icons.bookmark_rounded,
                                  size: 16,
                                  color: colors.accent,
                                ),
                                const SizedBox(width: 2),
                                Text(
                                  toArabicDigits(bookmarkCount),
                                  style: TextStyle(
                                    color: colors.accent,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),

                    // Sajda sign: centered in the card, with space from the arrow.
                    if (surah.hasSajda) ...[
                      const SizedBox(width: 8),
                      const _SajdaMark(),
                      const SizedBox(width: 4),
                    ],

                    // Download button: shows the state of this surah.
                    ListenableBuilder(
                      listenable: Listenable.merge([
                        downloadedNotifier,
                        activeDownloadNotifier,
                      ]),
                      builder: (context, _) {
                        final DownloadState? active =
                            activeDownloadNotifier.value;
                        final bool running =
                            active != null && active.surah == surah.number;
                        final bool saved = isSurahDownloadedByAny(surah.number);

                        return IconButton(
                          tooltip: 'تحميل السورة',
                          visualDensity: VisualDensity.compact,
                          icon: running
                              ? SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              value: active.fraction,
                              strokeWidth: 2.5,
                              color: colors.accent,
                            ),
                          )
                              : Icon(
                            saved
                                ? Icons.download_done_rounded
                                : Icons.download_for_offline_outlined,
                            color: saved
                                ? colors.accent
                                : colors.mutedText,
                            size: 22,
                          ),
                          onPressed: () => showDownloadSheet(context, surah),
                        );
                      },
                    ),

                    // Favorite heart.
                    IconButton(
                      tooltip: isFavorite
                          ? 'إزالة من المفضلة'
                          : 'إضافة للمفضلة',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: isFavorite ? colors.accent : colors.mutedText,
                        size: 22,
                      ),
                      onPressed: () => toggleFavoriteSurah(surah.number),
                    ),

                    Icon(
                      Icons.chevron_left_rounded,
                      color: colors.mutedText,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

// Sajda sign for the surah list, centered in the card height.
class _SajdaMark extends StatelessWidget {
  const _SajdaMark();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Tooltip(
      message: 'فيها سجدة',
      child: SizedBox(
        width: 22,
        height: 40,
        child: Center(
          // The glyph sits a bit high inside its text box, so move it down
          // to the real center.
          child: Transform.translate(
            offset: const Offset(0.4, -4),
            child: Text(
              '\uE311',
              style: TextStyle(
                fontFamily: 'QuranSignsAmiri',
                color: colors.accent,
                fontSize: 30,
                height: 1.3,
              ),
            ),
          ),
        ),
      ),
    );
  }
}