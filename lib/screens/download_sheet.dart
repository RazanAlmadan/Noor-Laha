import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/arabic_text.dart';
import '../core/audio_data.dart';
import '../core/audio_downloads.dart';
import '../data/quran_data.dart';

// Opens the download window of one surah: choose the reciter, see the size,
// start or follow the download.
Future<void> showDownloadSheet(BuildContext context, Surah surah) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
    ),
    backgroundColor: context.colors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _DownloadSheet(surah: surah),
  );
}

// Asks before deleting a download. Returns true when the user agrees.
Future<bool> confirmDeleteDownload(BuildContext context) async {
  final bool? yes = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('حذف التحميل'),
      content: const Text(
        'ستُحذف السورة من جهازك، ويمكنك تحميلها مرة أخرى بوجود الإنترنت.',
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

class _DownloadSheet extends StatefulWidget {
  final Surah surah;

  const _DownloadSheet({required this.surah});

  @override
  State<_DownloadSheet> createState() => _DownloadSheetState();
}

class _DownloadSheetState extends State<_DownloadSheet> {
  // The current reciter is chosen at first.
  late Reciter _selected = reciterNotifier.value;

  // The size estimate of each reciter, asked once.
  final Map<String, Future<int?>> _sizes = {};

  Future<int?> _sizeOf(Reciter reciter) {
    return _sizes.putIfAbsent(
      reciter.id,
          () => estimateDownloadBytes(reciter, widget.surah),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final Surah surah = widget.surah;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        child: ListenableBuilder(
          listenable: Listenable.merge([
            downloadedNotifier,
            activeDownloadNotifier,
          ]),
          builder: (context, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'تحميل سورة ${surah.name}',
                  style: TextStyle(
                    color: colors.title,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'اختاري القارئ',
                  style: TextStyle(color: colors.mutedText, fontSize: 13),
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
    final int? savedBytes = downloadedNotifier
        .value[downloadKey(reciter.id, widget.surah.number)];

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
      trailing: savedBytes == null
          ? null
          : Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.download_done_rounded,
              size: 18, color: colors.accent),
          const SizedBox(width: 4),
          Text(
            megabytesLabel(savedBytes),
            style: TextStyle(color: colors.accent, fontSize: 12),
          ),
        ],
      ),
      onTap: () => setState(() => _selected = reciter),
    );
  }

  // The bottom part changes with the situation.
  Widget _footer(BuildContext context) {
    final colors = context.colors;
    final DownloadState? active = activeDownloadNotifier.value;

    // A download of this surah is running.
    if (active != null && active.surah == widget.surah.number) {
      final Reciter reciter =
      kReciters.firstWhere((r) => r.id == active.reciterId);
      return DownloadProgressCard(
        state: active,
        title: 'بصوت ${reciter.name}',
      );
    }

    // Another surah is downloading: only one at a time.
    if (active != null) {
      return Text(
        'هناك تحميل جارٍ لسورة أخرى. انتظري حتى ينتهي، أو ألغيه من صفحة التحميلات.',
        style: TextStyle(color: colors.mutedText, fontSize: 13, height: 1.6),
      );
    }

    // This surah is already saved for the chosen reciter.
    if (isSurahDownloaded(_selected.id, widget.surah.number)) {
      return Row(
        children: [
          Expanded(
            child: Text(
              'السورة محمّلة بصوت ${_selected.name}',
              style: TextStyle(color: colors.bodyText, fontSize: 14),
            ),
          ),
          TextButton(
            onPressed: () async {
              if (await confirmDeleteDownload(context)) {
                await deleteDownload(_selected.id, widget.surah.number);
              }
            },
            child: const Text('حذف'),
          ),
        ],
      );
    }

    // Ready to download.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FutureBuilder<int?>(
          future: _sizeOf(_selected),
          builder: (context, snapshot) {
            final String text;
            if (snapshot.connectionState != ConnectionState.done) {
              text = 'جاري حساب الحجم…';
            } else if (snapshot.data == null) {
              text = 'الحجم غير معروف';
            } else {
              text = 'الحجم التقريبي: ${megabytesLabel(snapshot.data!)}';
            }
            return Text(
              '$text · يُفضَّل الاتصال بشبكة واي فاي',
              style: TextStyle(color: colors.mutedText, fontSize: 13),
            );
          },
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => startDownload(_selected, widget.surah),
            icon: const Icon(Icons.download_rounded),
            label: const Text('تحميل'),
          ),
        ),
      ],
    );
  }
}

// Progress of the running download with pause / resume / cancel.
class DownloadProgressCard extends StatelessWidget {
  final DownloadState state;
  final String title;

  const DownloadProgressCard({
    super.key,
    required this.state,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    final String status = switch (state.phase) {
      DownloadPhase.running =>
      'جاري التحميل · ${toArabicDigits(state.done)} من ${toArabicDigits(state.total)} آية',
      DownloadPhase.paused => 'متوقف مؤقتاً',
      DownloadPhase.error => 'تعذّر التحميل. تأكدي من الاتصال ثم استكملي.',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyle(color: colors.bodyText, fontSize: 14)),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: state.fraction,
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
            TextButton(
              onPressed: state.phase == DownloadPhase.running
                  ? pauseDownload
                  : resumeDownload,
              child: Text(
                state.phase == DownloadPhase.running
                    ? 'إيقاف مؤقت'
                    : 'استكمال',
              ),
            ),
            TextButton(
              onPressed: cancelDownload,
              child: const Text('إلغاء'),
            ),
          ],
        ),
      ],
    );
  }
}