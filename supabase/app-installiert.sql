-- Kraftraum – Nachtrag "App installiert": merkt sich pro Konto, ob die Seite auf dem Home-Bildschirm liegt.
alter table public.profiles add column if not exists app_installed boolean not null default false;
create or replace function public.mark_app_installed() returns void
language sql security definer set search_path = public as $$
  update profiles set app_installed = true where id = auth.uid() and not app_installed
$$;
revoke execute on function public.mark_app_installed() from public, anon;
grant execute on function public.mark_app_installed() to authenticated;
