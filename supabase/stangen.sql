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
