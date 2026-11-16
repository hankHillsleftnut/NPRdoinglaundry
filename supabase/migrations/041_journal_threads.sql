-- ============================================================================
-- 041: journal threads (R.threads, change 6 of 14 Nov; F120)
--      (041: the next free backend number in pipeline/migrations.md)
--
-- Goal: a journal is a thread. Your messages and Retro's replies load together,
-- in one order that never reshuffles, and an offline send or a retry lands in
-- the right thread exactly once.
--
-- Why: today the server keeps single entries (raw_content) with nothing
-- grouping them, and Retro's reply is kept for 48 hours in conversation_sends
-- (031) and for working memory in the brain's conversation_turns (brain 150).
-- Design and reasons: pipeline/state/research/threads-14nov.md. This adds:
--   journal_threads   one row per thread; the id is made on the phone
--   journal_messages  one row per message, both sides, with a per-thread
--                     position the server hands out. A person's message points
--                     at its raw_content row (the words stay there, once); a
--                     Retro reply holds its own text and points at the message
--                     it answers.
--   thread_send            store a message into a thread, once (wraps 034's
--                          entry_create, so the key, the fingerprint and the
--                          tombstone rules are the ones entries already have)
--   thread_reply_begin     take the right to ask the brain for one reply
--   thread_reply_finish    save the reply as a message (or mark it silent)
--   thread_reply_forget_attempt   give the right back when the brain never ran
--   threads_list           the list on the left: threads, plus every older
--                          entry as a one-message thread (no backfill)
--   thread_get             one thread, oldest first, newest page first
--   thread_rename          a title, the person's or the title writer's
--   thread_delete_begin / thread_delete_finish   delete a thread in two steps,
--                          with the brain's forget run for each entry between
--   journal_replies_forget drop replies that cited a forgotten entry
--   thread_spend_since     a person's spending in a window, summed in the database (the topic
--                          check's cap; the brain's three spend sources)
--   journal_tail           the endless journal's last thread, for break detection
--                          (change 36: a new thread starts after a long gap or a
--                          clear change of topic; the backend decides, this
--                          function only reads)
--   thread_context         a thread's turns for the brain's reply, each one marked
--                          as the person's or Retro's (Retro's are never evidence)
--
-- Change 36 (F137) update, 14 Nov: a thread records why and when it began
-- (break_reason, broke_at, break_detail). break_detail holds numbers only (gap
-- seconds, embedding distance, the small model's verdict): never words.
--
-- What it does NOT do, on purpose:
--   * no column on raw_content, no rewrite of old rows, no backfill;
--   * Retro's words never go into raw_content (the brain reads that table as
--     the person's evidence; brain 150's hard line);
--   * no cascade from a thread to raw_content: deleting a person's words must
--     go through the brain's forget_entry so what was learned goes too. The
--     cascades here run the safe way only: raw_content -> its message -> the
--     reply that answered it.
--
-- Additive. RLS on, no policies; nothing for anon/authenticated; reached
-- through the functions only (022 and 031's pattern). Account deletion removes
-- a person's rows by the users cascade.
-- Files only: never applied to production by an agent. Founder step.
--
-- Applying (review L4): run outside peak hours. Creating the two tables takes a
-- brief SHARE ROW EXCLUSIVE lock on raw_content and users (their foreign keys);
-- lock_timeout makes the migration give up instead of queueing inserts behind it.
--
-- Rollback (nothing else depends on these objects; no existing object is changed):
--   DROP FUNCTION IF EXISTS thread_spend_since(UUID, TIMESTAMPTZ), thread_context(UUID, UUID, BIGINT, INT), journal_tail(UUID, UUID, INT),
--     journal_replies_forget(UUID, UUID), thread_delete_finish(UUID, UUID),
--     thread_delete_begin(UUID, UUID, TEXT[], TIMESTAMPTZ), thread_rename(UUID, UUID, TEXT[], TEXT, TEXT, TIMESTAMPTZ),
--     thread_get(UUID, UUID, TEXT[], TEXT, INT, BIGINT), threads_list(UUID, TEXT[], TEXT, INT, BIGINT, UUID),
--     thread_reply_forget_attempt(UUID, UUID), thread_reply_finish(UUID, UUID, UUID, JSONB, TIMESTAMPTZ),
--     thread_reply_begin(UUID, UUID, UUID, INTEGER, TIMESTAMPTZ),
--     thread_send(UUID, UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TIMESTAMPTZ, BIGINT, TEXT, JSONB, TEXT[], JSONB, JSONB),
--     thread_adopt_legacy(UUID, UUID, TEXT[], TIMESTAMPTZ), thread_break_detail(JSONB), thread_message_json(journal_messages, TEXT);
--   DROP TABLE IF EXISTS journal_messages, journal_threads;
-- ============================================================================

SET lock_timeout = '3s';

CREATE TABLE IF NOT EXISTS journal_threads (
    id               UUID PRIMARY KEY,
    user_id          UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    -- 'deleting' and 'deleted' rows are the thread's tombstone: a late send into them is refused.
    state            TEXT NOT NULL DEFAULT 'active' CHECK (state IN ('active', 'deleting', 'deleted')),
    origin           TEXT NOT NULL DEFAULT 'journal' CHECK (origin IN ('journal', 'share', 'legacy')),
    title            TEXT CHECK (title IS NULL OR char_length(title) BETWEEN 1 AND 80),
    title_source     TEXT CHECK (title_source IS NULL OR title_source IN ('auto', 'person')),
    next_position    BIGINT NOT NULL DEFAULT 1,
    created_at       TIMESTAMPTZ NOT NULL,
    last_activity_at TIMESTAMPTZ NOT NULL,
    deleted_at       TIMESTAMPTZ,
    -- Why this thread began (change 36): the first ever, a long gap, a clear change of topic,
    -- the side list's "new thread", a share, or an older entry adopted as a thread.
    break_reason     TEXT NOT NULL DEFAULT 'manual'
                     CHECK (break_reason IN ('first', 'gap', 'topic', 'manual', 'share', 'legacy')),
    -- When it began: the person's moment on the message that started it.
    broke_at         TIMESTAMPTZ,
    -- How the break was decided: { gapSeconds, distance, judge, rule }. Numbers only, never words.
    break_detail     JSONB NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(break_detail) = 'object'),
    CHECK ((title IS NULL) = (title_source IS NULL))
);
-- Account deletion's users cascade (the list index below is partial).
CREATE INDEX IF NOT EXISTS idx_journal_threads_user ON journal_threads (user_id);
CREATE INDEX IF NOT EXISTS idx_journal_threads_list
    ON journal_threads (user_id, last_activity_at DESC, id DESC) WHERE state = 'active';

CREATE TABLE IF NOT EXISTS journal_messages (
    -- A person's message: the id the phone made (the send's Idempotency-Key). A reply: made here.
    id               UUID PRIMARY KEY,
    user_id          UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    thread_id        UUID NOT NULL REFERENCES journal_threads(id) ON DELETE CASCADE,
    -- The order of the thread. Handed out under the thread's lock; never changed afterwards.
    position         BIGINT NOT NULL,
    role             TEXT NOT NULL CHECK (role IN ('person', 'retro')),
    -- Person: the words live in raw_content, once. The brain's forget deletes that row; this row goes with it.
    raw_content_id   UUID REFERENCES raw_content(id) ON DELETE CASCADE,
    -- Reply: the message it answers; it goes when that message goes.
    reply_to         UUID REFERENCES journal_messages(id) ON DELETE CASCADE,
    text             TEXT,
    intent           TEXT CHECK (intent IS NULL OR intent IN ('fyi', 'question', 'correction', 'chat')),
    used             JSONB NOT NULL DEFAULT '[]',
    -- Person: the phone's own count of its messages in this thread (kept to check order, never used to sort).
    client_seq       BIGINT,
    -- Person: has Retro been asked about this message, and what came of it.
    reply_state      TEXT CHECK (reply_state IS NULL OR reply_state IN ('none', 'pending', 'done', 'silent')),
    reply_started_at TIMESTAMPTZ,
    -- The person's moment (clamped as entries are) or the moment the reply was saved. Shown, never sorted on.
    created_at       TIMESTAMPTZ NOT NULL,
    server_at        TIMESTAMPTZ NOT NULL,
    -- The order rows were stored in, across the person's threads (sends are one at a time per person).
    -- Only for "the person's latest message" (the journal's tail); never shown, never a thread's order.
    seq              BIGINT GENERATED ALWAYS AS IDENTITY,
    UNIQUE (thread_id, position),
    CHECK ((role = 'person') = (raw_content_id IS NOT NULL)),
    CHECK ((role = 'person') = (reply_state IS NOT NULL)),
    CHECK ((role = 'retro') = (reply_to IS NOT NULL)),
    CHECK ((role = 'retro') = (text IS NOT NULL AND btrim(text) <> ''))
);
CREATE UNIQUE INDEX IF NOT EXISTS journal_messages_raw_unique ON journal_messages (raw_content_id) WHERE raw_content_id IS NOT NULL;
-- One reply per message; also the index the reply_to cascade needs.
CREATE UNIQUE INDEX IF NOT EXISTS journal_messages_reply_unique ON journal_messages (reply_to) WHERE reply_to IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_journal_messages_user ON journal_messages (user_id);
-- journal_tail and thread_send: the person's latest message.
CREATE INDEX IF NOT EXISTS idx_journal_messages_person_latest ON journal_messages (user_id, seq DESC) WHERE role = 'person';

ALTER TABLE journal_threads ENABLE ROW LEVEL SECURITY;
ALTER TABLE journal_messages ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON journal_threads FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON journal_messages FROM PUBLIC, anon, authenticated, service_role;

-- One message as the doors read it.
CREATE OR REPLACE FUNCTION thread_message_json(m journal_messages, p_zone TEXT)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_strip_nulls(jsonb_build_object(
        'id', m.id,
        'thread_id', m.thread_id,
        'position', m.position,
        'role', m.role,
        'entry_id', m.raw_content_id,
        'content_type', r.content_type,
        'text', COALESCE(r.content, m.text),
        -- A link's address (the link kind is a placeholder: nothing is fetched yet).
        'url', CASE WHEN r.content_type IN ('link', 'shared_link') THEN r.metadata->>'url' END,
        'at', m.created_at,
        'day', (m.created_at AT TIME ZONE p_zone)::date,
        'processing_status', r.processing_status,
        'reply_to', m.reply_to,
        'intent', m.intent,
        'used', CASE WHEN m.role = 'retro' THEN m.used END,
        'reply_state', m.reply_state,
        'client_seq', m.client_seq))
      FROM (SELECT 1) one LEFT JOIN raw_content r ON r.id = m.raw_content_id;
$$;

-- How a break was decided, rebuilt from known keys only (review L2): gapSeconds and distance as
-- numbers, judge and rule from fixed sets. Anything else (words, ids) is dropped.
CREATE OR REPLACE FUNCTION thread_break_detail(p_detail JSONB)
RETURNS JSONB
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE WHEN jsonb_typeof(p_detail) <> 'object' OR p_detail IS NULL THEN '{}'::jsonb ELSE jsonb_strip_nulls(jsonb_build_object(
        'gapSeconds', CASE WHEN jsonb_typeof(p_detail->'gapSeconds') = 'number' THEN p_detail->'gapSeconds' END,
        'distance',   CASE WHEN jsonb_typeof(p_detail->'distance') = 'number' THEN p_detail->'distance' END,
        'judge',      CASE WHEN p_detail->>'judge' IN ('same', 'new', 'failed') THEN p_detail->'judge' END,
        'rule',       CASE WHEN p_detail->>'rule' IN ('first', 'gap', 'short', 'gate', 'judge', 'fallback', 'no_embedding', 'topic_off', 'spend_capped')
                           THEN p_detail->'rule' END)) END;
$$;

-- An older entry (sent before threads) shown as a one-message thread carries its own id as the thread
-- id. The first time anything is written to that thread, it becomes a real one, with the entry as message 1.
-- Returns true when a thread row now exists for this person under p_thread. Caller holds the thread lock.
CREATE OR REPLACE FUNCTION thread_adopt_legacy(p_user UUID, p_thread UUID, p_types TEXT[], p_now TIMESTAMPTZ)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_row raw_content%ROWTYPE;
    v_at TIMESTAMPTZ;
BEGIN
    IF EXISTS (SELECT 1 FROM journal_threads WHERE id = p_thread) THEN
        RETURN EXISTS (SELECT 1 FROM journal_threads WHERE id = p_thread AND user_id = p_user);
    END IF;
    SELECT * INTO v_row FROM raw_content r
     WHERE r.id = p_thread AND r.user_id = p_user AND r.content_type = ANY(p_types)
       AND NOT EXISTS (SELECT 1 FROM journal_messages m WHERE m.raw_content_id = r.id);
    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;
    v_at := COALESCE(v_row.content_date, v_row.created_at);
    INSERT INTO journal_threads (id, user_id, origin, next_position, created_at, last_activity_at, break_reason, broke_at)
    VALUES (p_thread, p_user, 'legacy', 2, v_at, v_at, 'legacy', v_at);
    INSERT INTO journal_messages (id, user_id, thread_id, position, role, raw_content_id, reply_state, created_at, server_at)
    VALUES (v_row.id, p_user, p_thread, 1, 'person', v_row.id, 'none', v_at, p_now);
    RETURN TRUE;
END;
$$;

-- Sending a message into a thread (POST /v2/threads/:id/messages, and a share that starts a thread).
-- The thread is made by its first message: there is no separate "create thread" call to lose offline.
-- p_break ({ reason, detail }) says why a NEW thread begins; it is ignored when the thread exists.
-- Without it a new thread is 'manual' (or 'share' for a share).
--   { outcome: 'created' | 'replayed' | 'attached', message, thread: { id, break_reason, broke_at } }
--       attached: the entry was already stored through the old /v2/entries door; it is now in the thread
--   { outcome: 'mismatch' }    same message id with other words, or already in another thread
--   { outcome: 'deleted' }     the message or the thread was deleted: the outbox drops the send
--   { outcome: 'not_found' }   the thread id is someone else's
--   { outcome: 'tail_moved' }  p_tail ({ expected: thread id | null }) was given and the journal's tail is
--                              no longer that thread: nothing is stored, the caller decides again
--   { outcome: 'no_user' }
CREATE OR REPLACE FUNCTION thread_send(
    p_user UUID, p_thread UUID, p_message_id TEXT, p_content_type TEXT, p_content TEXT, p_content_date TIMESTAMPTZ,
    p_request_hash TEXT, p_app_version TEXT, p_zone TEXT, p_now TIMESTAMPTZ,
    p_client_seq BIGINT, p_origin TEXT, p_extra JSONB, p_types TEXT[], p_break JSONB DEFAULT NULL,
    p_tail JSONB DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_zone TEXT;
    v_thread journal_threads%ROWTYPE;
    v_have_thread BOOLEAN;
    v_result JSONB;
    v_outcome TEXT;
    v_raw UUID;
    v_msg journal_messages%ROWTYPE;
    v_pos BIGINT;
    v_tail UUID;
BEGIN
    v_zone := resolve_zone(p_user, p_zone);
    IF v_zone IS NULL THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;

    -- One send per person at a time (always taken before the thread's lock): the endless journal chose
    -- this thread from a tail it read earlier, outside this transaction. If another of the person's
    -- messages landed since (a second device, two sends in flight), the tail has moved and the choice is
    -- stale: answer 'tail_moved' and store nothing; the door reads the tail and decides again.
    PERFORM pg_advisory_xact_lock(hashtext('journal_person'), hashtext(p_user::text));
    IF p_tail IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM journal_messages WHERE id = p_message_id::uuid AND user_id = p_user) THEN
        SELECT m.thread_id INTO v_tail FROM journal_messages m JOIN journal_threads t ON t.id = m.thread_id
         WHERE m.user_id = p_user AND m.role = 'person' AND t.state = 'active'
         ORDER BY m.seq DESC LIMIT 1;
        IF v_tail IS DISTINCT FROM NULLIF(p_tail->>'expected', '')::uuid THEN
            RETURN jsonb_build_object('outcome', 'tail_moved');
        END IF;
    END IF;

    -- One writer per thread: positions are handed out in the order sends commit.
    PERFORM pg_advisory_xact_lock(hashtext('journal_thread'), hashtext(p_thread::text));
    v_have_thread := thread_adopt_legacy(p_user, p_thread, p_types, p_now);
    SELECT * INTO v_thread FROM journal_threads WHERE id = p_thread;
    IF FOUND THEN
        IF v_thread.user_id <> p_user THEN
            RETURN jsonb_build_object('outcome', 'not_found');
        END IF;
        IF v_thread.state <> 'active' THEN
            RETURN jsonb_build_object('outcome', 'deleted');
        END IF;
    ELSIF EXISTS (SELECT 1 FROM raw_content WHERE id = p_thread) THEN
        -- A new thread can't take an entry's id: that id names someone's (or an already-threaded)
        -- older entry, which only its owner's adoption may turn into a thread (review L6).
        RETURN jsonb_build_object('outcome', 'not_found');
    END IF;

    -- A message id is the row's key: one that is already someone else's message is refused before anything is stored.
    IF EXISTS (SELECT 1 FROM journal_messages WHERE id = p_message_id::uuid AND user_id <> p_user) THEN
        RETURN jsonb_build_object('outcome', 'mismatch');
    END IF;

    -- The entry itself, by 034's rules (the key, the fingerprint, the tombstone).
    v_result := entry_create(p_user, p_message_id, p_content_type, p_content, p_content_date, p_request_hash, p_app_version, p_zone, p_now);
    v_outcome := v_result->>'outcome';
    IF v_outcome NOT IN ('created', 'replayed') THEN
        RETURN v_result;
    END IF;
    v_raw := (v_result->'entry'->>'id')::uuid;

    SELECT * INTO v_msg FROM journal_messages WHERE raw_content_id = v_raw;
    IF FOUND THEN
        IF v_msg.thread_id <> p_thread THEN
            RETURN jsonb_build_object('outcome', 'mismatch');
        END IF;
        SELECT * INTO v_thread FROM journal_threads WHERE id = v_msg.thread_id;
        RETURN jsonb_build_object('outcome', 'replayed', 'message', thread_message_json(v_msg, v_zone),
            'thread', jsonb_build_object('id', v_thread.id, 'break_reason', v_thread.break_reason, 'broke_at', v_thread.broke_at));
    END IF;

    IF v_outcome = 'created' AND p_extra IS NOT NULL THEN
        UPDATE raw_content SET metadata = metadata || jsonb_strip_nulls(p_extra) WHERE id = v_raw AND user_id = p_user;
    END IF;
    IF NOT v_have_thread THEN
        INSERT INTO journal_threads (id, user_id, origin, created_at, last_activity_at, break_reason, broke_at, break_detail)
        VALUES (p_thread, p_user, COALESCE(p_origin, 'journal'), p_now, p_now,
                CASE WHEN p_break->>'reason' IN ('first', 'gap', 'topic', 'manual', 'share') THEN p_break->>'reason'
                     WHEN p_origin = 'share' THEN 'share' ELSE 'manual' END,
                (v_result->'entry'->>'at')::timestamptz,
                thread_break_detail(p_break->'detail'));
    END IF;
    UPDATE journal_threads
       SET next_position = next_position + 1, last_activity_at = GREATEST(last_activity_at, p_now)
     WHERE id = p_thread
    RETURNING next_position - 1 INTO v_pos;
    INSERT INTO journal_messages (id, user_id, thread_id, position, role, raw_content_id, client_seq, reply_state, created_at, server_at)
    VALUES (p_message_id::uuid, p_user, p_thread, v_pos, 'person', v_raw, p_client_seq, 'none',
            (v_result->'entry'->>'at')::timestamptz, p_now)
    RETURNING * INTO v_msg;
    SELECT * INTO v_thread FROM journal_threads WHERE id = p_thread;
    RETURN jsonb_build_object(
        'outcome', CASE WHEN v_outcome = 'created' THEN 'created' ELSE 'attached' END,
        'message', thread_message_json(v_msg, v_zone),
        'thread', jsonb_build_object('id', v_thread.id, 'break_reason', v_thread.break_reason, 'broke_at', v_thread.broke_at));
END;
$$;

-- Taking the right to ask the brain for the reply to one message (POST .../messages/:id/reply).
--   { outcome: 'new', position, entry_id, content_type, text }      yours: call the brain
--   { outcome: 'stale', started_at, position, entry_id, content_type, text }
--                                 an earlier attempt is older than p_stale_seconds: yours now (the door first
--                                 looks for a reply that landed since started_at before calling again)
--   { outcome: 'pending', started_at, age_seconds }       someone holds it and may still be in flight
--   { outcome: 'done', reply }    reply is the stored message, or null when Retro said nothing
--   { outcome: 'not_found' }
CREATE OR REPLACE FUNCTION thread_reply_begin(p_user UUID, p_thread UUID, p_message UUID, p_stale_seconds INTEGER, p_now TIMESTAMPTZ)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_zone TEXT;
    v_msg journal_messages%ROWTYPE;
    v_reply journal_messages%ROWTYPE;
    v_row raw_content%ROWTYPE;
    v_age DOUBLE PRECISION;
BEGIN
    v_zone := resolve_zone(p_user, NULL);
    SELECT m.* INTO v_msg FROM journal_messages m JOIN journal_threads t ON t.id = m.thread_id
     WHERE m.id = p_message AND m.thread_id = p_thread AND m.user_id = p_user AND m.role = 'person' AND t.state = 'active'
       FOR UPDATE OF m;
    IF NOT FOUND OR v_zone IS NULL THEN
        RETURN jsonb_build_object('outcome', 'not_found');
    END IF;
    IF v_msg.reply_state IN ('done', 'silent') THEN
        SELECT * INTO v_reply FROM journal_messages WHERE reply_to = p_message;
        RETURN jsonb_build_object('outcome', 'done', 'reply', CASE WHEN FOUND THEN thread_message_json(v_reply, v_zone) END);
    END IF;
    SELECT * INTO v_row FROM raw_content WHERE id = v_msg.raw_content_id;
    IF v_msg.reply_state = 'pending' THEN
        v_age := GREATEST(0, EXTRACT(EPOCH FROM (p_now - v_msg.reply_started_at)));
        IF v_age < p_stale_seconds THEN
            RETURN jsonb_build_object('outcome', 'pending', 'started_at', v_msg.reply_started_at, 'age_seconds', v_age);
        END IF;
        UPDATE journal_messages SET reply_started_at = p_now WHERE id = p_message;
        RETURN jsonb_build_object('outcome', 'stale', 'started_at', v_msg.reply_started_at, 'position', v_msg.position,
                                  'entry_id', v_row.id, 'content_type', v_row.content_type, 'text', v_row.content);
    END IF;
    UPDATE journal_messages SET reply_state = 'pending', reply_started_at = p_now WHERE id = p_message;
    RETURN jsonb_build_object('outcome', 'new', 'position', v_msg.position, 'entry_id', v_row.id, 'content_type', v_row.content_type, 'text', v_row.content);
END;
$$;

-- Saving the reply as a message in the thread, once. An empty text is a silent reply: no row, the
-- message is marked 'silent'. A message that was forgotten while the brain was thinking is not_found
-- and the reply is not kept anywhere. A reply that cites something forgotten while it was being
-- written is stored as silent: it would repeat words the person took back, and the forget's sweep
-- has already run (reviews H1b, 3 H2). Forgotten means: an entry that is no longer a live
-- raw_content row of the person or is tombstoned by 034 (the door writes the tombstone before the
-- brain's forget); a fact, answer, pattern or saved link no longer in the brain's assertions,
-- question_answers, behavior_patterns or reference_items (checked only where that table exists).
-- Fail closed (review 4 H3): any kind not on the allow-list (entry, fact, answer, pattern, saved),
-- 'turn' included (review M3), is stored as silent. A new kind needs a check here first
-- (backend tests/threads-citation-kinds.test.ts fails until it has one).
-- Serialized with the brain's forget_entry (review 3 L11): this takes the same per-person advisory
-- lock forget_entry holds for its whole transaction, before reading anything. So either the forget
-- committed first (this check sees the rows gone) or it waits for this commit, and its sweep of
-- journal_messages (brain 160) then finds the stored reply by its `used`. The thread lock only
-- orders replies within the thread.
--   { outcome: 'done', reply }  |  { outcome: 'not_found' }
CREATE OR REPLACE FUNCTION thread_reply_finish(p_user UUID, p_thread UUID, p_message UUID, p_reply JSONB, p_now TIMESTAMPTZ)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_zone TEXT;
    v_msg journal_messages%ROWTYPE;
    v_reply journal_messages%ROWTYPE;
    v_text TEXT;
    v_pos BIGINT;
    v_used JSONB;
    v_kind TEXT;
    v_table TEXT;
    v_claim_gone BOOLEAN := FALSE;
BEGIN
    v_zone := resolve_zone(p_user, NULL);
    -- forget_entry's lock first (it takes no thread lock, so the two orders can't cross).
    PERFORM pg_advisory_xact_lock(hashtextextended('forget_entry:' || p_user::text, 0));
    PERFORM pg_advisory_xact_lock(hashtext('journal_thread'), hashtext(p_thread::text));
    SELECT m.* INTO v_msg FROM journal_messages m JOIN journal_threads t ON t.id = m.thread_id
     WHERE m.id = p_message AND m.thread_id = p_thread AND m.user_id = p_user AND m.role = 'person' AND t.state = 'active'
       FOR UPDATE OF m;
    IF NOT FOUND OR v_zone IS NULL THEN
        RETURN jsonb_build_object('outcome', 'not_found');
    END IF;
    IF v_msg.reply_state IN ('done', 'silent') THEN
        SELECT * INTO v_reply FROM journal_messages WHERE reply_to = p_message;
        RETURN jsonb_build_object('outcome', 'done', 'reply', CASE WHEN FOUND THEN thread_message_json(v_reply, v_zone) END);
    END IF;
    v_used := COALESCE(p_reply->'used', '[]'::jsonb);
    -- A `used` that isn't a list can't be checked: silent (review 5 nit, fail closed).
    IF jsonb_typeof(v_used) <> 'array' THEN
        UPDATE journal_messages SET reply_state = 'silent' WHERE id = p_message;
        RETURN jsonb_build_object('outcome', 'done', 'reply', NULL);
    END IF;
    -- A cited claim the brain's forget deleted (the brain's tables; skipped where one is absent).
    FOR v_kind, v_table IN SELECT k, t FROM (VALUES ('fact', 'assertions'), ('answer', 'question_answers'), ('pattern', 'behavior_patterns'), ('saved', 'reference_items')) x(k, t) LOOP
        EXIT WHEN v_claim_gone;
        IF to_regclass('public.' || v_table) IS NOT NULL THEN
            EXECUTE format($q$SELECT EXISTS (SELECT 1 FROM jsonb_array_elements($1) u
                                 WHERE u->>'kind' = $2
                                   AND NOT EXISTS (SELECT 1 FROM %I c WHERE c.user_id = $3 AND c.id::text = lower(u->>'id')))$q$, v_table)
               INTO v_claim_gone USING v_used, v_kind, p_user;
        END IF;
    END LOOP;
    v_text := btrim(COALESCE(p_reply->>'text', ''));
    IF v_text = '' OR v_claim_gone OR (jsonb_typeof(p_reply->'used') = 'array' AND EXISTS (
            SELECT 1 FROM jsonb_array_elements(p_reply->'used') u
             -- Fail closed (review 4 H3): a kind not on this list can't be checked, so it is never stored.
             WHERE COALESCE(u->>'kind', '') NOT IN ('entry', 'fact', 'answer', 'pattern', 'saved')
                OR (u->>'kind' = 'entry' AND (
                       NOT EXISTS (SELECT 1 FROM raw_content r WHERE r.user_id = p_user AND r.id::text = lower(u->>'id'))
                       OR EXISTS (SELECT 1 FROM entry_tombstones x WHERE x.user_id = p_user AND x.entry_id::text = lower(u->>'id')))))) THEN
        UPDATE journal_messages SET reply_state = 'silent' WHERE id = p_message;
        RETURN jsonb_build_object('outcome', 'done', 'reply', NULL);
    END IF;
    UPDATE journal_threads
       SET next_position = next_position + 1, last_activity_at = GREATEST(last_activity_at, p_now)
     WHERE id = p_thread
    RETURNING next_position - 1 INTO v_pos;
    INSERT INTO journal_messages (id, user_id, thread_id, position, role, reply_to, text, intent, used, created_at, server_at)
    VALUES (gen_random_uuid(), p_user, p_thread, v_pos, 'retro', p_message, v_text,
            CASE WHEN p_reply->>'intent' IN ('fyi', 'question', 'correction', 'chat') THEN p_reply->>'intent' ELSE 'chat' END,
            CASE WHEN jsonb_typeof(p_reply->'used') = 'array' THEN p_reply->'used' ELSE '[]'::jsonb END,
            p_now, p_now)
    RETURNING * INTO v_reply;
    UPDATE journal_messages SET reply_state = 'done' WHERE id = p_message;
    RETURN jsonb_build_object('outcome', 'done', 'reply', thread_message_json(v_reply, v_zone));
END;
$$;

-- The brain refused before doing anything (400, spend cap, no connection and nothing landed): the next ask calls it again.
CREATE OR REPLACE FUNCTION thread_reply_forget_attempt(p_user UUID, p_message UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_changed INTEGER;
BEGIN
    UPDATE journal_messages SET reply_state = 'none', reply_started_at = NULL
     WHERE id = p_message AND user_id = p_user AND role = 'person' AND reply_state = 'pending';
    GET DIAGNOSTICS v_changed = ROW_COUNT;
    RETURN v_changed = 1;
END;
$$;

-- The list on the left (GET /v2/threads): threads by last activity, newest first, in keyed pages.
-- An entry that is in no thread (everything sent before threads, and anything an old app build still
-- sends through /v2/entries) is listed as a one-message thread under its own id, so nothing is
-- backfilled and nothing goes missing. The brain's second copy of a typed entry (reply.ts saved the
-- same words again as a 'conversation' row with no key) is not listed twice.
--   { threads: [{ id, title, title_source, origin, legacy, at, at_us, messages, preview, break_reason, broke_at }] } | { outcome: 'no_user' }
CREATE OR REPLACE FUNCTION threads_list(p_user UUID, p_types TEXT[], p_zone TEXT, p_limit INT, p_before_us BIGINT, p_before_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_zone TEXT;
    v_threads JSONB;
BEGIN
    v_zone := resolve_zone(p_user, p_zone);
    IF v_zone IS NULL THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;
    -- Each branch applies the cursor and the page size itself (review L5), so a page reads at most
    -- p_limit threads and p_limit older entries, never the person's whole history; counts and
    -- previews are computed for the page only.
    WITH real AS (
        SELECT t.id, t.title, t.title_source, t.origin, FALSE AS legacy, t.last_activity_at AS at,
               t.break_reason, t.broke_at, NULL::bigint AS messages, NULL::text AS preview
          FROM journal_threads t
         WHERE t.user_id = p_user AND t.state = 'active'
           AND EXISTS (SELECT 1 FROM journal_messages m WHERE m.thread_id = t.id)
           AND (p_before_us IS NULL OR ((EXTRACT(EPOCH FROM t.last_activity_at) * 1000000)::bigint, t.id) < (p_before_us, p_before_id))
         ORDER BY t.last_activity_at DESC, t.id DESC
         LIMIT p_limit
    ), legacy AS (
        SELECT r.id, NULL::text AS title, NULL::text AS title_source, 'legacy'::text AS origin, TRUE AS legacy,
               COALESCE(r.content_date, r.created_at) AS at,
               'legacy'::text AS break_reason, COALESCE(r.content_date, r.created_at) AS broke_at,
               1::bigint AS messages, left(r.content, 160) AS preview
          FROM raw_content r
         WHERE r.user_id = p_user AND r.content_type = ANY(p_types)
           AND (p_before_us IS NULL OR ((EXTRACT(EPOCH FROM COALESCE(r.content_date, r.created_at)) * 1000000)::bigint, r.id) < (p_before_us, p_before_id))
           AND NOT EXISTS (SELECT 1 FROM journal_messages m WHERE m.raw_content_id = r.id)
           AND NOT (r.content_type = 'conversation' AND r.metadata->>'client_entry_id' IS NULL AND EXISTS (
                   SELECT 1 FROM raw_content k
                    WHERE k.user_id = p_user AND k.id <> r.id AND k.metadata->>'client_entry_id' IS NOT NULL
                      AND k.content = r.content
                      AND k.created_at BETWEEN r.created_at - INTERVAL '10 minutes' AND r.created_at + INTERVAL '10 minutes'))
         ORDER BY COALESCE(r.content_date, r.created_at) DESC, r.id DESC
         LIMIT p_limit
    ), top AS (
        SELECT x.* FROM (SELECT * FROM real UNION ALL SELECT * FROM legacy) x
         ORDER BY x.at DESC, x.id DESC
         LIMIT p_limit
    ), page AS (
        SELECT x.id, x.title, x.title_source, x.origin, x.legacy, x.at, x.break_reason, x.broke_at,
               CASE WHEN x.legacy THEN x.messages ELSE (SELECT count(*) FROM journal_messages m WHERE m.thread_id = x.id) END AS messages,
               CASE WHEN x.legacy THEN x.preview ELSE (SELECT left(r.content, 160) FROM journal_messages m JOIN raw_content r ON r.id = m.raw_content_id
                                                        WHERE m.thread_id = x.id AND m.role = 'person' ORDER BY m.position LIMIT 1) END AS preview,
               (EXTRACT(EPOCH FROM x.at) * 1000000)::bigint AS at_us
          FROM top x
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', p.id, 'title', p.title, 'title_source', p.title_source, 'origin', p.origin, 'legacy', p.legacy,
               'at', p.at, 'at_us', p.at_us, 'messages', p.messages, 'preview', p.preview,
               'break_reason', p.break_reason, 'broke_at', p.broke_at)
               ORDER BY p.at DESC, p.id DESC), '[]'::jsonb)
      INTO v_threads FROM page p;
    RETURN jsonb_build_object('threads', v_threads);
END;
$$;

-- One thread (GET /v2/threads/:id): the newest p_limit messages before p_before_position (all when null),
-- returned oldest first. An older entry's own id answers as a one-message thread.
--   { thread: { id, title, title_source, origin, legacy, at, messages }, messages: [...] } | { outcome: 'not_found' | 'no_user' }
CREATE OR REPLACE FUNCTION thread_get(p_user UUID, p_thread UUID, p_types TEXT[], p_zone TEXT, p_limit INT, p_before_position BIGINT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_zone TEXT;
    v_thread journal_threads%ROWTYPE;
    v_row raw_content%ROWTYPE;
    v_messages JSONB;
    v_count BIGINT;
BEGIN
    v_zone := resolve_zone(p_user, p_zone);
    IF v_zone IS NULL THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;
    SELECT * INTO v_thread FROM journal_threads WHERE id = p_thread AND user_id = p_user AND state = 'active';
    IF FOUND THEN
        SELECT COALESCE(jsonb_agg(thread_message_json(m, v_zone) ORDER BY m.position), '[]'::jsonb) INTO v_messages
          FROM (SELECT * FROM journal_messages
                 WHERE thread_id = p_thread AND (p_before_position IS NULL OR position < p_before_position)
                 ORDER BY position DESC LIMIT p_limit) m;
        SELECT count(*) INTO v_count FROM journal_messages WHERE thread_id = p_thread;
        RETURN jsonb_build_object(
            'thread', jsonb_build_object('id', v_thread.id, 'title', v_thread.title, 'title_source', v_thread.title_source,
                                         'origin', v_thread.origin, 'legacy', FALSE, 'at', v_thread.last_activity_at, 'messages', v_count,
                                         'break_reason', v_thread.break_reason, 'broke_at', v_thread.broke_at),
            'messages', v_messages);
    END IF;
    IF EXISTS (SELECT 1 FROM journal_threads WHERE id = p_thread) THEN
        RETURN jsonb_build_object('outcome', 'not_found');
    END IF;
    SELECT * INTO v_row FROM raw_content r
     WHERE r.id = p_thread AND r.user_id = p_user AND r.content_type = ANY(p_types)
       AND NOT EXISTS (SELECT 1 FROM journal_messages m WHERE m.raw_content_id = r.id);
    IF NOT FOUND THEN
        RETURN jsonb_build_object('outcome', 'not_found');
    END IF;
    RETURN jsonb_build_object(
        'thread', jsonb_build_object('id', v_row.id, 'title', NULL, 'title_source', NULL, 'origin', 'legacy', 'legacy', TRUE,
                                     'at', COALESCE(v_row.content_date, v_row.created_at), 'messages', 1,
                                     'break_reason', 'legacy', 'broke_at', COALESCE(v_row.content_date, v_row.created_at)),
        'messages', CASE WHEN p_before_position IS NOT NULL AND p_before_position <= 1 THEN '[]'::jsonb ELSE jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
            'id', v_row.id, 'thread_id', v_row.id, 'position', 1, 'role', 'person', 'entry_id', v_row.id,
            'content_type', v_row.content_type, 'text', v_row.content,
            'at', COALESCE(v_row.content_date, v_row.created_at),
            'day', (COALESCE(v_row.content_date, v_row.created_at) AT TIME ZONE v_zone)::date,
            'processing_status', v_row.processing_status, 'reply_state', 'none'))) END);
END;
$$;

-- A title. The person's rename always wins; the title writer ('auto') never replaces a title the person chose.
-- True when the title changed.
CREATE OR REPLACE FUNCTION thread_rename(p_user UUID, p_thread UUID, p_types TEXT[], p_title TEXT, p_source TEXT, p_now TIMESTAMPTZ)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_changed INTEGER;
BEGIN
    IF p_source NOT IN ('auto', 'person') OR p_title IS NULL OR btrim(p_title) = '' THEN
        RETURN FALSE;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('journal_thread'), hashtext(p_thread::text));
    IF NOT thread_adopt_legacy(p_user, p_thread, p_types, p_now) THEN
        RETURN FALSE;
    END IF;
    UPDATE journal_threads SET title = left(btrim(p_title), 80), title_source = p_source
     WHERE id = p_thread AND user_id = p_user AND state = 'active'
       AND (p_source = 'person' OR title_source IS DISTINCT FROM 'person');
    GET DIAGNOSTICS v_changed = ROW_COUNT;
    RETURN v_changed = 1;
END;
$$;

-- Deleting a thread, step 1 (DELETE /v2/threads/:id): the thread stops taking sends and leaves the
-- list, and the door gets the entries it must now forget one by one (tombstone, then the brain's
-- forget, as DELETE /v2/entries/:id does). Safe to call again: it answers with what is still left.
--   { outcome: 'deleting', entries: [uuid, ...] } | { outcome: 'deleted' } | { outcome: 'not_found' }
CREATE OR REPLACE FUNCTION thread_delete_begin(p_user UUID, p_thread UUID, p_types TEXT[], p_now TIMESTAMPTZ)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_thread journal_threads%ROWTYPE;
    v_entries JSONB;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtext('journal_thread'), hashtext(p_thread::text));
    IF NOT thread_adopt_legacy(p_user, p_thread, p_types, p_now) THEN
        RETURN jsonb_build_object('outcome', 'not_found');
    END IF;
    SELECT * INTO v_thread FROM journal_threads WHERE id = p_thread AND user_id = p_user;
    IF v_thread.state = 'deleted' THEN
        RETURN jsonb_build_object('outcome', 'deleted');
    END IF;
    UPDATE journal_threads SET state = 'deleting', deleted_at = COALESCE(deleted_at, p_now) WHERE id = p_thread;
    SELECT COALESCE(jsonb_agg(m.raw_content_id ORDER BY m.position), '[]'::jsonb) INTO v_entries
      FROM journal_messages m WHERE m.thread_id = p_thread AND m.role = 'person';
    RETURN jsonb_build_object('outcome', 'deleting', 'entries', v_entries);
END;
$$;

-- Deleting a thread, step 2: once the brain has forgotten every entry (their message rows went with
-- them), whatever is left (replies) goes and the row stays as a bare tombstone with no words in it.
-- False while a person's message is still there (a forget has not finished): the door answers
-- upstream_unavailable and the retry carries on.
CREATE OR REPLACE FUNCTION thread_delete_finish(p_user UUID, p_thread UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    -- forget_entry's lock first, then the thread's (review 5 L18): the same order as
    -- thread_reply_finish, so this sweep and a forget's never meet the same rows in a different order.
    PERFORM pg_advisory_xact_lock(hashtextextended('forget_entry:' || p_user::text, 0));
    PERFORM pg_advisory_xact_lock(hashtext('journal_thread'), hashtext(p_thread::text));
    IF NOT EXISTS (SELECT 1 FROM journal_threads WHERE id = p_thread AND user_id = p_user AND state IN ('deleting', 'deleted')) THEN
        RETURN FALSE;
    END IF;
    IF EXISTS (SELECT 1 FROM journal_messages WHERE thread_id = p_thread AND role = 'person') THEN
        RETURN FALSE;
    END IF;
    DELETE FROM journal_messages WHERE thread_id = p_thread;
    UPDATE journal_threads SET state = 'deleted', title = NULL, title_source = NULL WHERE id = p_thread;
    RETURN TRUE;
END;
$$;

-- After an entry is forgotten: a reply anywhere that cited it can repeat its words, so it goes too
-- (the same rule brain 158 applies to conversation_turns.used). The reply that answered the entry
-- has already gone by the reply_to cascade. Replies that cited a fact, answer, pattern or why
-- deleted with the entry are swept inside the brain's forget_entry (brain 160, review 3 H2), in the
-- forget's own transaction, since only it knows those ids. This repeats the entry part after the
-- forget commits (and covers a brain before 160).
-- Returns how many replies it deleted (counted from the DELETE itself; review L9).
CREATE OR REPLACE FUNCTION journal_replies_forget(p_user UUID, p_raw UUID)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_n INTEGER;
BEGIN
    -- forget_entry's lock first (review 4 L14): every sweep of journal_messages (this, brain 160's
    -- forget_entry and delete_integration_connection_data, thread_reply_finish) runs in one order.
    PERFORM pg_advisory_xact_lock(hashtextextended('forget_entry:' || p_user::text, 0));
    WITH gone AS (
        DELETE FROM journal_messages t
         WHERE t.user_id = p_user AND t.role = 'retro' AND jsonb_typeof(t.used) = 'array'
           AND EXISTS (SELECT 1 FROM jsonb_array_elements(t.used) u WHERE lower(u->>'id') = lower(p_raw::text))
        RETURNING t.reply_to
    ), answered AS (
        UPDATE journal_messages m SET reply_state = 'silent' FROM gone g WHERE m.id = g.reply_to
        RETURNING m.id
    )
    SELECT count(*) INTO v_n FROM gone;
    RETURN v_n;
END;
$$;

-- A person's spending in the window, summed in the database (review L8): the same three sources
-- the brain's spend guard reads (spend-guard.ts): pipeline_run_traces' cost_breakdown.est_usd,
-- question_research_log.cost_usd and spend_ledger.usd. Those tables are the brain's; one that is
-- not on this database counts 0. No row limit applies to a sum.
CREATE OR REPLACE FUNCTION thread_spend_since(p_user UUID, p_since TIMESTAMPTZ)
RETURNS NUMERIC
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_total NUMERIC := 0;
    v_n NUMERIC;
BEGIN
    IF to_regclass('public.spend_ledger') IS NOT NULL THEN
        EXECUTE 'SELECT COALESCE(sum(usd), 0) FROM spend_ledger WHERE user_id = $1 AND at >= $2' INTO v_n USING p_user, p_since;
        v_total := v_total + v_n;
    END IF;
    IF to_regclass('public.pipeline_run_traces') IS NOT NULL THEN
        EXECUTE $q$SELECT COALESCE(sum(CASE WHEN jsonb_typeof(cost_breakdown->'est_usd') = 'number' THEN (cost_breakdown->>'est_usd')::numeric ELSE 0 END), 0)
                     FROM pipeline_run_traces WHERE user_id = $1 AND started_at >= $2$q$ INTO v_n USING p_user, p_since;
        v_total := v_total + v_n;
    END IF;
    IF to_regclass('public.question_research_log') IS NOT NULL THEN
        EXECUTE 'SELECT COALESCE(sum(cost_usd), 0) FROM question_research_log WHERE user_id = $1 AND researched_at >= $2' INTO v_n USING p_user, p_since;
        v_total := v_total + v_n;
    END IF;
    RETURN v_total;
END;
$$;

-- The endless journal's tail, for break detection (POST /v2/journal/messages; change 36).
-- Reads only. The backend decides whether the next message breaks, then calls thread_send.
--   existing: this message id is already stored for the person (a replay): its thread, so a retry
--             lands where the first send did and the detector is not asked twice
--   tail:     the person's most recently active thread, the moment of its latest message (the
--             person's own moment on their messages) and their last p_context messages' words,
--             oldest first; null when they have no thread yet
-- A message id that is someone else's answers existing = null: thread_send then refuses it.
--   { existing: { thread_id } | null, tail: { thread_id, last_at, recent: [text] } | null } | { outcome: 'no_user' }
CREATE OR REPLACE FUNCTION journal_tail(p_user UUID, p_message_id UUID, p_context INT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_existing JSONB;
    v_thread journal_threads%ROWTYPE;
    v_last TIMESTAMPTZ;
    v_recent JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user) THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;
    SELECT jsonb_build_object('thread_id', m.thread_id) INTO v_existing
      FROM journal_messages m WHERE m.id = p_message_id AND m.user_id = p_user;
    -- The thread of the person's latest message. Never last_activity_at: Retro's reply bumps that when it
    -- is saved (up to 240 s later), which would pull the journal back into an older thread.
    SELECT t.* INTO v_thread FROM journal_messages m JOIN journal_threads t ON t.id = m.thread_id
     WHERE m.user_id = p_user AND m.role = 'person' AND t.state = 'active'
     ORDER BY m.seq DESC LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('existing', v_existing, 'tail', NULL);
    END IF;
    -- The person's own moments only: a reply's created_at is the server's clock when it was saved.
    SELECT max(m.created_at) INTO v_last FROM journal_messages m WHERE m.thread_id = v_thread.id AND m.role = 'person';
    SELECT COALESCE(jsonb_agg(x.content ORDER BY x.position), '[]'::jsonb) INTO v_recent
      FROM (SELECT r.content, m.position FROM journal_messages m JOIN raw_content r ON r.id = m.raw_content_id
             WHERE m.thread_id = v_thread.id AND m.role = 'person'
             ORDER BY m.position DESC LIMIT GREATEST(1, LEAST(p_context, 10))) x;
    RETURN jsonb_build_object('existing', v_existing, 'tail', jsonb_build_object(
        'thread_id', v_thread.id, 'last_at', COALESCE(v_last, v_thread.last_activity_at), 'recent', v_recent));
END;
$$;

-- A thread's turns for the brain's reply (retrospect-agent POST /conversation with a thread; BR1).
-- The newest p_limit messages before p_before_position (the message being answered), oldest first.
-- Each turn says whose words it is: 'person' turns read their words from raw_content; 'retro'
-- turns are Retro's own replies. The brain may show Retro's turns as history but must never treat
-- them as evidence about the person (brain 150's hard line).
-- A person's turn carries entry_id (its raw_content id): the brain cites it by that id, so forgetting
-- the entry finds every reply that quoted it (review H1; journal_replies_forget, brain 160).
--   { turns: [{ id, position, role, text, at, entry_id? }] } | { outcome: 'not_found' }
CREATE OR REPLACE FUNCTION thread_context(p_user UUID, p_thread UUID, p_before_position BIGINT, p_limit INT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_turns JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM journal_threads WHERE id = p_thread AND user_id = p_user AND state = 'active') THEN
        RETURN jsonb_build_object('outcome', 'not_found');
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x.id, 'position', x.position, 'role', x.role, 'text', x.text,
                                                                   'at', x.created_at, 'entry_id', x.raw_content_id))
                              ORDER BY x.position), '[]'::jsonb) INTO v_turns
      FROM (SELECT m.id, m.position, m.role, COALESCE(r.content, m.text) AS text, m.created_at, m.raw_content_id
              FROM journal_messages m LEFT JOIN raw_content r ON r.id = m.raw_content_id
             WHERE m.thread_id = p_thread AND m.user_id = p_user
               AND (p_before_position IS NULL OR m.position < p_before_position)
             ORDER BY m.position DESC LIMIT GREATEST(0, LEAST(p_limit, 200))) x;
    RETURN jsonb_build_object('turns', v_turns);
END;
$$;

REVOKE ALL ON FUNCTION thread_message_json(journal_messages, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_break_detail(JSONB) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_adopt_legacy(UUID, UUID, TEXT[], TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_send(UUID, UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TIMESTAMPTZ, BIGINT, TEXT, JSONB, TEXT[], JSONB, JSONB) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_reply_begin(UUID, UUID, UUID, INTEGER, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_reply_finish(UUID, UUID, UUID, JSONB, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_reply_forget_attempt(UUID, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION threads_list(UUID, TEXT[], TEXT, INT, BIGINT, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_get(UUID, UUID, TEXT[], TEXT, INT, BIGINT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_rename(UUID, UUID, TEXT[], TEXT, TEXT, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_delete_begin(UUID, UUID, TEXT[], TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_delete_finish(UUID, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION journal_replies_forget(UUID, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION journal_tail(UUID, UUID, INT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_context(UUID, UUID, BIGINT, INT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION thread_spend_since(UUID, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION thread_message_json(journal_messages, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION thread_break_detail(JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION thread_adopt_legacy(UUID, UUID, TEXT[], TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION thread_send(UUID, UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TIMESTAMPTZ, BIGINT, TEXT, JSONB, TEXT[], JSONB, JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION thread_reply_begin(UUID, UUID, UUID, INTEGER, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION thread_reply_finish(UUID, UUID, UUID, JSONB, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION thread_reply_forget_attempt(UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION threads_list(UUID, TEXT[], TEXT, INT, BIGINT, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION thread_get(UUID, UUID, TEXT[], TEXT, INT, BIGINT) TO service_role;
GRANT EXECUTE ON FUNCTION thread_rename(UUID, UUID, TEXT[], TEXT, TEXT, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION thread_delete_begin(UUID, UUID, TEXT[], TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION thread_delete_finish(UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION journal_replies_forget(UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION journal_tail(UUID, UUID, INT) TO service_role;
GRANT EXECUTE ON FUNCTION thread_context(UUID, UUID, BIGINT, INT) TO service_role;
GRANT EXECUTE ON FUNCTION thread_spend_since(UUID, TIMESTAMPTZ) TO service_role;

RESET lock_timeout;
