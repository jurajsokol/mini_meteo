-- Only the Edge Function may start sessions or resolve upload credentials.
create schema if not exists meteo_private;
revoke all on schema meteo_private from public, anon, authenticated;
create table meteo_private.pending (
    code text primary key check (code ~ '^[0-9A-F]{10}$'),
    digest text unique not null check (digest ~ '^[0-9a-f]{64}$'),
    expires timestamptz not null default now() + interval '5 minutes'
);
create table meteo_private.credentials (
    device_id uuid primary key references public.devices(id) on delete cascade,
    digest text unique not null
);
create table meteo_private.attempts (
    owner_id uuid primary key references auth.users(id) on delete cascade,
    started timestamptz not null default now(),
    tries integer not null default 1
);

-- No direct client policies. Only the owner-run functions below access these rows.
alter table meteo_private.pending enable row level security;
alter table meteo_private.credentials enable row level security;
alter table meteo_private.attempts enable row level security;
revoke all on meteo_private.pending, meteo_private.credentials, meteo_private.attempts
    from public, anon, authenticated;

create function public.meteo_start(p_code text, p_digest text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
    lock table meteo_private.pending in share row exclusive mode;
    delete from meteo_private.pending where expires <= now();
    if (select count(*) from meteo_private.pending) >= 100 then return false; end if;
    insert into meteo_private.pending(code,digest) values(p_code,p_digest);
    return true;
end $$;

create function public.meteo_lookup(p_digest text)
returns uuid language sql stable security definer set search_path = '' as $$
    select device_id from meteo_private.credentials where digest = p_digest;
$$;

-- Null target creates another station. A selected station must belong to this user.
create function public.meteo_claim(p_code text, p_device uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
    token_digest text;
    attempts integer;
begin
    if caller is null then return null; end if;
    insert into meteo_private.attempts as a(owner_id) values(caller)
        on conflict(owner_id) do update set
            tries = case when a.started <= now()-interval '5 minutes' then 1 else least(a.tries+1, 6) end,
            started = case when a.started <= now()-interval '5 minutes' then now() else a.started end
        returning tries into attempts;
    if attempts > 5 then return null; end if;
    if p_device is not null then
        perform 1 from public.devices where id=p_device and owner_id=caller for update;
        if not found then return null; end if;
    end if;
    delete from meteo_private.pending where code=upper(trim(p_code)) and expires>now()
        returning digest into token_digest;
    if not found then return null; end if;
    if p_device is null then
        insert into public.devices(owner_id,name) values(caller,'Mini Meteo') returning id into p_device;
    end if;
    insert into meteo_private.credentials(device_id,digest) values(p_device,token_digest)
        on conflict(device_id) do update set digest=excluded.digest;
    delete from meteo_private.attempts where owner_id=caller;
    return p_device;
end $$;

revoke all on function public.meteo_start(text,text), public.meteo_lookup(text),
    public.meteo_claim(text,uuid) from public, anon, authenticated;
grant execute on function public.meteo_start(text,text), public.meteo_lookup(text) to service_role;
grant execute on function public.meteo_claim(text,uuid) to authenticated;
