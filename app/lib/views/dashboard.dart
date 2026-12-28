import '../view_models/theme_view_model.dart';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'appearance_settings.dart';
import 'chart.dart';
import 'display.dart';
import '../models/sample.dart';
import '../view_models/dashboard_view_model.dart';

class Dashboard extends StatefulWidget {
  const Dashboard({
    super.key,
    required this.theme,
    required this.createModel,
    required this.persistent,
    required this.devices,
    required this.station,
    required this.onSwitch,
    required this.onPair,
    required this.onSignOut,
  });
  final DashboardViewModel Function() createModel;
  final bool persistent;
  final Map<String, String> devices;
  final String station;
  final ValueChanged<String> onSwitch;
  final VoidCallback onPair, onSignOut;
  final ThemeViewModel theme;
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  late final DashboardViewModel model;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    model = widget.createModel()..start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) model.refresh();
  }

  @override
  void didUpdateWidget(Dashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.station != oldWidget.station) {
      model.switchStation(widget.station);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    model.dispose();
    super.dispose();
  }

  Future<void> menu(bool settings) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (settings) ...[
                AppearanceSettings(model: widget.theme),
                if (!widget.persistent)
                  const ListTile(
                    title: Text(
                      'Secure storage unavailable. Sign in again after closing the app.',
                    ),
                  ),
                ListTile(
                  leading: Icon(
                    Icons.add_circle_outline,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: const Text('Pair station'),
                  onTap: () => Navigator.pop(context, 'pair'),
                ),
                ListTile(
                  leading: Icon(
                    Icons.logout,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  title: const Text('Sign out'),
                  onTap: () => Navigator.pop(context, 'logout'),
                ),
              ] else
                for (final entry in widget.devices.entries)
                  ListTile(
                    title: Text(entry.value),
                    selected: entry.key == widget.station,
                    trailing: entry.key == widget.station
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => Navigator.pop(context, entry.key),
                  ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (!settings) {
      widget.onSwitch(choice);
    } else if (choice == 'pair') {
      widget.onPair();
    } else {
      widget.onSignOut();
    }
  }

  Widget replica(double side) {
    Widget target(Metric item, int x, int y, int w, int h) => Positioned(
      left: x * side / 200,
      top: y * side / 200,
      width: w * side / 200,
      height: h * side / 200,
      child: Semantics(
        button: true,
        label: item.title,
        value: '${model.samples.first[item] ?? "--"}${item.unit}',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => model.selectMetric(item),
        ),
      ),
    );
    return SizedBox.square(
      dimension: side,
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: ListenableBuilder(
                listenable: widget.theme,
                builder: (context, _) => CustomPaint(
                  painter: DisplayPainter(
                    model.samples.first,
                    darkOverride: widget.theme.replica.darkOverride,
                  ),
                ),
              ),
            ),
          ),
          target(Metric.voltage, 90, 0, 45, 24),
          target(Metric.battery, 135, 0, 65, 24),
          target(Metric.temperature, 0, 24, 106, 58),
          target(Metric.outdoor, 0, 82, 106, 56),
          target(Metric.probability, 0, 138, 106, 15),
          target(Metric.precipitation, 0, 153, 106, 15),
          target(Metric.low, 0, 168, 53, 18),
          target(Metric.high, 53, 168, 53, 18),
          target(Metric.humidity, 106, 24, 94, 42),
          target(Metric.dew, 106, 66, 94, 40),
          target(Metric.pressure, 106, 106, 94, 40),
          target(Metric.trend, 106, 146, 94, 40),
        ],
      ),
    );
  }

  ColorScheme get colors => Theme.of(context).colorScheme;

  Widget _header() => Padding(
    padding: const EdgeInsets.only(left: 8),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  foregroundColor: colors.onSurface,
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => menu(false),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        widget.devices[widget.station]!,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 23,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down,
                      size: 24,
                      color: colors.primary,
                    ),
                  ],
                ),
              ),
              InkWell(
                onTap: model.refresh,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(
                        model.failed
                            ? Icons.sync_problem_outlined
                            : Icons.sync_rounded,
                        size: 16,
                        color: model.failed ? colors.error : colors.primary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          model.sync,
                          style: TextStyle(
                            fontSize: 13,
                            color: model.failed
                                ? colors.error
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        IconButton.filledTonal(
          style: IconButton.styleFrom(
            backgroundColor: colors.surfaceContainerHigh,
            foregroundColor: colors.onSurface,
          ),
          tooltip: 'Settings',
          icon: const Icon(Icons.settings_outlined, size: 26),
          onPressed: () => menu(true),
        ),
      ],
    ),
  );

  Widget _history(double side, BoxConstraints bounds) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    model.metric.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 19,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    model.days == 1
                        ? 'Last 24 hours'
                        : 'Last ${model.days} days',
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (model.samples.first[model.metric] case final value?)
              Container(
                margin: const EdgeInsets.only(left: 8),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Text(
                  model.metric.format(value),
                  style: TextStyle(
                    color: colors.onPrimaryContainer,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (model.history)
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 1, label: Text('24 h')),
            ButtonSegment(value: 7, label: Text('7 days')),
            ButtonSegment(value: 30, label: Text('30 days')),
          ],
          selected: {model.days},
          onSelectionChanged: (v) => model.selectPeriod(v.first),
        ),
      if (model.history && model.loading) const LinearProgressIndicator(),
      Padding(
        padding: const EdgeInsets.all(8),
        child: CustomPaint(
          size: Size(side - 16, (bounds.maxHeight * 0.17).clamp(118.0, 180.0)),
          painter: HistoryChart(
            model.samples,
            model.metric,
            model.days,
            model.end,
            colors,
            Theme.of(context).textTheme.bodySmall?.fontFamily,
          ),
        ),
      ),
      const SizedBox(height: 6),
      FilledButton.tonal(
        style: FilledButton.styleFrom(
          backgroundColor: colors.surfaceContainerHigh,
          foregroundColor: colors.primary,
        ),
        onPressed: () => model.selectPeriod(model.history ? 1 : 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                model.history ? 'Back to 24 hours' : 'View history',
                style: const TextStyle(fontSize: 15),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(width: 6),
            Icon(model.history ? Icons.arrow_back : Icons.arrow_forward),
          ],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) {
            final side = math.min(
              bounds.maxWidth - 24,
              (bounds.maxHeight * 0.52).clamp(300.0, 480.0),
            );
            return RefreshIndicator(
              onRefresh: model.refresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: SizedBox(
                    width: side,
                    child: Column(
                      children: [
                        _header(),
                        const SizedBox(height: 18),
                        if (model.samples.isEmpty)
                          SizedBox(
                            height: side,
                            child: Center(
                              child: model.loading
                                  ? const CircularProgressIndicator()
                                  : TextButton(
                                      onPressed: model.refresh,
                                      child: const Text('Refresh'),
                                    ),
                            ),
                          )
                        else ...[
                          replica(side),
                          const SizedBox(height: 22),
                          _history(side, bounds),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}
