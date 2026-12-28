import '../models/sample.dart';

typedef Stations = Map<String, String>;

abstract interface class StationRepository {
  Future<Stations> devices();

  /// Returns the linked station ID, or null when the code was rejected.
  Future<String?> claim(String code, String? id);
  Future<List<Sample>> measurements(
    String device,
    DateTime since, {
    List<Sample> cached = const [],
  });
}
