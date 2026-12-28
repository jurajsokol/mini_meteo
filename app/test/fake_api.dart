import 'package:mini_meteo/models/sample.dart';
import 'package:mini_meteo/repositories/station_repository.dart';
import 'package:mini_meteo/services/session_service.dart';

class FakeApi implements SessionService, StationRepository {
  FakeApi({this.restored = false, this.empty = false});
  final bool restored;
  bool empty;
  bool cleared = false;
  String? station;
  int? period;
  int reads = 0;
  bool offline = false;
  @override
  bool get configured => true;
  @override
  bool get persistent => true;
  @override
  Future<bool> restore() async => restored;
  @override
  Future<void> signOut() async {
    cleared = true;
  }

  @override
  Future<Map<String, String>> devices() async =>
      empty ? {} : {'12345678': 'Home', '87654321': 'Garden'};
  @override
  Future<void> signIn(String email, String password) async {}
  @override
  Future<List<Sample>> measurements(
    String device,
    DateTime since, {
    List<Sample> cached = const [],
  }) async {
    reads++;
    if (offline) throw Exception();
    station = device;
    period = DateTime.now().difference(since).inDays;
    return [
      for (int i = 1; i < 4; i++)
        Sample.fromJson({
          'measured_at': DateTime.now()
              .subtract(Duration(minutes: i))
              .toIso8601String(),
          'temperature_c': 21 + i,
          'humidity_pct': 55,
          'interval_minutes': 15,
          'outdoor_c': -2.5,
          'weather_code': 2,
          'is_day': true,
          'dark_mode': device == '12345678',
          'battery_pct': 70,
          'battery_v': 3.94,
          'pressure_change_hpa': -0.2,
        }),
    ];
  }

  @override
  Future<String?> claim(String code, String? id) async {
    if (code != '012345678A' || id != (empty ? null : '12345678')) return null;
    empty = false;
    return '12345678';
  }
}
