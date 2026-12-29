import 'package:material_ui/material_ui.dart';

import '../view_models/theme_view_model.dart';
import 'station_sheet.dart';

Future<String?> showSettings(
  BuildContext context,
  ThemeViewModel model, {
  required bool persistent,
}) => showStationSheet(context, model, 'Settings', (context) {
  final colors = Theme.of(context).colorScheme;
  final dark = colors.brightness == Brightness.dark;
  Widget toggle(String title, bool value, ValueChanged<bool> change) =>
      SwitchListTile(
        title: Text(title),
        value: value,
        onChanged: change,
        contentPadding: EdgeInsets.zero,
        inactiveTrackColor: dark
            ? const Color(0xff595756)
            : const Color(0xffbab2a6),
        inactiveThumbColor: Colors.white,
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        thumbIcon: const WidgetStatePropertyAll(
          Icon(Icons.circle, color: Colors.transparent),
        ),
      );
  return [
    toggle('Dark mode', model.dark, model.setDark),
    if (model.supportsDynamicColors)
      toggle('Dynamic colors', model.dynamicColors, model.setDynamicColors),
    PopupMenuButton<ReplicaMode>(
      tooltip: 'Follow station or override display',
      initialValue: model.replica,
      onSelected: model.setReplica,
      itemBuilder: (_) => [
        for (final mode in ReplicaMode.values)
          PopupMenuItem(value: mode, child: Text(_label(mode))),
      ],
      child: ListTile(
        title: const Text('Replica display'),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _label(model.replica),
                style: TextStyle(
                  color: colors.onPrimaryContainer,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 5),
              Icon(
                Icons.expand_more,
                size: 19,
                color: colors.onPrimaryContainer,
              ),
            ],
          ),
        ),
      ),
    ),
    const Divider(height: 22),
    if (!persistent)
      const Text(
        'Secure storage unavailable. Sign in again after closing the app.',
      ),
    ListTile(
      title: const Text('Pair station'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.pop(context, 'pair'),
    ),
    ListTile(
      title: Text(
        'Sign out',
        style: TextStyle(
          color: dark ? const Color(0xffff9182) : const Color(0xffbc4131),
        ),
      ),
      onTap: () => Navigator.pop(context, 'logout'),
    ),
  ];
});

String _label(ReplicaMode mode) => switch (mode) {
  ReplicaMode.station => 'Station',
  ReplicaMode.white => 'White',
  ReplicaMode.black => 'Black',
};
