-- =============================================================================
-- Migration 003: Age-Based Guardianship Policy Foundation (RBAC + ABAC, Phase 1/3)
-- Idempotent, backward-compatible, preserves all existing user & family data.
-- Never creates fake birth_date values; existing accounts remain NULL ('unset').
-- =============================================================================

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS birth_date DATE NULL,
  ADD COLUMN IF NOT EXISTS birth_date_status VARCHAR(24) NOT NULL DEFAULT 'unset',
  ADD COLUMN IF NOT EXISTS birth_date_confirmed_by_uid VARCHAR(128) NULL REFERENCES users(uid) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS birth_date_confirmed_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS birth_date_updated_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS birth_date_change_count INTEGER NOT NULL DEFAULT 0;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.users'::regclass
      AND conname = 'users_birth_date_status_check'
  ) THEN
    ALTER TABLE public.users
      ADD CONSTRAINT users_birth_date_status_check
      CHECK (birth_date_status IN ('unset', 'self_declared', 'guardian_confirmed'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.users'::regclass
      AND conname = 'users_birth_date_consistency_check'
  ) THEN
    ALTER TABLE public.users
      ADD CONSTRAINT users_birth_date_consistency_check
      CHECK (
        (birth_date IS NULL AND birth_date_status = 'unset')
        OR (
          birth_date IS NOT NULL
          AND birth_date >= DATE '1900-01-01'
          AND birth_date_status IN ('self_declared', 'guardian_confirmed')
        )
      );
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.users'::regclass
      AND conname = 'users_birth_date_change_count_check'
  ) THEN
    ALTER TABLE public.users
      ADD CONSTRAINT users_birth_date_change_count_check
      CHECK (birth_date_change_count >= 0);
  END IF;
END $$;

CREATE OR REPLACE FUNCTION fn_validate_user_birth_date()
RETURNS TRIGGER AS $$
DECLARE
  v_today_vn DATE := (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')::date;
BEGIN
  IF NEW.birth_date IS NULL THEN
    NEW.birth_date_status := 'unset';
    NEW.birth_date_confirmed_by_uid := NULL;
    NEW.birth_date_confirmed_at := NULL;
    RETURN NEW;
  END IF;

  IF NEW.birth_date < DATE '1900-01-01' THEN
    RAISE EXCEPTION 'INVALID_BIRTH_DATE: birth_date must not be earlier than 1900-01-01';
  END IF;

  IF NEW.birth_date > v_today_vn THEN
    RAISE EXCEPTION 'FUTURE_BIRTH_DATE: birth_date cannot be in the future (Asia/Ho_Chi_Minh)';
  END IF;

  IF NEW.birth_date_status = 'unset' THEN
    NEW.birth_date_status := 'self_declared';
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_users_validate_birth_date ON users;
CREATE TRIGGER trg_users_validate_birth_date
  BEFORE INSERT OR UPDATE OF birth_date, birth_date_status ON users
  FOR EACH ROW EXECUTE FUNCTION fn_validate_user_birth_date();

-- Chế độ chỉ chia sẻ vị trí khi phát SOS dành cho thành viên có quyền độc lập (>= 18 / phụ huynh / ông bà không khóa)
ALTER TABLE family_members
  ADD COLUMN IF NOT EXISTS emergency_only_sharing BOOLEAN NOT NULL DEFAULT FALSE;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.family_members'::regclass
      AND conname = 'family_members_emergency_only_guardian_check'
  ) THEN
    ALTER TABLE public.family_members
      ADD CONSTRAINT family_members_emergency_only_guardian_check
      CHECK (NOT guardian_locked OR emergency_only_sharing = FALSE);
  END IF;
END $$;
