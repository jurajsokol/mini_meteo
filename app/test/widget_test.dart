import 'dart:ui' as ui;

import 'package:mini_meteo/views/chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mini_meteo/main.dart';

import 'fake_api.dart';

import 'package:mini_meteo/services/string_store.dart';

import 'package:mini_meteo/views/display.dart';

class MemoryStore implements StringStore {
  String? saved;
  @override
  Future<String?> read() async => saved;
  @override
  Future<void> save(String? value) async {
    saved = value;
  }
}

MiniMeteo testApp(FakeApi api, [StringStore? store, StringStore? replica]) =>
    MiniMeteo(
      dynamicStore: MemoryStore(),
      readPalette: () async => null,
      replicaStore: replica ?? MemoryStore(),
      themeStore: store ?? MemoryStore(),
      session: api,
      stations: api,
    );

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'chart menu switches metric without resetting the history window',
    (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(320, 568));
      final api = FakeApi(restored: true);
      await tester.pumpWidget(testApp(api));
      await tester.pumpAndSettle();
      await tap(tester, find.text('7d'));
      await tap(tester, find.byTooltip('Select reading'));
      await tap(tester, find.text('Rosný bod °C'));
      expect(find.text('Rosný bod °C'), findsOneWidget);
      expect(api.period, 7);
      expect(api.reads, 2);
      await tap(tester, find.text('24h'));
      expect(api.period, 1);
    },
  );

  testWidgets(
    'popup close leaves station unchanged and compact settings scroll',
    (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(720, 300));
      final api = FakeApi(restored: true);
      await tester.pumpWidget(testApp(api));
      await tester.pumpAndSettle();
      await tap(tester, find.bySemanticsLabel('Home'));
      expect(find.bySemanticsLabel('Stations'), findsOneWidget);
      await tap(tester, find.byTooltip('Close'));
      expect(api.station, '12345678');
      await tap(tester, find.byTooltip('Settings'));
      await tester.ensureVisible(find.bySemanticsLabel('Sign out'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
      await tap(tester, find.byTooltip('Close'));
      expect(api.cleared, isFalse);
    },
  );

  testWidgets(
    'dashboard reflows without losing the selected metric or period',
    (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = FakeApi(restored: true);
      await tester.binding.setSurfaceSize(const Size(390, 800));
      await tester.pumpWidget(testApp(api));
      await tester.pumpAndSettle();
      final display = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is DisplayPainter,
      );
      final chart = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is HistoryChart,
      );
      await tap(tester, find.bySemanticsLabel(RegExp('Battery')));
      await tap(tester, find.bySemanticsLabel('7d'));
      for (final size in [
        const Size(390, 800),
        const Size(1100, 620),
        const Size(1440, 810),
        const Size(320, 568),
        const Size(800, 600),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final readings = tester.getRect(display);
        expect(
          readings.size.aspectRatio,
          closeTo(DisplayPainter.readings.size.aspectRatio, .001),
        );
        final plot = tester.getRect(chart);
        if (size.width > size.height) {
          expect(plot.left, greaterThan(readings.right));
        } else {
          expect(plot.top, greaterThan(readings.bottom));
        }
        expect(plot.bottom, lessThanOrEqualTo(size.height));
        expect(
          tester.getBottomLeft(find.bySemanticsLabel("Open-Meteo")).dy,
          lessThanOrEqualTo(size.height),
        );
        expect(
          find.bySemanticsLabel(RegExp('Battery history')),
          findsOneWidget,
        );
        expect(
          (tester.widget<CustomPaint>(chart).painter as HistoryChart).days,
          7,
        );
      }
      expect(api.reads, 2);
    },
  );

  testWidgets(
    'dynamic colors update both themes without repainting the replica',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = FakeApi(restored: true);
      final preference = MemoryStore();
      const palette = (
        light: Color(0xff005950),
        dark: Color(0xff70decc),
        lightContainer: Color(0xffa0fff0),
        darkContainer: Color(0xff00453c),
      );
      MiniMeteo app() => MiniMeteo(
        session: api,
        stations: api,
        themeStore: MemoryStore(),
        replicaStore: MemoryStore(),
        dynamicStore: preference,
        readPalette: () async => palette,
      );
      final display = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is DisplayPainter,
      );
      DisplayPainter painter() =>
          tester.widget<CustomPaint>(display).painter as DisplayPainter;
      final chart = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is HistoryChart,
      );
      Color chartAccent() =>
          (tester.widget<CustomPaint>(chart).painter as HistoryChart).accent;
      Future<List<int>?> pixels() {
        final current = painter();
        return tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          current.paint(ui.Canvas(recorder), const Size.square(200));
          final picture = recorder.endRecording();
          final image = await picture.toImage(200, 200);
          final data = await image.toByteData();
          image.dispose();
          picture.dispose();
          return data!.buffer.asUint8List();
        });
      }

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final original = painter();
      final bytes = await pixels();
      expect(bytes, hasLength(200 * 200 * 4));
      expect(chartAccent(), const Color(0xFFFFC000));
      await tap(tester, find.byTooltip('Settings'));
      await tap(tester, find.bySemanticsLabel(RegExp('Dynamic colors')));
      expect(chartAccent(), palette.dark);
      expect(painter().shouldRepaint(original), isFalse);
      expect(preference.saved, 'true');
      await tap(tester, find.bySemanticsLabel('Dark mode'));
      expect(chartAccent(), palette.light);
      expect(await pixels(), orderedEquals(bytes!));
      expect(api.reads, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(chartAccent(), palette.dark);
      await tap(tester, find.byTooltip('Settings'));
      await tap(tester, find.bySemanticsLabel(RegExp('Dynamic colors')));
      expect(chartAccent(), const Color(0xFFFFC000));
      expect(preference.saved, 'false');
    },
  );

  testWidgets(
    'replica color persists separately and Station restores the reported mode',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = FakeApi(restored: true);
      final appStore = MemoryStore();
      final replicaStore = MemoryStore();
      final display = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is DisplayPainter,
      );
      DisplayPainter painter() =>
          tester.widget<CustomPaint>(display).painter as DisplayPainter;
      await tester.pumpWidget(testApp(api, appStore, replicaStore));
      await tester.pumpAndSettle();
      final original = painter();
      expect(original.dark, isTrue);
      await tap(tester, find.byTooltip('Settings'));
      expect(find.bySemanticsLabel(RegExp('Dynamic colors')), findsNothing);
      await tap(tester, find.text('Replica display'));
      await tap(tester, find.text('White').last);
      expect(painter().paper, const Color(0xfffffaf1));
      expect(painter().shouldRepaint(original), isTrue);
      expect(painter().sample.dark, isTrue);
      expect(appStore.saved, isNull);
      expect(api.reads, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(testApp(api, appStore, replicaStore));
      await tester.pumpAndSettle();
      expect(painter().dark, isFalse);
      await tap(tester, find.byTooltip('Settings'));
      await tap(tester, find.text('Replica display'));
      await tap(tester, find.text('Black').last);
      expect(painter().paper, Colors.black);
      expect(replicaStore.saved, 'black');
      await tap(tester, find.text('Replica display'));
      await tap(tester, find.text('White').last);
      await tap(tester, find.text('Replica display'));
      await tap(tester, find.text('Station').last);
      expect(painter().dark, isTrue);
      expect(replicaStore.saved, 'station');
    },
  );

  testWidgets(
    'theme switches immediately, survives restart and leaves station unchanged',
    (tester) async {
      final api = FakeApi(restored: true);
      final store = MemoryStore();
      Brightness brightness() =>
          Theme.of(tester.element(find.bySemanticsLabel('Home'))).brightness;
      await tester.pumpWidget(testApp(api, store));
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.dark);
      await tap(tester, find.byTooltip('Settings'));
      final sheet = tester.widget<Material>(
        find
            .ancestor(
              of: find.text('Replica display'),
              matching: find.byType(Material),
            )
            .first,
      );
      final theme = Theme.of(tester.element(find.text('Replica display')));
      expect(
        sheet.color!.computeLuminance(),
        greaterThan(theme.scaffoldBackgroundColor.computeLuminance()),
      );
      expect(
        (sheet.shape as RoundedRectangleBorder).side.style,
        BorderStyle.solid,
      );
      expect(
        theme.popupMenuTheme.color!.computeLuminance(),
        greaterThan(sheet.color!.computeLuminance()),
      );
      await tap(tester, find.bySemanticsLabel('Dark mode'));
      expect(
        tester
                .getSemantics(find.bySemanticsLabel('Dark mode'))
                .getSemanticsData()
                .flagsCollection
                .isToggled ==
            ui.Tristate.isTrue,
        isFalse,
      );
      expect(brightness(), Brightness.light);
      expect(store.saved, 'light');
      expect(api.reads, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(testApp(api, store));
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.light);
      final display = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is DisplayPainter,
      );
      expect(
        (tester.widget<CustomPaint>(display).painter as DisplayPainter).dark,
        isTrue,
      );
      await tap(tester, find.byTooltip('Settings'));
      await tap(tester, find.bySemanticsLabel('Dark mode'));
      expect(brightness(), Brightness.dark);
      expect(store.saved, 'dark');
    },
  );

  testWidgets('login theme button preserves entered email', (tester) async {
    await tester.pumpWidget(testApp(FakeApi()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'test@example.org');
    await tap(tester, find.byTooltip('Use light mode'));
    expect(find.text('test@example.org'), findsOneWidget);
    expect(find.byTooltip('Use dark mode'), findsOneWidget);
  });

  testWidgets('refresh retains last display offline and recovers on retry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = FakeApi(restored: true);
    await tester.pumpWidget(testApp(api));
    await tester.pumpAndSettle();
    expect(api.reads, 1);
    api.offline = true;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(api.reads, 2);
    expect(
      find.bySemanticsLabel(RegExp('Temperature history')),
      findsOneWidget,
    );
    api.offline = false;
    await tap(tester, find.textContaining('Tap to retry'));
    expect(api.reads, 3);
    expect(find.byTooltip(RegExp('Synced')), findsOneWidget);
  });
  testWidgets('existing login, chart, history, station switch and sign out', (
    tester,
  ) async {
    final api = FakeApi();
    await tester.pumpWidget(testApp(api));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Continue'));
    expect(api.station, '12345678');
    expect(api.period, 1);
    expect(
      find.bySemanticsLabel(RegExp('Temperature history')),
      findsOneWidget,
    );
    final display = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is DisplayPainter,
    );
    await tester.tapAt(
      tester.getTopLeft(display) +
          tester.getSize(display).bottomRight(Offset.zero).scale(.7, .15),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('Humidity history')), findsOneWidget);
    await tap(tester, find.bySemanticsLabel('7d'));
    expect(api.period, 7);
    await tap(tester, find.bySemanticsLabel('30d'));
    expect(api.period, 30);
    await tap(tester, find.bySemanticsLabel('Home'));
    await tap(tester, find.bySemanticsLabel('Garden'));
    expect(api.station, '87654321');
    await tap(tester, find.byTooltip('Settings'));
    await tap(tester, find.bySemanticsLabel('Sign out'));
    expect(api.cleared, isTrue);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('restores session and allows explicit replacement', (
    tester,
  ) async {
    await tester.pumpWidget(testApp(FakeApi(restored: true)));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Settings'));
    await tap(tester, find.bySemanticsLabel('Pair station'));
    await tap(tester, find.text('Add a new station'));
    await tap(
      tester,
      find.bySemanticsLabel(RegExp('Home.*123456', dotAll: true)),
    );
    await tester.enterText(find.byType(TextField), '012345678a');
    await tap(tester, find.widgetWithText(FilledButton, 'Pair station'));
    expect(find.text('Station linked'), findsOneWidget);
  });

  testWidgets('pairs first station by keyboard and opens dashboard', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(520, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(testApp(FakeApi(empty: true)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'test');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '012345678A');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Station linked'), findsOneWidget);
    await tap(tester, find.text('Open dashboard'));
    expect(find.bySemanticsLabel('Home'), findsOneWidget);
  });
}
