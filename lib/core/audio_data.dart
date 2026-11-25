import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// A reciter and where his audio files live.
// Every source is a folder URL that ends with "/". Inside it there is one
// file per ayah, named with the surah and the ayah as 3 digits each
// (for example 002255.mp3). Sources are tried in order, so put the
// preferred one first.
class Reciter {
  final String id;
  final String name;
  final String style;
  final List<String> sources;

  const Reciter({
    required this.id,
    required this.name,
    required this.style,
    required this.sources,
  });

  String get label => '$name · $style';

  // The file URL of one ayah, for every source. Ayah 1 of surah 1 is the
  // Basmala.
  List<String> urlsFor(int surah, int ayah) {
    final String file = '${surah.toString().padLeft(3, '0')}'
        '${ayah.toString().padLeft(3, '0')}.mp3';
    return [for (final String source in sources) '$source$file'];
  }
}

const String _makarem = 'https://cdn.makarem.ir/quransound/';
const String _everyAyah = 'https://everyayah.com/data/';

// The first reciter is the default one.
const List<Reciter> kReciters = [
  Reciter(
    id: 'mansouri',
    name: 'كريم منصوري',
    style: 'مجلسي',
    sources: ['${_makarem}Majlesi-Mansory/', '${_everyAyah}Karim_Mansoori_40kbps/'],
  ),
  Reciter(
    id: 'parhizgar',
    name: 'پرهیزگار',
    style: 'ترتيل',
    sources: ['${_makarem}tartil-parhizgar/', '${_everyAyah}Parhizgar_48kbps/'],
  ),
  Reciter(
    id: 'abdulbasit',
    name: 'عبد الباسط',
    style: 'مجلسي',
    sources: [
      '${_makarem}Majlesi-Baset/',
      '${_everyAyah}Abdul_Basit_Mujawwad_128kbps/',
    ],
  ),
  Reciter(
    id: 'minshawi',
    name: 'المنشاوي',
    style: 'ترتيل',
    sources: [
      '${_makarem}tartil-menshavy/',
      '${_everyAyah}Minshawy_Murattal_128kbps/',
    ],
  ),
  Reciter(
    id: 'husary',
    name: 'الحصري',
    style: 'مجلسي',
    sources: ['${_makarem}Majlesi-Hosary/', '${_everyAyah}Husary_64kbps/'],
  ),
  Reciter(
    id: 'ghamdi',
    name: 'الغامدي',
    style: 'ترتيل',
    sources: ['${_makarem}tartil-qamedi/', '${_everyAyah}Ghamadi_40kbps/'],
  ),
];

const String _reciterKey = 'audio_reciter';

// The reciter the user chose. Widgets listen to it.
final ValueNotifier<Reciter> reciterNotifier =
ValueNotifier<Reciter>(kReciters.first);

// Call once before runApp to restore the saved reciter.
Future<void> loadAudioSettings() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final String? id = prefs.getString(_reciterKey);

  for (final Reciter reciter in kReciters) {
    if (reciter.id == id) {
      reciterNotifier.value = reciter;
      break;
    }
  }
}

// Updates the screen first, then saves on the device.
Future<void> setReciter(Reciter reciter) async {
  reciterNotifier.value = reciter;
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setString(_reciterKey, reciter.id);
}