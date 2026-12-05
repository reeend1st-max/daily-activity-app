-- ============================================================================
-- HabitFlow — Supabase Sync Schema (Kode Sinkronisasi / Sync Key Mode)
-- ============================================================================
-- CARA PAKAI:
-- 1. Buka Supabase Dashboard -> SQL Editor -> New Query
-- 2. Copy-paste seluruh isi file ini -> klik "Run"
-- 3. Selesai! Buka aplikasi HabitFlow lalu masukkan Kode Sinkronisasi Anda.
-- ============================================================================

create table if not exists public.habitflow_sync (
  sync_key        text primary key,
  activities      jsonb not null default '[]'::jsonb,
  categories      jsonb not null default '[]'::jsonb,
  routines        jsonb not null default '[]'::jsonb,
  weekly_template jsonb not null default '{}'::jsonb,
  notes           jsonb not null default '[]'::jsonb,
  note_folders    jsonb not null default '[]'::jsonb,
  updated_at      timestamptz not null default now()
);

-- Aktifkan Row Level Security (RLS) agar data hanya bisa diakses via RPC dengan exact Sync Key
alter table public.habitflow_sync enable row level security;

-- Ambil snapshot data berdasarkan exact match sync_key (case-insensitive & trimmed)
create or replace function public.get_habitflow_sync(p_sync_key text)
returns setof public.habitflow_sync
language sql
security definer
set search_path = public
as $$
  select *
  from public.habitflow_sync
  where sync_key = lower(trim(p_sync_key))
  limit 1;
$$;

-- Simpan / perbarui snapshot data berdasarkan sync_key
create or replace function public.upsert_habitflow_sync(
  p_sync_key        text,
  p_activities      jsonb,
  p_categories      jsonb,
  p_routines        jsonb,
  p_weekly_template jsonb,
  p_notes           jsonb,
  p_note_folders    jsonb
)
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  v_key text := lower(trim(p_sync_key));
  v_now timestamptz := now();
begin
  if length(v_key) < 4 then
    raise exception 'Kode sinkronisasi minimal 4 karakter.';
  end if;

  insert into public.habitflow_sync (
    sync_key,
    activities,
    categories,
    routines,
    weekly_template,
    notes,
    note_folders,
    updated_at
  )
  values (
    v_key,
    coalesce(p_activities, '[]'::jsonb),
    coalesce(p_categories, '[]'::jsonb),
    coalesce(p_routines, '[]'::jsonb),
    coalesce(p_weekly_template, '{}'::jsonb),
    coalesce(p_notes, '[]'::jsonb),
    coalesce(p_note_folders, '[]'::jsonb),
    v_now
  )
  on conflict (sync_key) do update set
    activities      = excluded.activities,
    categories      = excluded.categories,
    routines        = excluded.routines,
    weekly_template = excluded.weekly_template,
    notes           = excluded.notes,
    note_folders    = excluded.note_folders,
    updated_at      = v_now;

  return v_now;
end;
$$;

grant execute on function public.get_habitflow_sync(text) to anon, authenticated;
grant execute on function public.upsert_habitflow_sync(text, jsonb, jsonb, jsonb, jsonb, jsonb, jsonb) to anon, authenticated;

notify pgrst, 'reload schema';
