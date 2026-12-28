import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/sample.dart';
import '../services/session_service.dart';
import '../repositories/station_repository.dart';

class DashboardViewModel extends ChangeNotifier {
  DashboardViewModel(
    this._stations,
    this._station, {
    required this.onExpired,
    this.onSample,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now {
    _end = _now();
  }
  final StationRepository _stations;
  final VoidCallback onExpired;
  final void Function(String, Sample?)? onSample;
  final DateTime Function() _now;
  String _station;
  Timer? _timer;
  bool _disposed = false;
  List<Sample> _samples = const [];
  List<Sample> get samples => _samples;
  late DateTime _end;
  DateTime get end => _end;
  Metric _metric = Metric.temperature;
  Metric get metric => _metric;
  int _days = 1, _loadedDays = 0;
  int get days => _days;
  bool get history => days != 1;
  bool _loading = false, _failed = false;
  bool get loading => _loading;
  bool get failed => _failed;

  void start() {
    _timer ??= Timer.periodic(
      const Duration(minutes: 1),
      (_) => refresh(automatic: true),
    );
    refresh();
  }

  void switchStation(String id) {
    if (id == _station) return;
    _station = id;
    _samples = const [];
    _loadedDays = 0;
    refresh();
  }

  void selectMetric(Metric item) {
    _metric = item;
    notifyListeners();
  }

  void selectPeriod(int value) {
    _days = value;
    if (loading) notifyListeners();
    refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  Future<void> refresh({bool automatic = false}) async {
    if (loading || _disposed) return;
    final id = _station, period = days, now = _now();

    _loading = true;
    _failed = false;
    notifyListeners();
    try {
      final rows = await _stations.measurements(
        id,
        now.subtract(Duration(days: period)),
        cached: automatic && _loadedDays == period ? samples : const [],
      );
      if (!_disposed && id == _station && period == days) {
        _loadedDays = period;
        _samples = List.unmodifiable(rows);
        onSample?.call(id, rows.firstOrNull);
        _end = _now();
      }
    } on SessionExpired {
      if (!_disposed) onExpired();
      return;
    } catch (_) {
      _failed = true;
    } finally {
      if (!_disposed) {
        _loading = false;
        notifyListeners();
        if (id != _station || period != days) refresh();
      }
    }
  }

  String get sync {
    if (failed) return 'Refresh failed · Tap to retry';
    if (samples.isEmpty) {
      return loading ? 'Syncing…' : 'Waiting for first upload';
    }
    final row = samples.first;
    final age = _now().difference(row.receivedAt);
    return age.inMinutes < 1
        ? 'Synced just now'
        : age.inHours < 1
        ? 'Synced ${age.inMinutes} min ago'
        : age.inDays < 1
        ? 'Synced ${age.inHours} h ago'
        : 'Synced ${age.inDays} d ago';
  }
}
