import 'package:flutter/foundation.dart';

import 'services/home_widget.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'repositories/station_repository.dart';
import 'repositories/supabase_station_repository.dart';
import 'services/session_service.dart';
import 'services/supabase_client.dart';
import 'services/string_store.dart';
import 'services/system_palette.dart';
import 'view_models/session_view_model.dart';
import 'view_models/theme_view_model.dart';
import 'view_models/dashboard_view_model.dart';
import 'views/dashboard.dart';
import 'views/pairing_page.dart';
import 'views/pixels.dart';

SupabaseClient _client() {
  const url = String.fromEnvironment('SUPABASE_URL');
  return SupabaseClient(
    url: url,
    key: const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
    store: const SecureStringStore(FlutterSecureStorage(), 'mini_meteo.$url'),
  );
}

const _replicaStore = SecureStringStore(
  FlutterSecureStorage(),
  'mini_meteo.replica',
);

@pragma('vm:entry-point')
Future<void> widgetMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final widget = HomeWidget();
  try {
    final station = await widget.current();
    if (station == null) return;
    final client = _client();
    if (!await client.restore()) return;
    final mode = await _replicaStore.read();
    widget.setReplica(ReplicaMode.values.asNameMap()[mode]?.darkOverride);
    final sample = await SupabaseStationRepository(client).latest(station.id);
    await widget.update(station.id, sample);
  } on SessionExpired {
    await widget.select(null);
  } catch (_) {
    // Leave the timestamped snapshot visible during network or keyring outages.
  } finally {
    await widget.finish();
  }
}

void main() {
  final client = _client();
  runApp(
    MiniMeteo(
      dynamicStore: const SecureStringStore(
        FlutterSecureStorage(),
        "mini_meteo.dynamic",
      ),
      readPalette: AndroidColors.read,
      homeWidget: defaultTargetPlatform == TargetPlatform.android
          ? HomeWidget()
          : null,
      replicaStore: _replicaStore,
      themeStore: const SecureStringStore(
        FlutterSecureStorage(),
        "mini_meteo.theme",
      ),
      session: client,
      stations: SupabaseStationRepository(client),
    ),
  );
}

class MiniMeteo extends StatefulWidget {
  const MiniMeteo({
    super.key,
    this.homeWidget,
    required this.dynamicStore,
    required this.readPalette,
    required this.themeStore,
    required this.replicaStore,
    required this.session,
    required this.stations,
  });
  final HomeWidget? homeWidget;
  final StringStore themeStore, replicaStore, dynamicStore;
  final Future<SystemPalette?> Function() readPalette;
  final SessionService session;
  final StationRepository stations;
  @override
  State<MiniMeteo> createState() => _MiniMeteoState();
}

class _MiniMeteoState extends State<MiniMeteo> with WidgetsBindingObserver {
  late final SessionViewModel session;
  late final ThemeViewModel theme;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    theme = ThemeViewModel(
      widget.themeStore,
      widget.replicaStore,
      widget.dynamicStore,
      widget.readPalette,
    )..restore();
    theme.addListener(_syncReplica);
    session = SessionViewModel(
      widget.session,
      widget.stations,
      homeWidget: widget.homeWidget,
    )..restore();
  }

  void _syncReplica() =>
      widget.homeWidget?.setReplica(theme.replica.darkOverride);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) theme.refreshPalette();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    theme.dispose();
    session.dispose();
    super.dispose();
  }

  ThemeData _theme(bool dark) {
    final palette = theme.palette;
    final primary = dark
        ? palette?.dark ?? const Color(0xFFFFCD35)
        : palette?.light ?? const Color(0xFF815900);
    final scheme = ColorScheme.fromSeed(
      seedColor: palette?.light ?? const Color(0xFFFFC000),
      brightness: dark ? Brightness.dark : Brightness.light,
      primary: primary,
      surface: dark ? Colors.black : paperWhite,
      surfaceContainerHigh: dark ? const Color(0xff29292c) : paperWhite,
      surfaceContainerHighest: dark ? const Color(0xff39393d) : paperWhite,
      onSurface: dark ? paperWhite : const Color(0xff262422),
      onSurfaceVariant: dark
          ? const Color(0xffc1bdb7)
          : const Color(0xff706c68),
      outlineVariant: dark ? const Color(0xff46433f) : const Color(0xffd0cdc7),
      primaryContainer: dark
          ? palette?.darkContainer ?? const Color(0xff594414)
          : palette?.lightContainer ?? const Color(0xffffe39b),
      onPrimaryContainer: dark ? Colors.white : Colors.black,
      onPrimary: dark ? Colors.black : Colors.white,
    );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHighest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: dark ? BorderSide(color: scheme.outline) : BorderSide.none,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: primary, width: 2),
        ),
      ),
      filledButtonTheme: const FilledButtonThemeData(
        style: ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(48, 50))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: theme,
    builder: (context, home) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Mini Meteo',
      theme: _theme(false),
      darkTheme: _theme(true),
      themeMode: theme.dark ? ThemeMode.dark : ThemeMode.light,
      home: home,
    ),
    child: ListenableBuilder(
      listenable: session,
      builder: (context, _) => switch (session.screen) {
        SessionScreen.restoring => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
        SessionScreen.dashboard => Dashboard(
          theme: theme,
          createModel: () => DashboardViewModel(
            widget.stations,
            session.station,
            onExpired: session.signOut,
            onSample: widget.homeWidget?.update,
          ),
          persistent: session.persistent,
          devices: session.devices,
          station: session.station,
          onSwitch: session.switchStation,
          onPair: session.startPairing,
          onSignOut: session.signOut,
        ),
        _ => PairingPage(
          theme: theme,
          key: ValueKey(session.screen),
          model: session,
        ),
      },
    ),
  );
}
