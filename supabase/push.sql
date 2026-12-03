-- =====================================================================
--  Kraftraum – Nachtrag "Push-Benachrichtigungen"
--  Einmal im Supabase "SQL Editor" ausführen.
--  Das Geheimwort unten muss genauso als Secret HOOK_SECRET bei der Edge Function "push" eingetragen sein.
-- =====================================================================

create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron;

create or replace function public.push_hook_secret() returns text
language sql immutable as $$ select 'GEHEIMWORT' $$;
revoke all on function public.push_hook_secret() from public, anon, authenticated;

-- Geräte
create table if not exists public.push_subs (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles(id) on delete cascade,
  endpoint   text not null unique check (endpoint ~ '^https://' and char_length(endpoint) < 1000),
  p256dh     text not null check (char_length(p256dh) < 200),
  auth       text not null check (char_length(auth) < 100),
  created_at timestamptz not null default now()
);
alter table public.push_subs enable row level security;
revoke all on public.push_subs from anon, authenticated;

-- Einstellungen pro Person (ohne Eintrag: alles an)
create table if not exists public.push_prefs (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  plans   boolean not null default true,
  timer   boolean not null default true
);
alter table public.push_prefs enable row level security;
drop policy if exists push_prefs_read on public.push_prefs;
create policy push_prefs_read on public.push_prefs for select to authenticated using (user_id = auth.uid());
drop policy if exists push_prefs_ins on public.push_prefs;
create policy push_prefs_ins on public.push_prefs for insert to authenticated with check (user_id = auth.uid());
drop policy if exists push_prefs_upd on public.push_prefs;
create policy push_prefs_upd on public.push_prefs for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
revoke all on public.push_prefs from anon, authenticated;
grant select, insert, update on public.push_prefs to authenticated;

-- Laufende Pausen-Timer (einer pro Person)
create table if not exists public.push_timers (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  fire_at timestamptz not null,
  title   text not null,
  body    text not null
);
alter table public.push_timers enable row level security;
revoke all on public.push_timers from anon, authenticated;

-- Gerät an-/abmelden
create or replace function public.save_push_sub(p_endpoint text, p_p256dh text, p_auth text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_active() then raise exception 'Keine Berechtigung.'; end if;
  insert into push_subs (user_id, endpoint, p256dh, auth) values (auth.uid(), p_endpoint, p_p256dh, p_auth)
  on conflict (endpoint) do update set user_id = auth.uid(), p256dh = excluded.p256dh, auth = excluded.auth;
end $$;
create or replace function public.delete_push_sub(p_endpoint text) returns void
language sql security definer set search_path = public as $$
  delete from push_subs where endpoint = p_endpoint and user_id = auth.uid()
$$;
create or replace function public.has_push_sub(p_endpoint text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from push_subs where endpoint = p_endpoint and user_id = auth.uid())
$$;
create or replace function public.push_gone(p_secret text, p_endpoints text[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_secret is distinct from push_hook_secret() then raise exception 'Verboten'; end if;
  delete from push_subs where endpoint = any(p_endpoints);
end $$;

-- Versand über die Edge Function "push"
create or replace function public.push_send(p_users uuid[], p_title text, p_body text, p_url text default '', p_tag text default null, p_ttl int default 21600)
returns void
language plpgsql security definer set search_path = public, extensions as $$
declare subs jsonb;
begin
  select jsonb_agg(jsonb_build_object('endpoint', endpoint, 'p256dh', p256dh, 'auth', auth))
    into subs from push_subs where user_id = any(p_users);
  if subs is null then return; end if;
  perform net.http_post(
    url     := 'https://oshjdnvdfoaxbbnjhhvk.supabase.co/functions/v1/push',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-hook-secret', push_hook_secret()),
    body    := jsonb_build_object('subs', subs, 'title', left(p_title, 80), 'body', left(p_body, 240),
                                  'url', coalesce(p_url, ''), 'tag', p_tag, 'ttl', p_ttl)
  );
exception when others then
  raise warning 'push_send: %', sqlerrm;
end $$;
revoke all on function public.push_send(uuid[], text, text, text, text, int) from public, anon, authenticated;

create or replace function public.push_test() returns void
language sql security definer set search_path = public as $$
  select push_send(array[auth.uid()], 'Kraftraum', 'Push-Benachrichtigungen funktionieren ✓', '', 'test')
$$;

-- Pausen-Timer: die Website meldet das Pausenende, die Datenbank schickt pünktlich die Benachrichtigung
create or replace function public.schedule_timer(p_seconds int, p_title text, p_body text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_active() then raise exception 'Keine Berechtigung.'; end if;
  if p_seconds is null or p_seconds < 1 or p_seconds > 1800 then raise exception 'Ungültige Zeit.'; end if;
  insert into push_timers (user_id, fire_at, title, body)
  values (auth.uid(), now() + make_interval(secs => p_seconds), left(p_title, 80), left(p_body, 240))
  on conflict (user_id) do update set fire_at = excluded.fire_at, title = excluded.title, body = excluded.body;
end $$;
create or replace function public.cancel_timer() returns void
language sql security definer set search_path = public as $$
  delete from push_timers where user_id = auth.uid()
$$;
create or replace function public.push_due_timers() returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in delete from push_timers where fire_at <= now() + interval '1 second' returning * loop
    perform push_send(array[r.user_id], r.title, r.body, '', 'timer', 300);
  end loop;
end $$;
revoke all on function public.push_due_timers() from public, anon, authenticated;
grant execute on function public.save_push_sub(text, text, text), public.delete_push_sub(text), public.has_push_sub(text),
  public.push_test(), public.schedule_timer(int, text, text), public.cancel_timer() to authenticated;
revoke execute on function public.save_push_sub(text, text, text), public.delete_push_sub(text), public.has_push_sub(text),
  public.push_test(), public.schedule_timer(int, text, text), public.cancel_timer() from anon;

select cron.schedule('kraftraum-pausen-timer', '5 seconds', $$select public.push_due_timers()$$);

-- Neuer Trainingsplan → alle Freigeschalteten (außer dem Ersteller), die das eingeschaltet haben
create or replace function public.push_new_plan() returns trigger
language plpgsql security definer set search_path = public as $$
declare users uuid[]; who text;
begin
  select array_agg(p.id) into users from profiles p left join push_prefs pp on pp.user_id = p.id
  where p.status = 'active' and p.id is distinct from new.created_by and coalesce(pp.plans, true);
  if users is null then return new; end if;
  select first_name || ' ' || last_name into who from profiles where id = new.created_by;
  perform push_send(users, 'Neuer Trainingsplan',
    coalesce(who, 'Jemand') || ' hat „' || new.name || '“ für den ' || to_char(new.plan_date, 'DD.MM.YYYY') || ' erstellt.',
    '#p-' || new.id, 'plan-' || new.id);
  return new;
end $$;
drop trigger if exists plans_push on public.plans;
create trigger plans_push after insert on public.plans for each row execute function public.push_new_plan();


-- Kraftraum · Nachtrag: Aussehen der Pushes + Vorab-Meldung vor Pausenende
-- Einmal im Supabase-SQL-Editor ausführen.

-- Eigene Einstellung pro Person
alter table public.push_prefs add column if not exists design jsonb;

-- Zwei Timer pro Person: 'pre' (kurz vorher) und 'main' (Pause vorbei)
alter table public.push_timers add column if not exists kind text not null default 'main';
alter table public.push_timers drop constraint if exists push_timers_pkey;
alter table public.push_timers add primary key (user_id, kind);

create or replace function public.schedule_timer2(p_seconds int, p_title text, p_body text, p_kind text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_active() then raise exception 'Keine Berechtigung.'; end if;
  if p_seconds is null or p_seconds < 1 or p_seconds > 1800 then raise exception 'Ungültige Zeit.'; end if;
  if p_kind not in ('pre','main') then raise exception 'Ungültige Art.'; end if;
  insert into push_timers (user_id, kind, fire_at, title, body)
  values (auth.uid(), p_kind, now() + make_interval(secs => p_seconds), left(p_title, 80), left(p_body, 240))
  on conflict (user_id, kind) do update set fire_at = excluded.fire_at, title = excluded.title, body = excluded.body;
end $$;

-- alte Funktion bleibt nutzbar (= Pause vorbei)
create or replace function public.schedule_timer(p_seconds int, p_title text, p_body text) returns void
language sql security definer set search_path = public as $$
  select public.schedule_timer2(p_seconds, p_title, p_body, 'main')
$$;

create or replace function public.cancel_timer_kind(p_kind text) returns void
language sql security definer set search_path = public as $$
  delete from push_timers where user_id = auth.uid() and kind = p_kind
$$;

revoke all on function public.schedule_timer2(int, text, text, text), public.cancel_timer_kind(text) from public, anon;
grant execute on function public.schedule_timer2(int, text, text, text), public.cancel_timer_kind(text) to authenticated;
