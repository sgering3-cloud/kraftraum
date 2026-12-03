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
