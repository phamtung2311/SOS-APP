-- SOS Safe Family — Relational PostgreSQL Schema (Zero-Knowledge E2EE)
-- Lưu ý ATBM: Firebase CHỈ dùng để xác thực (Firebase Auth).
-- Toàn bộ dữ liệu nghiệp vụ và payload E2EE được lưu tại PostgreSQL.
-- Server không lưu plaintext tọa độ, nội dung chat, SOS hay passphrase sao lưu khóa.
--
-- Cách chạy trên pgAdmin 4:
-- 1. Tạo database tên `sos_safe_family` (nếu chưa có).
-- 2. Chuột phải vào `sos_safe_family` -> Query Tool -> Mở file này và bấm Execute (F5).

-- 1. Hồ sơ người dùng & khóa công khai X25519
CREATE TABLE IF NOT EXISTS users (
  uid VARCHAR(128) PRIMARY KEY,
  email VARCHAR(255) UNIQUE,
  display_name VARCHAR(255) NOT NULL DEFAULT 'Người dùng',
  photo_url TEXT NULL,
  public_key TEXT NULL,
  public_key_fingerprint VARCHAR(128) NULL,
  keystore_protected BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_users_email ON users (LOWER(email));

-- 2. Quan hệ thành viên vòng tròn gia đình (chuẩn hóa N-N)
CREATE TABLE IF NOT EXISTS circle_members (
  user_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  member_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  relation VARCHAR(64) NOT NULL DEFAULT 'Người thân',
  is_guardian BOOLEAN NOT NULL DEFAULT FALSE,
  alert_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (user_uid, member_uid)
);
ALTER TABLE circle_members ADD COLUMN IF NOT EXISTS relation VARCHAR(64) NOT NULL DEFAULT 'Người thân';
ALTER TABLE circle_members ADD COLUMN IF NOT EXISTS is_guardian BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE circle_members ADD COLUMN IF NOT EXISTS alert_enabled BOOLEAN NOT NULL DEFAULT TRUE;
ALTER TABLE circle_members ADD COLUMN IF NOT EXISTS can_view_location BOOLEAN NOT NULL DEFAULT TRUE;
ALTER TABLE circle_members ADD COLUMN IF NOT EXISTS guardian_locked BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE circle_members ADD COLUMN IF NOT EXISTS guardian_status VARCHAR(24) NOT NULL DEFAULT 'none';
ALTER TABLE circle_members ADD COLUMN IF NOT EXISTS guardian_requested_by VARCHAR(128) NULL;
CREATE INDEX IF NOT EXISTS idx_circle_member_uid ON circle_members (member_uid);

-- Vùng an toàn của người giám hộ; encrypted_zone luôn là payload E2EE.
CREATE TABLE IF NOT EXISTS guardian_safe_zones (
  zone_id VARCHAR(128) PRIMARY KEY,
  guardian_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  target_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  zone_name VARCHAR(255) NOT NULL,
  zone_type VARCHAR(32) NOT NULL DEFAULT 'custom',
  encrypted_zone TEXT NOT NULL,
  radius_km DOUBLE PRECISION NOT NULL DEFAULT 1.0 CHECK (radius_km > 0),
  cooldown_minutes INTEGER NOT NULL DEFAULT 5,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
ALTER TABLE guardian_safe_zones ADD COLUMN IF NOT EXISTS zone_type VARCHAR(32) NOT NULL DEFAULT 'custom';
ALTER TABLE guardian_safe_zones ADD COLUMN IF NOT EXISTS cooldown_minutes INTEGER NOT NULL DEFAULT 5;
CREATE INDEX IF NOT EXISTS idx_guardian_zones_target ON guardian_safe_zones (target_uid, is_active);
CREATE INDEX IF NOT EXISTS idx_guardian_zones_guardian ON guardian_safe_zones (guardian_uid, is_active);

-- 3. Bản sao lưu khóa riêng E2EE (PBKDF2 + AES-256-GCM + AAD) — Owner only
CREATE TABLE IF NOT EXISTS user_key_backups (
  uid VARCHAR(128) PRIMARY KEY REFERENCES users(uid) ON DELETE CASCADE,
  version VARCHAR(32) NOT NULL,
  alg VARCHAR(64) NOT NULL,
  iterations INTEGER NOT NULL,
  salt TEXT NOT NULL,
  nonce TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  mac TEXT NOT NULL,
  public_key TEXT NULL,
  public_key_fingerprint VARCHAR(128) NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- 4. FCM Push Token thiết bị — Owner only
CREATE TABLE IF NOT EXISTS user_fcm_tokens (
  uid VARCHAR(128) PRIMARY KEY REFERENCES users(uid) ON DELETE CASCADE,
  fcm_token TEXT NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- 5. Mã ghép nối 6 số (CSPRNG, TTL 10 phút, dùng 1 lần)
CREATE TABLE IF NOT EXISTS pairing_codes (
  code VARCHAR(32) PRIMARY KEY,
  uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  owner_name VARCHAR(255) NULL,
  owner_email VARCHAR(255) NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'used', 'revoked')),
  used_by_uid VARCHAR(128) NULL,
  used_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at TIMESTAMPTZ NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_pair_uid_status ON pairing_codes (uid, status);
CREATE INDEX IF NOT EXISTS idx_pair_expiry ON pairing_codes (expires_at);

-- 6. Lời mời kết nối vòng tròn gia đình
CREATE TABLE IF NOT EXISTS invitations (
  id VARCHAR(128) PRIMARY KEY,
  sender_uid VARCHAR(128) NOT NULL,
  sender_email VARCHAR(255) NULL,
  sender_name VARCHAR(255) NULL,
  sender_photo_url TEXT NULL,
  recipient_uid VARCHAR(128) NULL,
  recipient_email VARCHAR(255) NULL,
  recipient_photo_url TEXT NULL,
  relation VARCHAR(128) NOT NULL DEFAULT 'Người thân',
  avatar_color BIGINT NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'pending',
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_inv_sender ON invitations (sender_uid);
CREATE INDEX IF NOT EXISTS idx_inv_recipient ON invitations (recipient_uid);
CREATE INDEX IF NOT EXISTS idx_inv_email ON invitations (LOWER(recipient_email));

-- 7. Tọa độ GPS mã hóa E2EE theo thời gian thực
CREATE TABLE IF NOT EXISTS locations (
  uid VARCHAR(128) PRIMARY KEY REFERENCES users(uid) ON DELETE CASCADE,
  is_sharing BOOLEAN NOT NULL DEFAULT TRUE,
  encrypted_pos TEXT NULL,
  is_mocked BOOLEAN NOT NULL DEFAULT FALSE,
  battery INTEGER NULL,
  sender_email VARCHAR(255) NULL,
  session_key_id VARCHAR(255) NULL,
  recipient_keys_json JSONB NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
ALTER TABLE locations ADD COLUMN IF NOT EXISTS recipient_keys_json JSONB NULL;

-- 8. Sự kiện vùng an toàn (Geofence) mã hóa E2EE
CREATE TABLE IF NOT EXISTS geofence_events (
  event_id VARCHAR(128) PRIMARY KEY,
  uid VARCHAR(128) NOT NULL,
  sender_uid VARCHAR(128) NOT NULL,
  sender_name VARCHAR(255) NOT NULL,
  sender_email VARCHAR(255) NULL,
  fence_name VARCHAR(255) NOT NULL,
  action VARCHAR(32) NOT NULL,
  encrypted_event TEXT NOT NULL,
  session_key_id VARCHAR(255) NULL,
  recipient_keys_json JSONB NULL,
  guardian_uid VARCHAR(128) NULL,
  zone_id VARCHAR(128) NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
ALTER TABLE geofence_events ADD COLUMN IF NOT EXISTS recipient_keys_json JSONB NULL;
ALTER TABLE geofence_events ADD COLUMN IF NOT EXISTS guardian_uid VARCHAR(128) NULL;
ALTER TABLE geofence_events ADD COLUMN IF NOT EXISTS zone_id VARCHAR(128) NULL;
CREATE INDEX IF NOT EXISTS idx_geo_sender_time ON geofence_events (sender_uid, created_at DESC);

-- 9. Sự kiện cảnh báo khẩn cấp SOS mã hóa E2EE
CREATE TABLE IF NOT EXISTS sos_events (
  sos_id VARCHAR(128) PRIMARY KEY,
  sender_uid VARCHAR(128) NOT NULL,
  sender_name VARCHAR(255) NOT NULL,
  sender_email VARCHAR(255) NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'active',
  encrypted_event TEXT NOT NULL,
  encrypted_location TEXT NOT NULL,
  encrypted_audio TEXT NULL,
  audio_duration_sec INTEGER NULL,
  audio_mime_type VARCHAR(64) NULL,
  nonce VARCHAR(128) NULL,
  session_key_id VARCHAR(255) NULL,
  recipient_keys_json JSONB NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  resolved_at TIMESTAMPTZ NULL
);
ALTER TABLE sos_events ADD COLUMN IF NOT EXISTS encrypted_audio TEXT NULL;
ALTER TABLE sos_events ADD COLUMN IF NOT EXISTS audio_duration_sec INTEGER NULL;
ALTER TABLE sos_events ADD COLUMN IF NOT EXISTS audio_mime_type VARCHAR(64) NULL;
CREATE INDEX IF NOT EXISTS idx_sos_sender_time ON sos_events (sender_uid, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_sos_status ON sos_events (status);
-- Chống tấn công phát lại (Replay Attack) bền vững ngay ở tầng PostgreSQL
CREATE UNIQUE INDEX IF NOT EXISTS idx_sos_sender_nonce_unique
  ON sos_events (sender_uid, nonce)
  WHERE nonce IS NOT NULL AND nonce <> '';

-- 10. Chia sẻ hành trình thời gian thực mã hóa E2EE
CREATE TABLE IF NOT EXISTS journeys (
  journey_id VARCHAR(128) PRIMARY KEY,
  user_id VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  destination_name VARCHAR(255) NULL,
  encrypted_destination TEXT NULL,
  start_time TIMESTAMPTZ NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'active',
  adaptive_interval_seconds INTEGER NULL,
  estimated_arrival TIMESTAMPTZ NULL,
  latest_speed DOUBLE PRECISION NULL,
  waypoint_count INTEGER NOT NULL DEFAULT 0,
  encrypted_waypoints TEXT NULL,
  nonce VARCHAR(128) NULL,
  mac VARCHAR(128) NULL,
  encrypted_latest_location TEXT NULL,
  cancel_reason TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  completed_at TIMESTAMPTZ NULL,
  cancelled_at TIMESTAMPTZ NULL
);
CREATE INDEX IF NOT EXISTS idx_journey_user_status ON journeys (user_id, status);

-- 11. Phòng chat 2 thành viên (members bất biến sau khi tạo)
CREATE TABLE IF NOT EXISTS chats (
  chat_id VARCHAR(255) PRIMARY KEY,
  member_a_uid VARCHAR(128) NOT NULL,
  member_b_uid VARCHAR(128) NOT NULL,
  typing_json JSONB NULL,
  last_read_json JSONB NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_chat_a ON chats (member_a_uid);
CREATE INDEX IF NOT EXISTS idx_chat_b ON chats (member_b_uid);

-- 12. Tin nhắn chat mã hóa E2EE (tuyệt đối không có cột plaintext)
CREATE TABLE IF NOT EXISTS messages (
  msg_id VARCHAR(128) PRIMARY KEY,
  chat_id VARCHAR(255) NOT NULL REFERENCES chats(chat_id) ON DELETE CASCADE,
  sender_uid VARCHAR(128) NOT NULL,
  sender_id VARCHAR(128) NULL,
  sender_name VARCHAR(255) NULL,
  sender_email VARCHAR(255) NULL,
  sender_photo_url TEXT NULL,
  msg_type VARCHAR(32) NOT NULL DEFAULT 'text',
  ciphertext TEXT NOT NULL,
  nonce VARCHAR(128) NOT NULL,
  mac VARCHAR(128) NOT NULL,
  is_ephemeral BOOLEAN NOT NULL DEFAULT FALSE,
  ephemeral_duration INTEGER NULL,
  ephemeral_until TIMESTAMPTZ NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'sent',
  delivered_at TIMESTAMPTZ NULL,
  read_at TIMESTAMPTZ NULL,
  read_by_json JSONB NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_msg_chat_time ON messages (chat_id, created_at ASC);

-- 13. Phiên gọi thoại WebRTC P2P & Signaling SDP/ICE
CREATE TABLE IF NOT EXISTS calls (
  call_id VARCHAR(128) PRIMARY KEY,
  caller_uid VARCHAR(128) NOT NULL,
  caller_name VARCHAR(255) NOT NULL,
  caller_photo_url TEXT NULL,
  receiver_uid VARCHAR(128) NOT NULL,
  receiver_name VARCHAR(255) NOT NULL,
  receiver_photo_url TEXT NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'ringing',
  call_type VARCHAR(32) NOT NULL DEFAULT 'voice',
  is_encrypted BOOLEAN NOT NULL DEFAULT TRUE,
  sdp_offer_json JSONB NULL,
  sdp_answer_json JSONB NULL,
  caller_candidates_json JSONB NULL DEFAULT '[]'::jsonb,
  receiver_candidates_json JSONB NULL DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  connected_at TIMESTAMPTZ NULL,
  ended_at TIMESTAMPTZ NULL
);
CREATE INDEX IF NOT EXISTS idx_call_receiver_status ON calls (receiver_uid, status);
CREATE INDEX IF NOT EXISTS idx_call_caller_status ON calls (caller_uid, status);
