-- Kraftraum – Nachtrag "Stabi-Übungen": Übungen ohne Max-Kraft und ohne Gewichtsrechner
alter table public.exercises add column if not exists kind text not null default 'kraft' check (kind in ('kraft','stabi'));
-- Übungen aus den bisherigen Plänen, die eher Stabi sind, umstellen
update public.exercises set kind = 'stabi', bar_kg = 0 where name in (
  'Situps','Knieheben im Liegen','Flutter Kicks','Aufzug mit Beckenlift','Seitstütz mit Eindrehen','Seitstütz mit Beinheben',
  'Superman mit Gewicht','Plank','Jumping Lunges','Einarmiges Schulterdrücken auf einem Bein','Swiss Ball Knee Tuck','Russian Twist','Der Bär (statisch)');
