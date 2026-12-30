-- Run before deploying the new server. Retain legacy rows but quarantine
-- ambiguous tokens (multiple owners) until an authenticated app registers.
BEGIN;
LOCK TABLE user_fcm_tokens IN ACCESS EXCLUSIVE MODE;
ALTER TABLE user_fcm_tokens ADD COLUMN IF NOT EXISTS device_id VARCHAR(128);
ALTER TABLE user_fcm_tokens ADD COLUMN IF NOT EXISTS enabled BOOLEAN NOT NULL DEFAULT TRUE;
UPDATE user_fcm_tokens SET device_id = 'legacy' WHERE device_id IS NULL;
ALTER TABLE user_fcm_tokens ALTER COLUMN device_id SET NOT NULL;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='user_fcm_tokens'::regclass
             AND contype='p' AND cardinality(conkey)=1) THEN
    ALTER TABLE user_fcm_tokens DROP CONSTRAINT user_fcm_tokens_pkey;
    ALTER TABLE user_fcm_tokens ADD PRIMARY KEY (uid, device_id);
  END IF;
END $$;
UPDATE user_fcm_tokens SET enabled = FALSE WHERE enabled AND fcm_token IN
  (SELECT fcm_token FROM user_fcm_tokens WHERE enabled GROUP BY fcm_token HAVING COUNT(*) > 1);
CREATE UNIQUE INDEX IF NOT EXISTS uq_fcm_live_token ON user_fcm_tokens(fcm_token) WHERE enabled;
COMMIT;
