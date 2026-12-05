-- =====================================================================
--  Kraftraum · Nachtrag "Teams"
--  Einmal komplett im Supabase "SQL Editor" einfügen und auf "Run" tippen.
--
--  * Teams mit Namen, nur Super-Admins legen sie an / benennen um / löschen.
--  * Mitgliedschaft mit eigenen Rechten pro Team (Trainer in Team A, Sportler in Team B).
--  * Global:  Übungen (Kraft + Stabi), Stangen & Scheiben.
--  * Person:  Max-Kraft und Trainingsbuch – sichtbar in jedem Team, in dem die Person ist.
--  * Team:    Pläne und Fotos.
--  * Bestehende Daten kommen in "Team 1" (Name danach in der App änderbar).
-- =====================================================================

-- ---------- Tabellen ------------------------------------------------------

create table if not exists public.teams (
  id         uuid primary key default gen_random_uuid(),
  name       text not null unique check (char_length(trim(name)) between 1 and 40),
  created_at timestamptz not null default now()
);

create table if not exists public.team_members (
  team_id    uuid not null references public.teams(id) on delete cascade,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  perms      jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  primary key (team_id, user_id)
);
create index if not exists team_members_user on public.team_members (user_id);

alter table public.profiles add column if not exists req_team uuid references public.teams(id) on delete set null;
alter table public.plans    add column if not exists team_id  uuid references public.teams(id) on delete cascade;
alter table public.photos   add column if not exists team_id  uuid references public.teams(id) on delete cascade;
create index if not exists plans_team  on public.plans  (team_id, plan_date desc);
create index if not exists photos_team on public.photos (team_id, taken_on desc);

-- ---------- Bestehende Daten -> "Team 1" ---------------------------------

do $$
declare t uuid;
begin
  select id into t from public.teams order by created_at limit 1;
  if t is null then
    insert into public.teams (name) values ('Team 1') returning id into t;
  end if;
  insert into public.team_members (team_id, user_id, perms)
    select t, p.id, case when p.is_super then '{}'::jsonb else coalesce(p.perms, '{}'::jsonb) end
    from public.profiles p where p.status = 'active'
  on conflict do nothing;
  update public.profiles set req_team = t where status = 'pending' and req_team is null;
  update public.plans  set team_id = t where team_id is null;
  update public.photos set team_id = t where team_id is null;
end $$;

alter table public.plans  alter column team_id set not null;
alter table public.photos alter column team_id set not null;

-- ---------- Hilfsfunktionen -----------------------------------------------

-- Bin ich (aktiv) in diesem Team? Super-Admins: immer.
create or replace function public.in_team(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select me_active() and (me_super() or exists (
    select 1 from team_members where team_id = t and user_id = auth.uid()))
$$;

-- Habe ich in diesem Team das Recht p?
create or replace function public.me_tperm(t uuid, p text) returns boolean
language sql stable security definer set search_path = public as $$
  select me_active() and (me_super() or exists (
    select 1 from team_members where team_id = t and user_id = auth.uid()
      and coalesce((perms ->> p)::boolean, false)))
$$;

-- Habe ich das Recht p in irgendeinem meiner Teams? (für globale Dinge wie Übungen)
create or replace function public.me_perm(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select me_active() and (me_super() or exists (
    select 1 from team_members where user_id = auth.uid()
      and coalesce((perms ->> p)::boolean, false)))
$$;

-- Bin ich mit Person u in einem gemeinsamen Team?
create or replace function public.shares_team(u uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select me_active() and exists (
    select 1 from team_members a join team_members b on a.team_id = b.team_id
    where a.user_id = auth.uid() and b.user_id = u)
$$;

-- Habe ich das Recht p in einem Team, in dem auch Person u ist?
create or replace function public.shares_team_perm(u uuid, p text) returns boolean
language sql stable security definer set search_path = public as $$
  select me_active() and exists (
    select 1 from team_members a join team_members b on a.team_id = b.team_id
    where a.user_id = auth.uid() and b.user_id = u
      and coalesce((a.perms ->> p)::boolean, false))
$$;

revoke execute on function public.in_team(uuid), public.me_tperm(uuid, text), public.shares_team(uuid),
  public.shares_team_perm(uuid, text) from public, anon;
grant execute on function public.in_team(uuid), public.me_tperm(uuid, text), public.shares_team(uuid),
  public.shares_team_perm(uuid, text) to authenticated;

-- ---------- Zugriffsregeln: Teams ------------------------------------------

alter table public.teams enable row level security;
alter table public.team_members enable row level security;

drop policy if exists teams_read on public.teams;
create policy teams_read on public.teams for select to authenticated using (in_team(id));
drop policy if exists teams_insert on public.teams;
create policy teams_insert on public.teams for insert to authenticated with check (me_super());
drop policy if exists teams_update on public.teams;
create policy teams_update on public.teams for update to authenticated using (me_super()) with check (me_super());
drop policy if exists teams_delete on public.teams;
create policy teams_delete on public.teams for delete to authenticated using (me_super());
revoke all on public.teams from anon;
grant select, insert, update, delete on public.teams to authenticated;

-- Mitglieder: nur die eigenen Teams sind sichtbar. Ändern nur über die Funktionen unten.
drop policy if exists tm_read on public.team_members;
create policy tm_read on public.team_members for select to authenticated
  using (user_id = auth.uid() or in_team(team_id));
revoke all on public.team_members from anon, authenticated;
grant select on public.team_members to authenticated;

-- ---------- Zugriffsregeln: Personen, Max-Kraft, Trainingsbuch -------------

drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or me_super() or shares_team(id)
         or (status = 'pending' and req_team is not null and me_tperm(req_team, 'users')));

drop policy if exists max_read on public.maxes;
create policy max_read on public.maxes for select to authenticated
  using (user_id = auth.uid() or me_super() or shares_team(user_id));
drop policy if exists max_delete on public.maxes;
create policy max_delete on public.maxes for delete to authenticated
  using ((me_perm('max') and user_id = auth.uid()) or me_super() or shares_team_perm(user_id, 'maxall'));

drop policy if exists ws_read on public.workout_sets;
create policy ws_read on public.workout_sets for select to authenticated
  using (me_active() and (user_id = auth.uid() or me_super() or shares_team_perm(user_id, 'buch')));

-- ---------- Zugriffsregeln: Pläne und Fotos (pro Team) ---------------------

drop policy if exists plans_read on public.plans;
create policy plans_read on public.plans for select to authenticated using (in_team(team_id));
drop policy if exists plans_insert on public.plans;
create policy plans_insert on public.plans for insert to authenticated with check (in_team(team_id));
drop policy if exists plans_update on public.plans;
create policy plans_update on public.plans for update to authenticated
  using (in_team(team_id) and (created_by = auth.uid() or me_tperm(team_id, 'plans')))
  with check (in_team(team_id));
drop policy if exists plans_delete on public.plans;
create policy plans_delete on public.plans for delete to authenticated
  using (in_team(team_id) and (created_by = auth.uid() or me_tperm(team_id, 'plans')));

drop policy if exists photos_read on public.photos;
create policy photos_read on public.photos for select to authenticated using (in_team(team_id));
drop policy if exists photos_insert on public.photos;
create policy photos_insert on public.photos for insert to authenticated
  with check (in_team(team_id) and created_by = auth.uid());
drop policy if exists photos_update on public.photos;
create policy photos_update on public.photos for update to authenticated
  using (in_team(team_id) and (created_by = auth.uid() or me_tperm(team_id, 'fotos'))) with check (in_team(team_id));
drop policy if exists photos_delete on public.photos;
create policy photos_delete on public.photos for delete to authenticated
  using (in_team(team_id) and (created_by = auth.uid() or me_tperm(team_id, 'fotos')));

-- Fotodateien: nur lesbar, wenn das Foto zu einem meiner Teams gehört
drop policy if exists fotos_read on storage.objects;
create policy fotos_read on storage.objects for select to authenticated
  using (bucket_id = 'fotos' and (owner = auth.uid() or exists (
    select 1 from public.photos ph where (ph.path = name or ph.thumb = name) and public.in_team(ph.team_id))));

-- ---------- Registrierung: Wunsch-Team -------------------------------------

-- Teamnamen für die Auswahl beim Registrieren
create or replace function public.public_teams() returns table (id uuid, name text)
language sql stable security definer set search_path = public as $$
  select id, name from teams order by name
$$;
grant execute on function public.public_teams() to anon, authenticated;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare first_user boolean; base text; cand text; i int := 2; t uuid; tt text;
begin
  lock table profiles in exclusive mode;
  select not exists (select 1 from profiles) into first_user;
  base := lower(trim(coalesce(nullif(trim(new.raw_user_meta_data ->> 'username'), ''),
            trim(new.raw_user_meta_data ->> 'first_name') || ' ' || trim(new.raw_user_meta_data ->> 'last_name'))));
  base := trim(left(regexp_replace(regexp_replace(base, '[^a-z0-9äöüß._ -]', '', 'g'), '\s+', ' ', 'g'), 26));
  if char_length(base) < 3 then base := 'nutzer'; end if;
  cand := base;
  while exists (select 1 from profiles where username = cand) loop
    cand := base || ' ' || i; i := i + 1;
  end loop;
  tt := new.raw_user_meta_data ->> 'team';
  if tt ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select id into t from teams where id = tt::uuid;
  end if;
  insert into profiles (id, username, first_name, last_name, phone, email, status, is_super, req_team)
  values (
    new.id, cand,
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'first_name'), ''), 'Unbekannt'),
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'last_name'), ''), '-'),
    nullif(trim(new.raw_user_meta_data ->> 'phone'), ''),
    new.email,
    case when first_user then 'active' else 'pending' end,
    first_user, t);
  return new;
end $$;

-- ---------- Mitglieder verwalten --------------------------------------------

-- Anfrage freischalten und ins Team aufnehmen
create or replace function public.approve_member(p_id uuid, p_team uuid, p_perms jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_tperm(p_team, 'users') then raise exception 'Keine Berechtigung.'; end if;
  if not me_super() then
    if not exists (select 1 from profiles where id = p_id and status = 'pending' and req_team = p_team) then
      raise exception 'Diese Anfrage gehört nicht zu deinem Team.'; end if;
    p_perms := coalesce(p_perms, '{}'::jsonb) - 'users';
  end if;
  update profiles set status = 'active', req_team = null where id = p_id and not is_super;
  insert into team_members (team_id, user_id, perms) values (p_team, p_id, coalesce(p_perms, '{}'::jsonb))
  on conflict (team_id, user_id) do update set perms = excluded.perms;
end $$;

-- Rechte im Team setzen bzw. (nur Super-Admin) jemanden ins Team aufnehmen
create or replace function public.set_member(p_team uuid, p_id uuid, p_perms jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_tperm(p_team, 'users') then raise exception 'Keine Berechtigung.'; end if;
  if not me_super() then
    if not exists (select 1 from team_members where team_id = p_team and user_id = p_id) then
      raise exception 'Nur der Super-Admin kann Personen einem Team zuordnen.'; end if;
    p_perms := (coalesce(p_perms, '{}'::jsonb) - 'users') || jsonb_build_object('users',
      coalesce((select (perms ->> 'users')::boolean from team_members where team_id = p_team and user_id = p_id), false));
  end if;
  if exists (select 1 from profiles where id = p_id and status = 'pending') then
    update profiles set status = 'active', req_team = null where id = p_id;
  end if;
  insert into team_members (team_id, user_id, perms) values (p_team, p_id, coalesce(p_perms, '{}'::jsonb))
  on conflict (team_id, user_id) do update set perms = excluded.perms;
end $$;

-- Aus einem Team nehmen (das Konto bleibt bestehen)
create or replace function public.remove_member(p_team uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_tperm(p_team, 'users') then raise exception 'Keine Berechtigung.'; end if;
  if not me_super() then
    if p_id = auth.uid() then raise exception 'Du kannst dich nicht selbst entfernen.'; end if;
    if exists (select 1 from profiles where id = p_id and is_super) then
      raise exception 'Der SuperAdmin kann nicht entfernt werden.'; end if;
    if exists (select 1 from team_members where team_id = p_team and user_id = p_id
               and coalesce((perms ->> 'users')::boolean, false)) then
      raise exception 'Nur der SuperAdmin kann Verwalter entfernen.'; end if;
  end if;
  delete from team_members where team_id = p_team and user_id = p_id;
end $$;

-- Konto ganz löschen: Super-Admin; Team-Verwalter nur offene Anfragen für ihr Team
create or replace function public.remove_user(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if p_id = auth.uid() then raise exception 'Du kannst dich nicht selbst entfernen.'; end if;
  if exists (select 1 from profiles where id = p_id and is_super) then
    raise exception 'Der SuperAdmin kann nicht entfernt werden.'; end if;
  if not me_super() and not exists (
    select 1 from profiles where id = p_id and status = 'pending' and req_team is not null and me_tperm(req_team, 'users')) then
    raise exception 'Keine Berechtigung.'; end if;
  delete from auth.users where id = p_id;
end $$;

revoke execute on function public.approve_member(uuid, uuid, jsonb), public.set_member(uuid, uuid, jsonb),
  public.remove_member(uuid, uuid), public.remove_user(uuid) from public, anon;
grant execute on function public.approve_member(uuid, uuid, jsonb), public.set_member(uuid, uuid, jsonb),
  public.remove_member(uuid, uuid), public.remove_user(uuid) to authenticated;

-- ---------- Push bei neuem Plan: nur an das eigene Team ---------------------

create or replace function public.push_new_plan() returns trigger
language plpgsql security definer set search_path = public as $$
declare users uuid[]; who text;
begin
  select array_agg(p.id) into users from team_members m join profiles p on p.id = m.user_id
    left join push_prefs pp on pp.user_id = p.id
  where m.team_id = new.team_id and p.status = 'active' and p.id is distinct from new.created_by and coalesce(pp.plans, true);
  if users is null then return new; end if;
  select first_name || ' ' || last_name into who from profiles where id = new.created_by;
  perform push_send(users, 'Neuer Trainingsplan',
    coalesce(who, 'Jemand') || ' hat „' || new.name || '“ für den ' || to_char(new.plan_date, 'DD.MM.YYYY') || ' erstellt.',
    '#p-' || new.id, 'plan-' || new.id);
  return new;
end $$;

-- ---------- Live-Aktualisierung --------------------------------------------

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'teams') then
    alter publication supabase_realtime add table public.teams; end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'team_members') then
    alter publication supabase_realtime add table public.team_members; end if;
end $$;
