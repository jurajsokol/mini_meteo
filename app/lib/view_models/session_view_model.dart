import 'package:flutter/foundation.dart';

import '../services/session_service.dart';
import '../services/home_widget.dart';
import '../repositories/station_repository.dart';

enum SessionScreen { restoring, login, pairing, linked, dashboard }

class SessionViewModel extends ChangeNotifier {
  SessionViewModel(this._session, this._stations, {this.homeWidget});
  final HomeWidget? homeWidget;
  final SessionService _session;
  final StationRepository _stations;

  SessionScreen _screen = SessionScreen.restoring;
  SessionScreen get screen => _screen;
  Stations _devices = const {};
  Stations get devices => _devices;
  String? _current;
  String get station => _current!;
  String _replacement = '';
  String get replacement => _replacement;
  String? _error;
  String? get error => _error;
  bool _busy = false;
  bool get busy => _busy;
  bool get configured => _session.configured;
  bool get persistent => _session.persistent;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> _run(AsyncCallback action, String failure) async {
    if (_busy || _disposed) return;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await action();
    } on SessionExpired {
      await _clear();
      _error = 'Please check your credentials and sign in.';
    } catch (_) {
      if (_screen == SessionScreen.restoring) _screen = SessionScreen.login;
      _error = failure;
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> restore() => _run(() async {
    final saved = await homeWidget?.current(waitForWorker: true);
    if (await _session.restore()) {
      _current = saved?.id;
      await _loadStations();
    } else {
      _screen = SessionScreen.login;
    }
  }, 'Could not restore your session. Check your connection and sign in.');

  Future<void> signIn(String email, String password) => _run(() async {
    await _session.signIn(email.trim(), password);
    await _loadStations();
  }, 'Could not sign in. Check your credentials and internet connection.');

  Future<void> _loadStations() async {
    _devices = Map.unmodifiable(await _stations.devices());
    if (!_devices.containsKey(_current)) _current = _devices.keys.firstOrNull;
    _syncWidget();
    _replacement = '';
    _screen = _current == null
        ? SessionScreen.pairing
        : SessionScreen.dashboard;
  }

  void _syncWidget() {
    final id = _current;
    homeWidget?.select(id == null ? null : (id: id, name: _devices[id]!));
  }

  void switchStation(String id) {
    if (!_devices.containsKey(id)) return;
    _current = id;
    _syncWidget();
    notifyListeners();
  }

  void startPairing() {
    _replacement = '';
    _screen = SessionScreen.pairing;
    notifyListeners();
  }

  void selectReplacement(String? id) {
    _replacement = id ?? '';
    notifyListeners();
  }

  void cancelPairing() {
    if (_busy || _current == null) return;
    _error = null;
    _screen = SessionScreen.dashboard;
    notifyListeners();
  }

  Future<void> pair(String code) => _run(
    () async {
      if (code.length != 10) {
        _error = 'Enter all 10 characters from the display.';
        return;
      }
      final id = await _stations.claim(
        code.toUpperCase(),
        _replacement.isEmpty ? null : _replacement,
      );
      if (id == null) {
        _error = 'Check the code. After five failed tries, wait five minutes and request a new code.';
        return;
      }
      _current = id;
      _screen = SessionScreen.linked;
    },
    'Could not confirm pairing. Check your internet connection and the station display.',
  );

  Future<void> openDashboard() =>
      _run(_loadStations, 'Could not load stations. Try again.');

  Future<void> _clear() async {
    _devices = const {};
    _current = null;
    _replacement = '';
    _screen = SessionScreen.login;
    await homeWidget?.select(null);
    await _session.signOut();
  }

  Future<void> signOut() => _run(_clear, 'Could not clear the saved session.');
}
