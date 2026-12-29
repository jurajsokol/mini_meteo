import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../view_models/theme_view_model.dart';
import 'appearance_settings.dart';
import 'station_sheet.dart';
import 'chart.dart';
import 'display.dart';
import 'pixels.dart';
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
    final choice = settings
        ? await showSettings(
            context,
            widget.theme,
            persistent: widget.persistent,
          )
        : await chooseStation(
            context,
            widget.theme,
            widget.devices,
            widget.station,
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

  Widget replica(double width) {
    const area = DisplayPainter.readings;
    final scale = width / area.width;
    Widget target(Metric item, int x, int y, int w, int h) => Positioned(
      left: (x - area.left) * scale,
      top: (y - area.top) * scale,
      width: w * scale,
      height: h * scale,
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
    return SizedBox(
      width: width,
      height: area.height * scale,
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: DisplayPainter(
                  model.samples.first,
                  readingsOnly: true,
                  darkOverride: widget.theme.replica.darkOverride,
                ),
              ),
            ),
          ),
          target(Metric.temperature, 8, 28, 98, 54),
          target(Metric.outdoor, 8, 82, 98, 56),
          target(Metric.probability, 8, 138, 98, 15),
          target(Metric.precipitation, 8, 153, 98, 15),
          target(Metric.low, 8, 168, 48, 13),
          target(Metric.high, 56, 168, 50, 13),
          target(Metric.humidity, 106, 28, 86, 38),
          target(Metric.dew, 106, 66, 86, 40),
          target(Metric.pressure, 106, 106, 86, 40),
          target(Metric.trend, 106, 146, 86, 35),
        ],
      ),
    );
  }

  ColorScheme get colors => Theme.of(context).colorScheme;
  TextStyle label(double size, {bool muted = false}) => TextStyle(
    fontSize: size,
    fontWeight: FontWeight.w500,
    color: muted ? colors.onSurfaceVariant : colors.onSurface,
  );

  Widget status(double p, {bool wide = false}) {
    final sample = model.samples.firstOrNull;
    final battery = sample?[Metric.battery];
    final voltage = sample?[Metric.voltage];
    final low = battery != null && battery < 20;
    final outline = low ? colors.error : colors.onSurface;
    final style = label(p * 8, muted: true);
    Widget power(Metric metric, Widget child) => Flexible(
      flex: 3,
      child: Semantics(
        button: true,
        label: metric.title,
        child: InkWell(
          onTap: () => model.selectMetric(metric),
          child: Center(
            child: FittedBox(fit: BoxFit.scaleDown, child: child),
          ),
        ),
      ),
    );
    return DefaultTextStyle.merge(
      style: style,
      maxLines: 1,
      child: Row(
        children: [
          Expanded(
            flex: wide ? 4 : 9,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: model.sync,
                child: InkWell(
                  onTap: model.refresh,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        model.failed ? Icons.sync_problem : Icons.refresh,
                        size: p * 11,
                        color: model.failed ? colors.error : style.color,
                      ),
                      SizedBox(width: 2 * p),
                      Flexible(
                        child: Text(
                          sample == null || model.failed
                              ? model.sync
                              : '${sample.intervalMinutes}m',
                          overflow: TextOverflow.ellipsis,
                          style: model.failed
                              ? TextStyle(color: colors.error)
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (sample != null && !model.failed) ...[
            power(
              Metric.voltage,
              Text('${voltage?.toStringAsFixed(2) ?? "--"} V'),
            ),
            SizedBox(width: 2 * p),
            power(
              Metric.battery,
              Row(
                children: [
                  Text(
                    '${battery?.round() ?? "--"}%',
                    style: low ? TextStyle(color: outline) : null,
                  ),
                  SizedBox(width: 3 * p),
                  Container(
                    width: p * 13,
                    height: p * 7,
                    padding: EdgeInsets.all(.8 * p),
                    decoration: BoxDecoration(
                      border: Border.all(width: .7 * p, color: outline),
                      borderRadius: BorderRadius.circular(p),
                    ),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: ((battery ?? 0) / 100).clamp(0, 1),
                      child: ColoredBox(color: low ? red : yellow),
                    ),
                  ),
                  Container(width: p, height: 3 * p, color: outline),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget header(double p, bool wide, double bar) {
    final name = widget.devices[widget.station]!;
    final location = model.samples.firstOrNull?.location;
    return Column(
      children: [
        SizedBox(
          height: bar,
          child: Row(
            children: [
              Image.asset(
                'assets/mini_meteo.png',
                width: 15 * p,
                filterQuality: FilterQuality.none,
              ),
              SizedBox(width: 4 * p),
              PixelText('Mini Meteo', p, colors.onSurface),
              SizedBox(width: wide ? 12 * p : 6 * p),
              Expanded(
                child: Tooltip(
                  message: location == null || location == name
                      ? name
                      : '$name · $location',
                  child: InkWell(
                    onTap: () => menu(false),
                    child: Row(
                      children: [
                        Icon(Icons.location_on, color: red, size: p * 10),
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: label(p * 9),
                          ),
                        ),
                        Icon(
                          Icons.expand_more,
                          size: 10 * p,
                          color: colors.onSurface,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (wide) ...[
                SizedBox(width: p * 112, child: status(p, wide: true)),
                SizedBox(width: p * 7),
              ],
              IconButton(
                tooltip: 'Settings',
                padding: EdgeInsets.zero,
                constraints: BoxConstraints.tightFor(
                  width: math.max(44, p * 14),
                  height: bar,
                ),
                icon: Icon(
                  Icons.settings_outlined,
                  size: p * 12,
                  color: colors.onSurface,
                ),
                onPressed: () => menu(true),
              ),
            ],
          ),
        ),
        if (!wide) SizedBox(height: bar, child: status(p)),
        const Divider(height: 1),
      ],
    );
  }

  Widget periodButton(int days, double p) {
    final active = model.days == days;
    final radius = BorderRadius.circular(4 * p);
    return Semantics(
      selected: active,
      button: true,
      child: InkWell(
        onTap: active ? null : () => model.selectPeriod(days),
        borderRadius: radius,
        child: SizedBox(
          width: math.max(44, 26 * p),
          child: Center(
            child: Container(
              padding: EdgeInsets.symmetric(
                vertical: p * 1.6,
                horizontal: p * 4,
              ),
              decoration: BoxDecoration(
                color: active ? colors.primaryContainer : null,
                borderRadius: radius,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  days == 1 ? '24h' : '${days}d',
                  style: label(p * 8).copyWith(
                    color: active
                        ? colors.onPrimaryContainer
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget history(double p, double bar) {
    final metric = model.metric;
    final current = model.samples.first[metric];
    return Column(
      children: [
        SizedBox(
          height: bar,
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  label: '${metric.title} history',
                  value: current == null ? '--' : metric.format(current),
                  child: PopupMenuButton<Metric>(
                    tooltip: 'Select reading',
                    initialValue: metric,
                    onSelected: model.selectMetric,
                    itemBuilder: (_) => [
                      for (final item in Metric.values)
                        PopupMenuItem(
                          value: item,
                          child: Text(item.chartTitle),
                        ),
                    ],
                    child: Row(
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: ExcludeSemantics(
                              child: Text(
                                metric.chartTitle,
                                style: label(10 * p)
                                    .copyWith(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: p * 2),
                        Icon(
                          Icons.expand_more,
                          size: p * 11,
                          color: colors.onSurface,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              for (final days in [1, 7, 30]) periodButton(days, p),
            ],
          ),
        ),
        SizedBox(
          height: 2,
          child: model.loading ? const LinearProgressIndicator() : null,
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 4 * p),
            child: CustomPaint(
              size: Size.infinite,
              painter: HistoryChart(
                model.samples,
                metric,
                model.days,
                model.end,
                p,
                colors.onSurface,
                widget.theme.dynamicColors ? colors.primary : yellow,
                colors.onSurfaceVariant,
                Theme.of(context).textTheme.bodyMedium?.fontFamily,
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([model, widget.theme]),
    builder: (context, _) => Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) {
            final wide =
                bounds.maxWidth >= 740 &&
                bounds.maxWidth >= bounds.maxHeight * 1.12;
            final width = math.min(
              bounds.maxWidth * (wide ? .95 : .91),
              wide ? math.max(700.0, bounds.maxHeight * 1.92) : 600.0,
            );
            final p = width / (wide ? 322 : 176);
            final bar = math.max(44.0, p * 22);
            // Keep the station's bitmap pixels square at every window size.
            final stationWidth = wide ? width * .435 : width;
            final stationHeight =
                stationWidth / DisplayPainter.readings.size.aspectRatio;
            final gap = p * (wide ? 7 : 6);
            final available =
                bounds.maxHeight - bar * (wide ? 1 : 2) - p * 19 - 2;
            final sample = model.samples.firstOrNull;
            return RefreshIndicator(
              onRefresh: model.refresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: Center(
                  child: SizedBox(
                    width: width,
                    child: Column(
                      children: [
                        header(p, wide, bar),
                        if (sample == null)
                          SizedBox(
                            height: available.clamp(160, 600),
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
                          if (wide)
                            SizedBox(
                              height: math.max(
                                stationHeight + 2 * gap,
                                available,
                              ),
                              child: Row(
                                children: [
                                  replica(stationWidth),
                                  Padding(
                                    padding: EdgeInsets.all(gap),
                                    child: const VerticalDivider(width: 1),
                                  ),
                                  Expanded(
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(
                                        vertical: gap * .6,
                                      ),
                                      child: history(p, bar),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else ...[
                            SizedBox(height: gap),
                            replica(stationWidth),
                            SizedBox(height: gap),
                            const Divider(height: 1),
                            SizedBox(
                              height: math.max(
                                bar + 70 * p,
                                available - stationHeight - 2 * gap - 1,
                              ),
                              child: history(p, bar),
                            ),
                          ],
                          const Divider(height: 1),
                          SizedBox(
                            height: p * 19,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      'pred ${forecastAgeLabel(sample)}',
                                      style: label(p * 7.5, muted: true)
                                          .copyWith(
                                            color:
                                                (sample.forecastAge ?? 0) >= 60
                                                ? red
                                                : null,
                                          ),
                                    ),
                                  ),
                                ),
                                SizedBox(width: p * 3),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      'Open-Meteo',
                                      style: label(p * 7.5, muted: true),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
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

extension on Metric {
  String get chartTitle => switch (this) {
    Metric.temperature => 'Vnútri °C',
    Metric.outdoor => 'Vonku °C',
    Metric.humidity => 'Vlhkosť %',
    Metric.dew => 'Rosný bod °C',
    Metric.pressure => 'Tlak hPa',
    Metric.trend => 'Trend hPa',
    Metric.voltage => 'Napätie V',
    Metric.battery => 'Batéria %',
    Metric.probability => 'Zrážky %',
    Metric.precipitation => 'Zrážky mm',
    Metric.low => 'Min °C',
    Metric.high => 'Max °C',
  };
}
