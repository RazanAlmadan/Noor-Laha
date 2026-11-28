import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/arabic_text.dart';
import '../core/audio_data.dart';
import '../core/audio_download_all.dart';
import '../core/audio_downloads.dart';
import '../data/quran_data.dart';

// The button beside the title of the Quran list. It shows a progress ring
// while the whole Quran is downloading.
class FullQuranDownloadButton extends StatelessWidget {
  final QuranData data;

  const FullQuranDownloadButton({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return ListenableBuilder(
      listenable: Listenable.merge([
        fullQuranDownloadNotifier,
        downloadedNotifier,
        activeDownloadNotifier,
      ]),
      builder: (context, _) {
        final String? running = fullQuranDownloadNotifier.value;

        return IconButton(
          tooltip: 'تحميل القرآن كاملاً',
          icon: running == null
              ? Icon(Icons.download_rounded, color: colors.accent, size: 26)
              : SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              value: fullQuranProgress(running, data.surahs.length),
              strokeWidth: 2.5,
              color: colors.accent,
            ),
          ),
          onPressed: () => showDownloadAllSheet(context, data),
        );
      },
    );
  }
}

// Opens the window that explains and controls the download of the whole Quran.
Future<void> showDownloadAllSheet(BuildContext context, QuranData data) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.88,
    ),
    backgroundColor: context.colors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _DownloadAllSheet(data: data),
  );
}

class _DownloadAllSheet extends StatefulWidget {
  final QuranData data;

  const _DownloadAllSheet({required this.data});

  @override
  State<_DownloadAllSheet> createState() => _DownloadAllSheetState();
}

class _DownloadAllSheetState extends State<_DownloadAllSheet> {
  // The current reciter is chosen at first.
  late Reciter _selected = reciterNotifier.value;

  // The size estimate of each reciter, asked once.
  final Map<String, Future<int?>> _sizes = {};

  int get _total => widget.data.surahs.length;

  Future<int?> _sizeOf(Reciter reciter) {
    return _sizes.putIfAbsent(
      reciter.id,
          () => estimateFullQuranBytes(reciter, widget.data),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        child: ListenableBuilder(
          listenable: Listenable.merge([
            downloadedNotifier,
            activeDownloadNotifier,
            fullQuranDownloadNotifier,
          ]),
          builder: (context, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'تحميل القرآن كاملاً',
                  style: TextStyle(
                    color: colors.title,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'تُحمَّل السور كلها (${toArabicDigits(_total)} سورة) بصوت '
                      'القارئ الذي تختاره، لتسمع المصحف كاملاً بدون إنترنت.',
                  style: TextStyle(
                    color: colors.mutedText,
                    fontSize: 13,
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final Reciter reciter in kReciters)
                        _reciterRow(reciter),
                    ],
                  ),
                ),
                const Divider(height: 20),
                _footer(context),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _reciterRow(Reciter reciter) {
    final colors = context.colors;
    final bool selected = reciter.id == _selected.id;
    final int saved = downloadedSurahCount(reciter.id);

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        selected
            ? Icons.radio_button_checked_rounded
            : Icons.radio_button_unchecked_rounded,
        color: selected ? colors.accent : colors.mutedText,
      ),
      title: Text(reciter.name, style: TextStyle(color: colors.bodyText)),
      subtitle: Text(reciter.style, style: TextStyle(color: colors.mutedText)),
      trailing: saved == 0
          ? null
          : Text(
        '${toArabicDigits(saved)} / ${toArabicDigits(_total)}',
        style: TextStyle(color: colors.accent, fontSize: 12),
      ),
      onTap: () => setState(() => _selected = reciter),
    );
  }

  // The bottom part changes with the situation.
  Widget _footer(BuildContext context) {
    final colors = context.colors;
    final String? runningId = fullQuranDownloadNotifier.value;
    final DownloadState? active = activeDownloadNotifier.value;

    // The whole Quran is downloading.
    if (runningId != null) {
      return _progressCard(runningId, active);
    }

    // A single surah is downloading: one download at a time.
    if (active != null) {
      return Text(
          'هناك تحميل جارٍ لسورة. انتظر حتى ينتهي، ثم ابدأ تحميل المصحف.',
        style: TextStyle(color: colors.mutedText, fontSize: 13, height: 1.6),
      );
    }

    final int saved = downloadedSurahCount(_selected.id);

    // Everything is already saved for this reciter.
    if (saved >= _total) {
      return Text(
        'المصحف محمّل كاملاً بصوت ${_selected.name}.',
        style: TextStyle(color: colors.bodyText, fontSize: 14),
      );
    }

    // Ready to download.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FutureBuilder<int?>(
          future: _sizeOf(_selected),
          builder: (context, snapshot) {
            final String size;
            if (snapshot.connectionState != ConnectionState.done) {
              size = 'جاري حساب الحجم…';
            } else if (snapshot.data == null) {
              size = 'الحجم غير معروف';
            } else {
              size = 'الحجم التقريبي للمصحف كاملاً: '
                  '${megabytesLabel(snapshot.data!)}';
            }
            final String already = saved == 0
                ? ''
                : ' · محمّل منه ${toArabicDigits(saved)} سورة';
            return Text(
              '$size$already',
              style: TextStyle(color: colors.bodyText, fontSize: 13),
            );
          },
        ),
        const SizedBox(height: 4),
        Text(
          'الحجم كبير، فيُفضَّل الاتصال بشبكة واي فاي. أبق التطبيق مفتوحاً '
              'أثناء التحميل (تبقى الشاشة مضاءة تلقائياً). وإذا توقف التحميل '
              'فإنه يكمل من حيث وصل.',
          style: TextStyle(color: colors.mutedText, fontSize: 12.5, height: 1.6),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => startFullQuranDownload(_selected, widget.data),
            icon: const Icon(Icons.download_rounded),
            label: Text(saved == 0 ? 'تحميل المصحف كاملاً' : 'إكمال التحميل'),
          ),
        ),
      ],
    );
  }

  Widget _progressCard(String reciterId, DownloadState? active) {
    final colors = context.colors;
    final Reciter reciter = kReciters.firstWhere((r) => r.id == reciterId);
    final int done = downloadedSurahCount(reciterId);

    final String status;
    if (active == null) {
      status = 'جاري التحميل…';
    } else {
      final String name = widget.data.surahs[active.surah - 1].name;
      status = switch (active.phase) {
        DownloadPhase.running =>
        'جاري تحميل سورة $name · ${toArabicDigits(active.done)} من '
            '${toArabicDigits(active.total)} آية',
        DownloadPhase.paused => 'متوقف مؤقتاً عند سورة $name',
        DownloadPhase.error =>
        'تعذّر التحميل. تأكد من الاتصال ثم استكمل.',
      };
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'بصوت ${reciter.name} · تم تحميل ${toArabicDigits(done)} من '
              '${toArabicDigits(_total)} سورة',
          style: TextStyle(color: colors.bodyText, fontSize: 14),
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: fullQuranProgress(reciterId, _total),
          minHeight: 6,
          borderRadius: BorderRadius.circular(3),
          color: colors.accent,
          backgroundColor: colors.softSurface,
        ),
        const SizedBox(height: 6),
        Text(status, style: TextStyle(color: colors.mutedText, fontSize: 13)),
        const SizedBox(height: 4),
        Row(
          children: [
            if (active != null)
              TextButton(
                onPressed: active.phase == DownloadPhase.running
                    ? pauseDownload
                    : resumeDownload,
                child: Text(
                  active.phase == DownloadPhase.running
                      ? 'إيقاف مؤقت'
                      : 'استكمال',
                ),
              ),
            TextButton(
              onPressed: cancelFullQuranDownload,
              child: const Text('إلغاء'),
            ),
          ],
        ),
        Text(
          'عند الإلغاء تبقى السور التي اكتمل تحميلها محفوظة.',
          style: TextStyle(color: colors.mutedText, fontSize: 12),
        ),
      ],
    );
  }
}