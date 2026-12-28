import 'package:material_ui/material_ui.dart';

import '../view_models/theme_view_model.dart';

class AppearanceSettings extends StatelessWidget {
  const AppearanceSettings({super.key, required this.model});
  final ThemeViewModel model;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 16),
              child: Text(
                'Settings',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Material(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(22),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  SwitchListTile(
                    secondary: Icon(
                      model.dark
                          ? Icons.dark_mode_outlined
                          : Icons.light_mode_outlined,
                      color: colors.primary,
                    ),
                    title: const Text('Dark mode'),
                    value: model.dark,
                    onChanged: model.setDark,
                  ),
                  if (model.supportsDynamicColors)
                    SwitchListTile(
                      secondary: Icon(
                        Icons.palette_outlined,
                        color: colors.primary,
                      ),
                      title: const Text('Dynamic colors'),
                      subtitle: const Text('Use the Android color palette'),
                      value: model.dynamicColors,
                      onChanged: model.setDynamicColors,
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
              child: Text(
                'Replica display',
                style: theme.textTheme.titleMedium,
              ),
            ),
            SegmentedButton<ReplicaMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: ReplicaMode.station,
                  label: Text('Station'),
                  tooltip: 'Follow the station display',
                ),
                ButtonSegment(value: ReplicaMode.white, label: Text('White')),
                ButtonSegment(value: ReplicaMode.black, label: Text('Black')),
              ],
              selected: {model.replica},
              onSelectionChanged: (selection) =>
                  model.setReplica(selection.single),
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
          ],
        ),
      ),
    );
  }
}
