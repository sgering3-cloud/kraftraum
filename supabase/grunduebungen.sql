-- =====================================================================
--  Kraftraum – Grundübungen aus den bisherigen Trainingsplänen
--  Einmal im Supabase "SQL Editor" ausführen. Vorhandene Übungen mit gleichem Namen bleiben,
--  bekommen aber ein Bild, falls sie noch keins haben. Die Bilder liegen auf der Website (vorlagen/).
-- =====================================================================
with v(name, bar_kg, description, image_path) as (values
  ('Bankdrücken', 10, 'Langhantel auf der Flachbank. Stange kontrolliert zur Brust absenken und gerade nach oben drücken.', 'vorlage-bankdruecken.jpg'),
  ('Bankziehen', 10, 'Bauchlage auf der hohen Bank, Langhantel von unten zur Bank ziehen. Schulterblätter zusammen.', 'vorlage-bankziehen.jpg'),
  ('Kniebeuge', 10, 'Langhantel auf dem oberen Rücken, schulterbreiter Stand, tief in die Hocke und aufrichten. Rücken gerade.', 'vorlage-kniebeuge.jpg'),
  ('Kreuzheben', 10, 'Langhantel vom Boden mit geradem Rücken bis in den aufrechten Stand heben. Auch als Umsetzen.', 'vorlage-kreuzheben.jpg'),
  ('Bulgarian Split Squat', 0, 'Hinterer Fuß auf einer Bank, vorderes Bein beugen. Pro Seite.', null),
  ('Beinbeuger', 0, 'Beinbeuger-Maschine, auf dem Bauch liegen und die Fersen zum Po ziehen.', 'vorlage-beinbeuger.jpg'),
  ('Beinstrecker', 0, 'Beinstrecker-Maschine, sitzend die Beine strecken.', null),
  ('Beinpresse', 0, 'Breiter Stand: Füße weit oben auf der Platte, schulterbreit, Fußspitzen leicht nach außen.', 'vorlage-beinpresse.jpg'),
  ('Latzug', 0, 'Stange am Kabelzug zur oberen Brust ziehen, Oberkörper leicht zurück.', 'vorlage-latzug.jpg'),
  ('Rückenstrecker', 0, 'Hyperextension-Bank, Oberkörper absenken und bis zur Geraden aufrichten. Auch mit Gewicht in einer Hand.', 'vorlage-rueckenstrecker.jpg'),
  ('Butterfly', 0, 'Kurzhanteln, Bank in Schräg- bzw. Sitzposition. Arme leicht gebeugt öffnen und über der Brust schließen.', 'vorlage-butterfly.jpg'),
  ('Sitzend Rudern am Kabelzug', 0, 'Aufrecht sitzen, Griff zum Bauch ziehen, Schulterblätter zusammen.', 'vorlage-rudern-kabelzug.jpg'),
  ('Vorgebeugt Rudern', 10, 'Oberkörper vorgebeugt, Langhantel zum Bauch ziehen. Rücken gerade.', 'vorlage-vorgebeugt-rudern.jpg'),
  ('Curls im Obergriff', 10, 'Stange im Obergriff, Ellbogen am Körper, nach oben beugen. Geht auch im Sitzen.', 'vorlage-curls-obergriff.jpg'),
  ('Schulterdrücken', 0, 'Kurzhanteln, Bank in Sitzposition. Hanteln von Schulterhöhe nach oben drücken.', 'vorlage-schulterdruecken.jpg'),
  ('Kabelrotation', 0, 'Stehend seitlich zum Kabelzug, Griff mit gestrecktem Arm vor dem Körper rotieren.', 'vorlage-kabelrotation.jpg'),
  ('SLRDL', 0, 'Single Leg Romanian Deadlift: einbeiniges Kreuzheben mit Kurzhantel oder Kettlebell. Pro Seite.', 'vorlage-slrdl.jpg'),
  ('Wadenheben an der Beinpresse', 0, 'Fußballen an der Plattenkante, Fersen senken und hoch auf die Zehenspitzen drücken.', 'vorlage-wadenheben.jpg'),
  ('Situps', 0, 'Rückenlage, Beine angewinkelt, Oberkörper kontrolliert aufrollen.', null),
  ('Knieheben im Liegen', 0, 'Rückenlage, Beine anheben und Knie zur Brust ziehen.', 'vorlage-knieheben.jpg'),
  ('Flutter Kicks', 0, 'Rückenlage, gestreckte Beine knapp über dem Boden abwechselnd auf und ab. Drei Versionen – das machen, was geht.', 'vorlage-flutter-kicks.jpg'),
  ('Aufzug mit Beckenlift', 0, 'Rückenlage, Beine senkrecht nach oben, Becken vom Boden abheben.', 'vorlage-beckenlift.jpg'),
  ('Seitstütz mit Eindrehen', 0, 'Seitstütz, oberen Arm (auch mit Gewicht) unter dem Körper durchführen und wieder öffnen.', 'vorlage-seitstuetz-eindrehen.jpg'),
  ('Seitstütz mit Beinheben', 0, 'Seitstütz halten und das obere Bein anheben.', null),
  ('Superman mit Gewicht', 0, 'Vierfüßlerstand, diagonal Arm und Bein strecken, mit leichtem Gewicht.', 'vorlage-superman.jpg'),
  ('Plank', 0, 'Unterarmstütz, Körper gerade halten. Variante: Arme auf einem Wackelbrett.', null),
  ('Jumping Lunges', 0, 'Ausfallschritt, im Sprung die Beine wechseln.', 'vorlage-jumping-lunges.jpg'),
  ('Einarmiges Schulterdrücken auf einem Bein', 0, 'Auf einem Bein stehen, Kurzhantel diagonal nach oben drücken.', 'vorlage-schulterdruecken-einbeinig.jpg'),
  ('Swiss Ball Knee Tuck', 0, 'Liegestützposition mit den Füßen auf dem Gymnastikball, Knie zur Brust ziehen.', 'vorlage-swiss-ball-knee-tuck.jpg'),
  ('Russian Twist', 0, 'Sitzend, Oberkörper leicht zurück, Füße angehoben, Oberkörper von Seite zu Seite drehen.', null),
  ('Der Bär (statisch)', 0, 'Vierfüßlerstand, Knie knapp über dem Boden halten.', 'vorlage-baer.jpg')
)
insert into public.exercises (name, bar_kg, description, image_path, created_by)
select v.name, v.bar_kg, v.description, v.image_path, null from v
where not exists (select 1 from public.exercises e where lower(trim(e.name)) = lower(v.name));

with v(name, image_path) as (values
('Bankdrücken', 'vorlage-bankdruecken.jpg'),('Bankziehen', 'vorlage-bankziehen.jpg'),('Kniebeuge', 'vorlage-kniebeuge.jpg'),('Kreuzheben', 'vorlage-kreuzheben.jpg'),('Beinbeuger', 'vorlage-beinbeuger.jpg'),('Beinpresse', 'vorlage-beinpresse.jpg'),('Latzug', 'vorlage-latzug.jpg'),('Rückenstrecker', 'vorlage-rueckenstrecker.jpg'),('Butterfly', 'vorlage-butterfly.jpg'),('Sitzend Rudern am Kabelzug', 'vorlage-rudern-kabelzug.jpg'),('Vorgebeugt Rudern', 'vorlage-vorgebeugt-rudern.jpg'),('Curls im Obergriff', 'vorlage-curls-obergriff.jpg'),('Schulterdrücken', 'vorlage-schulterdruecken.jpg'),('Kabelrotation', 'vorlage-kabelrotation.jpg'),('SLRDL', 'vorlage-slrdl.jpg'),('Wadenheben an der Beinpresse', 'vorlage-wadenheben.jpg'),('Knieheben im Liegen', 'vorlage-knieheben.jpg'),('Flutter Kicks', 'vorlage-flutter-kicks.jpg'),('Aufzug mit Beckenlift', 'vorlage-beckenlift.jpg'),('Seitstütz mit Eindrehen', 'vorlage-seitstuetz-eindrehen.jpg'),('Superman mit Gewicht', 'vorlage-superman.jpg'),('Jumping Lunges', 'vorlage-jumping-lunges.jpg'),('Einarmiges Schulterdrücken auf einem Bein', 'vorlage-schulterdruecken-einbeinig.jpg'),('Swiss Ball Knee Tuck', 'vorlage-swiss-ball-knee-tuck.jpg'),('Der Bär (statisch)', 'vorlage-baer.jpg')
)
update public.exercises e set image_path = v.image_path from v
where lower(trim(e.name)) = lower(v.name) and e.image_path is null;
