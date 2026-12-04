-- Kraftraum · Nachtrag: eigene Scheiben für Geräte („Ohne Stange“), je Übung
-- Einmal im Supabase-SQL-Editor ausführen.
alter table public.exercises add column if not exists plates jsonb;
