-- ============================================================================
-- 029: podcast_episodes.generation_type accepts 'first' (BE.first-kind, W2)
--
-- Why: the first episode a person hears is its own kind in contract 03 §1
-- (`EpisodeKind = weekly | first | onDemand | unknown`), but the inline CHECK
-- from 004 allowed only weekly / on_demand / milestone, so a brain insert of
-- 'first' failed. The brain writes `first` only after this is live
-- (BR.first-kind).
--
-- What it does: widens the CHECK by one value, nothing else. No column is
-- added or changed, no row is rewritten, the default ('weekly') stays. Dropping
-- and re-adding a CHECK takes a brief lock on a small table; the re-add is
-- NOT VALID so existing rows are never re-scanned (every existing value is in
-- the new list anyway). Idempotent: on a database where the constraint already
-- lists 'first', it is dropped and re-added as the same thing.
--
-- The constraint's name is the Postgres default for an inline CHECK
-- (podcast_episodes_generation_type_check). If production ever named it
-- otherwise, the DO block finds every CHECK on this column by its definition
-- and drops it, so the re-add below is the only CHECK on generation_type.
-- Files only: never applied to production by an agent.
-- ============================================================================

DO $$
DECLARE
    c RECORD;
BEGIN
    FOR c IN
        SELECT con.conname
        FROM pg_constraint con
        JOIN pg_class rel ON rel.oid = con.conrelid
        JOIN pg_namespace nsp ON nsp.oid = rel.relnamespace
        WHERE nsp.nspname = 'public'
          AND rel.relname = 'podcast_episodes'
          AND con.contype = 'c'
          AND (con.conname = 'podcast_episodes_generation_type_check'
               OR pg_get_constraintdef(con.oid) LIKE '%generation_type%')
    LOOP
        EXECUTE format('ALTER TABLE public.podcast_episodes DROP CONSTRAINT IF EXISTS %I', c.conname);
    END LOOP;
END $$;

ALTER TABLE public.podcast_episodes
    ADD CONSTRAINT podcast_episodes_generation_type_check
    CHECK (generation_type IN ('weekly', 'on_demand', 'milestone', 'first')) NOT VALID;

-- Every existing value is in the list, so validating is a read-only scan that
-- lets the planner trust the constraint; it takes only a SHARE UPDATE EXCLUSIVE
-- lock (writes keep going).
ALTER TABLE public.podcast_episodes
    VALIDATE CONSTRAINT podcast_episodes_generation_type_check;
