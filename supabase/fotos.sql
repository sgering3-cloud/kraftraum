-- =====================================================================
--  Kraftraum – Nachtrag "Fotos aus dem Kraftraum"
--  Einmal im Supabase "SQL Editor" ausführen.
-- =====================================================================

create table if not exists public.photos (
  id          uuid primary key default gen_random_uuid(),
  path        text not null unique check (path ~ '^[a-z0-9-]+\.jpg$'),
  thumb       text not null check (thumb ~ '^[a-z0-9-]+\.jpg$'),
  plan_id     uuid references public.plans(id) on delete set null,
  caption     text check (char_length(caption) <= 200),
  taken_on    date not null default current_date,
  width       int,
  height      int,
  created_by  uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index if not exists photos_taken on public.photos (taken_on desc, created_at desc);

alter table public.photos enable row level security;
drop policy if exists photos_read on public.photos;
create policy photos_read on public.photos for select to authenticated using (me_active());
drop policy if exists photos_insert on public.photos;
create policy photos_insert on public.photos for insert to authenticated with check (me_active() and created_by = auth.uid());
drop policy if exists photos_update on public.photos;
create policy photos_update on public.photos for update to authenticated
  using (me_active() and (created_by = auth.uid() or me_perm('fotos'))) with check (me_active());
drop policy if exists photos_delete on public.photos;
create policy photos_delete on public.photos for delete to authenticated
  using (me_active() and (created_by = auth.uid() or me_perm('fotos')));
grant select, insert, update, delete on public.photos to authenticated;
revoke all on public.photos from anon;

-- Privater Speicher: nur Freigeschaltete sehen die Fotos
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos', 'fotos', false, 8388608, array['image/jpeg'])
on conflict (id) do nothing;

drop policy if exists fotos_read on storage.objects;
create policy fotos_read on storage.objects for select to authenticated
  using (bucket_id = 'fotos' and public.me_active());
drop policy if exists fotos_insert on storage.objects;
create policy fotos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'fotos' and public.me_active());
drop policy if exists fotos_delete on storage.objects;
create policy fotos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and public.me_active() and (owner = auth.uid() or public.me_perm('fotos')));

-- Trainer und Admins dürfen auch Fotos anderer löschen
update public.profiles set perms = perms || '{"fotos":true}'::jsonb
where perms ->> 'label' in ('Trainer','Admin');

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'photos') then
    alter publication supabase_realtime add table public.photos;
  end if;
end $$;
