import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mini_meteo/models/sample.dart';
import 'package:mini_meteo/services/home_widget.dart';
import 'package:mini_meteo/view_models/session_view_model.dart';

import 'fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/widget');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'current') return {'id': '87654321', 'name': 'Garden'};
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'widget station restored on startup, switched and cleared on logout',
    () async {
      final api = FakeApi(restored: true);
      final widget = HomeWidget(channel: channel);
      final session = SessionViewModel(api, api, homeWidget: widget);
      addTearDown(session.dispose);
      await session.restore();
      expect(session.station, '87654321');
      expect(calls.map((c) => c.method), ['ready', 'current']);
      session.switchStation('12345678');
      expect(calls.last.arguments, {'id': '12345678', 'name': 'Home'});
      await session.signOut();
      expect(calls.last.method, 'clear');
    },
  );

  test('widget sends a PNG and timestamp without credentials and drops stale renders', () async {
    final widget = HomeWidget(channel: channel);
    await widget.current();
    final sample = Sample.fromJson({
      'measured_at': '2025-01-01T10:00:00Z',
      'interval_minutes': 15,
      'dark_mode': true,
      'temperature_c': 23.4,
      'outdoor_c': 5.2,
      'humidity_pct': 52,
      'location_label': 'Demo',
      'battery_v': 3.97,
      'battery_pct': 75,
      'dew_point_c': 13.7,
      'pressure_hpa': 1002,
      'low_c': 2.8,
      'high_c': 7.3,
      'forecast_age_minutes': 10,
      'precipitation_mm': 0.1,
      'precipitation_pct': 15,
      'is_day': true,
      'weather_code': 2,
      'pressure_change_hpa': -0.1,
    });
    widget.setReplica(false);
    await widget.update('87654321', sample);
    final row = calls.last.arguments as Map;
    expect(
      row.keys,
      unorderedEquals(['name', 'id', 'time', 'summary', 'png', 'dark']),
    );
    expect(row['dark'], false);
    expect(row['time'], sample.measuredAt.millisecondsSinceEpoch);
    final bytes = base64Decode(row['png']);
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    expect(image.width, 400);
    expect(image.height, 400);
    image.dispose();
    codec.dispose();
    if (const bool.fromEnvironment('WRITE_WIDGET_PREVIEW')) {
      File('android/app/src/main/res/drawable/meteo_preview.png')
          .writeAsBytesSync(bytes);
    }
    widget.setReplica(true);
    await widget.select(null);
    await widget.update('87654321', sample);
    expect(calls.last.method, 'clear');
  });
}
