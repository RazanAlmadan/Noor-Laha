import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/arabic_text.dart';
import '../core/audio_data.dart';
import '../core/quran_audio.dart';
import '../core/audio_downloads.dart';
import '../data/quran_data.dart';

// The player bar at the bottom of the reader. It is hidden when nothing plays.
class AudioBar extends StatelessWidget {
  final QuranData data;

  const AudioBar({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final QuranAudio audio = QuranAudio.instance;

    return ValueListenableBuilder<AudioStatus>(
      valueListenable: audio.status,
      builder: (context, status, _) {
        if (status == AudioStatus.idle) return const SizedBox.shrink();

        return Material(
          color: colors.card,
          elevation: 8,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _TopRow(audio: audio),
                  const SizedBox(height: 2),
                  _AyahInfo(audio: audio, data: data),
                  const SizedBox(height: 6),
                  switch (status) {
                    AudioStatus.askContinue => _ContinueQuestion(audio: audio),
                    AudioStatus.error => _ErrorRow(audio: audio),
                    _ => _Controls(audio: audio, status: status),
                  },
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// Reciter chip, repeat, continuous and close.
class _TopRow extends StatelessWidget {
  final QuranAudio audio;

  const _TopRow({required this.audio});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Row(
      children: [
        Flexible(
          child: ListenableBuilder(
            listenable: Listenable.merge([reciterNotifier, offlineReciterNotifier]),
            builder: (context, _) {
              // With no internet the downloaded reciter may be the one heard.
              final Reciter reciter =
                  offlineReciterNotifier.value ?? reciterNotifier.value;
              final bool offline = offlineReciterNotifier.value != null;

              return InkWell(
                onTap: () => showReciterPicker(context),
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: colors.softSurface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (offline) ...[
                        Icon(Icons.wifi_off_rounded,
                            size: 15, color: colors.accent),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          reciter.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.bodyText,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: colors.accent,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 8),
        ValueListenableBuilder<bool>(
          valueListenable: audio.continuous,
          builder: (context, on, _) {
            return _ToggleChip(
              icon: Icons.playlist_play_rounded,
              label: 'متواصل',
              on: on,
              onTap: () => audio.continuous.value = !on,
            );
          },
        ),
        const SizedBox(width: 6),
        ValueListenableBuilder<bool>(
          valueListenable: audio.repeat,
          builder: (context, on, _) {
            return _ToggleChip(
              icon: Icons.repeat_one_rounded,
              label: 'تكرار',
              on: on,
              onTap: () => audio.repeat.value = !on,
            );
          },
        ),
        IconButton(
          tooltip: 'إغلاق',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.close_rounded, color: colors.mutedText),
          onPressed: audio.stop,
        ),
      ],
    );
  }
}

// A small on/off button with an icon and a word.
class _ToggleChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback onTap;

  const _ToggleChip({
    required this.icon,
    required this.label,
    required this.on,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final Color color = on ? colors.accent : colors.mutedText;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: on ? colors.accent.withValues(alpha: 0.14) : null,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 3),
            Text(label, style: TextStyle(color: color, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

// "Surat Al-Baqara · ayah 3 of 286".
class _AyahInfo extends StatelessWidget {
  final QuranAudio audio;
  final QuranData data;

  const _AyahInfo({required this.audio, required this.data});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return ValueListenableBuilder<AyahRef?>(
      valueListenable: audio.current,
      builder: (context, ref, _) {
        if (ref == null) return const SizedBox.shrink();
        final Surah surah = data.surahs[ref.surah - 1];

        return Text(
          'سورة ${surah.name} · الآية ${toArabicDigits(ref.ayah)} '
              'من ${toArabicDigits(surah.ayahCount)}',
          style: TextStyle(color: colors.mutedText, fontSize: 12),
        );
      },
    );
  }
}

// Previous, play / pause and next. In a right-to-left screen "next" is on the
// left, so each skip icon is the one that points the right way.
class _Controls extends StatelessWidget {
  final QuranAudio audio;
  final AudioStatus status;

  const _Controls({required this.audio, required this.status});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: 'الآية السابقة',
          iconSize: 30,
          icon: Icon(Icons.skip_next_rounded, color: colors.title),
          onPressed: audio.previous,
        ),
        const SizedBox(width: 22),
        GestureDetector(
          onTap: audio.togglePlayPause,
          child: Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: colors.accent,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: status == AudioStatus.loading
                ? const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: Colors.white,
              ),
            )
                : Icon(
              status == AudioStatus.playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              color: Colors.white,
              size: 34,
            ),
          ),
        ),
        const SizedBox(width: 22),
        IconButton(
          tooltip: 'الآية التالية',
          iconSize: 30,
          icon: Icon(Icons.skip_previous_rounded, color: colors.title),
          onPressed: audio.next,
        ),
      ],
    );
  }
}

// Shown after one ayah ended: continue or stop.
class _ContinueQuestion extends StatelessWidget {
  final QuranAudio audio;

  const _ContinueQuestion({required this.audio});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Row(
      children: [
        Expanded(
          child: Text(
            'هل تريد الاستمرار في القراءة؟',
            style: TextStyle(
              color: colors.title,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        TextButton(
          onPressed: () => audio.answerContinue(false),
          child: const Text('لا'),
        ),
        const SizedBox(width: 4),
        FilledButton(
          onPressed: () => audio.answerContinue(true),
          child: const Text('نعم'),
        ),
      ],
    );
  }
}

// Shown when no source could play the file.
class _ErrorRow extends StatelessWidget {
  final QuranAudio audio;

  const _ErrorRow({required this.audio});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Row(
      children: [
        Expanded(
          child: Text(
            'تعذّر تشغيل الصوت. تأكد من الاتصال بالإنترنت.',
            style: TextStyle(color: colors.bodyText, fontSize: 14),
          ),
        ),
        TextButton(
          onPressed: audio.retry,
          child: const Text('إعادة المحاولة'),
        ),
      ],
    );
  }
}

// Bottom sheet to choose the reciter. The list scrolls when it is too tall.
Future<void> showReciterPicker(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.7,
    ),
    backgroundColor: context.colors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) {
      final colors = sheetContext.colors;

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: ValueListenableBuilder<Reciter>(
            valueListenable: reciterNotifier,
            builder: (context, selected, _) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'اختيار القارئ',
                    style: TextStyle(
                      color: colors.title,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final Reciter reciter in kReciters)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              reciter.id == selected.id
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              color: reciter.id == selected.id
                                  ? colors.accent
                                  : colors.mutedText,
                            ),
                            title: Text(
                              reciter.name,
                              style: TextStyle(color: colors.bodyText),
                            ),
                            subtitle: Text(
                              reciter.style,
                              style: TextStyle(color: colors.mutedText),
                            ),
                            trailing: _savedMark(reciter, colors),
                            onTap: () async {
                              final ScaffoldMessengerState messenger =
                              ScaffoldMessenger.of(context);
                              final int? surah =
                                  QuranAudio.instance.current.value?.surah;

                              setReciter(reciter);
                              QuranAudio.instance.reciterChanged();
                              Navigator.of(sheetContext).pop();

                              // No internet and this reciter is not
                              // downloaded for this surah: explain.
                              if (surah == null) return;
                              final String? warning =
                              await offlineReciterWarning(reciter, surah);
                              if (warning == null) return;
                              messenger.showSnackBar(
                                SnackBar(content: Text(warning)),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    },
  );
}

// A small "downloaded" mark beside a reciter whose recitation of the playing
// surah is saved on the phone.
Widget? _savedMark(Reciter reciter, AppPalette colors) {
  final int? surah = QuranAudio.instance.current.value?.surah;
  if (surah == null || !isSurahDownloaded(reciter.id, surah)) return null;
  return Icon(Icons.download_done_rounded, size: 20, color: colors.accent);
}