-- Run on a disposable test database after applying the migration.
begin;
insert into auth.users(id) values
 ('11111111-1111-4111-8111-111111111111'),
 ('22222222-2222-4222-8222-222222222222');
set local role service_role;
insert into public.devices(owner_id, name) values
 ('11111111-1111-4111-8111-111111111111', 'Office'),
 ('11111111-1111-4111-8111-111111111111', 'Kitchen'),
 ('22222222-2222-4222-8222-222222222222', 'Bedroom');
insert into public.measurements(device_id, measured_at, dark_mode, interval_minutes)
 select id, now(), true, 15 from public.devices;
insert into public.measurements(device_id, measured_at, dark_mode, interval_minutes)
 select id, now(), true, 15 from public.devices on conflict do nothing;

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-4111-8111-111111111111';
do $$
begin
    if (select count(*) from public.devices) <> 2
       or (select count(*) from public.measurements) <> 2 then
        raise exception 'Unexpected owner visibility or duplicate readings';
    end if;
    update public.devices set name = 'Other' where name = 'Bedroom';
    if found then raise exception 'Cross-account rename'; end if;
    update public.devices set name = 'Desk' where name = 'Office';
    if not found then raise exception 'Owner rename failed'; end if;
    begin
        update public.devices set owner_id = auth.uid();
        raise exception 'Owner column writable';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into public.measurements(device_id, measured_at, dark_mode, interval_minutes)
          select id, now() + interval '15 minutes', false, 15 from public.devices;
        raise exception 'Client upload allowed';
    exception when insufficient_privilege then null;
    end;
end $$;

set local request.jwt.claim.sub = '22222222-2222-4222-8222-222222222222';
do $$
begin
    if (select count(*) from public.measurements) <> 1
        or (select name from public.devices) is distinct from 'Bedroom' then
        raise exception 'Second owner isolation failed';
    end if;
    if has_table_privilege('anon', 'public.devices', 'select')
        or has_table_privilege('anon', 'public.measurements', 'select') then
        raise exception 'Anonymous read granted';
    end if;
end $$;
rollback;
