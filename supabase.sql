-- =====================================================================
--  Kraftraum – Datenbank (komplette Neuinstallation)
--  Einmal komplett im Supabase "SQL Editor" einfügen und auf "Run" tippen.
--  Für ein bestehendes Projekt stattdessen die Nachträge im Ordner supabase/ nutzen.
-- =====================================================================

-- ---------- Tabellen ----------------------------------------------------

create table public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  username    text not null unique check (username ~ '^[a-z0-9äöüß._ -]{3,30}$' and username = trim(username)),
  first_name  text not null check (char_length(first_name) between 1 and 40),
  last_name   text not null check (char_length(last_name) between 1 and 40),
  phone       text check (phone is null or char_length(phone) between 5 and 30),
  email       text not null,
  status      text not null default 'pending' check (status in ('pending','active')),
  is_super    boolean not null default false,
  perms       jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);

create table public.exercises (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(trim(name)) between 1 and 80),
  description text check (char_length(description) <= 2000),
  bar_kg      numeric(5,2) not null default 10 check (bar_kg >= 0 and bar_kg < 100),
  image_path  text check (image_path ~ '^[a-z0-9-]+\.jpg$'),
  created_by  uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create table public.maxes (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  exercise_id uuid not null references public.exercises(id) on delete cascade,
  kg          numeric(6,2) not null check (kg > 0 and kg < 1000),
  created_at  timestamptz not null default now()
);
create index maxes_user_ex on public.maxes (user_id, exercise_id, created_at desc);

create table public.settings (
  id          int primary key default 1 check (id = 1),
  plates      numeric[] not null default '{25,20,15,10,5,2.5,1.25}'
              check (cardinality(plates) between 1 and 12
                     and plates <@ '{25,20,15,10,5,2.5,1.25,0.5}'::numeric[])
);
insert into public.settings default values;

-- ---------- Rechte des angemeldeten Nutzers ------------------------------
-- Rechte: max (eigene Max-Kraft), exercises (Übungen verwalten), plates (Scheiben),
--         maxall (Max-Werte anderer löschen), users (Zugänge verwalten)

create or replace function public.me_active() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and status = 'active')
$$;

create or replace function public.me_perm(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((
    select is_super or coalesce((perms ->> p)::boolean, false)
    from profiles where id = auth.uid() and status = 'active'), false)
$$;

create or replace function public.me_super() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_super from profiles where id = auth.uid() and status = 'active'), false)
$$;

-- ---------- Registrierung: Profil anlegen (erster Nutzer = SuperAdmin) ---

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare first_user boolean; base text; cand text; i int := 2;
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
  insert into profiles (id, username, first_name, last_name, phone, email, status, is_super)
  values (
    new.id, cand,
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'first_name'), ''), 'Unbekannt'),
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'last_name'), ''), '-'),
    nullif(trim(new.raw_user_meta_data ->> 'phone'), ''),
    new.email,
    case when first_user then 'active' else 'pending' end,
    first_user);
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users for each row execute function public.handle_new_user();

-- ---------- Login mit Benutzername --------------------------------------

create or replace function public.login_email(p_username text) returns text
language sql stable security definer set search_path = public, auth as $$
  select u.email from auth.users u join profiles p on p.id = u.id
  where p.username = lower(trim(p_username))
$$;

create or replace function public.username_free(p_username text) returns boolean
language sql stable security definer set search_path = public as $$
  select not exists (select 1 from profiles where username = lower(trim(p_username)))
$$;

-- ---------- Eigenes Konto ändern ----------------------------------------

create or replace function public.update_me(p_first text, p_last text, p_phone text, p_username text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Nicht angemeldet.'; end if;
  if exists (select 1 from profiles where username = lower(trim(p_username)) and id <> auth.uid()) then
    raise exception 'Dieser Benutzername ist schon vergeben.'; end if;
  update profiles set first_name = trim(p_first), last_name = trim(p_last),
    phone = nullif(trim(p_phone), ''), username = lower(trim(p_username))
  where id = auth.uid();
end $$;

-- ---------- Zugänge verwalten (nur mit Recht "users") --------------------

create or replace function public.approve_user(p_id uuid, p_perms jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_perm('users') then raise exception 'Keine Berechtigung.'; end if;
  if not me_super() then p_perms := coalesce(p_perms, '{}'::jsonb) - 'users'; end if;
  update profiles set status = 'active', perms = coalesce(p_perms, '{}'::jsonb)
  where id = p_id and not is_super;
end $$;

create or replace function public.set_perms(p_id uuid, p_perms jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_perm('users') then raise exception 'Keine Berechtigung.'; end if;
  if not me_super() then
    p_perms := (coalesce(p_perms, '{}'::jsonb) - 'users') || jsonb_build_object('users',
      coalesce((select (perms ->> 'users')::boolean from profiles where id = p_id), false));
  end if;
  update profiles set perms = coalesce(p_perms, '{}'::jsonb) where id = p_id and not is_super;
end $$;

create or replace function public.remove_user(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if not me_perm('users') then raise exception 'Keine Berechtigung.'; end if;
  if p_id = auth.uid() then raise exception 'Du kannst dich nicht selbst entfernen.'; end if;
  if exists (select 1 from profiles where id = p_id and is_super) then
    raise exception 'Der SuperAdmin kann nicht entfernt werden.'; end if;
  if not me_super() and exists (select 1 from profiles where id = p_id and coalesce((perms ->> 'users')::boolean, false)) then
    raise exception 'Nur der SuperAdmin kann Verwalter entfernen.'; end if;
  delete from auth.users where id = p_id;
end $$;

revoke execute on function public.approve_user(uuid, jsonb), public.set_perms(uuid, jsonb),
  public.remove_user(uuid), public.update_me(text, text, text, text) from public, anon;
grant execute on function public.approve_user(uuid, jsonb), public.set_perms(uuid, jsonb),
  public.remove_user(uuid), public.update_me(text, text, text, text) to authenticated;
grant execute on function public.login_email(text), public.username_free(text) to anon, authenticated;

-- ---------- Zeitstempel bei Änderungen ---------------------------------

create or replace function public.touch() returns trigger language plpgsql as $$
begin new.updated_at := now(); new.created_by := old.created_by; new.created_at := old.created_at; return new; end $$;
create trigger exercises_touch before update on public.exercises
  for each row execute function public.touch();

-- ---------- Zugriffsregeln (Row Level Security) ----------------------------

alter table public.profiles  enable row level security;
alter table public.exercises enable row level security;
alter table public.maxes     enable row level security;
alter table public.settings  enable row level security;

-- Profile: eigenes immer, alle anderen für Freigeschaltete. Änderungen nur über die Funktionen oben.
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or me_active());

-- Übungen: alle Freigeschalteten lesen, Recht "exercises" verwaltet.
create policy ex_read   on public.exercises for select to authenticated using (me_active());
create policy ex_insert on public.exercises for insert to authenticated with check (me_perm('exercises'));
create policy ex_update on public.exercises for update to authenticated using (me_perm('exercises')) with check (me_perm('exercises'));
create policy ex_delete on public.exercises for delete to authenticated using (me_perm('exercises'));

-- Max-Kraft: alle Freigeschalteten sehen alles. Recht "max": eigene Werte eintragen und löschen.
-- Recht "maxall": Werte anderer löschen.
create policy max_read   on public.maxes for select to authenticated using (me_active());
create policy max_insert on public.maxes for insert to authenticated
  with check (me_perm('max') and user_id = auth.uid());
create policy max_delete on public.maxes for delete to authenticated
  using ((me_perm('max') and user_id = auth.uid()) or me_perm('maxall'));

-- Scheiben: alle Freigeschalteten lesen, Recht "plates" ändert.
create policy set_read   on public.settings for select to authenticated using (me_active());
create policy set_update on public.settings for update to authenticated using (me_perm('plates')) with check (me_perm('plates'));

grant select on public.profiles to authenticated;
grant select, insert, update, delete on public.exercises to authenticated;
grant select, insert, delete on public.maxes to authenticated;
grant select, update on public.settings to authenticated;
revoke all on public.profiles, public.exercises, public.maxes, public.settings from anon;

-- ---------- Bilder (Supabase Storage) ------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('uebungen', 'uebungen', true, 2097152, array['image/jpeg'])
on conflict (id) do nothing;

create policy img_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'uebungen' and public.me_perm('exercises'));
create policy img_delete on storage.objects for delete to authenticated
  using (bucket_id = 'uebungen' and public.me_perm('exercises'));

-- ---------- Live-Aktualisierung ----------------------------------------------

alter publication supabase_realtime add table public.exercises, public.maxes, public.settings, public.profiles;

-- ---------- Trainingspläne ----------------------------------------------------
create table public.plans (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(trim(name)) between 1 and 80),
  plan_date   date not null default current_date,
  for_whom    text check (char_length(for_whom) <= 60),
  category    text check (category in ('MK','SK','HT','KA')),
  data        jsonb not null default '{}'::jsonb check (pg_column_size(data) < 200000),
  created_by  uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index plans_date on public.plans (plan_date desc);

create trigger plans_touch before update on public.plans
  for each row execute function public.touch();

alter table public.plans enable row level security;

-- Alle Freigeschalteten sehen und erstellen Pläne. Ändern/Löschen: Ersteller oder Recht "plans".
create policy plans_read   on public.plans for select to authenticated using (me_active());
create policy plans_insert on public.plans for insert to authenticated with check (me_active());
create policy plans_update on public.plans for update to authenticated
  using (me_active() and (created_by = auth.uid() or me_perm('plans')))
  with check (me_active());
create policy plans_delete on public.plans for delete to authenticated
  using (me_active() and (created_by = auth.uid() or me_perm('plans')));

grant select, insert, update, delete on public.plans to authenticated;
revoke all on public.plans from anon;

-- Trainer und Admins dürfen ab jetzt auch Pläne anderer bearbeiten
update public.profiles set perms = perms || '{"plans":true}'::jsonb
where perms ->> 'label' in ('Trainer','Admin');

alter publication supabase_realtime add table public.plans;

-- ---------- App auf dem Home-Bildschirm ----------
alter table public.profiles add column if not exists app_installed boolean not null default false;
create or replace function public.mark_app_installed() returns void
language sql security definer set search_path = public as $$
  update profiles set app_installed = true where id = auth.uid() and not app_installed
$$;
revoke execute on function public.mark_app_installed() from public, anon;
grant execute on function public.mark_app_installed() to authenticated;

-- ---------- Fotos ----------
create table if not exists public.photos (
  id          uuid primary key default gen_random_uuid(),
  path        text not null unique check (path ~ '^[a-z0-9-]+\.jpg$'),
  thumb       text not null check (thumb ~ '^[a-z0-9-]+\.jpg$'),
  plan_id     uuid references public.plans(id) on delete set null,
  caption     text check (char_length(caption) <= 200),
  taken_on    date not null default current_date,
  width       int,
  height      int,
  created_by  uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index if not exists photos_taken on public.photos (taken_on desc, created_at desc);

alter table public.photos enable row level security;
drop policy if exists photos_read on public.photos;
create policy photos_read on public.photos for select to authenticated using (me_active());
drop policy if exists photos_insert on public.photos;
create policy photos_insert on public.photos for insert to authenticated with check (me_active() and created_by = auth.uid());
drop policy if exists photos_update on public.photos;
create policy photos_update on public.photos for update to authenticated
  using (me_active() and (created_by = auth.uid() or me_perm('fotos'))) with check (me_active());
drop policy if exists photos_delete on public.photos;
create policy photos_delete on public.photos for delete to authenticated
  using (me_active() and (created_by = auth.uid() or me_perm('fotos')));
grant select, insert, update, delete on public.photos to authenticated;
revoke all on public.photos from anon;

-- Privater Speicher: nur Freigeschaltete sehen die Fotos
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos', 'fotos', false, 8388608, array['image/jpeg'])
on conflict (id) do nothing;

drop policy if exists fotos_read on storage.objects;
create policy fotos_read on storage.objects for select to authenticated
  using (bucket_id = 'fotos' and public.me_active());
drop policy if exists fotos_insert on storage.objects;
create policy fotos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'fotos' and public.me_active());
drop policy if exists fotos_delete on storage.objects;
create policy fotos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and public.me_active() and (owner = auth.uid() or public.me_perm('fotos')));

-- Trainer und Admins dürfen auch Fotos anderer löschen
update public.profiles set perms = perms || '{"fotos":true}'::jsonb
where perms ->> 'label' in ('Trainer','Admin');

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'photos') then
    alter publication supabase_realtime add table public.photos;
  end if;
end $$;

-- ---------- Stabi-Übungen ----------
alter table public.exercises add column if not exists kind text not null default 'kraft' check (kind in ('kraft','stabi'));
-- Übungen aus den bisherigen Plänen, die eher Stabi sind, umstellen
update public.exercises set kind = 'stabi', bar_kg = 0 where name in (
  'Situps','Knieheben im Liegen','Flutter Kicks','Aufzug mit Beckenlift','Seitstütz mit Eindrehen','Seitstütz mit Beinheben',
  'Superman mit Gewicht','Plank','Jumping Lunges','Einarmiges Schulterdrücken auf einem Bein','Swiss Ball Knee Tuck','Russian Twist','Der Bär (statisch)');

-- ---------- Trainingsbuch ----------
create table if not exists public.workout_sets (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  session_id   uuid not null,
  session_date date not null default current_date,
  plan_id      uuid references public.plans(id) on delete set null,
  plan_name    text check (char_length(plan_name) <= 80),
  item_idx     int not null check (item_idx between 0 and 99),
  exercise_id  uuid references public.exercises(id) on delete set null,
  ex_name      text not null check (char_length(ex_name) <= 80),
  set_no       int not null check (set_no between 1 and 20),
  planned_kg   numeric(6,2),
  kg           numeric(6,2) check (kg is null or (kg >= 0 and kg < 1000)),
  reps         int check (reps is null or reps between 0 and 999),
  planned_reps text check (char_length(planned_reps) <= 20),
  done_at      timestamptz not null default now(),
  unique (session_id, item_idx, set_no)
);
create index if not exists workout_sets_user on public.workout_sets (user_id, done_at desc);
create index if not exists workout_sets_ex on public.workout_sets (user_id, exercise_id, done_at desc);

alter table public.workout_sets enable row level security;
drop policy if exists ws_read on public.workout_sets;
create policy ws_read on public.workout_sets for select to authenticated
  using (me_active() and (user_id = auth.uid() or me_perm('buch')));
drop policy if exists ws_insert on public.workout_sets;
create policy ws_insert on public.workout_sets for insert to authenticated
  with check (me_active() and user_id = auth.uid());
drop policy if exists ws_update on public.workout_sets;
create policy ws_update on public.workout_sets for update to authenticated
  using (me_active() and user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists ws_delete on public.workout_sets;
create policy ws_delete on public.workout_sets for delete to authenticated
  using (me_active() and user_id = auth.uid());
grant select, insert, update, delete on public.workout_sets to authenticated;
revoke all on public.workout_sets from anon;

-- Trainer und Admins dürfen die Trainingsbücher aller ansehen
update public.profiles set perms = perms || '{"buch":true}'::jsonb
where perms ->> 'label' in ('Trainer','Admin');


-- Kraftraum · Nachtrag: Stangen & Scheiben (Kleinhantel, 10/15/20-kg-Stange)
-- Einmal im Supabase-SQL-Editor ausführen.

alter table public.settings  add column if not exists bars jsonb;
alter table public.exercises add column if not exists bar_type text
  check (bar_type in ('kh','10','15','20','0'));

-- Bestehende Übungen zuordnen (nach bisherigem Stangengewicht)
update public.exercises set bar_type = case
  when bar_kg = 0  then '0'
  when bar_kg = 15 then '15'
  when bar_kg = 20 then '20'
  else '10' end
where bar_type is null;

-- Nur Super-Admins dürfen die Einstellungen (Scheiben) ändern
drop policy if exists set_update on public.settings;
create policy set_update on public.settings for update to authenticated
  using (public.me_super()) with check (public.me_super());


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
