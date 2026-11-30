import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/arabic_text.dart';
import '../core/duas_data.dart';
import 'dua_reader_screen.dart';

// Duas and ziyarat: search, three tabs, and collapsible sections.
class DuasScreen extends StatefulWidget {
  const DuasScreen({super.key});

  @override
  State<DuasScreen> createState() => _DuasScreenState();
}

class _DuasScreenState extends State<DuasScreen> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  // 0 = duas, 1 = ziyarat, 2 = favorites.
  int _tab = 0;

  // Sections that are open. The famous duas start open.
  final Set<String> _expanded = {'famous'};

  // Created once, so rebuilding the screen does not reload the data.
  late final Future<DuasData> _future = DuasRepository.instance.load();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(Dua dua) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DuaReaderScreen(dua: dua)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool searching = _query.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        backgroundColor: colors.background,
        foregroundColor: colors.title,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: Text(
          'الأدعية والزيارات',
          style: TextStyle(
            color: colors.title,
            fontWeight: FontWeight.bold,
            fontSize: 20,
          ),
        ),
      ),
      body: FutureBuilder<DuasData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'تعذر تحميل الأدعية\n${snapshot.error}',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.mutedText),
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return Center(
              child: CircularProgressIndicator(color: colors.accent),
            );
          }

          final DuasData data = snapshot.data!;

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
                child: TextField(
                  controller: _search,
                  onChanged: (v) => setState(() => _query = v),
                  style: TextStyle(color: colors.bodyText),
                  decoration: InputDecoration(
                    hintText: 'ابحث عن دعاء أو زيارة',
                    hintStyle: TextStyle(color: colors.mutedText),
                    prefixIcon:
                    Icon(Icons.search_rounded, color: colors.accent),
                    filled: true,
                    fillColor: colors.card,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide(color: colors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide(color: colors.accent, width: 1.4),
                    ),
                  ),
                ),
              ),

              // Tabs are hidden while searching: the search covers everything.
              if (!searching)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Row(
                    children: [
                      for (int i = 0; i < _tabNames.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(
                          child: _TabButton(
                            label: _tabNames[i],
                            selected: _tab == i,
                            onTap: () => setState(() => _tab = i),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

              Expanded(
                child: searching ? _results(data) : _browse(data),
              ),
            ],
          );
        },
      ),
    );
  }

  static const List<String> _tabNames = ['أدعية', 'زيارات', 'المفضلة'];

  Widget _browse(DuasData data) {
    switch (_tab) {
      case 0:
        return _sections(data);
      case 1:
        return _plainList(data.inCategory('ziyarat'));
      default:
        return _favorites(data);
    }
  }

  // Duas grouped in collapsible sections.
  Widget _sections(DuasData data) {
    final List<Widget> children = [];

    for (final DuaCategory cat in data.categories) {
      if (cat.id == 'ziyarat') continue; // ziyarat have their own tab
      final List<Dua> list = data.inCategory(cat.id);
      if (list.isEmpty) continue;

      final bool open = _expanded.contains(cat.id);
      children.add(
        _SectionHeader(
          title: cat.title,
          count: list.length,
          expanded: open,
          onTap: () => setState(() {
            if (!_expanded.remove(cat.id)) _expanded.add(cat.id);
          }),
        ),
      );

      if (open) {
        for (int i = 0; i < list.length; i++) {
          final Dua dua = list[i];
          children.add(
            _DuaTile(
              dua: dua,
              // The Sahifa keeps its own numbers (1 to 55).
              number: cat.id == 'sahifa' ? dua.order : i + 1,
              onTap: () => _open(dua),
            ),
          );
        }
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: children,
    );
  }

  Widget _plainList(List<Dua> list) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      itemCount: list.length,
      itemBuilder: (context, i) => _DuaTile(
        dua: list[i],
        number: i + 1,
        onTap: () => _open(list[i]),
      ),
    );
  }

  // Rebuilds when a favorite is added or removed.
  Widget _favorites(DuasData data) {
    return ValueListenableBuilder<List<String>>(
      valueListenable: favoriteDuasNotifier,
      builder: (context, ids, _) {
        // Newest first.
        final List<Dua> list = ids.reversed
            .map(data.byId)
            .whereType<Dua>()
            .toList();

        if (list.isEmpty) {
          return const _EmptyState(
            icon: Icons.favorite_border_rounded,
            text: 'لم تضف أي دعاء إلى المفضلة بعد',
          );
        }
        return _plainList(list);
      },
    );
  }

  // Search in titles first, then inside the texts.
  Widget _results(DuasData data) {
    final String q = normalizeArabic(_query.trim());
    final List<Dua> titleHits = [];
    final List<Dua> bodyHits = [];

    for (final Dua d in data.duas) {
      if (d.searchTitle.contains(q)) {
        titleHits.add(d);
      } else if (d.searchBody.contains(q)) {
        bodyHits.add(d);
      }
    }

    if (titleHits.isEmpty && bodyHits.isEmpty) {
      return const _EmptyState(
        icon: Icons.search_off_rounded,
        text: 'لا توجد نتائج',
      );
    }

    final List<Widget> children = [
      for (final Dua d in titleHits)
        _DuaTile(
          dua: d,
          subtitle: data.categoryTitle(d.category),
          onTap: () => _open(d),
        ),
      for (final Dua d in bodyHits)
        _DuaTile(
          dua: d,
          subtitle: '${data.categoryTitle(d.category)} · ورد في النص',
          onTap: () => _open(d),
        ),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: children,
    );
  }
}

class _TabButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Material(
      color: selected ? colors.softSurface : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? colors.accent : colors.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? colors.title : colors.mutedText,
              fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              fontSize: 14,
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;
  final bool expanded;
  final VoidCallback onTap;

  const _SectionHeader({
    required this.title,
    required this.count,
    required this.expanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: colors.title,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Text(
              toArabicDigits(count),
              style: TextStyle(color: colors.mutedText, fontSize: 13),
            ),
            const SizedBox(width: 6),
            AnimatedRotation(
              turns: expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 180),
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                color: colors.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// One row: number badge (or a book icon in search results), title, and a
// heart when the dua is a favorite.
class _DuaTile extends StatelessWidget {
  final Dua dua;
  final int? number;
  final String? subtitle;
  final VoidCallback onTap;

  const _DuaTile({
    required this.dua,
    this.number,
    this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: colors.card,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.border.withValues(alpha: 0.8)),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.softSurface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: number == null
                      ? Icon(Icons.menu_book_rounded,
                      color: colors.accent, size: 20)
                      : Text(
                    toArabicDigits(number!),
                    style: TextStyle(
                      color: colors.title,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dua.title,
                        style: TextStyle(
                          color: colors.title,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          height: 1.4,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            subtitle!,
                            style: TextStyle(
                              color: colors.mutedText,
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                ValueListenableBuilder<List<String>>(
                  valueListenable: favoriteDuasNotifier,
                  builder: (context, favs, _) {
                    if (!favs.contains(dua.id)) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: Icon(Icons.favorite_rounded,
                          color: colors.accent, size: 18),
                    );
                  },
                ),
                Icon(Icons.chevron_left_rounded, color: colors.mutedText),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String text;

  const _EmptyState({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: colors.accent),
          const SizedBox(height: 12),
          Text(text, style: TextStyle(color: colors.mutedText, fontSize: 15)),
        ],
      ),
    );
  }
}