-- ===================================================================
-- TINTINGAMEZ - SCHEMA DO BANCO DE DADOS & GESTÃO DE UTILIZADORES
-- Execute este script completo no SQL Editor do seu painel
-- ===================================================================

create extension if not exists "pgcrypto";

-- 1. TABELA DE PERFIS DE USUÁRIOS (COM ROLE E PERMISSÕES)
create table if not exists public.profiles (
  id uuid references auth.users(id) on delete cascade primary key,
  username text unique,
  email text,
  name text not null default 'Guerreiro do Conhecimento',
  avatar text default 'goku',
  role text not null default 'user', -- 'admin' ou 'user'
  permissions jsonb not null default '{
    "notes": true,
    "tasks": true,
    "pomodoro": true,
    "links": true,
    "tips": true,
    "share": true,
    "themes": true,
    "profile_edit": true
  }'::jsonb,
  xp integer default 350,
  streak integer default 1,
  theme text default 'multiverse',
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- Caso a tabela profiles já exista, adiciona as novas colunas com segurança
alter table public.profiles add column if not exists username text;
alter table public.profiles add column if not exists email text;
alter table public.profiles add column if not exists role text not null default 'user';
alter table public.profiles add column if not exists permissions jsonb not null default '{
  "notes": true,
  "tasks": true,
  "pomodoro": true,
  "links": true,
  "tips": true,
  "share": true,
  "themes": true,
  "profile_edit": true
}'::jsonb;

create unique index if not exists profiles_username_lower_idx
  on public.profiles (lower(username))
  where username is not null;

-- Backfill de email/username para utilizadores já existentes
update public.profiles p
set
  email = coalesce(p.email, u.email),
  username = coalesce(p.username, split_part(u.email, '@', 1))
from auth.users u
where p.id = u.id;

-- Se ainda não existir nenhum admin, promove o primeiro utilizador criado a 'admin'
do $$
begin
  if not exists (select 1 from public.profiles where role = 'admin') then
    update public.profiles
    set role = 'admin'
    where id = (
      select id from public.profiles order by created_at asc limit 1
    );
  end if;
end $$;

-- 2. TABELA DE ANOTAÇÕES / GRIMÓRIO
create table if not exists public.notes (
  id text primary key,
  user_id uuid references auth.users(id) on delete cascade not null,
  title text not null,
  subject text default 'Geral',
  tags text[] default array[]::text[],
  body text not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- 3. TABELA DE MISSÕES / TAREFAS
create table if not exists public.tasks (
  id text primary key,
  user_id uuid references auth.users(id) on delete cascade not null,
  title text not null,
  difficulty text default 'C',
  xp integer default 100,
  completed boolean default false,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- 4. TABELA DE COFRE DE LINKS / RECURSOS
create table if not exists public.links (
  id text primary key,
  user_id uuid references auth.users(id) on delete cascade not null,
  title text not null,
  url text not null,
  category text default 'doc',
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- 5. TABELA DE SESSÕES DE TREINO (SALA DO TEMPO / POMODORO)
create table if not exists public.trainings (
  id text primary key,
  user_id uuid references auth.users(id) on delete cascade not null,
  mode text not null,
  duration_minutes integer not null,
  xp_earned integer default 0,
  completed_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- ===================================================================
-- SEGURANÇA E POLÍTICAS RLS (Row Level Security)
-- ===================================================================

alter table public.profiles enable row level security;
alter table public.notes enable row level security;
alter table public.tasks enable row level security;
alter table public.links enable row level security;
alter table public.trainings enable row level security;

-- Helper para verificar se o utilizador logado é admin
create or replace function public.is_admin()
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;

-- Políticas para Profiles
drop policy if exists "Perfis são visíveis pelo próprio usuário" on public.profiles;
drop policy if exists "Perfis visíveis pelo dono ou admin" on public.profiles;
create policy "Perfis visíveis pelo dono ou admin" on public.profiles
  for select using (auth.uid() = id or public.is_admin());

drop policy if exists "Usuário pode atualizar seu próprio perfil" on public.profiles;
drop policy if exists "Perfil atualizado pelo dono ou admin" on public.profiles;
create policy "Perfil atualizado pelo dono ou admin" on public.profiles
  for update using (auth.uid() = id or public.is_admin());

drop policy if exists "Usuário pode inserir seu próprio perfil" on public.profiles;
create policy "Usuário pode inserir seu próprio perfil" on public.profiles
  for insert with check (auth.uid() = id or public.is_admin());

-- Trigger de proteção: impede usuário comum de alterar seu próprio role ou permissions
create or replace function public.protect_profile_role_and_permissions()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    new.role := old.role;
    new.permissions := old.permissions;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_protect_profile_role on public.profiles;
create trigger trg_protect_profile_role
  before update on public.profiles
  for each row execute procedure public.protect_profile_role_and_permissions();

-- Políticas para Notes
drop policy if exists "Notas visíveis pelo dono" on public.notes;
create policy "Notas visíveis pelo dono" on public.notes
  for select using (auth.uid() = user_id);

drop policy if exists "Notas inseridas pelo dono" on public.notes;
create policy "Notas inseridas pelo dono" on public.notes
  for insert with check (auth.uid() = user_id);

drop policy if exists "Notas atualizadas pelo dono" on public.notes;
create policy "Notas atualizadas pelo dono" on public.notes
  for update using (auth.uid() = user_id);

drop policy if exists "Notas deletadas pelo dono" on public.notes;
create policy "Notas deletadas pelo dono" on public.notes
  for delete using (auth.uid() = user_id);

-- Políticas para Tasks
drop policy if exists "Tarefas visíveis pelo dono" on public.tasks;
create policy "Tarefas visíveis pelo dono" on public.tasks
  for select using (auth.uid() = user_id);

drop policy if exists "Tarefas inseridas pelo dono" on public.tasks;
create policy "Tarefas inseridas pelo dono" on public.tasks
  for insert with check (auth.uid() = user_id);

drop policy if exists "Tarefas atualizadas pelo dono" on public.tasks;
create policy "Tarefas atualizadas pelo dono" on public.tasks
  for update using (auth.uid() = user_id);

drop policy if exists "Tarefas deletadas pelo dono" on public.tasks;
create policy "Tarefas deletadas pelo dono" on public.tasks
  for delete using (auth.uid() = user_id);

-- Políticas para Links
drop policy if exists "Links visíveis pelo dono" on public.links;
create policy "Links visíveis pelo dono" on public.links
  for select using (auth.uid() = user_id);

drop policy if exists "Links inseridos pelo dono" on public.links;
create policy "Links inseridos pelo dono" on public.links
  for insert with check (auth.uid() = user_id);

drop policy if exists "Links deletados pelo dono" on public.links;
create policy "Links deletados pelo dono" on public.links
  for delete using (auth.uid() = user_id);

-- Políticas para Trainings
drop policy if exists "Treinos visíveis pelo dono" on public.trainings;
create policy "Treinos visíveis pelo dono" on public.trainings
  for select using (auth.uid() = user_id);

drop policy if exists "Treinos inseridos pelo dono" on public.trainings;
create policy "Treinos inseridos pelo dono" on public.trainings
  for insert with check (auth.uid() = user_id);

-- ===================================================================
-- TRIGGER AUTOMÁTICO PARA CRIAR PERFIL AO SE CADASTRAR
-- ===================================================================

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_username text;
begin
  -- Se ainda não existe nenhum admin, o primeiro usuário vira admin automaticamente
  if not exists (select 1 from public.profiles where role = 'admin') then
    v_role := 'admin';
  else
    v_role := coalesce(new.raw_user_meta_data->>'role', 'user');
  end if;

  v_username := coalesce(
    nullif(trim(new.raw_user_meta_data->>'username'), ''),
    split_part(new.email, '@', 1)
  );

  insert into public.profiles (id, username, email, name, avatar, role, xp, streak, theme)
  values (
    new.id,
    v_username,
    new.email,
    coalesce(nullif(trim(new.raw_user_meta_data->>'name'), ''), v_username, 'Guerreiro Z'),
    coalesce(new.raw_user_meta_data->>'avatar', 'goku'),
    v_role,
    350,
    1,
    'multiverse'
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- ===================================================================
-- FUNÇÕES RPC PARA LOGIN POR USUÁRIO E GESTÃO DE UTILIZADORES (ADMIN)
-- ===================================================================

-- Resolve username -> email no momento do login
create or replace function public.resolve_login_email(p_identifier text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_clean text;
  v_email text;
begin
  v_clean := lower(trim(p_identifier));
  if position('@' in v_clean) > 0 then
    return v_clean;
  end if;

  select email into v_email
  from public.profiles
  where lower(username) = v_clean
  limit 1;

  if v_email is not null then
    return v_email;
  end if;

  return v_clean || '@tintingamez.app';
end;
$$;

revoke all on function public.resolve_login_email(text) from public;
grant execute on function public.resolve_login_email(text) to anon, authenticated;

-- 1. ADMIN: Listar todos os utilizadores
create or replace function public.admin_list_users()
returns table (
  id uuid,
  username text,
  email text,
  name text,
  avatar text,
  role text,
  permissions jsonb,
  xp integer,
  created_at timestamp with time zone
)
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if not public.is_admin() then
    raise exception 'Acesso negado: apenas administradores podem listar utilizadores.';
  end if;

  return query
  select
    p.id,
    coalesce(p.username, split_part(u.email, '@', 1)) as username,
    coalesce(p.email, u.email) as email,
    p.name,
    p.avatar,
    p.role,
    p.permissions,
    p.xp,
    p.created_at
  from public.profiles p
  join auth.users u on u.id = p.id
  order by p.created_at asc;
end;
$$;

revoke all on function public.admin_list_users() from public;
grant execute on function public.admin_list_users() to authenticated;

-- 2. ADMIN: Criar novo utilizador (com usuário/email, senha, role e permissões)
create or replace function public.admin_create_user(
  p_username text,
  p_password text,
  p_name text default null,
  p_role text default 'user',
  p_avatar text default 'goku',
  p_permissions jsonb default '{
    "notes": true,
    "tasks": true,
    "pomodoro": true,
    "links": true,
    "tips": true,
    "share": true,
    "themes": true,
    "profile_edit": true
  }'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
declare
  v_user_id uuid;
  v_clean_input text;
  v_username text;
  v_email text;
  v_role text;
  v_encrypted_pw text;
  v_display_name text;
begin
  if not public.is_admin() then
    raise exception 'Acesso negado: apenas administradores podem criar utilizadores.';
  end if;

  v_clean_input := lower(trim(coalesce(p_username, '')));
  if v_clean_input = '' then
    raise exception 'O nome de utilizador é obrigatório.';
  end if;

  if length(coalesce(p_password, '')) < 6 then
    raise exception 'A senha deve ter pelo menos 6 caracteres.';
  end if;

  if position('@' in v_clean_input) > 0 then
    v_email := v_clean_input;
    v_username := split_part(v_clean_input, '@', 1);
  else
    v_username := regexp_replace(v_clean_input, '[^a-z0-9._-]', '', 'g');
    if v_username = '' then
      raise exception 'Utilizador inválido. Use letras, números, ponto ou traço.';
    end if;
    v_email := v_username || '@tintingamez.app';
  end if;

  if exists (select 1 from auth.users where lower(email) = v_email) then
    raise exception 'Já existe um utilizador registado com esse login/e-mail.';
  end if;

  if exists (select 1 from public.profiles where lower(username) = v_username) then
    raise exception 'Este nome de utilizador já está em uso.';
  end if;

  v_role := case when p_role = 'admin' then 'admin' else 'user' end;
  v_display_name := coalesce(nullif(trim(p_name), ''), v_username);
  v_user_id := gen_random_uuid();
  v_encrypted_pw := crypt(p_password, gen_salt('bf'));

  insert into auth.users (
    instance_id,
    id,
    aud,
    role,
    email,
    encrypted_password,
    email_confirmed_at,
    raw_app_meta_data,
    raw_user_meta_data,
    created_at,
    updated_at,
    confirmation_token,
    email_change,
    email_change_token_new,
    recovery_token
  ) values (
    '00000000-0000-0000-0000-000000000000',
    v_user_id,
    'authenticated',
    'authenticated',
    v_email,
    v_encrypted_pw,
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    jsonb_build_object(
      'name', v_display_name,
      'username', v_username,
      'avatar', coalesce(p_avatar, 'goku'),
      'role', v_role
    ),
    now(),
    now(),
    '',
    '',
    '',
    ''
  );

  insert into auth.identities (
    id,
    user_id,
    identity_data,
    provider,
    provider_id,
    last_sign_in_at,
    created_at,
    updated_at
  ) values (
    v_user_id,
    v_user_id,
    jsonb_build_object('sub', v_user_id::text, 'email', v_email),
    'email',
    v_user_id::text,
    now(),
    now(),
    now()
  );

  -- Atualiza role, permissions e username garantidamente no perfil criado pelo trigger
  insert into public.profiles (id, username, email, name, avatar, role, permissions)
  values (v_user_id, v_username, v_email, v_display_name, coalesce(p_avatar, 'goku'), v_role, p_permissions)
  on conflict (id) do update set
    username = excluded.username,
    email = excluded.email,
    name = excluded.name,
    avatar = excluded.avatar,
    role = excluded.role,
    permissions = excluded.permissions,
    updated_at = now();

  return v_user_id;
end;
$$;

revoke all on function public.admin_create_user(text, text, text, text, text, jsonb) from public;
grant execute on function public.admin_create_user(text, text, text, text, text, jsonb) to authenticated;

-- 3. ADMIN: Atualizar utilizador (usuário, senha opcional, nome, role, avatar e permissões)
create or replace function public.admin_update_user(
  p_target_user_id uuid,
  p_username text,
  p_name text,
  p_role text,
  p_avatar text,
  p_permissions jsonb,
  p_new_password text default null
)
returns void
language plpgsql
security definer
set search_path = public, auth, extensions
as $$
declare
  v_clean_input text;
  v_username text;
  v_email text;
  v_role text;
begin
  if not public.is_admin() then
    raise exception 'Acesso negado: apenas administradores podem alterar utilizadores.';
  end if;

  if not exists (select 1 from auth.users where id = p_target_user_id) then
    raise exception 'Utilizador não encontrado.';
  end if;

  v_clean_input := lower(trim(coalesce(p_username, '')));
  if v_clean_input = '' then
    raise exception 'O nome de utilizador é obrigatório.';
  end if;

  if position('@' in v_clean_input) > 0 then
    v_email := v_clean_input;
    v_username := split_part(v_clean_input, '@', 1);
  else
    v_username := regexp_replace(v_clean_input, '[^a-z0-9._-]', '', 'g');
    if v_username = '' then
      raise exception 'Utilizador inválido.';
    end if;
    v_email := v_username || '@tintingamez.app';
  end if;

  if exists (select 1 from auth.users where lower(email) = v_email and id <> p_target_user_id) then
    raise exception 'Já existe outro utilizador com este e-mail/login.';
  end if;

  if exists (select 1 from public.profiles where lower(username) = v_username and id <> p_target_user_id) then
    raise exception 'Já existe outro utilizador com este nome de utilizador.';
  end if;

  v_role := case when p_role = 'admin' then 'admin' else 'user' end;

  -- Impede o último admin de remover seu próprio acesso admin
  if p_target_user_id = auth.uid() and v_role <> 'admin' then
    raise exception 'Você não pode remover seu próprio cargo de Administrador.';
  end if;

  -- Atualiza email e opcionalmente a senha em auth.users
  if p_new_password is not null and trim(p_new_password) <> '' then
    if length(trim(p_new_password)) < 6 then
      raise exception 'A nova senha deve ter pelo menos 6 caracteres.';
    end if;

    update auth.users
    set
      email = v_email,
      encrypted_password = crypt(trim(p_new_password), gen_salt('bf')),
      updated_at = now()
    where id = p_target_user_id;
  else
    update auth.users
    set
      email = v_email,
      updated_at = now()
    where id = p_target_user_id;
  end if;

  update auth.identities
  set
    identity_data = jsonb_build_object('sub', p_target_user_id::text, 'email', v_email),
    updated_at = now()
  where user_id = p_target_user_id and provider = 'email';

  update public.profiles
  set
    username = v_username,
    email = v_email,
    name = coalesce(nullif(trim(p_name), ''), v_username),
    role = v_role,
    avatar = coalesce(p_avatar, 'goku'),
    permissions = p_permissions,
    updated_at = now()
  where id = p_target_user_id;
end;
$$;

revoke all on function public.admin_update_user(uuid, text, text, text, text, jsonb, text) from public;
grant execute on function public.admin_update_user(uuid, text, text, text, text, jsonb, text) to authenticated;

-- 4. ADMIN: Excluir utilizador
create or replace function public.admin_delete_user(p_target_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if not public.is_admin() then
    raise exception 'Acesso negado: apenas administradores podem excluir utilizadores.';
  end if;

  if p_target_user_id = auth.uid() then
    raise exception 'Você não pode excluir a sua própria conta de administrador.';
  end if;

  delete from auth.users where id = p_target_user_id;
end;
$$;

revoke all on function public.admin_delete_user(uuid) from public;
grant execute on function public.admin_delete_user(uuid) to authenticated;

-- Notifica a API para recarregar o cache do schema imediatamente
notify pgrst, 'reload schema';
