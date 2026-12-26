-- A pause is scoped to a family membership, never a change to guardian consent.
ALTER TABLE family_members ADD COLUMN IF NOT EXISTS location_break JSONB NOT NULL DEFAULT '{}'::jsonb;
