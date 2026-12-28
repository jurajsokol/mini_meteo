import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mini_meteo/models/sample.dart';
import 'package:mini_meteo/view_models/session_view_model.dart';
import 'package:mini_meteo/view_models/dashboard_view_model.dart';

import 'fake_api.dart';

class DelayedStations extends FakeApi {
  final requests = <String, Completer<List<Sample>>>{};

  @override
  Future<List<Sample>> measurements(
    String device,
    DateTime since, {
    List<Sample> cached = const [],
  }) {
    final response = Completer<List<Sample>>();
    requests[device] = response;
    return response.future;
  }
}

void main() {
  test('cancelling replacement retains the active station', () async {
    final api = FakeApi(restored: true);
    final session = SessionViewModel(api, api);
    addTearDown(session.dispose);
    await session.restore();
    session.switchStation('87654321');
    session.startPairing();
    session.selectReplacement('12345678');
    await session.pair('invalid');
    expect(session.error, isNotNull);
    session.cancelPairing();
    expect(session.screen, SessionScreen.dashboard);
    expect(session.station, '87654321');
    expect(session.error, isNull);
    session.startPairing();
    expect(session.replacement, isEmpty);
  });

  test(
    'switching during refresh discards results for the previous station',
    () async {
      final api = DelayedStations();
      final now = DateTime.utc(2025, 1, 1);
      final dashboard = DashboardViewModel(
        api,
        'first',
        onExpired: () => fail('unexpected expiry'),
        clock: () => now,
      );
      addTearDown(dashboard.dispose);
      Sample reading(int value) => Sample.fromJson({
        'measured_at': now
            .subtract(const Duration(minutes: 12))
            .toIso8601String(),
        'interval_minutes': 15,
        'temperature_c': value,
      });
      final first = dashboard.refresh();
      dashboard.switchStation('second');
      api.requests['first']!.complete([reading(1)]);
      await first;
      expect(dashboard.samples, isEmpty);
      api.requests['second']!.complete([reading(2)]);
      await Future<void>.delayed(Duration.zero);
      expect(dashboard.samples.single[Metric.temperature], 2);
      expect(dashboard.sync, 'Synced 12 min ago');
    },
  );
}
