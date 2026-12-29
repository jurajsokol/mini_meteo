# Pair a Mini Meteo station

## Deploy once in Supabase

1. On a new project apply the [base migration](migrations/20261228000100_mini_meteo.sql)
   first. Skip it if the devices and measurements tables already exist.
2. Run the [pairing migration](migrations/20261228000200_pairing.sql) once in
   SQL Editor. Keep RLS on and the private schema out of the Data API.
3. In Edge Functions, create or update `upload-measurements` with the full
   [index.ts](functions/upload-measurements/index.ts) file. Deploy it and
   disable Verify JWT for this function only. The start operation issues a
   pending credential. Checking and uploading require a claimed bearer token.
   The Flutter app calls the separate meteo_claim RPC with its signed-in user.
4. Use a confirmed Supabase Auth account. No device UUID entry or token
   generator is needed. If you previously added manual METEO_ secrets, remove
   those when switching to automatic pairing. Legacy secrets remain valid
   independently until removed.

## Local build settings

From the repository root, create `local/cloud.json` with the following fields.
Use the base URL without a trailing slash or REST path. Replace both placeholders.

```json
{
  "SUPABASE_URL": "https://<project-ref>.supabase.co",
  "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_<your-public-key>"
}
```

The ignored local directory stays on this computer. The URL is compiled into
both builds and the publishable key into Flutter only. Keep administrative keys
out of this file. Wi-Fi credentials and the station token live on the ESP32.
Protect physical access to the board. The app stores its refresh token in platform secure storage when available.

From the repository root, build the [station firmware](../firmware/README.md#build-and-flash-preparation)
and run Flutter. Flash the firmware separately before pairing.

```sh
bash scripts/build-esp32.sh
cd app
# For Android, replace linux with the connected device ID.
flutter run -d linux --dart-define-from-file=../local/cloud.json
```

## Pair

1. Sign in. Already paired stations open on the dashboard. For a replacement,
   open **Settings → Pair station** and select the existing station to keep its history.
   Select **Add a new station** only for a separate device.
2. Open the [phone setup page](../README.md#wi-fi-and-location-setup).
   Choose **Pair with saved Wi-Fi**, or check the pairing box before saving
   a new location. The hotspot closes automatically.
3. Make sure the computer or phone running Flutter has internet access. Enter the ten characters from
   the e-paper display in the app within five minutes and tap **Pair station**.
   Wait for confirmation on the station. After five failed attempts, wait
   five minutes before requesting another code. If interrupted, repeat pairing
   with the same station selected.
4. Check the measurements table for the first upload. The station uploads
   each reading every 15 minutes and retries pending readings on the next
   connected wake. It retains up to 12 samples in RTC
   memory, discarding the oldest on overflow. A reset or power loss clears
   pending samples. Samples need a synchronized clock.

**Turn off sync** erases the local token. Pairing again with the same station
replaces its previous automatic credential. To revoke one immediately from
the SQL Editor, delete only the matching row in meteo_private.credentials
by device_id. This leaves measurement history intact.

Pending codes are single use. The public pairing endpoint caps pending
sessions at 100 across the project. This can temporarily block new pairing
during heavy use. Consider gateway rate limits before a large public rollout.

## Firmware contract

POST JSON over verified HTTPS to
`https://<project-ref>.supabase.co/functions/v1/upload-measurements` with
`Authorization: Bearer <private device token>` and `Content-Type: application/json`.

Example only, replace the timestamp and values with real samples.

```json
{"readings":[{"measured_at":"2026-01-01T12:15:00Z","interval_minutes":15,"dark_mode":true,"temperature_c":23.1,"humidity_pct":55,"pressure_hpa":998.4,"battery_v":3.92}]}
```

Send 1–32 readings per request. Each must include the UTC sample time
(whole seconds or three decimal places), interval, theme and at least one of
temperature, humidity, pressure, battery voltage or outdoor temperature.
Use the column names from the migration. Omit missing values or send null.
Never send device_id or received_at. Keep timestamps stable across retries.
A 200 response reports received and inserted counts. Existing timestamps
for this station are skipped. A 400 rejects the whole batch.

Run local handler tests with `deno test supabase/tests/upload_test.ts`.
