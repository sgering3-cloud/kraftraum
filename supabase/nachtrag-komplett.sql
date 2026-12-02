-- Kraftraum – alle Nachträge in einem (Zugänge, Registrierung, Trainingspläne)
alter table public.profiles add column username text, add column phone text,
  add column perms jsonb not null default '{}'::jsonb;

-- Bestehende Konten: Benutzername aus der E-Mail, Admins bekommen alle Rechte, alle anderen Sportler-Rechte
do $$
declare r record; base text; cand text;
begin
  for r in select id, email from public.profiles order by created_at loop
    base := left(regexp_replace(lower(split_part(r.email, '@', 1)), '[^a-z0-9._-]', '', 'g'), 24);
    if char_length(base) < 3 then base := 'nutzer'; end if;
    cand := base;
    if exists (select 1 from public.profiles where username = cand) then
      cand := base || '-' || left(r.id::text, 4); end if;
    update public.profiles set username = cand where id = r.id;
  end loop;
end $$;
update public.profiles set perms = case when is_admin
  then '{"label":"Admin","max":true,"exercises":true,"plates":true,"maxall":true,"users":true}'::jsonb
  else '{"label":"Sportler","max":true}'::jsonb end
where not is_super;

alter table public.profiles alter column username set not null,
  add constraint profiles_username_key unique (username),
  add constraint profiles_username_check check (username ~ '^[a-z0-9äöüß._ -]{3,30}$' and username = trim(username)),
  add constraint profiles_phone_check check (phone is null or char_length(phone) between 5 and 30);

-- ---------- Alte Regeln und Funktionen entfernen -------------------------

drop policy ex_insert on public.exercises;
drop policy ex_update on public.exercises;
drop policy ex_delete on public.exercises;
drop policy max_insert on public.maxes;
drop policy max_delete on public.maxes;
drop policy set_update on public.settings;
drop policy img_insert on storage.objects;
drop policy img_delete on storage.objects;
drop function public.approve_user(uuid);
drop function public.set_admin(uuid, boolean);
drop function public.me_admin();
alter table public.profiles drop column is_admin;

-- ---------- Rechte des angemeldeten Nutzers ------------------------------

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

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare first_user boolean;
begin
  lock table profiles in exclusive mode;
  select not exists (select 1 from profiles) into first_user;
  insert into profiles (id, username, first_name, last_name, phone, email, status, is_super)
  values (
    new.id,
    lower(trim(new.raw_user_meta_data ->> 'username')),
    trim(new.raw_user_meta_data ->> 'first_name'),
    trim(new.raw_user_meta_data ->> 'last_name'),
    nullif(trim(new.raw_user_meta_data ->> 'phone'), ''),
    new.email,
    case when first_user then 'active' else 'pending' end,
    first_user);
  return new;
end $$;

create or replace function public.login_email(p_username text) returns text
language sql stable security definer set search_path = public, auth as $$
  select u.email from auth.users u join profiles p on p.id = u.id
  where p.username = lower(trim(p_username))
$$;

create or replace function public.username_free(p_username text) returns boolean
language sql stable security definer set search_path = public as $$
  select not exists (select 1 from profiles where username = lower(trim(p_username)))
$$;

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

-- ---------- Neue Zugriffsregeln ---------------------------------------------

create policy ex_insert on public.exercises for insert to authenticated with check (me_perm('exercises'));
create policy ex_update on public.exercises for update to authenticated using (me_perm('exercises')) with check (me_perm('exercises'));
create policy ex_delete on public.exercises for delete to authenticated using (me_perm('exercises'));
create policy max_insert on public.maxes for insert to authenticated
  with check (me_perm('max') and user_id = auth.uid());
create policy max_delete on public.maxes for delete to authenticated
  using ((me_perm('max') and user_id = auth.uid()) or me_perm('maxall'));
create policy set_update on public.settings for update to authenticated using (me_perm('plates')) with check (me_perm('plates'));
create policy img_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'uebungen' and public.me_perm('exercises'));
create policy img_delete on storage.objects for delete to authenticated
  using (bucket_id = 'uebungen' and public.me_perm('exercises'));

alter publication supabase_realtime add table public.profiles;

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

drop table if exists public.plans cascade;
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
