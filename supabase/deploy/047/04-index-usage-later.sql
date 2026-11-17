-- ============================================================================
-- 047, a week or so later: are the new indexes being used, and what do they cost?
--
-- READ-ONLY. One statement, one result. `times_used` counts index scans since
-- the database's statistics were last reset; an index still at 0 after a normal
-- week is a candidate to drop (it only costs writes). raw_content gains eight
-- indexes in 047, so this is worth one look.
-- ============================================================================
SELECT s.relname AS table_name,
       s.indexrelname AS index_name,
       s.idx_scan AS times_used,
       pg_size_pretty(pg_relation_size(s.indexrelid)) AS index_size,
       i.indisvalid AS valid
  FROM pg_stat_user_indexes s
  JOIN pg_index i ON i.indexrelid = s.indexrelid
 WHERE s.schemaname = 'public'
   AND s.relname IN ('raw_content', 'conversation_turns', 'integration_jobs', 'daily_briefs', 'podcast_episodes',
                     'assertions', 'question_answers', 'behavior_pattern_whys', 'reference_items', 'goal_reads')
 ORDER BY s.relname, s.idx_scan DESC, s.indexrelname;
