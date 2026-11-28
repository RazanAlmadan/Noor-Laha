import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/arabic_text.dart';
import '../core/audio_data.dart';
import '../core/audio_download_all.dart';
import '../core/audio_downloads.dart';
import '../data/quran_data.dart';
import 'download_sheet.dart';

// The saved recitations, grouped by reciter: one card per reciter, with
// delete-all, and a list of his surahs that opens when the card is tapped.
class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  late final Future<QuranData> _future = QuranRepository.instance.load();

  // The reciters whose card is open.
  final Set<String> _expanded = <String>{};

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'التحميلات',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
        backgroundColor: colors.backgroundTop,
        foregroundColor: colors.title,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors.backgroundTop, colors.background],
          ),
        ),
        child: SafeArea(
          child: FutureBuilder<QuranData>(
            future: _future,
            builder: (context, snapshot) {
              final QuranData? data = snapshot.data;
              if (data == null) {
                return Center(
                  child: CircularProgressIndicator(color: colors.accent),
                );
              }
              return ListenableBuilder(
                listenable: Listenable.merge([
                  downloadedNotifier,
                  activeDownloadNotifier,
                  fullQuranDownloadNotifier,
                ]),
                builder: (context, _) => _content(context, data),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, QuranData data) {
    final colors = context.colors;
    final DownloadState? active = activeDownloadNotifier.value;

    // reciter id -> (surah number -> size in bytes).
    final Map<String, Map<int, int>> byReciter = {};
    for (final MapEntry<String, int> e in downloadedNotifier.value.entries) {
      final List<String> parts = e.key.split(':');
      (byReciter[parts.first] ??= {})[int.parse(parts.last)] = e.value;
    }

    final int total = downloadedNotifier.value.values
        .fold<int>(0, (sum, bytes) => sum + bytes);

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
      children: [
        if (active != null) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.border),
            ),
            child: DownloadProgressCard(
              state: active,
              title: 'سورة ${data.surahs[active.surah - 1].name} · '
                  '${_reciterName(active.reciterId)}',
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (byReciter.isEmpty && active == null)
          Padding(
            padding: const EdgeInsets.only(top: 60),
            child: Text(
              'لا توجد سور محمّلة بعد.\nحمّل سورة من قائمة المصحف لتسمعها بدون إنترنت.',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.mutedText, height: 1.8),
            ),
          ),
        if (byReciter.isNotEmpty) ...[
          Text(
            'المساحة المستخدمة: ${megabytesLabel(total)}',
            style: TextStyle(color: colors.mutedText, fontSize: 13),
          ),
          const SizedBox(height: 10),
          for (final Reciter reciter in kReciters)
            if (byReciter.containsKey(reciter.id))
              _reciterCard(context, data, reciter, byReciter[reciter.id]!),
        ],
      ],
    );
  }

  // One card for one reciter.
  Widget _reciterCard(
      BuildContext context,
      QuranData data,
      Reciter reciter,
      Map<int, int> surahs,
      ) {
    final colors = context.colors;

    final int all = data.surahs.length;
    final int count = surahs.length;
    final int bytes = surahs.values.fold<int>(0, (sum, b) => sum + b);
    final bool complete = count >= all;
    final bool open = _expanded.contains(reciter.id);

    // No delete while a download of this reciter is running.
    final bool busy = activeDownloadNotifier.value?.reciterId == reciter.id ||
        fullQuranDownloadNotifier.value == reciter.id;

    final String title =
    complete ? 'القرآن كاملاً · ${reciter.name}' : reciter.name;
    final String subtitle = complete
        ? '${toArabicDigits(all)} سورة · ${megabytesLabel(bytes)}'
        : '${toArabicDigits(count)} من ${toArabicDigits(all)} سورة · '
        'لم يكتمل · ${megabytesLabel(bytes)}';

    final List<int> numbers = surahs.keys.toList()..sort();

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => setState(() {
                if (!_expanded.remove(reciter.id)) _expanded.add(reciter.id);
              }),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              color: colors.title,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            style: TextStyle(
                              color: colors.mutedText,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: busy
                          ? 'التحميل جارٍ'
                          : 'حذف كل ما حُمّل بهذا الصوت',
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: busy
                            ? colors.mutedText.withValues(alpha: 0.4)
                            : colors.mutedText,
                      ),
                      onPressed: busy
                          ? null
                          : () async {
                        if (await _confirmDeleteAll(
                          context,
                          reciter,
                          count,
                          bytes,
                        )) {
                          await deleteAllDownloadsOf(reciter.id);
                        }
                      },
                    ),
                    Icon(
                      open
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: colors.accent,
                    ),
                    const SizedBox(width: 6),
                  ],
                ),
              ),
            ),
            if (open) ...[
              Divider(height: 1, color: colors.border),
              for (final int number in numbers)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 6, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'سورة ${data.surahs[number - 1].name}',
                          style: TextStyle(color: colors.bodyText),
                        ),
                      ),
                      Text(
                        megabytesLabel(surahs[number]!),
                        style: TextStyle(
                          color: colors.mutedText,
                          fontSize: 12,
                        ),
                      ),
                      IconButton(
                        tooltip: 'حذف السورة',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: colors.mutedText,
                        ),
                        onPressed: () async {
                          if (await confirmDeleteDownload(context)) {
                            await deleteDownload(reciter.id, number);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
            ],
          ],
        ),
      ),
    );
  }

  // Asks before deleting everything of one reciter.
  Future<bool> _confirmDeleteAll(
      BuildContext context,
      Reciter reciter,
      int count,
      int bytes,
      ) async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف التحميلات'),
        content: Text(
          'سيُحذف تحميل ${toArabicDigits(count)} سورة '
              '(${megabytesLabel(bytes)}) بصوت ${reciter.name} من جهازك، '
              'ويمكنك تحميلها مرة أخرى بوجود الإنترنت.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    return yes == true;
  }

  // "كريم منصوري · مجلسي".
  String _reciterName(String id) {
    for (final Reciter reciter in kReciters) {
      if (reciter.id == id) return reciter.label;
    }
    return id;
  }
}