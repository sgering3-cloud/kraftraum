-- =====================================================================
--  Kraftraum – Nachtrag "Trainingspläne"
--  Einmal im Supabase "SQL Editor" ausführen.
-- =====================================================================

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
