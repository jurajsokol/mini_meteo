import 'package:flutter/foundation.dart';

import '../services/string_store.dart';
import '../services/system_palette.dart';

enum ReplicaMode {
  station(null),
  white(false),
  black(true);

  const ReplicaMode(this.darkOverride);
  final bool? darkOverride;
}

class ThemeViewModel extends ChangeNotifier {
  ThemeViewModel(
    this._store,
    this._replicaStore,
    this._dynamicStore,
    this._readPalette,
  );
  final StringStore _dynamicStore;
  final Future<SystemPalette?> Function() _readPalette;
  SystemPalette? _palette;
  bool _dynamicColors = false;
  bool get supportsDynamicColors => _palette != null;
  bool get dynamicColors => _dynamicColors && supportsDynamicColors;
  SystemPalette? get palette => dynamicColors ? _palette : null;
  int _request = 0;

  Future<void> refreshPalette() async {
    final request = ++_request;
    SystemPalette? next;
    try {
      next = await _readPalette();
    } catch (_) {
      // A missing platform palette leaves the default theme available.
      return;
    }
    if (request != _request || next == _palette) return;
    _palette = next;
    notifyListeners();
  }

  void setDynamicColors(bool enabled) {
    _dynamicColors = enabled;
    _save(_dynamicStore, enabled.toString());
  }

  final StringStore _store, _replicaStore;
  bool _dark = true;
  bool get dark => _dark;
  ReplicaMode _replica = ReplicaMode.station;
  ReplicaMode get replica => _replica;
  final _changed = <StringStore>{};
  Future<void> _pending = Future.value();

  Future<void> restore() async {
    await Future.wait([
      refreshPalette(),
      _restore(_dynamicStore, (saved) => _dynamicColors = saved == 'true'),
      _restore(_store, (saved) => _dark = saved != 'light'),
      _restore(_replicaStore, (saved) {
        _replica = ReplicaMode.values.asNameMap()[saved] ?? ReplicaMode.station;
      }),
    ]);
  }

  Future<void> _restore(StringStore store, ValueChanged<String> apply) async {
    String? saved;
    try {
      saved = await store.read();
    } catch (_) {
      // Keep the default if the keyring is unavailable.
      return;
    }
    if (saved == null || _changed.contains(store)) return;
    apply(saved);
    notifyListeners();
  }

  void setDark(bool enabled) {
    _dark = enabled;
    _save(_store, enabled ? 'dark' : 'light');
  }

  void setReplica(ReplicaMode mode) {
    _replica = mode;
    _save(_replicaStore, mode.name);
  }

  void _save(StringStore store, String value) {
    _changed.add(store);
    notifyListeners();
    // Preserve the last selection even when the user toggles rapidly.
    _pending = _pending.then((_) async {
      try {
        await store.save(value);
      } catch (_) {
        // The selected theme still works for this session.
      }
    });
  }

  @override
  void dispose() {
    _request++;
    _changed.addAll([_store, _replicaStore, _dynamicStore]);
    super.dispose();
  }
}
