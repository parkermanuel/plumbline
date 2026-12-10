-- Plumbline update, 10 Dec 2026: Should I plant? share your report with your pastor or coach. Safe to run more than once. Same as the end of setup.sql.
-- ============ Should I plant?: share your report with your pastor or coach (owner, 10 Dec 2026) ============
-- He can share his own report with a few named people (his pastor, a network leader). Each gets a private, read-only
-- link by email. He sees who has it and can take it back any time. They see his report and the same reference averages
-- he sees (3 or more finished, never one person's answers or words). Never his wife's answers or report: those are hers.

-- The reference averages with no sign-in check. Only the two checked functions below may call it.
create or replace function public.pl_ref_averages(p_case uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare n int; items jsonb; follow numeric; ready jsonb;
begin
  select count(*) into n from public.participants where case_id = p_case and role = 'reference' and status = 'finished';
  if n < 3 then return jsonb_build_object('n', n, 'ready', false); end if;
  select coalesce(jsonb_object_agg(k, jsonb_build_object('avg', round(a, 2), 'n', c)), '{}'::jsonb) into items from (
    select e.key as k, avg(e.value::text::numeric) as a, count(*) as c
    from public.participants p, jsonb_each(coalesce(p.answers->'items', '{}'::jsonb)) e
    where p.case_id = p_case and p.role = 'reference' and p.status = 'finished'
      and jsonb_typeof(e.value) = 'number' and e.value::text::numeric between 1 and 5
    group by e.key having count(*) >= 3) t;  -- an item fewer than 3 people rated stays hidden, so no one rating shows
  select round(avg((p.answers->>'follow')::numeric), 2) into follow from public.participants p
    where p.case_id = p_case and p.role = 'reference' and p.status = 'finished' and (p.answers->>'follow') ~ '^[1-5]$';
  select coalesce(jsonb_object_agg(r, c), '{}'::jsonb) into ready from (
    select p.answers->>'ready' as r, count(*) as c from public.participants p
    where p.case_id = p_case and p.role = 'reference' and p.status = 'finished' and (p.answers->>'ready') ~ '^[0-3]$' group by 1) t;
  return jsonb_build_object('n', n, 'ready', true, 'items', items, 'follow', follow, 'readiness', ready);
end $$;
revoke all on function public.pl_ref_averages(uuid) from public, anon, authenticated;

create or replace function public.pl_self_ref_averages(p_case uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.pl_case_is_self(p_case) and public.pl_is_member(public.pl_case_network(p_case))) then raise exception 'Not allowed'; end if;
  return public.pl_ref_averages(p_case);
end $$;
revoke all on function public.pl_self_ref_averages(uuid) from public, anon;
grant execute on function public.pl_self_ref_averages(uuid) to authenticated;

-- His own finished row on a Should I plant? assessment he's signed in to (nothing otherwise)
create or replace function public.pl_self_person(p_case uuid) returns uuid language sql stable security definer set search_path = public as $$
  select p.id from public.participants p join public.cases c on c.id = p.case_id
  where c.id = p_case and p.role = 'planter' and p.status = 'finished' and not c.archived
    and c.settings->>'purpose' = 'self' and public.pl_is_member(c.network_id)
$$;
revoke all on function public.pl_self_person(uuid) from public, anon, authenticated;

create or replace function public.pl_self_viewers_list(p_case uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'email', v.email, 'name', v.name, 'created', v.created_at) order by v.created_at), '[]'::jsonb)
  from public.report_viewers v where v.participant_id = public.pl_self_person(p_case)
$$;
create or replace function public.pl_self_viewers_add(p_case uuid, p_email text, p_name text) returns uuid language plpgsql security definer set search_path = public as $$
declare me uuid := public.pl_self_person(p_case); vid uuid;
begin
  if me is null then raise exception 'Finish your assessment first, then you can share your report' using errcode = 'P0001'; end if;
  if lower(trim(coalesce(p_email, ''))) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Check their email address' using errcode = 'P0001'; end if;
  if (select count(*) from public.report_viewers where participant_id = me) >= 12 then raise exception 'You can share with up to 12 people' using errcode = 'P0001'; end if;
  insert into public.report_viewers(participant_id, email, name) values (me, lower(trim(p_email)), left(nullif(trim(p_name), ''), 80))
    on conflict (participant_id, email) do update set name = coalesce(excluded.name, public.report_viewers.name)
    returning id into vid;
  return vid;
end $$;
create or replace function public.pl_self_viewers_remove(p_case uuid, p_id uuid) returns boolean language plpgsql security definer set search_path = public as $$
begin
  delete from public.report_viewers where id = p_id and participant_id = public.pl_self_person(p_case);
  return found;
end $$;
-- For the email function: the person he just added. Counts toward the same 300 emails a day as every other email.
create or replace function public.pl_self_viewer_email(p_case uuid, p_id uuid) returns table(email text, name text, token text, owner_name text)
language plpgsql security definer set search_path = public as $$
declare me uuid := public.pl_self_person(p_case); nid uuid := public.pl_case_network(p_case);
begin
  if me is null then raise exception 'Not allowed'; end if;
  if (select count(*) from public.email_log l where l.network_id = nid and l.at > now() - interval '1 day') >= 300 then
    raise exception 'You''ve sent 300 emails today. Try again tomorrow.' using errcode = 'P0001'; end if;
  return query with stamped as (
    update public.report_viewers v set emailed_at = now() from public.participants p
    where v.id = p_id and v.participant_id = me and p.id = me returning v.email, v.name, v.token, p.name as owner_name
  ), logged as (insert into public.email_log(network_id, kind) select nid, 'share' from stamped returning 1)
  select s.email, s.name, s.token, s.owner_name from stamped s;
end $$;
revoke all on function public.pl_self_viewers_list(uuid), public.pl_self_viewers_add(uuid, text, text), public.pl_self_viewers_remove(uuid, uuid), public.pl_self_viewer_email(uuid, uuid) from public, anon;
grant execute on function public.pl_self_viewers_list(uuid), public.pl_self_viewers_add(uuid, text, text), public.pl_self_viewers_remove(uuid, uuid), public.pl_self_viewer_email(uuid, uuid) to authenticated;

-- What the person he shared with opens (same link as a board member's, /b/<token>): his report, read-only, with the
-- reference averages. His wife's part is left out even when she has shared her report with him.
create or replace function public.pl_viewer_report(p_token text) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'released', true, 'viewer', true, 'sharedBy', p.name,
    'case', jsonb_build_object('id', c.id, 'planterName', c.planter_name, 'spouseName', c.spouse_name, 'married', c.married,
                               'network', c.settings->>'networkName', 'logoUrl', c.settings->>'logoUrl', 'city', c.city,
                               'signGifts', coalesce((c.settings->>'signGifts')::boolean, true),
                               'audience', coalesce(c.settings->>'audience', 'planting'), 'faith', coalesce((c.settings->>'faith')::boolean, true), 'role', c.settings->>'role',
                               'purpose', coalesce(c.settings->>'purpose', 'decide'), 'team', c.settings->'team'),
    'role', p.role,
    'me', p.answers - 'privateNote' - 'safety' - 'teamh',
    'other', null,
    'refs', case when c.settings->>'purpose' = 'self' then public.pl_ref_averages(c.id) end)
  from public.report_viewers v join public.participants p on p.id = v.participant_id join public.cases c on c.id = p.case_id
  where v.token = p_token and p.status = 'finished' and p.role = 'planter' and not c.archived and c.settings->>'purpose' in ('team', 'self')
$$;
