-- Each station has one owner. Only the trusted backend provisions devices.
create table public.devices (
    id uuid primary key default gen_random_uuid(),
    owner_id uuid not null references auth.users(id) on delete restrict,
    name text not null check (length(btrim(name)) between 1 and 64),
    created_at timestamptz not null default now()
);
create index devices_owner_idx on public.devices(owner_id);

-- Store the dashboard as it was at sampling time, including cached weather.
-- Missing sensor or forecast values are null, never firmware sentinels.
create table public.measurements (
    device_id uuid not null references public.devices(id) on delete restrict,
    measured_at timestamptz not null check (isfinite(measured_at)),
    received_at timestamptz not null default now(),
    temperature_c real,
    humidity_pct real check (humidity_pct between 0 and 100),
    pressure_hpa real check (pressure_hpa between 0 and 1200),
    pressure_change_hpa real,
    dew_point_c real,
    battery_v real check (battery_v between 0 and 6),
    battery_pct smallint check (battery_pct between 0 and 100),
    location_label text,
    dark_mode boolean not null,
    interval_minutes integer not null check (interval_minutes > 0),
    outdoor_c real,
    low_c real,
    high_c real,
    weather_code smallint check (weather_code between 0 and 99),
    is_day boolean,
    precipitation_pct real check (precipitation_pct between 0 and 100),
    precipitation_mm real check (precipitation_mm >= 0),
    forecast_age_minutes integer check (forecast_age_minutes >= 0),
    primary key (device_id, measured_at)
);

alter table public.devices enable row level security;
alter table public.measurements enable row level security;

revoke all on public.devices, public.measurements from public, anon, authenticated;
grant select on public.devices, public.measurements to authenticated;
grant update (name) on public.devices to authenticated;
grant select, insert on public.devices, public.measurements to service_role;

create policy read_own_devices on public.devices for select to authenticated
    using (owner_id = (select auth.uid()));
create policy rename_own_devices on public.devices for update to authenticated
    using (owner_id = (select auth.uid()))
    with check (owner_id = (select auth.uid()));
create policy read_own_measurements on public.measurements for select to authenticated
    using (device_id in (select id from public.devices where owner_id = (select auth.uid())));
