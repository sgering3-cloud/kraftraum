-- =====================================================================
--  Kraftraum – Nachtrag "Trainingsbuch": gemachte Sätze mit Gewicht und Wiederholungen
--  Einmal im Supabase "SQL Editor" ausführen.
-- =====================================================================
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
