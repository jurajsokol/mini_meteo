import 'package:flutter_test/flutter_test.dart';
import 'package:mini_meteo/repositories/supabase_station_repository.dart';
import 'package:mini_meteo/services/supabase_client.dart';

class FakeClient implements AuthenticatedClient {
  @override
  int generation = 0;
  final paths = <Uri>[];
  final responses = <Object?>[];
  @override
  Future<dynamic> request(String path, [Json? body]) async {
    paths.add(Uri.parse(path));
    return responses.removeAt(0);
  }
}

void main() {
  test(
    'history pages use the last timestamp and reuse unchanged readings',
    () async {
      final client = FakeClient();
      final repository = SupabaseStationRepository(client);
      final start = DateTime.utc(2025, 1, 1);
      Json row(int hour) => {
        'measured_at': start.add(Duration(hours: hour)).toIso8601String(),
        'interval_minutes': 15,
        'humidity_pct': hour,
      };
      client.responses.addAll([
        [row(5)],
        [row(4), row(3)],
        [row(2)],
        [],
        [row(5)],
      ]);
      final rows = await repository.measurements('example', start);
      expect(rows.map((s) => s.measuredAt.hour), [5, 4, 3, 2]);
      expect(client.paths[2].queryParametersAll['measured_at'], [
        'gte.${start.toIso8601String()}',
        'lt.${row(3)["measured_at"]}',
      ]);
      expect(
        await repository.measurements('example', start, cached: rows),
        same(rows),
      );
      expect(client.paths.length, 5);
    },
  );
}
