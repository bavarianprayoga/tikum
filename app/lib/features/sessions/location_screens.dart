import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show Area, Place;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/host_widgets.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import 'create_widgets.dart';

/// The result of the location flow (Figma 6e-6h): the `sessions` columns
/// place_name, address, area_id and location_note.
class PickedLocation {
  const PickedLocation({
    required this.placeName,
    required this.address,
    required this.area,
    this.locationNote,
  });

  factory PickedLocation.fromPlace(Place p) =>
      PickedLocation(placeName: p.name, address: p.address, area: p.area);

  final String placeName;
  final String address;
  final Area area;
  final String? locationNote;

  PickedLocation copyWith({
    String? placeName,
    String? address,
    Area? area,
    String? locationNote,
  }) => PickedLocation(
    placeName: placeName ?? this.placeName,
    address: address ?? this.address,
    area: area ?? this.area,
    locationNote: locationNote ?? this.locationNote,
  );
}

/// The venue under the pin when nothing was picked yet ("current
/// location"): the first sample place.
Future<PickedLocation?> _currentLocation(WidgetRef ref) async {
  final places = await ref.read(placesProvider('').future);
  return places.isEmpty ? null : PickedLocation.fromPlace(places.first);
}

/// "Google" attribution, PJS Bold 12 Ink muted. It sits on the map, which
/// is dark in both modes, so it keeps the dark palette.
Widget _googleLabel() => ExcludeSemantics(
  child: Text(
    'Google',
    style: TikumText.body12SemiBold.copyWith(
      fontWeight: FontWeight.w700,
      color: TikumPalette.dark.inkMuted,
    ),
  ),
);

// ---------------------------------------------------------------- 6g

/// Sheet "Area for this pin" (6g). Returns the chosen area.
Future<Area?> showAreaSheet(BuildContext context, Area current) {
  return showTikumSheet<Area>(
    context,
    builder: (_) => _AreaSheet(current: current),
  );
}

class _AreaSheet extends ConsumerWidget {
  const _AreaSheet({required this.current});

  final Area current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final near = current.id == Area.none.id ? null : current.id;
    final async = ref.watch(areasNearProvider(near));
    final areas = async.value;

    final Widget content;
    if (areas != null) {
      content = ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.6,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < areas.length; i++) ...[
                if (i > 0) const TikumDivider(),
                TikumAreaRow(
                  name: areas[i].name,
                  detail: areaRowDetail(areas[i]),
                  selected: areas[i].id == current.id,
                  onTap: () => Navigator.of(context).pop(areas[i]),
                ),
              ],
            ],
          ),
        ),
      );
    } else if (async.hasError) {
      content = const TikumEmptyState(
        icon: TikumIcons.alert,
        title: "Couldn't load the areas",
      );
    } else {
      content = const Padding(
        padding: EdgeInsets.all(24),
        child: Center(
          child: CircularProgressIndicator(color: TikumColors.accent),
        ),
      );
    }

    return TikumSheet(
      title: 'Area for this pin',
      showCancel: false,
      children: [content],
    );
  }
}

// ---------------------------------------------------------------- 6e

/// Full-screen map with the pin in the centre and the venue sheet (6e).
/// Pops with the [PickedLocation] confirmed on the details screen.
class LocationMapScreen extends ConsumerStatefulWidget {
  const LocationMapScreen({super.key, this.initial});

  final PickedLocation? initial;

  @override
  ConsumerState<LocationMapScreen> createState() => _LocationMapScreenState();
}

class _LocationMapScreenState extends ConsumerState<LocationMapScreen> {
  PickedLocation? _picked;

  @override
  void initState() {
    super.initState();
    _picked = widget.initial;
    if (_picked == null) _useCurrentLocation();
  }

  Future<void> _useCurrentLocation() async {
    final current = await _currentLocation(ref);
    if (!mounted || current == null) return;
    setState(() => _picked = current);
  }

  Future<void> _openSearch() async {
    final result = await context.push<PickedLocation>(
      '/create/location/search',
    );
    if (!mounted || result == null) return;
    setState(() => _picked = result);
  }

  Future<void> _changeArea() async {
    final picked = _picked;
    if (picked == null) return;
    final area = await showAreaSheet(context, picked.area);
    if (!mounted || area == null) return;
    setState(() => _picked = picked.copyWith(area: area));
  }

  Future<void> _use() async {
    final picked = _picked;
    if (picked == null) return;
    final result = await context.push<PickedLocation>(
      '/create/location/details',
      extra: picked,
    );
    if (!mounted || result == null) return;
    context.pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final picked = _picked;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const TikumMapView(showAttribution: false),
          Center(
            child: Transform.translate(
              offset: Offset(
                0,
                TikumMapPin.height / 2 - TikumMapPin.tipOffset.dy,
              ),
              child: const TikumMapPin(),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 8, 16, 0),
                child: TikumMapSearchBar(
                  onBack: () => context.pop(),
                  onTap: _openSearch,
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 13, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _googleLabel(),
                      const Spacer(),
                      TikumIconButton(
                        icon: TikumIcons.locate,
                        semanticLabel: 'Use current location',
                        onPressed: _useCurrentLocation,
                      ),
                    ],
                  ),
                ),
                if (picked != null)
                  TikumVenueSheetBody(
                    placeName: picked.placeName,
                    address: picked.address.isEmpty ? null : picked.address,
                    areaName: picked.area.name,
                    areaDetail: areaDistrictCity(picked.area),
                    onChangeArea: _changeArea,
                    onUse: _use,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- 6f

/// Place search (6f). Pops with the chosen place as a [PickedLocation].
class LocationSearchScreen extends ConsumerStatefulWidget {
  const LocationSearchScreen({super.key});

  @override
  ConsumerState<LocationSearchScreen> createState() =>
      _LocationSearchScreenState();
}

class _LocationSearchScreenState extends ConsumerState<LocationSearchScreen> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _useCurrentLocation() async {
    final current = await _currentLocation(ref);
    if (!mounted || current == null) return;
    context.pop(current);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(placesProvider(_query.trim()));
    final places = async.value;

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(13, 8, 16, 8),
              child: TikumMapSearchBar(
                controller: _controller,
                autofocus: true,
                onBack: () => context.pop(),
                onChanged: (text) => setState(() => _query = text),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  TikumPlaceRow(
                    title: 'Use current location',
                    icon: TikumIcons.locate,
                    onTap: _useCurrentLocation,
                  ),
                  const TikumDivider(),
                  if (places != null) ...[
                    for (final p in places)
                      TikumPlaceRow(
                        title: p.name,
                        subtitle: p.subtitle,
                        onTap: () => context.pop(PickedLocation.fromPlace(p)),
                      ),
                  ] else if (async.hasError)
                    const TikumEmptyState(
                      icon: TikumIcons.alert,
                      title: "Couldn't search places",
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: TikumColors.accent,
                        ),
                      ),
                    ),
                  if (places != null && places.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'No places found',
                        style: TikumText.body13.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text(
                        'powered by Google',
                        style: TikumText.body12.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 6h

/// Venue details (6h). Pops with the edited [PickedLocation].
class LocationDetailsScreen extends StatefulWidget {
  const LocationDetailsScreen({super.key, required this.initial});

  final PickedLocation initial;

  @override
  State<LocationDetailsScreen> createState() => _LocationDetailsScreenState();
}

class _LocationDetailsScreenState extends State<LocationDetailsScreen> {
  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _note;
  late Area _area;
  String? _nameError;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.initial.placeName);
    _address = TextEditingController(text: widget.initial.address);
    _note = TextEditingController(text: widget.initial.locationNote ?? '');
    _area = widget.initial.area;
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _changeArea() async {
    final area = await showAreaSheet(context, _area);
    if (!mounted || area == null) return;
    setState(() => _area = area);
  }

  void _use() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = 'Add the venue name');
      return;
    }
    final note = _note.text.trim();
    context.pop(
      PickedLocation(
        placeName: name,
        address: _address.text.trim(),
        area: _area,
        locationNote: note.isEmpty ? null : note,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Location'),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            TikumMapPreview(onMovePin: () => context.pop()),
            TikumTextField(
              label: 'Venue name',
              controller: _name,
              errorText: _nameError,
              onChanged: (_) {
                if (_nameError != null) setState(() => _nameError = null);
              },
            ),
            TikumTextField(
              label: 'Address',
              controller: _address,
              multiline: true,
            ),
            SessionPickerField(
              label: 'Area',
              value: _area.name,
              subValue: areaDistrictCity(_area),
              onTap: _changeArea,
            ),
            TikumTextField(
              label: 'Note (optional)',
              hint: 'e.g. Court 3, 2nd floor',
              controller: _note,
            ),
          ],
        ),
      ),
      bottomNavigationBar: TikumActionBar(
        primaryLabel: 'Use this location',
        onPrimary: _use,
      ),
    );
  }
}
