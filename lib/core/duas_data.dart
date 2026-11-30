import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'arabic_text.dart';

const String _duasAsset = 'assets/data/duas.json';

// Font size limits for the duas reader.
const double kDuaMinFontSize = 18;
const double kDuaMaxFontSize = 44;
const double kDuaDefaultFontSize = 26;

const String _favoriteDuasKey = 'favorite_duas';
const String _duaFontSizeKey = 'dua_font_size';
const String _duaPositionPrefix = 'dua_position_';

// Ids of the favorite duas, oldest first.
final ValueNotifier<List<String>> favoriteDuasNotifier =
ValueNotifier<List<String>>(<String>[]);

// Font size used in the duas reader.
final ValueNotifier<double> duaFontSizeNotifier =
ValueNotifier<double>(kDuaDefaultFontSize);

// One line of a dua.
class DuaLine {
  final String text;

  // null = text to recite, 'note' = instruction, 'heading' = section title.
  final String? kind;

  // How many times the line is repeated (null = once).
  final int? repeat;

  const DuaLine({required this.text, this.kind, this.repeat});
}

class Dua {
  final String id;
  final String category;
  final int order;
  final String title;
  final bool isZiyarat;
  final List<DuaLine> lines;

  // Normalized text used only for searching.
  final String searchTitle;
  String? _searchBody;

  Dua({
    required this.id,
    required this.category,
    required this.order,
    required this.title,
    required this.isZiyarat,
    required this.lines,
  }) : searchTitle = normalizeArabic(title);

  // Built the first time the user searches, then kept.
  String get searchBody {
    return _searchBody ??= normalizeArabic(
      lines.where((l) => l.kind != 'note').map((l) => l.text).join(' '),
    );
  }
}

class DuaCategory {
  final String id;
  final String title;

  const DuaCategory({required this.id, required this.title});
}

class DuasData {
  final List<DuaCategory> categories;
  final List<Dua> duas;
  final Map<String, Dua> _byId;

  DuasData(this.categories, this.duas)
      : _byId = {for (final Dua d in duas) d.id: d};

  Dua? byId(String id) => _byId[id];

  // Duas of one category, in their display order.
  List<Dua> inCategory(String id) {
    return duas.where((d) => d.category == id).toList();
  }

  String categoryTitle(String id) {
    for (final DuaCategory c in categories) {
      if (c.id == id) return c.title;
    }
    return '';
  }
}

// Loads assets/data/duas.json once and keeps it.
class DuasRepository {
  DuasRepository._();
  static final DuasRepository instance = DuasRepository._();

  Future<DuasData>? _future;

  Future<DuasData> load() {
    return _future ??= _read().catchError((Object e) {
      _future = null; // let the next call try again
      throw e;
    });
  }

  Future<DuasData> _read() async {
    final String raw = await rootBundle.loadString(_duasAsset);
    final Map<String, dynamic> json = jsonDecode(raw) as Map<String, dynamic>;

    final List<DuaCategory> categories = (json['categories'] as List)
        .cast<Map<String, dynamic>>()
        .map((c) => DuaCategory(
      id: c['id'] as String,
      title: c['title'] as String,
    ))
        .toList();

    final List<Dua> duas = (json['duas'] as List)
        .cast<Map<String, dynamic>>()
        .map(_parseDua)
        .toList();

    return DuasData(categories, duas);
  }

  Dua _parseDua(Map<String, dynamic> d) {
    final List<DuaLine> lines = (d['lines'] as List)
        .cast<Map<String, dynamic>>()
        .map((l) => DuaLine(
      text: l['text'] as String,
      kind: l['kind'] as String?,
      repeat: l['repeat'] as int?,
    ))
        .toList();

    return Dua(
      id: d['id'] as String,
      category: d['cat'] as String,
      order: d['order'] as int,
      title: d['title'] as String,
      isZiyarat: d['type'] == 'ziyarat',
      lines: lines,
    );
  }
}

// ---------- Saved settings ----------

// Call once before runApp to restore favorites and the font size.
Future<void> loadDuaSettings() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();

  favoriteDuasNotifier.value =
  List<String>.of(prefs.getStringList(_favoriteDuasKey) ?? const <String>[]);

  final double size = prefs.getDouble(_duaFontSizeKey) ?? kDuaDefaultFontSize;
  duaFontSizeNotifier.value =
      size.clamp(kDuaMinFontSize, kDuaMaxFontSize).toDouble();
}

Future<void> toggleFavoriteDua(String id) async {
  final List<String> next = [...favoriteDuasNotifier.value];
  if (!next.remove(id)) next.add(id);

  // Update the screen first, then save on the device.
  favoriteDuasNotifier.value = next;
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setStringList(_favoriteDuasKey, next);
}

// While the slider moves we only update the screen; save when it stops.
Future<void> setDuaFontSize(double size, {bool save = true}) async {
  final double clamped =
  size.clamp(kDuaMinFontSize, kDuaMaxFontSize).toDouble();
  duaFontSizeNotifier.value = clamped;
  if (!save) return;

  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setDouble(_duaFontSizeKey, clamped);
}

// Index of the line the user stopped at in this dua.
Future<int> loadDuaPosition(String id) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return prefs.getInt('$_duaPositionPrefix$id') ?? 0;
}

Future<void> saveDuaPosition(String id, int index) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setInt('$_duaPositionPrefix$id', index);
}