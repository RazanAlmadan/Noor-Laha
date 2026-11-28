import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/quran_data.dart';
import 'arabic_text.dart';
import 'audio_data.dart';

const String _downloadsKey = 'audio_downloads';

// How many ayah files are downloaded at the same time.
const int _parallelFiles = 4;

// "reciterId:surahNumber": the id of one downloaded surah.
String downloadKey(String reciterId, int surah) => '$reciterId:$surah';

// "٢٣٠ م.ب".
String megabytesLabel(int bytes) {
  final int mb = (bytes / (1024 * 1024)).ceil();
  return '${toArabicDigits(mb < 1 ? 1 : mb)} م.ب';
}

enum DownloadPhase { running, paused, error }

// The download that is running now (only one at a time).
class DownloadState {
  final String reciterId;
  final int surah;
  final int done;
  final int total;
  final DownloadPhase phase;

  const DownloadState({
    required this.reciterId,
    required this.surah,
    required this.done,
    required this.total,
    required this.phase,
  });

  double get fraction => total == 0 ? 0 : done / total;

  DownloadState copyWith({int? done, DownloadPhase? phase}) {
    return DownloadState(
      reciterId: reciterId,
      surah: surah,
      done: done ?? this.done,
      total: total,
      phase: phase ?? this.phase,
    );
  }
}

// The finished downloads: key -> size in bytes.
final ValueNotifier<Map<String, int>> downloadedNotifier =
ValueNotifier<Map<String, int>>(<String, int>{});

// The download in progress, or null.
final ValueNotifier<DownloadState?> activeDownloadNotifier =
ValueNotifier<DownloadState?>(null);

// ---------- Storage ----------

Directory? _rootDir;

Future<Directory> _root() async {
  final Directory? known = _rootDir;
  if (known != null) return known;

  final Directory base = await getApplicationSupportDirectory();
  return _rootDir = Directory('${base.path}/audio_downloads');
}

String _three(int n) => n.toString().padLeft(3, '0');

Future<Directory> _surahDir(String reciterId, int surah) async {
  final Directory root = await _root();
  return Directory('${root.path}/$reciterId/${_three(surah)}');
}

File _ayahFile(Directory dir, int surah, int ayah) {
  return File('${dir.path}/${_three(surah)}${_three(ayah)}.mp3');
}

// Call once before runApp to restore the list of finished downloads.
Future<void> loadDownloads() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final String? raw = prefs.getString(_downloadsKey);
  if (raw == null) return;

  try {
    final Map<String, dynamic> json = jsonDecode(raw) as Map<String, dynamic>;
    downloadedNotifier.value = {
      for (final MapEntry<String, dynamic> e in json.entries)
        e.key: e.value as int,
    };
  } catch (_) {
    // Damaged saved data: start with an empty list.
  }
}

Future<void> _saveDownloads() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setString(_downloadsKey, jsonEncode(downloadedNotifier.value));
}

bool isSurahDownloaded(String reciterId, int surah) {
  return downloadedNotifier.value.containsKey(downloadKey(reciterId, surah));
}

// True when the surah is downloaded with at least one reciter.
bool isSurahDownloadedByAny(int surah) {
  return downloadedNotifier.value.keys.any((k) => k.endsWith(':$surah'));
}

// The saved file of one ayah, or null when this surah is not downloaded for
// this reciter. The player uses it before the cache and the internet.
Future<File?> downloadedAyahFile(Reciter reciter, int surah, int ayah) async {
  if (!isSurahDownloaded(reciter.id, surah)) return null;

  final Directory dir = await _surahDir(reciter.id, surah);
  final File file = _ayahFile(dir, surah, ayah);
  return file.existsSync() ? file : null;
}

// ---------- Size estimate ----------

// Estimates the download size of a surah. It asks the server for the size of
// about ten ayahs, then scales by the text length (a longer ayah is a longer
// recording). Returns null when the server does not tell the sizes.
Future<int?> estimateDownloadBytes(Reciter reciter, Surah surah) async {
  final int count = surah.ayahCount;
  final List<int> sample = count <= 10
      ? [for (int a = 1; a <= count; a++) a]
      : [for (int i = 0; i < 10; i++) 2 + ((count - 2) * i / 9).round()];

  int bytes = 0;
  int chars = 0;
  final HttpClient client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  try {
    for (final int ayah in sample) {
      int? size;
      for (final String url in reciter.urlsFor(surah.number, ayah)) {
        try {
          final HttpClientRequest request = await client.headUrl(Uri.parse(url));
          final HttpClientResponse response =
          await request.close().timeout(const Duration(seconds: 10));
          await response.drain<void>();
          if (response.statusCode == 200 && response.contentLength > 0) {
            size = response.contentLength;
            break;
          }
        } catch (_) {
          // Try the next source.
        }
      }
      if (size == null) return null;
      bytes += size;
      chars += surah.ayahs[ayah - 1].length;
    }
  } finally {
    client.close(force: true);
  }

  if (chars == 0) return null;
  final int allChars = surah.ayahs.fold<int>(0, (sum, t) => sum + t.length);
  return (bytes / chars * allChars).round();
}

// ---------- Downloading ----------

// A new number for every start / pause / cancel. Work that finds an old
// number knows it is outdated and stops.
int _token = 0;
final Set<HttpClient> _clients = <HttpClient>{};

void _abortClients() {
  for (final HttpClient client in _clients.toList()) {
    client.close(force: true);
  }
  _clients.clear();
}

// Starts downloading a surah. Returns false when another download is
// running or this surah is already downloaded.
bool startDownload(Reciter reciter, Surah surah) {
  if (activeDownloadNotifier.value != null) return false;
  if (isSurahDownloaded(reciter.id, surah.number)) return false;

  activeDownloadNotifier.value = DownloadState(
    reciterId: reciter.id,
    surah: surah.number,
    done: 0,
    total: surah.ayahCount,
    phase: DownloadPhase.running,
  );
  unawaited(_run());
  return true;
}

// Stops for now. The files that arrived are kept.
void pauseDownload() {
  final DownloadState? state = activeDownloadNotifier.value;
  if (state == null || state.phase != DownloadPhase.running) return;

  _token++;
  _abortClients();
  activeDownloadNotifier.value = state.copyWith(phase: DownloadPhase.paused);
}

// Continues from the first ayah that is missing.
void resumeDownload() {
  final DownloadState? state = activeDownloadNotifier.value;
  if (state == null || state.phase == DownloadPhase.running) return;

  activeDownloadNotifier.value = state.copyWith(phase: DownloadPhase.running);
  unawaited(_run());
}

// Stops and deletes what was downloaded so far.
Future<void> cancelDownload() async {
  final DownloadState? state = activeDownloadNotifier.value;
  if (state == null) return;

  _token++;
  _abortClients();
  activeDownloadNotifier.value = null;

  try {
    final Directory dir = await _surahDir(state.reciterId, state.surah);
    if (dir.existsSync()) await dir.delete(recursive: true);
  } catch (_) {
    // Nothing more can be done.
  }
}

// Deletes a finished download.
Future<void> deleteDownload(String reciterId, int surah) async {
  try {
    final Directory dir = await _surahDir(reciterId, surah);
    if (dir.existsSync()) await dir.delete(recursive: true);
  } catch (_) {
    // The entry is removed anyway.
  }

  final Map<String, int> next = {...downloadedNotifier.value}
    ..remove(downloadKey(reciterId, surah));
  downloadedNotifier.value = next;
  await _saveDownloads();
}

// Deletes everything saved for one reciter (all of his surahs). It does
// nothing while a download of this reciter is running.
Future<void> deleteAllDownloadsOf(String reciterId) async {
  if (activeDownloadNotifier.value?.reciterId == reciterId) return;

  try {
    final Directory root = await _root();
    final Directory dir = Directory('${root.path}/$reciterId');
    if (dir.existsSync()) await dir.delete(recursive: true);
  } catch (_) {
    // The entries are removed anyway.
  }

  final Map<String, int> next = {...downloadedNotifier.value}
    ..removeWhere((key, _) => key.startsWith('$reciterId:'));
  downloadedNotifier.value = next;
  await _saveDownloads();
}

// Downloads every missing ayah of the active surah, a few at a time.
Future<void> _run() async {
  final DownloadState? start = activeDownloadNotifier.value;
  if (start == null) return;

  final int token = ++_token;
  final Reciter reciter =
  kReciters.firstWhere((r) => r.id == start.reciterId);

  try {
    final Directory dir = await _surahDir(reciter.id, start.surah);
    if (!dir.existsSync()) dir.createSync(recursive: true);

    // Files that already arrived (a resumed download) are skipped.
    final List<int> pending = [];
    for (int a = 1; a <= start.total; a++) {
      if (!_ayahFile(dir, start.surah, a).existsSync()) pending.add(a);
    }

    int done = start.total - pending.length;
    int next = 0;
    bool failed = false;

    void report() {
      final DownloadState? state = activeDownloadNotifier.value;
      if (state != null && token == _token) {
        activeDownloadNotifier.value = state.copyWith(done: done);
      }
    }

    report();

    Future<void> worker() async {
      while (!failed && token == _token && next < pending.length) {
        final int ayah = pending[next++];
        final bool ok =
        await _downloadAyah(reciter, start.surah, ayah, dir, token);
        if (token != _token) return;
        if (!ok) {
          failed = true;
          return;
        }
        done++;
        report();
      }
    }

    await Future.wait([for (int i = 0; i < _parallelFiles; i++) worker()]);
    if (token != _token) return; // paused or cancelled

    if (failed) {
      activeDownloadNotifier.value =
          activeDownloadNotifier.value?.copyWith(phase: DownloadPhase.error);
      return;
    }

    // Finished: save the total size and mark the surah as downloaded.
    int bytes = 0;
    for (int a = 1; a <= start.total; a++) {
      bytes += await _ayahFile(dir, start.surah, a).length();
    }
    downloadedNotifier.value = {
      ...downloadedNotifier.value,
      downloadKey(reciter.id, start.surah): bytes,
    };
    activeDownloadNotifier.value = null;
    await _saveDownloads();
  } catch (_) {
    if (token != _token) return;
    activeDownloadNotifier.value =
        activeDownloadNotifier.value?.copyWith(phase: DownloadPhase.error);
  }
}

// Downloads one ayah from the first source that answers. The file gets its
// final name only when it arrived whole.
Future<bool> _downloadAyah(
    Reciter reciter,
    int surah,
    int ayah,
    Directory dir,
    int token,
    ) async {
  final File file = _ayahFile(dir, surah, ayah);
  final File temp = File('${file.path}.part');

  for (final String url in reciter.urlsFor(surah, ayah)) {
    if (token != _token) return false;

    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    _clients.add(client);

    try {
      final HttpClientRequest request = await client.getUrl(Uri.parse(url));
      final HttpClientResponse response =
      await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        await response.drain<void>();
        continue;
      }

      final IOSink sink = temp.openWrite();
      await sink.addStream(response).timeout(const Duration(seconds: 60));
      await sink.close();

      // A tiny file is an error page, not a recitation.
      if (await temp.length() < 500) {
        temp.deleteSync();
        continue;
      }
      await temp.rename(file.path);
      return true;
    } catch (_) {
      try {
        if (temp.existsSync()) temp.deleteSync();
      } catch (_) {}
      if (token != _token) return false;
      // Try the next source.
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }
  return false;
}

// ---------- Offline fallback ----------

// The first reciter that has this surah downloaded, or null.
Reciter? downloadedReciterFor(int surah) {
  for (final Reciter reciter in kReciters) {
    if (isSurahDownloaded(reciter.id, surah)) return reciter;
  }
  return null;
}

// Quick internet check: a real connection to one of the audio servers (a name
// lookup alone can succeed from the phone's memory with no internet). The
// answer is remembered for a few seconds so that every ayah does not repeat
// the check.
bool? _lastOnline;
DateTime _lastOnlineCheck = DateTime.fromMillisecondsSinceEpoch(0);

Future<bool> _canConnect(String host) async {
  try {
    final Socket socket = await Socket.connect(
      host,
      443,
      timeout: const Duration(seconds: 3),
    );
    socket.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> hasInternet() async {
  final DateTime now = DateTime.now();
  if (_lastOnline != null &&
      now.difference(_lastOnlineCheck) < const Duration(seconds: 5)) {
    return _lastOnline!;
  }

  // Online when any of the two servers answers.
  final List<bool> answers = await Future.wait([
    _canConnect('cdn.makarem.ir'),
    _canConnect('everyayah.com'),
  ]);
  final bool online = answers.any((ok) => ok);

  _lastOnline = online;
  _lastOnlineCheck = DateTime.now();
  return online;
}

// The reciter that is really heard now when the chosen one is replaced by a
// downloaded reciter because there is no internet. Null in the normal case.
final ValueNotifier<Reciter?> offlineReciterNotifier =
ValueNotifier<Reciter?>(null);

// Offline playback: when the chosen reciter has no saved file for this ayah,
// but the surah is downloaded with another reciter, and there is no
// internet, returns that other reciter's file. Otherwise returns null.
// It also tells the screen who is really being heard.
Future<File?> offlineFallbackFile(Reciter chosen, int surah, int ayah) async {
  final Reciter? other = downloadedReciterFor(surah);
  if (other == null || other.id == chosen.id || await hasInternet()) {
    offlineReciterNotifier.value = null;
    return null;
  }

  final File? file = await downloadedAyahFile(other, surah, ayah);
  offlineReciterNotifier.value = file == null ? null : other;
  return file;
}

// A message for someone who picks a reciter that is not downloaded for this
// surah while there is no internet. Null when nothing needs to be said.
Future<String?> offlineReciterWarning(Reciter picked, int surah) async {
  if (isSurahDownloaded(picked.id, surah)) return null;

  final Reciter? other = downloadedReciterFor(surah);
  if (other == null) return null;
  if (await hasInternet()) return null;

  return '${picked.name} غير محمّل لهذه السورة ولا يوجد إنترنت، '
      'فتُقرأ بصوت ${other.name}.';
}