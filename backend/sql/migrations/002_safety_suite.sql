-- =============================================================================
-- Migration 002: SOS Safety Suite Expansion (Idempotent)
-- R2 — Server-Side Persistent Dead Man's Switch Hardening
-- =============================================================================

ALTER TABLE dead_man_switches
  ADD COLUMN IF NOT EXISTS last_heartbeat_at TIMESTAMPTZ NULL;

-- Cancel any legacy duplicate armed timers per user before creating the unique index
WITH ranked_armed AS (
  SELECT id, ROW_NUMBER() OVER (PARTITION BY user_id ORDER BY created_at DESC, id DESC) AS rn
  FROM dead_man_switches
  WHERE status = 'armed'
)
UPDATE dead_man_switches d
SET status = 'cancelled',
    resolved_at = COALESCE(d.resolved_at, CURRENT_TIMESTAMP)
FROM ranked_armed r
WHERE d.id = r.id
  AND r.rn > 1;

CREATE UNIQUE INDEX IF NOT EXISTS idx_dms_one_armed_per_user
  ON dead_man_switches (user_id)
  WHERE status = 'armed';

CREATE INDEX IF NOT EXISTS idx_dms_orphaned_triggered
  ON dead_man_switches (updated_at)
  WHERE status = 'triggered' AND triggered_sos_id IS NULL;
