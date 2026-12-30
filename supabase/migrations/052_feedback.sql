-- ============================================================================
-- 052: feedback, one line at a time
--
-- Goal: Shaurya, 29 Dec: "Easy ways to report feedback. Easy like lines to
-- collect. Hey, what's going on?" A person writes a line to us on purpose; it
-- is kept with the page they were on, so it can be read next to where people
-- stop (051).
--
--   feedback   one row a message. `id` is made on the phone, so a retry is the
--              same row. `about` is what they picked, if they picked. `screen`
--              is a page id from the app's closed list, checked by the server.
--
-- This is the one table where a person's words to us live. It goes with the
-- account (cascade), and delete-my-data must delete it too (contract 06 §8).
-- "Send a report" stays the way to send what the app did (diagnostics, 30 days).
--
-- Additive. RLS on; nothing for anon/authenticated; service_role only.
-- Files only: never applied to production by an agent.
-- ============================================================================

CREATE TABLE IF NOT EXISTS feedback (
    id          UUID PRIMARY KEY,
    user_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    about       TEXT CHECK (about IN ('problem', 'idea', 'love')),
    words       TEXT NOT NULL CHECK (char_length(words) BETWEEN 1 AND 1000),
    screen      TEXT CHECK (screen ~ '^[a-z][a-z0-9._-]{0,63}$'),
    app_version TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    handled_at  TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_feedback_time ON feedback(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feedback_user ON feedback(user_id);

ALTER TABLE feedback ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON feedback FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON feedback TO service_role;
