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
      Color line() =>
          (tester.widget<CustomPaint>(chart).painter as HistoryChart)
              .colors
              .primary;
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
      expect(line(), const Color(0xFFFFCD35));
      await tap(tester, find.byTooltip('Settings'));
      await tap(tester, find.text('Dynamic colors'));
      expect(line(), palette.dark);
      expect(painter().shouldRepaint(original), isFalse);
      expect(preference.saved, 'true');
      await tap(tester, find.text('Dark mode'));
      expect(line(), palette.light);
      expect(await pixels(), orderedEquals(bytes!));
      expect(api.reads, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(line(), palette.dark);
      await tap(tester, find.byTooltip('Settings'));
      await tap(tester, find.text('Dynamic colors'));
      expect(line(), const Color(0xFFFFCD35));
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
      expect(find.text('Dynamic colors'), findsNothing);
      await tap(tester, find.text('White'));
      expect(painter().paper, Colors.white);
      expect(painter().shouldRepaint(original), isTrue);
      expect(painter().sample.dark, isTrue);
      expect(appStore.saved, isNull);
      expect(api.reads, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(testApp(api, appStore, replicaStore));
      await tester.pumpAndSettle();
      expect(painter().dark, isFalse);
      await tap(tester, find.byTooltip('Settings'));
      await tap(tester, find.text('Black'));
      expect(painter().paper, Colors.black);
      await tap(tester, find.text('White'));
      await tap(tester, find.text('Station'));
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
          Theme.of(tester.element(find.text('Home'))).brightness;
      await tester.pumpWidget(testApp(api, store));
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.dark);
      await tap(tester, find.byTooltip('Settings'));
      await tap(tester, find.text('Dark mode'));
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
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
      await tap(tester, find.text('Dark mode'));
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
    expect(find.text('Temperature'), findsOneWidget);
    api.offline = false;
    await tap(tester, find.textContaining('Tap to retry'));
    expect(api.reads, 3);
    expect(find.textContaining('Synced'), findsOneWidget);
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
    expect(find.text('Temperature'), findsOneWidget);
    final display = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is DisplayPainter,
    );
    await tester.tapAt(
      tester.getTopLeft(display) +
          tester.getSize(display).bottomRight(Offset.zero).scale(.7, .25),
    );
    await tester.pumpAndSettle();
    expect(find.text('Humidity'), findsOneWidget);
    await tap(tester, find.text('View history'));
    expect(api.period, 7);
    await tap(tester, find.text('30 days'));
    expect(api.period, 30);
    await tap(tester, find.text('Home'));
    await tap(tester, find.text('Garden'));
    expect(api.station, '87654321');
    await tap(tester, find.byTooltip('Settings'));
    await tap(tester, find.text('Sign out'));
    expect(api.cleared, isTrue);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('restores session and allows explicit replacement', (
    tester,
  ) async {
    await tester.pumpWidget(testApp(FakeApi(restored: true)));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Settings'));
    await tap(tester, find.text('Pair station'));
    await tap(tester, find.text('Add a new station'));
    await tap(tester, find.text('Home · 123456').last);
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
    expect(find.text('Home'), findsOneWidget);
  });
}
