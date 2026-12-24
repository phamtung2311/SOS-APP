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

-- =============================================================================
-- R3.3 — Protection Health Snapshots & Alert Types (Idempotent)
-- =============================================================================

CREATE TABLE IF NOT EXISTS protection_health_snapshots (
  user_uid VARCHAR(128) PRIMARY KEY REFERENCES users(uid) ON DELETE CASCADE,
  status VARCHAR(16) NOT NULL DEFAULT 'healthy'
    CHECK (status IN ('healthy', 'degraded', 'critical')),
  issues_json JSONB NOT NULL DEFAULT '[]'::jsonb,
  oem_manufacturer TEXT NULL,
  battery_opt_exempt BOOLEAN NOT NULL DEFAULT TRUE,
  gps_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  background_location_granted BOOLEAN NOT NULL DEFAULT TRUE,
  notifications_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  background_service_running BOOLEAN NOT NULL DEFAULT TRUE,
  checked_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_protection_health_status
  ON protection_health_snapshots (status, updated_at DESC);

DROP TRIGGER IF EXISTS trg_protection_health_updated_at ON protection_health_snapshots;
CREATE TRIGGER trg_protection_health_updated_at
  BEFORE UPDATE ON protection_health_snapshots
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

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
      AND t.relname = 'family_alerts'
      AND c.contype = 'c'
      AND pg_get_constraintdef(c.oid) ILIKE '%alert_type%'
  LOOP
    EXECUTE format('ALTER TABLE public.family_alerts DROP CONSTRAINT IF EXISTS %I', v_conname);
  END LOOP;

  ALTER TABLE public.family_alerts
    ADD CONSTRAINT family_alerts_alert_type_check
    CHECK (
      alert_type IN (
        'geofence_exit',
        'geofence_enter',
        'outside_too_long',
        'location_signal_lost',
        'gps_disabled',
        'battery_critical',
        'mock_location_detected',
        'sos_emergency',
        'sos_resolved',
        'dead_man_triggered',
        'task_reminder',
        'task_overdue',
        'task_assigned',
        'task_confirmed',
        'signal_recovered',
        'task_done',
        'member_joined',
        'member_removed',
        'member_role_changed',
        'protection_health_degraded',
        'protection_health_recovered',
        'pickup_request'
      )
    );
END $$;
