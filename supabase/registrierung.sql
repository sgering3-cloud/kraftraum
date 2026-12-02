-- Kraftraum – Nachtrag "Einfache Registrierung"
-- Benutzername wird automatisch aus Vor- und Nachname gebildet (bei Doppelung mit Zahl).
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
