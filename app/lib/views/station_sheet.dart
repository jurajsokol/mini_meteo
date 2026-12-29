import 'package:material_ui/material_ui.dart';

import '../view_models/theme_view_model.dart';
import 'pixels.dart';

Future<String?> showStationSheet(
  BuildContext context,
  ThemeViewModel theme,
  String title,
  List<Widget> Function(BuildContext) content,
) => showModalBottomSheet<String>(
  context: context,
  constraints: const BoxConstraints(maxWidth: 520),
  barrierColor: Colors.black54,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: false,
  backgroundColor: Colors.transparent,
  elevation: 0,
  builder: (context) => ListenableBuilder(
    listenable: theme,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      return Material(
        color: colors.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
          side: colors.brightness == Brightness.dark
              ? BorderSide(color: colors.outline.withValues(alpha: .65))
              : BorderSide.none,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(top: 12, bottom: 6),
                decoration: BoxDecoration(
                  color: colors.onSurface.withValues(alpha: .28),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 28, right: 12, bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Semantics(
                          header: true,
                          child: PixelText(title, 2.7, colors.onSurface),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(Icons.close, color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(28, 0, 24, 20),
                  child: ListTileTheme.merge(
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: 48,
                    titleTextStyle: Theme.of(context).textTheme.titleMedium!
                        .copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                          color: colors.onSurface,
                        ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: content(context),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  ),
);

Future<String?> chooseStation(
  BuildContext context,
  ThemeViewModel theme,
  Map<String, String> devices,
  String selected, {
  bool pairing = false,
}) => showStationSheet(
  context,
  theme,
  pairing ? 'Pair station' : 'Stations',
  (context) => [
    for (final entry in {
      ...devices,
      if (pairing) '': 'Add a new station',
    }.entries)
      ListTile(
        title: Text(entry.value),
        subtitle: pairing && entry.key.isNotEmpty
            ? Text(entry.key.substring(0, 6))
            : null,
        selected: entry.key == selected,
        trailing: entry.key == selected ? const Icon(Icons.check) : null,
        onTap: () => Navigator.pop(context, entry.key),
      ),
  ],
);
