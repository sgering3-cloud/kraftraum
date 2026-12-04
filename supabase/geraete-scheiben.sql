-- Kraftraum · Nachtrag: eigene Scheiben für Geräte („Ohne Stange“), je Übung
-- Einmal im Supabase-SQL-Editor ausführen.
alter table public.exercises add column if not exists plates jsonb;
-- plates = {"list":[20,10,5], "base": 30, "sides": 2}  (base = Grundgewicht, sides = 1 oder 2)
