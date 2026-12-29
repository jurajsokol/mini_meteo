# Mini Meteo for Android and Linux

Sign in to see your existing stations. Tap the station name to switch, or
open Settings to pair another station or sign out. Accounts without a
station open the pairing screen directly.

Use **Settings → Dark mode** to switch between black and white backgrounds.
The sign-in and pairing screens have a sun or moon button for the same setting.
On Android 12 and newer, enable **Settings → Dynamic colors** to use the
Android palette for the chart, controls and accents. The default is yellow.
The app checks for palette changes when it returns to the foreground.
Preferences are saved locally when secure storage is available.

Under **Settings → Replica display**, choose **Station** to follow the ESP32
(default), or **White** or **Black** to override the background in the app.
This preference applies to all stations and leaves the physical display unchanged.

The dashboard checks for new readings every minute. Tap the refresh
interval to sync manually. Tap a reading, battery percentage or voltage, or use
the chart title menu to choose a metric. Select **24h**, **7d** or **30d**. Chart times use the local clock.
The chart sits beside the readings in wide windows and below them on phones.

The app saves a refresh token in platform secure storage when available.
On Linux, this requires an unlocked Secret Service keyring. Without one,
you may need to sign in again after closing the app.

Follow the [configuration and pairing guide](../supabase/README.md) to set
up the backend and the ignored `local/cloud.json` at the repository root.

## Debug in VS Code

1. Open the `app` folder with **File → Open Folder** or run `code app` from
   the repository root. The root workspace is for PlatformIO.
2. Install the Flutter extension and run `flutter pub get` in the integrated terminal.
3. In **Run and Debug**, select **Mini Meteo · Linux**. For Android, start an
   emulator or connect a phone with USB debugging enabled, run **Flutter: Select Device**
   from the command palette and select **Mini Meteo · Selected device** in Run and Debug.
4. Press **F5**. Set a breakpoint in `lib/main.dart` before launching to stop
   at startup. Both [launch profiles](.vscode/launch.json) read the ignored
   `../local/cloud.json`. Restart the debug session after changing that file.

On GNOME Wayland, run `sh linux/install-debug-icon.sh` once from `app/`
to show the icon in the dock and app switcher. Restart the app after
registration. The script creates a hidden per-user desktop entry pointing
to this checkout. Run it again if you move the project.

## Linux desktop

Use Flutter with Clang, CMake, Ninja, pkg-config and development files for GTK 3 and libsecret (Ubuntu packages `libgtk-3-dev` and `libsecret-1-dev`).
From the `app` directory, run the following commands.

```sh
flutter pub get
# Optional when libsecret-1-dev is installed system-wide.
export PKG_CONFIG_PATH="$PWD/../local/linux/pkgconfig:${PKG_CONFIG_PATH:-}"
flutter run -d linux --dart-define-from-file=../local/cloud.json
```

For a standalone build, use the same terminal in `app/`.

```sh
flutter build linux --release --dart-define-from-file=../local/cloud.json
./build/linux/x64/release/bundle/mini_meteo
```

Launch `mini_meteo` inside the resulting bundle. Keep its `lib` and `data`
directories alongside it. The configured bundle includes the Supabase URL
and publishable key. Keep it private.

If the window is black except for part of a field border, rebuild with
Flutter 3.50.4 or later. To try software rendering, run
`FLUTTER_LINUX_RENDERER=software ./mini_meteo` from the bundle directory.

The desktop can stay online throughout pairing. Use the phone setup page
to request the code, then type it on the computer and press Enter.

## Android

Run `flutter devices` and select the Android device with
`flutter run -d <device-id> --dart-define-from-file=../local/cloud.json`.

To build an APK for testing from `app/`, run the following command.

```sh
flutter build apk --debug --dart-define-from-file=../local/cloud.json
```

The APK is at `build/app/outputs/flutter-apk/app-debug.apk`. Keep configured
builds private. The Android project currently uses debug signing even in
release mode.

### Home-screen widget

Open Mini Meteo once after installing the update and let your station load.
Long-press a blank part of the Android home screen, choose **Widgets**,
then drag **Mini Meteo** onto the screen. Resize it to fit your launcher.
Tap the widget to open the app.

All copies show the active station and follow **Settings → Replica display**.
The header shows the sample date and time in the phone’s local time zone.
The dashboard publishes readings as it refreshes. When the app is closed,
the widget requests a network refresh about every 30 minutes using the saved
session. Android may defer these updates. The last timestamped reading stays
visible offline. Signing out clears it.

The rendered image can include the location label and station name. It is
visible to anyone who can see your home screen. The app stores the snapshot
in its private, non-backed-up directory and keeps login tokens in secure storage.

## Architecture

The app uses MVVM with constructor injection. [main.dart](lib/main.dart)
creates the secure token store, Supabase client and station repository.
The client implements both session management and authenticated requests
so every repository call shares the current session.

- [Models](lib/models/sample.dart) decode measurement timestamps and values.
  Use `Metric` to access a reading in the chart or display.
- [Views](lib/views/) handle layout, drawing, text controllers and lifecycle
  events. `ListenableBuilder` rebuilds the UI when a view model changes.
- [SessionViewModel](lib/view_models/session_view_model.dart) controls sign-in,
  station selection and pairing. It lives for the lifetime of the app.
- [DashboardViewModel](lib/view_models/dashboard_view_model.dart) controls
  polling, history range, chart selection and refresh state. The dashboard
  creates it through an injected factory and disposes it when leaving the screen.
- [StationRepository](lib/repositories/station_repository.dart) defines station
  operations. Its Supabase implementation handles queries and pagination.
- [Services](lib/services/) handle authentication, token storage and HTTP.

## Tests

Run `flutter test` from this directory. The tests inject fake services,
repositories or HTTP responses. They run without a cloud configuration
and cover the view models, repository and widget flows.
