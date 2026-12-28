// Capture the production entry point without opening a network listener.
const serve = Deno.serve;
Deno.serve = (() => ({})) as unknown as typeof Deno.serve;
const { upload } = await import("../functions/upload-measurements/index.ts");
Deno.serve = serve;
const token = "a".repeat(64);
const device = "11111111-1111-4111-8111-111111111111";
const cfg: Record<string, string> = {
  METEO_ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb:
    device,
  SUPABASE_URL: "https://example.invalid",
  SUPABASE_SECRET_KEYS: '{"default":"sb_secret_test"}',
};
const sample = {
  measured_at: "2025-01-01T12:00:00Z",
  temperature_c: 0,
  dark_mode: false,
  interval_minutes: 15,
};
function request(body: unknown, key = token) {
  return new Request("https://example.invalid", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: "Bearer " + key,
    },
    body: JSON.stringify(body),
  });
}
function assert(ok: boolean) {
  if (!ok) throw Error("assertion failed");
}
const env = (key: string) => cfg[key];

Deno.test("unknown credentials and invalid batches never write", async () => {
  let calls = 0;
  const send = (url: string | URL | Request) => {
    if (String(url).endsWith("rpc/meteo_lookup")) {
      return Promise.resolve(Response.json(null));
    }
    calls++;
    return Promise.resolve(Response.json([]));
  };
  for (const key of ["", "b".repeat(64)]) {
    assert(
      (await upload(request({ check: true }, key), env, send)).status === 401,
    );
  }
  for (
    const invalid of [
      { humidity_pct: 101 },
      { measured_at: "2025-02-30T00:00:00Z" },
      { device_id: device },
      { received_at: "now" },
      { dark_mode: 1 },
      { battery_pct: 1.5 },
    ]
  ) {
    assert(
      (await upload(
        request({ readings: [sample, { ...sample, ...invalid }] }),
        env,
        send,
      )).status === 400,
    );
  }
  assert(calls === 0);
});

Deno.test("check only reads mapped device", async () => {
  let method, path;
  const response = await upload(
    request({ check: true }),
    env,
    (url, init) => {
      method = init?.method;
      path = String(url);
      return Promise.resolve(Response.json([{ id: device }]));
    },
  );
  assert(
    (await response.json()).registered && method === "GET" &&
      String(path).endsWith("id=eq." + device),
  );
});

Deno.test("batch with different optional fields and retry", async () => {
  let valid = false;
  const send: typeof fetch = (url, init) => {
    const rows = JSON.parse(String(init?.body));
    const h = new Headers(init?.headers);
    valid = String(url).includes("on_conflict=device_id,measured_at") &&
      h.get("prefer")?.includes("ignore-duplicates") === true &&
      h.get("apikey") === "sb_secret_test" && !h.has("authorization") &&
      rows[0].device_id === device && rows[1].device_id === device &&
      rows[0].humidity_pct === null && rows[1].humidity_pct === 52;
    return Promise.resolve(
      Response.json([{ measured_at: sample.measured_at }]),
    );
  };
  const result = await upload(
    request({ readings: [sample, { ...sample, humidity_pct: 52 }] }),
    env,
    send,
  );
  const counts = await result.json();
  assert(valid && counts.received === 2 && counts.inserted === 1);
});

Deno.test("public start stores digest only, claimed credential resolves for upload", async () => {
  let stored: Record<string, string> = {};
  let target = "";
  const send: typeof fetch = (url, init) => {
    const data = JSON.parse(String(init?.body));
    if (String(url).endsWith("/meteo_start")) {
      stored = data;
      return Promise.resolve(Response.json(true));
    }
    if (String(url).endsWith("/meteo_lookup")) {
      return Promise.resolve(
        Response.json(data.p_digest === stored.p_digest ? device : null),
      );
    }
    target = data[0].device_id;
    return Promise.resolve(Response.json(data));
  };
  const start = await upload(request({ pair: true }, ""), env, send);
  const { token, code } = await start.json();
  assert(
    /^[A-F0-9]{10}$/.test(code) && stored.p_code === code &&
      token.length === 64 && stored.p_digest !== token,
  );
  assert(!JSON.stringify(stored).includes(token));
  const result = await upload(
    request({ readings: [sample] }, token),
    env,
    send,
  );
  assert(result.ok && target === device);
});
