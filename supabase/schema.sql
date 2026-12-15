-- Sailboat retrospective: link-scoped retro boards.
--
-- A board is addressed by an unguessable id carried in the page link. Nothing here lists boards,
-- and the table is closed to the API roles: all access goes through the three functions below,
-- which the site calls with the project's publishable key and no sign-in.
--
-- Run this once in a new Supabase project (SQL editor, or as a migration), then put that
-- project's URL and publishable key in the SITE block near the top of the script in index.html.

create table if not exists public.retro_notes (
  board_id   text        not null,
  id         text        not null,
  section    text        not null,
  body       text        not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint retro_notes_pkey primary key (board_id, id),
  constraint retro_notes_board_fmt check (board_id ~ '^[A-Za-z0-9_-]{16,64}$'),
  constraint retro_notes_id_fmt check (id ~ '^[A-Za-z0-9_-]{6,40}$'),
  constraint retro_notes_section_ok check (section in ('wind', 'sun', 'anchor', 'rocks', 'island')),
  constraint retro_notes_body_len check (char_length(body) between 1 and 2000)
);

comment on table public.retro_notes is
  'Sailboat retrospective notes. Reached only through retro_list, retro_save and retro_remove.';

-- Row level security with no policies: the API roles cannot touch the table directly.
alter table public.retro_notes enable row level security;
revoke all on table public.retro_notes from anon, authenticated;

-- Read one board, newest first.
create or replace function public.retro_list(p_board text)
returns table (id text, section text, body text, created_at timestamptz, updated_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select n.id, n.section, n.body, n.created_at, n.updated_at
  from public.retro_notes as n
  where n.board_id = p_board
    and p_board ~ '^[A-Za-z0-9_-]{16,64}$'
  order by n.created_at desc, n.id desc
  limit 1000;
$$;

-- Create a note, or change the text of one that exists.
create or replace function public.retro_save(p_board text, p_id text, p_section text, p_body text)
returns table (id text, section text, body text, created_at timestamptz, updated_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_body text := btrim(coalesce(p_body, ''));
begin
  if p_board is null or p_board !~ '^[A-Za-z0-9_-]{16,64}$' then
    raise exception 'Unknown board.' using errcode = '22023';
  end if;
  if p_id is null or p_id !~ '^[A-Za-z0-9_-]{6,40}$' then
    raise exception 'Bad note id.' using errcode = '22023';
  end if;
  if p_section is null or p_section not in ('wind', 'sun', 'anchor', 'rocks', 'island') then
    raise exception 'Unknown section.' using errcode = '22023';
  end if;
  if char_length(v_body) = 0 or char_length(v_body) > 2000 then
    raise exception 'A note needs 1 to 2000 characters.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.retro_notes as n where n.board_id = p_board and n.id = p_id) then
    -- 500 notes a board
    if (select count(*) from public.retro_notes as n where n.board_id = p_board) >= 500 then
      raise exception 'This board is full.' using errcode = 'P0001', detail = 'board_full';
    end if;
    -- about 250,000 notes in all (the planner's row estimate, so this check stays cheap)
    if (select c.reltuples from pg_catalog.pg_class as c where c.oid = 'public.retro_notes'::pg_catalog.regclass) > 250000 then
      raise exception 'The retro store is full.' using errcode = 'P0001', detail = 'store_full';
    end if;
  end if;
  return query
    insert into public.retro_notes as n (board_id, id, section, body)
    values (p_board, p_id, p_section, v_body)
    on conflict on constraint retro_notes_pkey
    do update set section = excluded.section, body = excluded.body, updated_at = now()
    returning n.id, n.section, n.body, n.created_at, n.updated_at;
end;
$$;

-- Delete one note. True when a note was removed.
create or replace function public.retro_remove(p_board text, p_id text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_board is null or p_board !~ '^[A-Za-z0-9_-]{16,64}$' then
    return false;
  end if;
  delete from public.retro_notes as n where n.board_id = p_board and n.id = p_id;
  return found;
end;
$$;

-- The site never signs anyone in, so only the anon role may call these.
revoke all on function public.retro_list(text) from public, authenticated;
revoke all on function public.retro_save(text, text, text, text) from public, authenticated;
revoke all on function public.retro_remove(text, text) from public, authenticated;
grant execute on function public.retro_list(text) to anon;
grant execute on function public.retro_save(text, text, text, text) to anon;
grant execute on function public.retro_remove(text, text) to anon;
