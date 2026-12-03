-- Kraftraum · Nachtrag: Stabi-Übungen aus den RKS-Plänen (Rumpfkraft und Stabilisation 1–3)
-- Einmal im Supabase-SQL-Editor ausführen. Vorhandene Übungen mit gleichem Namen bleiben unverändert
-- (bekommen nur ein Bild, falls sie noch keins haben). Die Bilder liegen auf der Website (vorlagen/).
with v(name, description, image_path) as (values
  ('Unterarmstütz mit Arm heben', 'Unterarmstütz, abwechselnd einen Arm nach vorne strecken. Becken ruhig halten.', 'vorlage-unterarmstuetz-arm-heben.jpg'),
  ('Käfer', 'Rückenlage, Arme und Beine angewinkelt nach oben. Diagonal Arm und Bein strecken, unterer Rücken bleibt am Boden (Dead Bug).', 'vorlage-kaefer.jpg'),
  ('Seitstütz', 'Seitstütz auf dem Unterarm, Körper gerade. Bei der Hälfte der Zeit die Seite wechseln.', 'vorlage-seitstuetz.jpg'),
  ('Fallschirmspringer', 'Bauchlage, Arme und Beine gestreckt vom Boden abheben und halten bzw. langsam bewegen.', 'vorlage-fallschirmspringer.jpg'),
  ('Der Bär dynamisch', 'Vierfüßlerstand, Knie knapp über dem Boden. Kleine Schritte vor und zurück.', 'vorlage-baer-dynamisch.jpg'),
  ('Reverse Plank', 'Rücklings auf die Unterarme stützen, Becken hoch, Körper gerade halten.', 'vorlage-reverse-plank.jpg'),
  ('Supermann', 'Vierfüßlerstand, diagonal Arm und Bein strecken und wieder zusammenführen (ohne Gewicht).', 'vorlage-supermann.jpg'),
  ('Squat Jump', 'Tiefe Hocke, explosiv nach oben springen, weich landen.', 'vorlage-squat-jump.jpg'),
  ('Burpees', 'Hocke, in den Liegestütz springen, Liegestütz, zurück in die Hocke und hochspringen.', 'vorlage-burpees.jpg'),
  ('Liegestütz', 'Hände schulterbreit, Körper gerade, Brust bis knapp über den Boden absenken.', null),
  ('Unterarm-/Liegestütz wandern', 'Aus dem Unterarmstütz nacheinander auf die Hände in den Liegestütz und wieder zurück.', null),
  ('Seitstütz mit Ellenbogen zum Knie', 'Seitstütz, oberen Ellenbogen und oberes Knie zusammenführen. Links und rechts.', null),
  ('Tiefkniebeuge', 'Ohne Gewicht, so tief wie möglich in die Hocke, Fersen am Boden, Rücken gerade.', null),
  ('Spiderman Liegestütz', 'Beim Absenken ein Knie seitlich zum Ellenbogen ziehen, Seiten abwechseln.', 'vorlage-spiderman-liegestuetz.jpg')
)
insert into public.exercises (name, bar_kg, kind, description, image_path, created_by)
select v.name, 0, 'stabi', v.description, v.image_path, null from v
where not exists (select 1 from public.exercises e where lower(trim(e.name)) = lower(v.name));

update public.exercises e set image_path = v.image_path
from (values ('Unterarmstütz mit Arm heben','vorlage-unterarmstuetz-arm-heben.jpg'),('Käfer','vorlage-kaefer.jpg'),('Seitstütz','vorlage-seitstuetz.jpg'),
  ('Fallschirmspringer','vorlage-fallschirmspringer.jpg'),('Der Bär dynamisch','vorlage-baer-dynamisch.jpg'),('Reverse Plank','vorlage-reverse-plank.jpg'),
  ('Supermann','vorlage-supermann.jpg'),('Squat Jump','vorlage-squat-jump.jpg'),('Burpees','vorlage-burpees.jpg'),('Spiderman Liegestütz','vorlage-spiderman-liegestuetz.jpg'),
  ('Aufzug mit Beckenlift','vorlage-beckenlift.jpg')) as v(name, image_path)
where lower(trim(e.name)) = lower(v.name) and e.image_path is null;
