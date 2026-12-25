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
        'pickup_request',
        'disaster_activated',
        'disaster_safe',
        'disaster_need_help',
        'disaster_resolved',
        'elder_morning_checkin',
        'sos_drill'
      )
    );
END $$;

-- =============================================================================
-- R4.3 — Family Disaster Mode Sessions & Check-ins (Idempotent)
-- =============================================================================

CREATE TABLE IF NOT EXISTS family_disaster_sessions (
  session_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  activated_by_uid VARCHAR(128) NOT NULL,
  title VARCHAR(255) NOT NULL,
  disaster_type VARCHAR(64) NOT NULL DEFAULT 'general',
  status VARCHAR(24) NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'resolved')),
  meeting_point_name VARCHAR(255) NULL,
  encrypted_meeting_point TEXT NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  activated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  resolved_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (family_id, activated_by_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_disaster_sessions_family_status
  ON family_disaster_sessions (family_id, status, activated_at DESC);

DROP TRIGGER IF EXISTS trg_family_disaster_sessions_updated_at ON family_disaster_sessions;
CREATE TRIGGER trg_family_disaster_sessions_updated_at
  BEFORE UPDATE ON family_disaster_sessions
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TABLE IF NOT EXISTS family_disaster_checkins (
  session_id VARCHAR(128) NOT NULL REFERENCES family_disaster_sessions(session_id) ON DELETE CASCADE,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  user_uid VARCHAR(128) NOT NULL,
  status VARCHAR(24) NOT NULL DEFAULT 'unknown'
    CHECK (status IN ('safe', 'need_help', 'unknown')),
  encrypted_location TEXT NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  note TEXT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (session_id, user_uid),
  FOREIGN KEY (family_id, user_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_disaster_checkins_family
  ON family_disaster_checkins (family_id, session_id, status);

DROP TRIGGER IF EXISTS trg_family_disaster_checkins_updated_at ON family_disaster_checkins;
CREATE TRIGGER trg_family_disaster_checkins_updated_at
  BEFORE UPDATE ON family_disaster_checkins
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- =============================================================================
-- R4.4 — Elder Morning Check-in (Idempotent)
-- =============================================================================

CREATE TABLE IF NOT EXISTS elder_daily_checkins (
  checkin_id TEXT PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  elder_uid VARCHAR(128) NOT NULL,
  checkin_date DATE NOT NULL DEFAULT CURRENT_DATE,
  checked_in_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  note TEXT NULL,
  FOREIGN KEY (family_id, elder_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  UNIQUE (family_id, elder_uid, checkin_date)
);

CREATE INDEX IF NOT EXISTS idx_elder_daily_checkins_family_date
  ON elder_daily_checkins (family_id, checkin_date DESC);

-- =============================================================================
-- R4.5 — Trust Circle Auto-Expiring SOS-Only Grant (Idempotent)
-- =============================================================================

ALTER TABLE dead_man_switches
  ADD COLUMN IF NOT EXISTS trust_circle_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb;

CREATE TABLE IF NOT EXISTS trust_circle_contacts (
  contact_id TEXT PRIMARY KEY,
  owner_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  trusted_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  contact_name TEXT NOT NULL,
  relationship_label TEXT NOT NULL DEFAULT 'Hàng xóm / Người thân',
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'active', 'revoked')),
  default_ttl_minutes INTEGER NOT NULL DEFAULT 120
    CHECK (default_ttl_minutes BETWEEN 5 AND 1440),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (owner_uid, trusted_uid),
  CHECK (owner_uid <> trusted_uid)
);

CREATE INDEX IF NOT EXISTS idx_trust_circle_contacts_owner
  ON trust_circle_contacts (owner_uid, status);
CREATE INDEX IF NOT EXISTS idx_trust_circle_contacts_trusted
  ON trust_circle_contacts (trusted_uid, status);

DROP TRIGGER IF EXISTS trg_trust_circle_contacts_updated_at ON trust_circle_contacts;
CREATE TRIGGER trg_trust_circle_contacts_updated_at
  BEFORE UPDATE ON trust_circle_contacts
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TABLE IF NOT EXISTS trust_circle_grants (
  grant_id TEXT PRIMARY KEY,
  contact_id TEXT NOT NULL REFERENCES trust_circle_contacts(contact_id) ON DELETE CASCADE,
  sos_id VARCHAR(128) NOT NULL REFERENCES sos_events(sos_id) ON DELETE CASCADE,
  owner_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  trusted_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  encrypted_sos_key TEXT NULL,
  status TEXT NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'expired', 'revoked')),
  expires_at TIMESTAMPTZ NOT NULL,
  revoked_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (contact_id, sos_id)
);

CREATE INDEX IF NOT EXISTS idx_trust_circle_grants_trusted_active
  ON trust_circle_grants (trusted_uid, status, expires_at DESC);
CREATE INDEX IF NOT EXISTS idx_trust_circle_grants_sos
  ON trust_circle_grants (sos_id, status);

-- =============================================================================
-- R4.6 — Monthly SOS Drill & Delivery Receipts (Idempotent)
-- =============================================================================

CREATE TABLE IF NOT EXISTS sos_drills (
  drill_id TEXT PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  initiated_by_uid VARCHAR(128) NOT NULL,
  title TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'completed')),
  is_drill BOOLEAN NOT NULL DEFAULT TRUE CHECK (is_drill = TRUE),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  completed_at TIMESTAMPTZ NULL,
  FOREIGN KEY (family_id, initiated_by_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_sos_drills_family_time
  ON sos_drills (family_id, created_at DESC);

CREATE TABLE IF NOT EXISTS sos_drill_receipts (
  drill_id TEXT NOT NULL REFERENCES sos_drills(drill_id) ON DELETE CASCADE,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  user_uid VARCHAR(128) NOT NULL,
  delivered_at TIMESTAMPTZ NULL,
  participated_at TIMESTAMPTZ NULL,
  health_snapshot_json JSONB NULL,
  device_label TEXT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (drill_id, user_uid),
  FOREIGN KEY (family_id, user_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_sos_drill_receipts_family
  ON sos_drill_receipts (family_id, drill_id);

DROP TRIGGER IF EXISTS trg_sos_drill_receipts_updated_at ON sos_drill_receipts;
CREATE TRIGGER trg_sos_drill_receipts_updated_at
  BEFORE UPDATE ON sos_drill_receipts
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();
