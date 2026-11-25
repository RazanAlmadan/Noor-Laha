import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'audio_data.dart';

// Most space the saved recitations may use. The Baqara alone is about
// 230 MB in the highest quality, so this keeps it whole.
const int kAudioCacheLimitBytes = 300 * 1024 * 1024;

// Bytes used now. The More screen shows it.
final ValueNotifier<int> audioCacheSizeNotifier = ValueNotifier<int>(0);

Directory? _root;

Future<Directory> _cacheRoot() async {
  final Directory? known = _root;
  if (known != null) return known;

  final Directory base = await getApplicationSupportDirectory();
  final Directory dir = Directory('${base.path}/audio_cache');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return _root = dir;
}

// Where the file of one ayah is kept. A file only exists under this name
// when its download finished.
Future<File> audioCacheFile(Reciter reciter, int surah, int ayah) async {
  final Directory root = await _cacheRoot();
  final Directory dir = Directory('${root.path}/${reciter.id}');
  if (!dir.existsSync()) dir.createSync(recursive: true);

  final String name = '${surah.toString().padLeft(3, '0')}'
      '${ayah.toString().padLeft(3, '0')}.mp3';
  return File('${dir.path}/$name');
}

// Reads every file under the cache folder.
Future<List<File>> _allFiles() async {
  final Directory root = await _cacheRoot();
  return root.list(recursive: true).where((e) => e is File).cast<File>().toList();
}

// Recounts the used space.
Future<void> refreshAudioCacheSize() async {
  try {
    int total = 0;
    for (final File file in await _allFiles()) {
      total += await file.length();
    }
    audioCacheSizeNotifier.value = total;
  } catch (_) {
    // The size is only informative.
  }
}

// Deletes the oldest finished files until the cache fits the limit.
// [keep] is the file being played, which is never deleted.
Future<void> pruneAudioCache(File keep) async {
  try {
    final List<File> files = await _allFiles();

    int total = 0;
    final List<(File, int, DateTime)> finished = [];
    for (final File file in files) {
      final int size = await file.length();
      total += size;
      if (file.path.endsWith('.mp3') && file.path != keep.path) {
        finished.add((file, size, await file.lastModified()));
      }
    }

    // The least recently used go first.
    finished.sort((a, b) => a.$3.compareTo(b.$3));
    for (final (File file, int size, _) in finished) {
      if (total <= kAudioCacheLimitBytes) break;
      await file.delete();
      total -= size;
    }
    audioCacheSizeNotifier.value = total;
  } catch (_) {
    // A failed cleanup must never stop the playback.
  }
}

// Removes everything the user has saved.
Future<void> clearAudioCache() async {
  try {
    final Directory root = await _cacheRoot();
    if (root.existsSync()) await root.delete(recursive: true);
    _root = null;
  } catch (_) {
    // Ignore: the size below shows what is left.
  }
  await refreshAudioCacheSize();
}