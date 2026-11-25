import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/arabic_text.dart';
import '../core/audio_data.dart';
import '../core/audio_downloads.dart';
import '../data/quran_data.dart';
import 'download_sheet.dart';

// The saved recitations: what is downloaded, its size, and delete.
class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  late final Future<QuranData> _future = QuranRepository.instance.load();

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

    // Finished downloads as (surah, reciter id, bytes), in surah order.
    final List<(int, String, int)> items = [
      for (final MapEntry<String, int> e in downloadedNotifier.value.entries)
        (
        int.parse(e.key.split(':').last),
        e.key.split(':').first,
        e.value,
        ),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));

    final int total = items.fold<int>(0, (sum, item) => sum + item.$3);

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
        if (items.isEmpty && active == null)
          Padding(
            padding: const EdgeInsets.only(top: 60),
            child: Text(
              'لا توجد سور محمّلة بعد.\nحمّلي سورة من قائمة المصحف لتسمعيها بدون إنترنت.',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.mutedText, height: 1.8),
            ),
          ),
        if (items.isNotEmpty) ...[
          Text(
            'المساحة المستخدمة: ${megabytesLabel(total)}',
            style: TextStyle(color: colors.mutedText, fontSize: 13),
          ),
          const SizedBox(height: 10),
          for (final (int surah, String reciterId, int bytes) in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
                decoration: BoxDecoration(
                  color: colors.card,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'سورة ${data.surahs[surah - 1].name}',
                            style: TextStyle(
                              color: colors.title,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_reciterName(reciterId)} · ${megabytesLabel(bytes)}',
                            style: TextStyle(
                              color: colors.mutedText,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'حذف',
                      icon: Icon(Icons.delete_outline_rounded,
                          color: colors.mutedText),
                      onPressed: () async {
                        if (await confirmDeleteDownload(context)) {
                          await deleteDownload(reciterId, surah);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  // "كريم منصوري · مجلسي".
  String _reciterName(String id) {
    for (final Reciter reciter in kReciters) {
      if (reciter.id == id) return reciter.label;
    }
    return id;
  }
}