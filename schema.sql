-- ============================================================================
-- HabitFlow — Supabase Database Schema (Login Username & Password)
-- ============================================================================
-- CARA PAKAI:
-- 1. Buka Supabase Dashboard -> SQL Editor -> New Query
-- 2. Copy-paste seluruh isi file ini -> klik "Run"
-- 3. Selesai! Kembali ke HabitFlow lalu Daftar atau Login dengan Username & Password.
-- ============================================================================

create extension if not exists pgcrypto;

-- 1. Tabel Akun Pengguna (Username + Password Hash Bcrypt)
create table if not exists public.habitflow_users (
  username      text primary key,
  password_hash text not null,
  created_at    timestamptz not null default now()
);

-- 2. Tabel Sesi Multi-Device (Agar HP & Laptop bisa login bersamaan dengan aman)
create table if not exists public.habitflow_sessions (
  token      text primary key,
  username   text not null references public.habitflow_users(username) on delete cascade,
  created_at timestamptz not null default now()
);

-- 3. Tabel Data HabitFlow per Akun
create table if not exists public.habitflow_user_data (
  username        text primary key references public.habitflow_users(username) on delete cascade,
  activities      jsonb not null default '[]'::jsonb,
  categories      jsonb not null default '[]'::jsonb,
  routines        jsonb not null default '[]'::jsonb,
  weekly_template jsonb not null default '{}'::jsonb,
  notes           jsonb not null default '[]'::jsonb,
  note_folders    jsonb not null default '[]'::jsonb,
  updated_at      timestamptz not null default now()
);

-- Aktifkan RLS agar tabel tidak bisa diakses langsung tanpa RPC & session token
alter table public.habitflow_users enable row level security;
alter table public.habitflow_sessions enable row level security;
alter table public.habitflow_user_data enable row level security;

-- Fungsi Daftar Akun Baru
create or replace function public.register_habitflow_user(p_username text, p_password text)
returns table(username text, session_token text)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user  text := lower(trim(coalesce(p_username, '')));
  v_token text;
begin
  if length(v_user) < 3 then
    raise exception 'Username minimal 3 karakter.';
  end if;
  if v_user !~ '^[a-z0-9._-]+$' then
    raise exception 'Username hanya boleh huruf, angka, titik (.), underscore (_), atau strip (-).';
  end if;
  if length(coalesce(p_password, '')) < 4 then
    raise exception 'Password minimal 4 karakter.';
  end if;
  if exists (select 1 from public.habitflow_users u where u.username = v_user) then
    raise exception 'Username "%" sudah terdaftar. Silakan Login.', v_user;
  end if;

  insert into public.habitflow_users (username, password_hash)
  values (v_user, crypt(p_password, gen_salt('bf')));

  v_token := encode(gen_random_bytes(24), 'hex');
  insert into public.habitflow_sessions (token, username)
  values (v_token, v_user);

  return query select v_user, v_token;
end;
$$;

-- Fungsi Login Username & Password
create or replace function public.login_habitflow_user(p_username text, p_password text)
returns table(username text, session_token text)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user  text := lower(trim(coalesce(p_username, '')));
  v_hash  text;
  v_token text;
begin
  select u.password_hash into v_hash
  from public.habitflow_users u
  where u.username = v_user;

  if v_hash is null or v_hash <> crypt(coalesce(p_password, ''), v_hash) then
    raise exception 'Username atau password salah.';
  end if;

  v_token := encode(gen_random_bytes(24), 'hex');
  insert into public.habitflow_sessions (token, username)
  values (v_token, v_user);

  return query select v_user, v_token;
end;
$$;

-- Fungsi Logout Sesi Perangkat Ini
create or replace function public.logout_habitflow_session(p_token text)
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.habitflow_sessions where token = p_token;
$$;

-- Fungsi Ambil Data Milik Akun yang Sedang Login
create or replace function public.get_habitflow_user_data(p_token text)
returns setof public.habitflow_user_data
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text;
begin
  select s.username into v_user
  from public.habitflow_sessions s
  where s.token = p_token;

  if v_user is null then
    raise exception 'Sesi login tidak valid atau telah keluar. Silakan login ulang.';
  end if;

  return query
  select * from public.habitflow_user_data d
  where d.username = v_user
  limit 1;
end;
$$;

-- Fungsi Simpan / Update Data Milik Akun yang Sedang Login
create or replace function public.upsert_habitflow_user_data(
  p_token           text,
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
  v_user text;
  v_now  timestamptz := now();
begin
  select s.username into v_user
  from public.habitflow_sessions s
  where s.token = p_token;

  if v_user is null then
    raise exception 'Sesi login tidak valid atau telah keluar. Silakan login ulang.';
  end if;

  insert into public.habitflow_user_data (
    username, activities, categories, routines, weekly_template, notes, note_folders, updated_at
  )
  values (
    v_user,
    coalesce(p_activities, '[]'::jsonb),
    coalesce(p_categories, '[]'::jsonb),
    coalesce(p_routines, '[]'::jsonb),
    coalesce(p_weekly_template, '{}'::jsonb),
    coalesce(p_notes, '[]'::jsonb),
    coalesce(p_note_folders, '[]'::jsonb),
    v_now
  )
  on conflict (username) do update set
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

grant execute on function public.register_habitflow_user(text, text) to anon, authenticated;
grant execute on function public.login_habitflow_user(text, text) to anon, authenticated;
grant execute on function public.logout_habitflow_session(text) to anon, authenticated;
grant execute on function public.get_habitflow_user_data(text) to anon, authenticated;
grant execute on function public.upsert_habitflow_user_data(text, jsonb, jsonb, jsonb, jsonb, jsonb, jsonb) to anon, authenticated;

notify pgrst, 'reload schema';
