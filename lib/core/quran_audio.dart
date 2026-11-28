import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

import '../data/quran_data.dart';
import 'audio_downloads.dart';
import 'audio_cache.dart';
import 'audio_data.dart';

// What the audio bar shows.
enum AudioStatus { idle, loading, playing, paused, askContinue, error }

// Plays the Quran ayah by ayah. One instance for the whole app.
class QuranAudio {
  QuranAudio._() {
    _player.playerStateStream.listen(_onPlayerState);
  }

  static final QuranAudio instance = QuranAudio._();

  // A source that does not answer in this time is replaced by the next one.
  static const Duration _loadTimeout = Duration(seconds: 8);

  final AudioPlayer _player = AudioPlayer();

  final ValueNotifier<AudioStatus> status =
  ValueNotifier<AudioStatus>(AudioStatus.idle);

  // The ayah being played (the reader highlights it). Null when stopped.
  final ValueNotifier<AyahRef?> current = ValueNotifier<AyahRef?>(null);

  // True: keep going to the next ayah. False: after one ayah, ask the user.
  final ValueNotifier<bool> continuous = ValueNotifier<bool>(false);

  // True: replay the current ayah again and again.
  final ValueNotifier<bool> repeat = ValueNotifier<bool>(false);

  QuranData? _data;

  // Every new playback gets a new token, so a load that finishes late can
  // see that it is outdated and do nothing.
  int _token = 0;

  bool _loading = false; // a file is being loaded
  bool _wantPlaying = false; // the user did not pause

  // Which source of the reciter works. If the first one fails, the rest of
  // the session starts from the one that worked.
  int _sourceIndex = 0;

  // Files that are being downloaded in advance, so the same file is not
  // downloaded twice.
  final Set<String> _prefetching = <String>{};

  // When the "continue?" question appeared. Play events right after it are
  // the end of the old ayah, not a tap on the notification.
  DateTime _askSince = DateTime.fromMillisecondsSinceEpoch(0);

  // ---------- Controls ----------

  // Starts at [ref]. With [keepGoing] false, it plays one ayah and asks.
  Future<void> play(
      QuranData data,
      AyahRef ref, {
        required bool keepGoing,
      }) async {
    _data = data;
    _sourceIndex = 0;
    continuous.value = keepGoing;
    await _startAyah(ref);
  }

  void togglePlayPause() {
    switch (status.value) {
      case AudioStatus.playing:
      case AudioStatus.loading:
        _wantPlaying = false;
        status.value = AudioStatus.paused;
        unawaited(_player.pause().catchError((Object _) {}));
      case AudioStatus.paused:
        _wantPlaying = true;
        status.value = AudioStatus.playing;
        unawaited(_player.play().catchError((Object _) {}));
      case AudioStatus.error:
        retry();
      case AudioStatus.idle:
      case AudioStatus.askContinue:
        break;
    }
  }

  void next() {
    final AyahRef? ref = current.value;
    final AyahRef? target = ref == null ? null : _nextOf(ref);
    if (target != null) unawaited(_startAyah(target));
  }

  void previous() {
    final AyahRef? ref = current.value;
    final AyahRef? target = ref == null ? null : _previousOf(ref);
    if (target != null) unawaited(_startAyah(target));
  }

  // The user's answer to "do you want to continue?".
  void answerContinue(bool yes) {
    final AyahRef? ref = current.value;
    final AyahRef? target = ref == null ? null : _nextOf(ref);

    if (!yes || target == null) {
      stop();
      return;
    }
    continuous.value = true;
    unawaited(_startAyah(target));
  }

  void retry() {
    final AyahRef? ref = current.value;
    if (ref == null) return;
    _sourceIndex = 0;
    unawaited(_startAyah(ref));
  }

  // Call after the user picked another reciter.
  void reciterChanged() {
    _sourceIndex = 0;
    final AyahRef? ref = current.value;
    if (ref == null) return;
    if (status.value == AudioStatus.idle ||
        status.value == AudioStatus.askContinue) {
      return;
    }
    unawaited(_startAyah(ref));
  }

  void stop() {
    _token++;
    _loading = false;
    _wantPlaying = false;
    offlineReciterNotifier.value = null;
    status.value = AudioStatus.idle;
    current.value = null;
    unawaited(_player.stop().catchError((Object _) {}));
  }

  // ---------- Playing one ayah ----------

  // The reciters' files already start with the Basmala on the first ayah of
  // a surah, so nothing is added here.
  Future<void> _startAyah(AyahRef ref) async {
    final int token = ++_token;
    current.value = ref;
    status.value = AudioStatus.loading;
    _wantPlaying = true;

    await _load(ref, token);
  }

  // The text of the notification (lock screen and shade).
  MediaItem _mediaItem(Reciter reciter, AyahRef ref) {
    final QuranData? data = _data;
    final String surah = data == null ? '' : data.surahs[ref.surah - 1].name;

    return MediaItem(
      id: '${reciter.id}/${ref.surah}:${ref.ayah}',
      title: 'سورة $surah · الآية ${ref.ayah}',
      artist: reciter.name,
      album: 'نور لها',
    );
  }

  // Plays the saved file if there is one, otherwise streams the file from
  // the first source that answers and saves it while it plays.
  Future<void> _load(AyahRef ref, int token) async {
    _loading = true;
    final Reciter reciter = reciterNotifier.value;
    final MediaItem item = _mediaItem(reciter, ref);
    final File saved = await audioCacheFile(reciter, ref.surah, ref.ayah);
    if (token != _token) return;

    // 0) A downloaded surah: it is never deleted by the cache cleaner.
    // With no internet, a surah downloaded by another reciter is used.
    File? downloaded =
    await downloadedAyahFile(reciter, ref.surah, ref.ayah);
    if (downloaded != null) {
      offlineReciterNotifier.value = null;
    } else {
      downloaded = await offlineFallbackFile(reciter, ref.surah, ref.ayah);
    }
    if (token != _token) return;

    if (downloaded != null) {
      // The notification names the reciter that is really heard.
      final MediaItem heardItem =
      _mediaItem(offlineReciterNotifier.value ?? reciter, ref);
      try {
        await _player
            .setAudioSource(AudioSource.file(downloaded.path, tag: heardItem))
            .timeout(_loadTimeout);
        if (token != _token) return;

        _started(downloaded);
        return;
      } on PlayerInterruptedException {
        return;
      } catch (_) {
        if (token != _token) return;
        // The file is not usable: continue with the cache and the internet.
      }
    }

    // 1) The saved file: works without internet.
    if (saved.existsSync()) {
      try {
        await _player
            .setAudioSource(AudioSource.file(saved.path, tag: item))
            .timeout(_loadTimeout);
        if (token != _token) return;

        // Marks it as recently used, so it is the last one to be deleted.
        unawaited(saved.setLastModified(DateTime.now()).catchError((Object _) {}));
        _started(saved);
        return;
      } on PlayerInterruptedException {
        return;
      } catch (_) {
        if (token != _token) return;
        // A damaged file: delete it and download it again.
        try {
          saved.deleteSync();
        } catch (_) {}
      }
    }

    // 2) The internet, trying every source in order.
    final List<String> urls = reciter.urlsFor(ref.surah, ref.ayah);
    for (int k = 0; k < urls.length; k++) {
      final int i = (_sourceIndex + k) % urls.length;
      try {
        final LockCachingAudioSource source = LockCachingAudioSource(
          Uri.parse(urls[i]),
          cacheFile: saved,
          tag: item,
        );
        await _player.setAudioSource(source).timeout(_loadTimeout);
        if (token != _token) return;

        _sourceIndex = i;
        _started(saved);
        return;
      } on PlayerInterruptedException {
        // A newer request took over.
        return;
      } catch (_) {
        if (token != _token) return;
        // Try the next source.
      }
    }

    if (token != _token) return;
    _loading = false;
    _wantPlaying = false;
    status.value = AudioStatus.error;
  }

  // The file is ready: play it, and trim the saved files.
  void _started(File file) {
    _loading = false;

    // The player events that came while loading were ignored, so the
    // status is set here instead of waiting for another event.
    if (_wantPlaying) {
      status.value = AudioStatus.playing;
      unawaited(_player.play().catchError((Object _) {}));
    } else {
      status.value = AudioStatus.paused;
    }
    unawaited(pruneAudioCache(file));
    unawaited(_prefetchNext());
  }

  // Downloads the next ayah while the current one plays, so there is no gap
  // between them. It is saved under a temporary name and moved into place
  // only when the whole file arrived.
  Future<void> _prefetchNext() async {
    final AyahRef? ref = current.value;
    final AyahRef? target = ref == null ? null : _nextOf(ref);
    if (target == null) return;

    if (await downloadedAyahFile(reciterNotifier.value, target.surah, target.ayah) != null) return;

    final Reciter reciter = reciterNotifier.value;
    final File file =
    await audioCacheFile(reciter, target.surah, target.ayah);
    if (file.existsSync() || !_prefetching.add(file.path)) return;

    final File temp = File('${file.path}.pre');
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);

    try {
      for (final String url in reciter.urlsFor(target.surah, target.ayah)) {
        try {
          final HttpClientRequest request = await client.getUrl(Uri.parse(url));
          final HttpClientResponse response =
          await request.close().timeout(const Duration(seconds: 15));
          if (response.statusCode != 200) {
            await response.drain<void>();
            continue;
          }

          final IOSink sink = temp.openWrite();
          await sink.addStream(response).timeout(const Duration(seconds: 30));
          await sink.close();

          if (!file.existsSync()) await temp.rename(file.path);
          return;
        } catch (_) {
          // Try the next source. A half-downloaded file is thrown away.
          try {
            if (temp.existsSync()) temp.deleteSync();
          } catch (_) {}
        }
      }
    } finally {
      client.close();
      _prefetching.remove(file.path);
    }
  }

  void _onPlayerState(PlayerState state) {
    switch (status.value) {
      case AudioStatus.idle:
      case AudioStatus.error:
        return;
      case AudioStatus.askContinue:
      // Play pressed in the notification: continue with the next ayah.
        final bool fresh = DateTime.now().difference(_askSince) <
            const Duration(milliseconds: 800);
        if (state.playing && !fresh) answerContinue(true);
        return;
      case AudioStatus.loading:
      case AudioStatus.playing:
      case AudioStatus.paused:
        break;
    }
    if (_loading) return;

    switch (state.processingState) {
      case ProcessingState.completed:
        _onCompleted();
      case ProcessingState.loading:
      case ProcessingState.buffering:
        if (_wantPlaying) status.value = AudioStatus.loading;
      case ProcessingState.ready:
      // Also follows the play / pause buttons of the notification.
        _wantPlaying = state.playing;
        status.value =
        state.playing ? AudioStatus.playing : AudioStatus.paused;
      case ProcessingState.idle:
        break;
    }
  }

  // The file ended: decide what comes next.
  void _onCompleted() {
    final AyahRef? ref = current.value;
    if (ref == null) return;

    // Repeat: start the same file again from the beginning.
    if (repeat.value) {
      unawaited(_replay());
      return;
    }

    if (continuous.value) {
      final AyahRef? target = _nextOf(ref);
      if (target == null) {
        stop(); // end of the Quran
      } else {
        unawaited(_startAyah(target));
      }
      return;
    }

    // One ayah only: ask the user. The player is paused so the notification
    // shows a play button, and pressing it means "continue".
    _askSince = DateTime.now();
    status.value = AudioStatus.askContinue;
    unawaited(_player.pause().catchError((Object _) {}));
  }

  Future<void> _replay() async {
    try {
      await _player.seek(Duration.zero);
      status.value = AudioStatus.playing;
      unawaited(_player.play().catchError((Object _) {}));
    } catch (_) {
      retry();
    }
  }

  // ---------- Moving between ayahs ----------

  AyahRef? _nextOf(AyahRef ref) {
    final QuranData? data = _data;
    if (data == null) return null;

    if (ref.ayah < data.surahs[ref.surah - 1].ayahCount) {
      return AyahRef(ref.surah, ref.ayah + 1);
    }
    if (ref.surah < data.surahs.length) return AyahRef(ref.surah + 1, 1);
    return null;
  }

  AyahRef? _previousOf(AyahRef ref) {
    final QuranData? data = _data;
    if (data == null) return null;

    if (ref.ayah > 1) return AyahRef(ref.surah, ref.ayah - 1);
    if (ref.surah > 1) {
      return AyahRef(ref.surah - 1, data.surahs[ref.surah - 2].ayahCount);
    }
    return null;
  }
}