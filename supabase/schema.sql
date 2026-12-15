-- Sailboat retrospective: link-scoped retro boards.
--
-- A board is addressed by an unguessable id carried in the page link. Nothing here lists boards,
-- and the tables are closed to the API roles: all access goes through four functions (retro_list,
-- retro_save, retro_remove, retro_policy), which the site calls with the project's publishable key
-- and no sign-in.
--
-- Run this in a new Supabase project (SQL editor, or as a migration), then put that project's URL
-- and publishable key in the SITE block near the top of the script in index.html. It can be run
-- again over an older copy of itself.
--
-- Notes are kept until someone deletes them, unless the sweep at the end of this file is scheduled.
-- With the sweep running, a board's notes are deleted once no page has had it open for retro_wait().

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

-- When a board was last open on someone's page. Only boards that hold, or have held, notes get a row.
create table if not exists public.retro_boards (
  board_id text        not null,
  seen_at  timestamptz not null default now(),
  constraint retro_boards_pkey primary key (board_id),
  constraint retro_boards_board_fmt check (board_id ~ '^[A-Za-z0-9_-]{16,64}$')
);

comment on table public.retro_boards is
  'When each sailboat retrospective board was last open. Written by retro_list, retro_save and retro_remove; read by retro_sweep.';

-- One row: when the sweep last ran, and how many notes it has deleted in all.
create table if not exists public.retro_sweeps (
  one           boolean     not null default true,
  ran_at        timestamptz not null default now(),
  notes_deleted bigint      not null default 0,
  constraint retro_sweeps_pkey primary key (one),
  constraint retro_sweeps_one check (one)
);

comment on table public.retro_sweeps is
  'One row: when retro_sweep last ran and how many notes it has deleted in all. retro_policy reads it.';

-- Row level security with no policies: the API roles cannot touch the tables directly.
alter table public.retro_notes enable row level security;
alter table public.retro_boards enable row level security;
alter table public.retro_sweeps enable row level security;
revoke all on table public.retro_notes from anon, authenticated;
revoke all on table public.retro_boards from anon, authenticated;
revoke all on table public.retro_sweeps from anon, authenticated;

-- How long a board outlives the last page that had it open. Change the interval here.
create or replace function public.retro_wait()
returns interval
language sql
stable
set search_path = ''
as $$
  select interval '15 minutes';
$$;

-- Read one board, newest first. An open page asks about once a minute, and that is how the
-- database knows the board is still open: each call records the time against the board.
create or replace function public.retro_list(p_board text)
returns table (id text, section text, body text, created_at timestamptz, updated_at timestamptz)
language plpgsql
volatile
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  if p_board is null or p_board !~ '^[A-Za-z0-9_-]{16,64}$' then
    return;
  end if;
  -- Skipped if the API ever runs this call read-only, so listing can never fail on it.
  if current_setting('transaction_read_only') = 'off' then
    update public.retro_boards as b set seen_at = now() where b.board_id = p_board;
    if not found and exists (select 1 from public.retro_notes as n where n.board_id = p_board) then
      -- notes from before boards were tracked
      insert into public.retro_boards as b (board_id) values (p_board)
      on conflict on constraint retro_boards_pkey do update set seen_at = now();
    end if;
  end if;
  return query
    select n.id, n.section, n.body, n.created_at, n.updated_at
    from public.retro_notes as n
    where n.board_id = p_board
    order by n.created_at desc, n.id desc
    limit 1000;
end;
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
  -- The board is open: someone is writing on it. (Board first, then notes, everywhere: the sweep takes them in that order too.)
  insert into public.retro_boards as b (board_id) values (p_board)
  on conflict on constraint retro_boards_pkey do update set seen_at = now();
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
  update public.retro_boards as b set seen_at = now() where b.board_id = p_board;
  delete from public.retro_notes as n where n.board_id = p_board and n.id = p_id;
  return found;
end;
$$;

-- Delete every board that no page has had open for retro_wait(), notes and all. Returns how many
-- notes went. Nothing calls this unless it is scheduled (see the end of this file).
create or replace function public.retro_sweep()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_notes integer;
begin
  -- Notes whose board was never recorded as open (written before boards were tracked) start their wait now.
  insert into public.retro_boards (board_id)
  select distinct n.board_id
  from public.retro_notes as n
  where not exists (select 1 from public.retro_boards as b where b.board_id = n.board_id)
  on conflict on constraint retro_boards_pkey do nothing;

  -- One statement: a board's row goes first and its notes with it. A page that checks in at the
  -- same moment either gets there first and keeps the board, or waits and finds it empty.
  with gone as (
    delete from public.retro_boards as b
    where b.seen_at < now() - public.retro_wait()
    returning b.board_id
  ), cut as (
    delete from public.retro_notes as n
    using gone as g
    where n.board_id = g.board_id
    returning 1
  )
  select count(*)::integer into v_notes from cut;

  insert into public.retro_sweeps as s (one, ran_at, notes_deleted) values (true, now(), v_notes)
  on conflict on constraint retro_sweeps_pkey
  do update set ran_at = excluded.ran_at, notes_deleted = s.notes_deleted + excluded.notes_deleted;
  return v_notes;
end;
$$;

-- What the page may tell people. It reports a wait only while the sweep is really running
-- (it ran within the last five minutes), so the page never promises a deletion that is not happening.
create or replace function public.retro_policy()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when exists (select 1 from public.retro_sweeps as s where s.ran_at > now() - interval '5 minutes')
      then jsonb_build_object('delete_after_minutes', ceil(extract(epoch from public.retro_wait()) / 60)::integer)
    else '{}'::jsonb
  end;
$$;

-- The site never signs anyone in, so only the anon role may call these.
revoke all on function public.retro_list(text) from public, authenticated;
revoke all on function public.retro_save(text, text, text, text) from public, authenticated;
revoke all on function public.retro_remove(text, text) from public, authenticated;
revoke all on function public.retro_policy() from public, authenticated;
grant execute on function public.retro_list(text) to anon;
grant execute on function public.retro_save(text, text, text, text) to anon;
grant execute on function public.retro_remove(text, text) to anon;
grant execute on function public.retro_policy() to anon;

-- Nobody calls these through the API.
revoke all on function public.retro_sweep() from public, anon, authenticated;
revoke all on function public.retro_wait() from public, anon, authenticated;

-- ── Automatic deletion (optional) ──────────────────────────────────────────────────────────────
-- To delete each board once nobody has had it open for retro_wait(), run the sweep every minute.
-- On Supabase that is the Cron module (the pg_cron extension). These lines are left as comments so
-- that running this file never starts deleting anything by itself:
--
--   create extension if not exists pg_cron with schema pg_catalog;
--   grant usage on schema cron to postgres;
--   grant all privileges on all tables in schema cron to postgres;
--   select cron.schedule('retro-sweep', '* * * * *', 'select public.retro_sweep()');
--   -- pg_cron keeps a row for every run and never clears them:
--   select cron.schedule('retro-sweep-log', '23 4 * * *',
--     $$delete from cron.job_run_details where end_time < now() - interval '1 day'$$);
--
-- To stop:  select cron.unschedule('retro-sweep');
-- Boards that hold notes from before the sweep was scheduled start their wait at its first run.
