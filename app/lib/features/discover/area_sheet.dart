import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show District;
import '../../core/theme.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/rows.dart';

/// Opens the Area sheet (app-structure.md § Discover): "Any area", then every
/// kecamatan of [districts] by city, with a search. A tap pops with `(code,)`,
/// "Any area" with `(null,)`; null means the sheet was dismissed. On a phone
/// in landscape it opens over the top bar and the tab bar, whose room it needs.
Future<(String?,)?> showAreaSheet(
  BuildContext context, {
  required List<District> districts,
  String? selected,
}) {
  return showTikumSheet<(String?,)>(
    context,
    overShell: MediaQuery.sizeOf(context).height < 600,
    builder: (context) => _AreaSheet(districts: districts, selected: selected),
  );
}

class _AreaSheet extends StatefulWidget {
  const _AreaSheet({required this.districts, required this.selected});

  final List<District> districts;
  final String? selected;

  @override
  State<_AreaSheet> createState() => _AreaSheetState();
}

class _AreaSheetState extends State<_AreaSheet> {
  String _search = '';

  void _pick(String? code) => Navigator.of(context).pop((code,));

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final muted = TikumText.body13.copyWith(color: colors.inkMuted);
    final height = MediaQuery.sizeOf(context).height;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final query = _search.trim().toLowerCase();
    // Cities A–Z; the API lists the kecamatan by name.
    final byCity = <String, List<District>>{};
    for (final d in widget.districts) {
      if (query.isEmpty ||
          d.name.toLowerCase().contains(query) ||
          d.city.toLowerCase().contains(query)) {
        (byCity[d.city] ??= []).add(d);
      }
    }
    final cities = byCity.keys.toList()..sort();

    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: SizedBox(
        // A fixed height, so the sheet doesn't jump while the list filters.
        height: height * 0.85,
        child: Material(
          color: colors.surface,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, room) {
              // The keyboard of a phone in landscape leaves room for the
              // field and a little of the list: no title then, and less
              // space. Asks the view, as a tab's MediaQuery has no keyboard.
              final tight =
                  room.maxHeight < 200 &&
                  View.of(context).viewInsets.bottom > 0;

              Widget heading(String text) => Padding(
                padding: tight
                    ? const EdgeInsets.symmetric(vertical: TikumSpace.xs)
                    : TikumInsets.sectionHeader,
                child: Text(text, style: muted),
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Scrolls when even that is too much (the phone was turned
                  // while the sheet was open in a tab), and leaves a row of
                  // the list while no keyboard is up.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: math.max(room.maxHeight - (tight ? 0 : 48), 0),
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      padding: TikumInsets.horizontal.copyWith(
                        top: tight ? TikumSpace.xs : TikumSpace.sm,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: TikumSpace.sm,
                        children: [
                          if (!tight) ...[
                            const TikumSheetHandle(),
                            Semantics(
                              header: true,
                              child: const Text(
                                'Area',
                                style: TikumText.title18Bold,
                              ),
                            ),
                          ],
                          TikumSearchField(
                            key: const ValueKey('search'),
                            hint: 'Search areas',
                            onChanged: (text) => setState(() => _search = text),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: TikumInsets.page.copyWith(
                        top: 0,
                        bottom: TikumInsets.bottomGutter(context),
                      ),
                      children: [
                        if (query.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: TikumSpace.lg),
                            child: TikumRadioRow(
                              label: 'Any area',
                              selected: widget.selected == null,
                              onTap: () => _pick(null),
                            ),
                          ),
                        for (final city in cities) ...[
                          heading(city),
                          for (final d in byCity[city]!)
                            TikumRadioRow(
                              label: d.name,
                              selected: d.code == widget.selected,
                              onTap: () => _pick(d.code),
                            ),
                        ],
                        if (cities.isEmpty)
                          Padding(
                            padding: EdgeInsets.only(
                              top: tight ? TikumSpace.xs : TikumSpace.xl,
                            ),
                            child: Text(
                              'No area matches "${_search.trim()}"',
                              style: muted,
                              textAlign: TextAlign.center,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
