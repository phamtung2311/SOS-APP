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
  role TEXT NOT NULL DEFAULT 'user' CHECK (role IN ('user', 'admin', 'responder')),
  account_status TEXT NOT NULL DEFAULT 'active' CHECK (account_status IN ('active', 'locked')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
ALTER TABLE users ADD COLUMN IF NOT EXISTS role TEXT NOT NULL DEFAULT 'user';
ALTER TABLE users ADD COLUMN IF NOT EXISTS account_status TEXT NOT NULL DEFAULT 'active';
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
  max_outside_minutes INTEGER NOT NULL DEFAULT 0 CHECK (max_outside_minutes >= 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
ALTER TABLE guardian_safe_zones ADD COLUMN IF NOT EXISTS zone_type VARCHAR(32) NOT NULL DEFAULT 'custom';
ALTER TABLE guardian_safe_zones ADD COLUMN IF NOT EXISTS cooldown_minutes INTEGER NOT NULL DEFAULT 5;
ALTER TABLE guardian_safe_zones ADD COLUMN IF NOT EXISTS max_outside_minutes INTEGER NOT NULL DEFAULT 0;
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
ALTER TABLE sos_events ADD COLUMN IF NOT EXISTS trigger_source TEXT NOT NULL DEFAULT 'manual';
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
  recipient_keys_json JSONB NULL,
  share_code_hash TEXT NULL,
  expires_at TIMESTAMPTZ NULL,
  cancel_reason TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  completed_at TIMESTAMPTZ NULL,
  cancelled_at TIMESTAMPTZ NULL
);
ALTER TABLE journeys ADD COLUMN IF NOT EXISTS recipient_keys_json JSONB NULL;
ALTER TABLE journeys ADD COLUMN IF NOT EXISTS share_code_hash TEXT NULL;
ALTER TABLE journeys ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ NULL;
CREATE INDEX IF NOT EXISTS idx_journey_user_status ON journeys (user_id, status);
CREATE INDEX IF NOT EXISTS idx_journey_share_code_hash
  ON journeys (share_code_hash)
  WHERE share_code_hash IS NOT NULL;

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

-- 14. Danh bạ thiết bị người dùng & trạng thái RASP / Remote Wipe (Task 1.1 + Task 3.2)
CREATE TABLE IF NOT EXISTS user_devices (
  device_id TEXT PRIMARY KEY,
  uid TEXT NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  device_name TEXT NULL,
  platform TEXT DEFAULT 'android',
  app_version TEXT NULL,
  public_key_fingerprint TEXT NULL,
  signing_public_key_spki TEXT NULL,
  signing_key_fingerprint TEXT NULL,
  is_rooted BOOLEAN NOT NULL DEFAULT FALSE,
  rasp_flags_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'revoked', 'wipe_pending', 'wiped')),
  last_ip TEXT NULL,
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE user_devices ADD COLUMN IF NOT EXISTS signing_public_key_spki TEXT;
ALTER TABLE user_devices ADD COLUMN IF NOT EXISTS signing_key_fingerprint TEXT;
CREATE INDEX IF NOT EXISTS idx_user_devices_uid_last_seen ON user_devices (uid, last_seen_at DESC);

-- 15. Sự kiện Telemetry an ninh cho Mini-SOC (Zero-Knowledge: không lưu plaintext tọa độ/tin nhắn)
CREATE TABLE IF NOT EXISTS security_events (
  event_id TEXT PRIMARY KEY,
  uid TEXT NULL,
  device_id TEXT NULL,
  event_type TEXT NOT NULL,
  severity TEXT NOT NULL CHECK (severity IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
  ip_address TEXT NULL,
  metadata_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_security_events_created_at ON security_events (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_security_events_sev_type ON security_events (severity, event_type);

-- 16. Lệnh điều khiển thiết bị từ xa (REVOKE_SESSION / REMOTE_WIPE)
CREATE TABLE IF NOT EXISTS remote_commands (
  command_id TEXT PRIMARY KEY,
  target_uid TEXT NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  target_device_id TEXT NULL,
  issued_by_uid TEXT NOT NULL,
  command_type TEXT NOT NULL CHECK (command_type IN ('REVOKE_SESSION', 'REMOTE_WIPE')),
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'delivered', 'acknowledged')),
  reason TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  acknowledged_at TIMESTAMPTZ NULL
);
CREATE INDEX IF NOT EXISTS idx_remote_commands_target_status ON remote_commands (target_uid, status);

-- 18. Công tắc Người Chết / Hẹn giờ Check-in an toàn (Hybrid Client + Server Watchdog — Task 3.1)
CREATE TABLE IF NOT EXISTS dead_man_switches (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  status TEXT NOT NULL DEFAULT 'armed' CHECK (status IN ('armed', 'checked_in', 'triggered', 'cancelled')),
  duration_sec INTEGER NOT NULL,
  grace_period_sec INTEGER NOT NULL DEFAULT 60,
  expires_at TIMESTAMPTZ NOT NULL,
  encrypted_location TEXT NULL,
  encrypted_note TEXT NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  triggered_sos_id TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  resolved_at TIMESTAMPTZ NULL
);
CREATE INDEX IF NOT EXISTS idx_dms_status_expires ON dead_man_switches (status, expires_at);
CREATE INDEX IF NOT EXISTS idx_dms_user_status ON dead_man_switches (user_id, status);

-- 19. Sổ cái bằng chứng SOS bất biến (Append-Only Hash-Chained & ECDSA P-256 Signed — Task 3.2)
-- Tuân thủ bất biến Zero-Knowledge: chỉ lưu payload_hash (SHA-256 của ciphertext), chuỗi băm & chữ ký số.
CREATE TABLE IF NOT EXISTS sos_evidence_ledger (
  id TEXT PRIMARY KEY,
  sos_id VARCHAR(128) NOT NULL REFERENCES sos_events(sos_id) ON DELETE CASCADE,
  seq INTEGER NOT NULL CHECK (seq >= 0),
  event_type TEXT NOT NULL CHECK (
    event_type IN (
      'SOS_CREATED',
      'LOCATION_UPDATED',
      'AUDIO_ATTACHED',
      'DURESS_ESCALATED',
      'DEAD_MAN_TRIGGERED',
      'SOS_RESOLVED'
    )
  ),
  sender_uid TEXT NOT NULL,
  device_id TEXT NOT NULL,
  captured_at TIMESTAMPTZ NOT NULL,
  payload_hash TEXT NOT NULL,
  prev_hash TEXT NOT NULL,
  entry_hash TEXT NOT NULL,
  signature TEXT NOT NULL,
  signer_type TEXT NOT NULL DEFAULT 'device_keystore' CHECK (
    signer_type IN ('device_keystore', 'server_watchdog')
  ),
  signing_public_key_spki TEXT NULL,
  signing_key_fingerprint TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (sos_id, seq)
);
CREATE INDEX IF NOT EXISTS idx_sos_evidence_ledger_sos_seq
  ON sos_evidence_ledger (sos_id, seq ASC);

-- 20. Bản đồ Rủi ro Cộng đồng (Privacy-Preserving & Chống Map Poisoning — Task 4.1)
-- Chỉ lưu điểm rủi ro công cộng chờ/đã kiểm duyệt; tuyệt đối không lộ reporter_uid ra API công cộng.
CREATE TABLE IF NOT EXISTS community_risk_reports (
  id TEXT PRIMARY KEY,
  reporter_uid TEXT NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  category TEXT NOT NULL CHECK (
    category IN ('flood', 'poor_lighting', 'accident', 'theft_robbery', 'roadblock', 'other')
  ),
  severity TEXT NOT NULL DEFAULT 'MEDIUM' CHECK (
    severity IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')
  ),
  title TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  lat DOUBLE PRECISION NOT NULL CHECK (lat >= -90 AND lat <= 90),
  lng DOUBLE PRECISION NOT NULL CHECK (lng >= -180 AND lng <= 180),
  radius_meters INTEGER NOT NULL DEFAULT 250 CHECK (radius_meters >= 50 AND radius_meters <= 2000),
  status TEXT NOT NULL DEFAULT 'pending' CHECK (
    status IN ('pending', 'approved', 'rejected', 'revoked', 'expired')
  ),
  reviewed_by TEXT NULL,
  review_note TEXT NULL,
  reviewed_at TIMESTAMPTZ NULL,
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_community_risks_status_expires
  ON community_risk_reports (status, expires_at);
CREATE INDEX IF NOT EXISTS idx_community_risks_status_lat_lng
  ON community_risk_reports (status, lat, lng);

-- 21. Ghost mode: ẩn vị trí tạm thời (NULL = không ẩn; quá hạn = tự hết ẩn).
-- SOS không bị ảnh hưởng: vị trí SOS vẫn gửi bình thường khi đang ghost.
ALTER TABLE users ADD COLUMN IF NOT EXISTS ghost_until TIMESTAMPTZ NULL;

-- 22. "Tôi đang tới": thành viên cùng vòng xác nhận đang tới hỗ trợ một SOS.
CREATE TABLE IF NOT EXISTS sos_responders (
  sos_id VARCHAR(128) NOT NULL REFERENCES sos_events(sos_id) ON DELETE CASCADE,
  responder_uid VARCHAR(128) NOT NULL,
  responder_name VARCHAR(255) NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'on_my_way',
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (sos_id, responder_uid)
);
CREATE INDEX IF NOT EXISTS idx_sos_responders_sos ON sos_responders (sos_id);

-- 23. Buzz: gọi chú ý thành viên cùng vòng tròn (kiểu Bump).
CREATE TABLE IF NOT EXISTS buzzes (
  buzz_id VARCHAR(128) PRIMARY KEY,
  sender_uid VARCHAR(128) NOT NULL,
  sender_name VARCHAR(255) NULL,
  recipient_uid VARCHAR(128) NOT NULL,
  message VARCHAR(280) NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_buzzes_recipient_time ON buzzes (recipient_uid, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_buzzes_sender_time ON buzzes (sender_uid, created_at DESC);

-- 24. Ảnh đại diện tự tải lên trong app (đợt B).
-- Lưu bytes trực tiếp trong PostgreSQL: không cần object storage riêng,
-- sao lưu cùng database, thay ảnh là ghi đè một dòng duy nhất theo uid
-- nên không để lại file rác. Giới hạn 2MB/ảnh do tầng API kiểm tra.
-- users.photo_url trỏ tới /api/avatars/<uid>?v=<hash> để mọi nơi hiển thị
-- avatar tự cập nhật; tham số v là tiền tố SHA-256 để phá cache khi đổi ảnh.
CREATE TABLE IF NOT EXISTS user_avatars (
  uid VARCHAR(128) PRIMARY KEY REFERENCES users(uid) ON DELETE CASCADE,
  content_type VARCHAR(64) NOT NULL CHECK (content_type IN ('image/jpeg', 'image/png', 'image/webp')),
  byte_size INTEGER NOT NULL CHECK (byte_size > 0 AND byte_size <= 2097152),
  sha256 VARCHAR(64) NOT NULL,
  data BYTEA NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
