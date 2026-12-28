begin;
do $$
declare
    relation regclass;
begin
    foreach relation in array array['meteo_private.pending'::regclass,
        'meteo_private.credentials'::regclass, 'meteo_private.attempts'::regclass] loop
        if not (select relrowsecurity from pg_class where oid = relation)
           or has_table_privilege('anon', relation, 'select,insert,update,delete')
           or has_table_privilege('authenticated', relation, 'select,insert,update,delete')
        then raise exception 'Missing pairing protections on %', relation; end if;
    end loop;
end $$;
insert into auth.users(id) values ('11111111-1111-4111-8111-111111111111'), ('22222222-2222-4222-8222-222222222222');
insert into public.devices(id,owner_id,name) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','Home');
set local role service_role;
select public.meteo_start('AABBCCDDEE',repeat('1',64));
select public.meteo_start('ABABABABAB',repeat('2',64));
select public.meteo_start('ABCDEF1234',repeat('3',64));
select public.meteo_start('ABCDEF0000',repeat('4',64));
reset role;
update meteo_private.pending set expires=now() where code='ABCDEF0000';
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-4222-8222-222222222222';
do $$
begin
 if has_function_privilege('anon','public.meteo_claim(text,uuid)','execute')
 or has_function_privilege('authenticated','public.meteo_lookup(text)','execute')
 or has_function_privilege('authenticated','public.meteo_start(text,text)','execute')
 then raise exception 'Leaked access'; end if;
 if public.meteo_claim('AABBCCDDEE','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') is not null then raise exception 'Foreign target'; end if;
 if public.meteo_claim('ABCDEF0000') is not null then raise exception 'Expired'; end if;
 for i in 1..3 loop perform public.meteo_claim('invalid'); end loop;
 if public.meteo_claim('AABBCCDDEE') is not null then raise exception 'Rate limit'; end if;
end $$;
set local request.jwt.claim.sub = '11111111-1111-4111-8111-111111111111';
do $$
declare target uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
begin
 if public.meteo_claim('aabbccddee',target) is distinct from target then raise exception 'Link'; end if;
 if public.meteo_claim('AABBCCDDEE') is not null then raise exception 'Replay'; end if;
 if public.meteo_claim('ABABABABAB',target) is distinct from target then raise exception 'Rotate'; end if;
 if public.meteo_claim('ABCDEF1234') is null then raise exception 'Create'; end if;
 if (select count(*) from public.devices)<>2 then raise exception 'Device count'; end if;
end $$;
set local role service_role;
do $$
begin
 if public.meteo_lookup(repeat('1',64)) is not null or public.meteo_lookup(repeat('2',64)) is distinct from 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'::uuid then raise exception 'Credential rotation'; end if;
end $$;
rollback;
