-- =====================================================================
--  Kraftraum – Datenbank
--  Einmal komplett im Supabase "SQL Editor" einfügen und auf "Run" tippen.
-- =====================================================================

-- ---------- Tabellen ----------------------------------------------------

create table public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  first_name  text not null check (char_length(first_name) between 1 and 40),
  last_name   text not null check (char_length(last_name) between 1 and 40),
  email       text not null,
  status      text not null default 'pending' check (status in ('pending','active')),
  is_admin    boolean not null default false,
  is_super    boolean not null default false,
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

-- ---------- Hilfsfunktionen --------------------------------------------

create or replace function public.me_active() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and status = 'active')
$$;

create or replace function public.me_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and status = 'active' and is_admin)
$$;

-- ---------- Registrierung: Profil anlegen (erster Nutzer = Admin) --------

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare first_user boolean;
begin
  lock table profiles in exclusive mode;
  select not exists (select 1 from profiles) into first_user;
  insert into profiles (id, first_name, last_name, email, status, is_admin, is_super)
  values (
    new.id,
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'first_name'), ''), 'Unbekannt'),
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'last_name'), ''), '-'),
    new.email,
    case when first_user then 'active' else 'pending' end,
    first_user, first_user);
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users for each row execute function public.handle_new_user();

-- ---------- Zugänge verwalten (nur Admins) -------------------------------

create or replace function public.approve_user(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_admin() then raise exception 'Keine Berechtigung.'; end if;
  update profiles set status = 'active' where id = p_id;
end $$;

create or replace function public.set_admin(p_id uuid, p_admin boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not me_admin() then raise exception 'Keine Berechtigung.'; end if;
  if p_id = auth.uid() then raise exception 'Du kannst deine eigenen Rechte nicht ändern.'; end if;
  update profiles set is_admin = p_admin where id = p_id and not is_super and status = 'active';
end $$;

create or replace function public.remove_user(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if not me_admin() then raise exception 'Keine Berechtigung.'; end if;
  if p_id = auth.uid() then raise exception 'Du kannst dich nicht selbst entfernen.'; end if;
  if exists (select 1 from profiles where id = p_id and is_super) then
    raise exception 'Der Haupt-Admin kann nicht entfernt werden.'; end if;
  delete from auth.users where id = p_id;
end $$;

revoke execute on function public.approve_user(uuid), public.set_admin(uuid, boolean),
  public.remove_user(uuid) from public, anon;
grant execute on function public.approve_user(uuid), public.set_admin(uuid, boolean),
  public.remove_user(uuid) to authenticated;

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

-- Profile: eigenes immer, alle anderen nur für freigegebene Nutzer. Änderungen nur über die Funktionen oben.
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or me_active());

-- Übungen: alle Freigegebenen lesen, anlegen und bearbeiten; löschen darf der Ersteller oder ein Admin.
create policy ex_read   on public.exercises for select to authenticated using (me_active());
create policy ex_insert on public.exercises for insert to authenticated with check (me_active());
create policy ex_update on public.exercises for update to authenticated using (me_active()) with check (me_active());
create policy ex_delete on public.exercises for delete to authenticated
  using (me_active() and (created_by = auth.uid() or me_admin()));

-- Max-Kraft: alle Freigegebenen sehen alles, jeder trägt nur eigene Werte ein und löscht nur eigene (Admins alle).
create policy max_read   on public.maxes for select to authenticated using (me_active());
create policy max_insert on public.maxes for insert to authenticated
  with check (me_active() and user_id = auth.uid());
create policy max_delete on public.maxes for delete to authenticated
  using (me_active() and (user_id = auth.uid() or me_admin()));

-- Scheiben: alle Freigegebenen lesen und ändern.
create policy set_read   on public.settings for select to authenticated using (me_active());
create policy set_update on public.settings for update to authenticated using (me_active()) with check (me_active());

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
  with check (bucket_id = 'uebungen' and public.me_active());
create policy img_delete on storage.objects for delete to authenticated
  using (bucket_id = 'uebungen' and public.me_active());

-- ---------- Live-Aktualisierung ----------------------------------------------

alter publication supabase_realtime add table public.exercises, public.maxes, public.settings;
