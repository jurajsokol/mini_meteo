import '../models/sample.dart';
import '../services/session_service.dart';
import '../services/supabase_client.dart';
import 'station_repository.dart';

class SupabaseStationRepository implements StationRepository {
  const SupabaseStationRepository(this.client);
  final AuthenticatedClient client;
  @override
  Future<Map<String, String>> devices() async {
    final rows = await client.request(
      '/rest/v1/devices?select=id,name&order=created_at',
    ) as List;
    return {for (final row in rows) row['id'] as String: row['name'] as String};
  }

  @override
  Future<String?> claim(String code, String? id) async {
    final result = await client.request('/rest/v1/rpc/meteo_claim', {
      'p_code': code,
      'p_device': id,
    });
    if (result is! String || (id != null && id != result)) return null;
    return result;
  }

  String _query(String device) =>
      '/rest/v1/measurements?device_id=eq.${Uri.encodeComponent(device)}&order=measured_at.desc';

  Future<Sample?> latest(String device) async {
    final rows = await client.request('${_query(device)}&limit=1') as List;
    return rows.isEmpty ? null : Sample.fromJson(rows.first as Json);
  }

  @override
  Future<List<Sample>> measurements(
    String device,
    DateTime since, {
    List<Sample> cached = const [],
  }) async {
    final generation = client.generation;
    final base = _query(device);
    final sample = await latest(device);
    if (sample == null) return [];
    final samples = [sample];
    if (cached.isNotEmpty &&
        cached.first.measuredAt == samples.first.measuredAt) {
      return cached;
    }
    // Seek by the unique station timestamp so new uploads cannot shift pages.
    while (samples.last.measuredAt.isAfter(since)) {
      if (generation != client.generation) throw SessionExpired();
      final before = Uri.encodeComponent(
        samples.last.measuredAt.toUtc().toIso8601String(),
      );
      final page = await client.request(
        '$base&measured_at=gte.${since.toUtc().toIso8601String()}&measured_at=lt.$before&limit=1000',
      ) as List;
      if (page.isEmpty) break;
      samples.addAll(page.cast<Json>().map(Sample.fromJson));
    }
    return samples;
  }
}
