import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/quran_data.dart';
import 'audio_data.dart';
import 'audio_downloads.dart';

// The id of the reciter whose whole Quran is being downloaded, or null.
final ValueNotifier<String?> fullQuranDownloadNotifier =
ValueNotifier<String?>(null);

// A new number for every start / cancel, so an old loop knows it is outdated.
int _batchToken = 0;

// How many surahs are saved for this reciter.
int downloadedSurahCount(String reciterId) {
  return downloadedNotifier.value.keys
      .where((k) => k.startsWith('$reciterId:'))
      .length;
}

// Progress from 0 to 1: finished surahs plus the part of the running one.
double fullQuranProgress(String reciterId, int total) {
  final int done = downloadedSurahCount(reciterId);
  final DownloadState? active = activeDownloadNotifier.value;
  final double part =
  (active != null && active.reciterId == reciterId) ? active.fraction : 0;
  return ((done + part) / total).clamp(0.0, 1.0);
}

int _charsOf(Surah surah) {
  return surah.ayahs.fold<int>(0, (sum, text) => sum + text.length);
}

// Estimates the size of the whole Quran from three surahs of different
// lengths. Returns null when the server does not tell the file sizes.
Future<int?> estimateFullQuranBytes(Reciter reciter, QuranData data) async {
  const List<int> samples = [36, 67, 78];

  final List<int?> sizes = await Future.wait([
    for (final int n in samples)
      estimateDownloadBytes(reciter, data.surahs[n - 1]),
  ]);

  int bytes = 0;
  int chars = 0;
  for (int i = 0; i < samples.length; i++) {
    final int? size = sizes[i];
    if (size == null) return null;
    bytes += size;
    chars += _charsOf(data.surahs[samples[i] - 1]);
  }
  if (chars == 0) return null;

  final int allChars =
  data.surahs.fold<int>(0, (sum, surah) => sum + _charsOf(surah));
  return (bytes / chars * allChars).round();
}

// Starts downloading every surah of the Quran, one after the other.
// Returns false when another download is already running.
bool startFullQuranDownload(Reciter reciter, QuranData data) {
  if (fullQuranDownloadNotifier.value != null) return false;
  if (activeDownloadNotifier.value != null) return false;

  fullQuranDownloadNotifier.value = reciter.id;
  // The download needs the app open, so the screen stays on.
  unawaited(WakelockPlus.enable().catchError((Object _) {}));
  unawaited(_runAll(reciter, data));
  return true;
}

// Stops the whole download. The surahs that finished stay saved.
Future<void> cancelFullQuranDownload() async {
  _batchToken++;
  fullQuranDownloadNotifier.value = null;
  unawaited(WakelockPlus.disable().catchError((Object _) {}));
  await cancelDownload();
}

Future<void> _runAll(Reciter reciter, QuranData data) async {
  final int token = ++_batchToken;

  try {
    for (final Surah surah in data.surahs) {
      if (token != _batchToken) return;
      if (isSurahDownloaded(reciter.id, surah.number)) continue;

      if (!startDownload(reciter, surah)) return;
      await _waitUntilIdle();
      if (token != _batchToken) return;

      // The surah did not finish: it was cancelled from another place.
      if (!isSurahDownloaded(reciter.id, surah.number)) return;
    }
  } finally {
    // Only the loop that is still current cleans up (a cancel does it itself).
    if (token == _batchToken) {
      fullQuranDownloadNotifier.value = null;
      unawaited(WakelockPlus.disable().catchError((Object _) {}));
    }
  }
}

// Completes when no surah is downloading (it finished or was cancelled).
// Pause and error keep waiting, because resuming continues the same surah.
Future<void> _waitUntilIdle() {
  final Completer<void> done = Completer<void>();

  void check() {
    if (activeDownloadNotifier.value == null && !done.isCompleted) {
      done.complete();
    }
  }

  activeDownloadNotifier.addListener(check);
  check();
  return done.future
      .whenComplete(() => activeDownloadNotifier.removeListener(check));
}