// The device keeps the bearer token. Only its digest reaches Postgres.
const ranges: Record<string, [number, number, boolean?]> = {
  temperature_c: [-100, 100],
  humidity_pct: [0, 100],
  pressure_hpa: [0, 1200],
  pressure_change_hpa: [-1200, 1200],
  dew_point_c: [-150, 100],
  battery_v: [0, 6],
  battery_pct: [0, 100, true],
  interval_minutes: [1, 1440, true],
  outdoor_c: [-100, 100],
  low_c: [-100, 100],
  high_c: [-100, 100],
  weather_code: [0, 99, true],
  precipitation_pct: [0, 100],
  precipitation_mm: [0, 10000],
  forecast_age_minutes: [0, 2147483647, true],
};

type Row = Record<string, unknown>;
function object(v: unknown): v is Row {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function reading(v: unknown, device: string): Row | null {
  if (
    !object(v) || typeof v.dark_mode !== "boolean" ||
    typeof v.interval_minutes !== "number" || typeof v.measured_at !== "string"
  ) return null;
  const time = Date.parse(v.measured_at);
  if (
    !Number.isFinite(time) || time > Date.now() + 300000 ||
    time < Date.UTC(2020, 0, 1) ||
    new Date(time).toISOString().replace(".000Z", "Z") !==
      v.measured_at.replace(".000Z", "Z")
  ) return null;

  // Normalize optional columns so all rows in a PostgREST batch have the same keys.
  const row: Row = {
    device_id: device,
    measured_at: new Date(time).toISOString(),
    dark_mode: v.dark_mode,
    location_label: v.location_label ?? null,
    is_day: v.is_day ?? null,
  };
  if (
    row.location_label !== null && (typeof row.location_label !== "string" ||
      row.location_label.length > 12 || row.location_label.includes("\0"))
  ) return null;
  if (row.is_day !== null && typeof row.is_day !== "boolean") return null;
  for (const [key, [min, max, integer]] of Object.entries(ranges)) {
    const n = v[key] ?? null;
    if (
      n !== null && (typeof n !== "number" || !Number.isFinite(n) ||
        n < min || n > max || (integer && !Number.isInteger(n)))
    ) return null;
    row[key] = n;
  }
  if (Object.keys(v).some((k) => k === "device_id" || !Object.hasOwn(row, k))) {
    return null;
  }
  if (
    [
      row.temperature_c,
      row.humidity_pct,
      row.pressure_hpa,
      row.battery_v,
      row.outdoor_c,
    ].every((n) => n === null)
  ) return null;
  return row;
}

const error = (status: number, error: string) =>
  Response.json({ error }, { status });

function hex(bytes: Uint8Array) {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}
async function digest(token: string) {
  return hex(
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token)),
    ),
  );
}

export async function upload(
  req: Request,
  env = (key: string) => Deno.env.get(key),
  send = fetch,
) {
  if (req.method !== "POST") return error(405, "POST required");
  if (
    req.headers.get("content-type")?.split(";")[0].trim() !== "application/json"
  ) return error(415, "Expected JSON");
  let body: unknown;
  try {
    const text = await req.text();
    if (text.length > 32768) return error(413, "Batch too large");
    body = JSON.parse(text);
  } catch {
    return error(400, "Invalid JSON");
  }
  if (!object(body) || Object.keys(body).length !== 1) {
    return error(400, "Expected readings or check");
  }
  try {
    const url = env("SUPABASE_URL");
    const key = JSON.parse(env("SUPABASE_SECRET_KEYS") || "{}").default ||
      env("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !key) return error(500, "Missing database configuration");
    const headers = new Headers({ apikey: key });
    if (!key.startsWith("sb_secret_")) {
      headers.set("Authorization", "Bearer " + key);
    }

    const rpc = async (name: string, args: Row) => {
      const response = await send(url + "/rest/v1/rpc/" + name, {
        method: "POST",
        headers,
        body: JSON.stringify(args),
        redirect: "error",
        signal: AbortSignal.timeout(8000),
      });
      if (!response.ok) throw new Error("Pairing RPC failed");
      return await response.json();
    };
    headers.set("content-type", "application/json");
    if (body.pair === true) {
      const secret = hex(crypto.getRandomValues(new Uint8Array(32)));
      const code = hex(crypto.getRandomValues(new Uint8Array(5))).toUpperCase();
      if (
        await rpc("meteo_start", {
          p_code: code,
          p_digest: await digest(secret),
        }) !== true
      ) {
        return error(429, "Pairing busy");
      }
      return Response.json({ code, token: secret }, {
        headers: { "Cache-Control": "no-store" },
      });
    }
    const token = /^Bearer ([a-f0-9]{64})$/.exec(
      req.headers.get("authorization") ?? "",
    )?.[1];
    if (!token) return error(401, "Invalid device token");
    const hash = await digest(token);
    const device = env("METEO_" + hash) ||
      await rpc("meteo_lookup", { p_digest: hash });
    if (!device) return error(401, "Invalid device token");
    if (
      typeof device !== "string" ||
      !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(device)
    ) return error(500, "Invalid device configuration");
    const check = body.check === true;
    const rows: Row[] = [];
    if (!check) {
      if (
        !Array.isArray(body.readings) || !body.readings.length ||
        body.readings.length > 32
      ) return error(400, "Expected 1-32 readings");
      for (const sample of body.readings) {
        const row = reading(sample, device);
        if (!row) return error(400, "Invalid reading at index " + rows.length);
        rows.push(row);
      }
    }
    const path = check
      ? "devices?select=id&id=eq." + device
      : "measurements?on_conflict=device_id,measured_at&select=measured_at";
    if (!check) {
      headers.set("content-type", "application/json");
      headers.set(
        "prefer",
        "resolution=ignore-duplicates,return=representation",
      );
    }
    const result = await send(url + "/rest/v1/" + path, {
      method: check ? "GET" : "POST",
      headers,
      body: check ? undefined : JSON.stringify(rows),
      signal: AbortSignal.timeout(10000),
      redirect: "error",
    });
    if (!result.ok) {
      console.error("Mini Meteo database request failed", result.status);
      return error(502, "Database request failed");
    }
    const data = await result.json();
    if (!Array.isArray(data)) return error(502, "Unexpected database response");
    if (check) {
      return data[0]?.id === device
        ? Response.json({ registered: true })
        : error(404, "Device not registered");
    }
    return Response.json({ received: rows.length, inserted: data.length });
  } catch {
    return error(502, "Database connection failed");
  }
}

Deno.serve((req) => upload(req));
