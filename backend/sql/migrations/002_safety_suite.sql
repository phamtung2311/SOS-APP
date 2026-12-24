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

-- =============================================================================
-- R3.1 / R3.4 — External & Sensor SOS Trigger Sources (Idempotent)
-- =============================================================================

DO $$
DECLARE
  v_conname TEXT;
BEGIN
  FOR v_conname IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'public'
      AND t.relname = 'sos_events'
      AND c.contype = 'c'
      AND pg_get_constraintdef(c.oid) ILIKE '%trigger_source%'
  LOOP
    EXECUTE format('ALTER TABLE public.sos_events DROP CONSTRAINT IF EXISTS %I', v_conname);
  END LOOP;

  ALTER TABLE public.sos_events
    ADD CONSTRAINT sos_events_trigger_source_check
    CHECK (
      trigger_source IN (
        'manual', 'duress_pin', 'dead_man_switch', 'shake', 'power_button',
        'widget', 'quick_tile', 'wearable', 'bluetooth_button',
        'fall_detection', 'crash_detection'
      )
    );
END $$;
