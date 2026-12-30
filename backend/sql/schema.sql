-- =============================================================================
-- SOS QUẢN LÝ GIA ĐÌNH — PostgreSQL Schema V2 CHỐT (Production-Grade, 3NF, Zero-Knowledge E2EE)
-- Bản chốt ngày 22/12/2026 từ schema Antigravity (24 bảng), bổ sung cùng chuẩn:
--   • sos_responders ("Tôi đang tới", FK composite theo gia đình) và
--     user_avatars (bytes BYTEA + content_type + sha256) => tổng 26 bảng.
--   • family_members.ghost_until: phụ huynh tạm ẩn vị trí theo từng gia đình;
--     CHECK + trigger cấm trẻ (child/elder/member) và thành viên guardian_locked tự ẩn.
--   • family_members.relation_label / family_invitations.relation_label: nhãn hiển thị
--     tiếng Việt ('Mẹ', 'Con gái'...) song song mã chuẩn hóa family_relation.
--   • family_alerts thêm body/metadata_json/read_by_json/dedupe_key (dữ liệu vận hành
--     của cảnh báo hệ thống, không chứa tọa độ/nội dung E2EE) và 2 loại cảnh báo
--     'signal_recovered', 'task_done' để khớp API cảnh báo gia đình.
--   • locations.signal_timeout_minutes nới 0..1440 (0 = tắt cảnh báo mất tín hiệu,
--     mặc định 30) khớp API signal-settings theo từng con.
--   • users.display_name mặc định 'Người dùng' khớp placeholder của API hiện tại.
--   • View watchdog bỏ qua ngưỡng 0 (đã tắt). Buzz/bạn bè: KHÔNG có bảng/API;
--     "nhắc" trong gia đình đi qua family_alerts + task_reminders.
-- =============================================================================
-- Kiến trúc tổng thể:
--   • 24 bảng chuẩn hóa 3NF xoay quanh thực thể trung tâm `families`
--   • XÓA bỏ hoàn toàn mô hình quan hệ bạn bè (bỏ circle_members, pairing_codes,
--     invitations tự do, chat 1-1 bạn bè, community_risk_reports ngoài gia đình)
--   • Defense-in-Depth ở tầng CSDL:
--       1. Composite Foreign Keys `(family_id, user_uid) -> family_members(family_id, user_uid)`
--          chặn truy cập/ghi chéo gia đình ngay cả khi tầng API bị lỗi IDOR/BOLA.
--       2. Trigger WORM (Write-Once-Read-Many) chặn mọi lệnh UPDATE/DELETE trên
--          sổ cái bằng chứng pháp y `sos_evidence_ledger`.
--       3. Trigger RBAC kiểm tra vai trò Phụ huynh/Giám hộ khi tạo vùng an toàn,
--          giao việc nhà, hoặc duyệt hoàn thành việc nhà.
--       4. Trigger tự động khởi tạo nhóm chat gia đình + chủ hộ khi tạo `families`.
--       5. Trigger bảo vệ khóa giám hộ (`guardian_locked`) chống trẻ em tự tắt vị trí.
--       6. Hàm `fn_cleanup_expired_family_data()` thực thi Data Minimization / TTL.
--   • Zero-Knowledge E2EE & Zero-Server-PHI:
--       - Không có bất kỳ cột plaintext nào cho tin nhắn, tọa độ, vùng an toàn, SOS.
--       - Hồ sơ Y tế Khẩn cấp QR (Emergency Medical Card) cố ý KHÔNG lưu trên server
--         (lưu 100% cục bộ trong Android Keystore theo nguyên tắc Zero-Server-PHI).
-- =============================================================================

-- =============================================================================
-- PHẦN 1: HÀM TIỆN ÍCH CƠ SỞ (TRIGGER FUNCTIONS)
-- =============================================================================

CREATE OR REPLACE FUNCTION fn_set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at := CURRENT_TIMESTAMP;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- =============================================================================
-- PHẦN 2: NHÓM A — TÀI KHOẢN & QUẢN LÝ GIA ĐÌNH (CORE FAMILY & IDENTITY)
-- =============================================================================

-- 1. Hồ sơ người dùng & khóa công khai X25519
CREATE TABLE IF NOT EXISTS users (
  uid VARCHAR(128) PRIMARY KEY,
  email VARCHAR(255) UNIQUE,
  display_name VARCHAR(255) NOT NULL DEFAULT 'Người dùng',
  photo_url TEXT NULL,
  public_key TEXT NULL,
  public_key_fingerprint VARCHAR(128) NULL,
  keystore_protected BOOLEAN NOT NULL DEFAULT TRUE,
  role TEXT NOT NULL DEFAULT 'user'
    CHECK (role IN ('user', 'admin', 'responder')),
  account_status TEXT NOT NULL DEFAULT 'active'
    CHECK (account_status IN ('active', 'locked')),
  birth_date DATE NULL,
  birth_date_status VARCHAR(24) NOT NULL DEFAULT 'unset'
    CHECK (birth_date_status IN ('unset', 'self_declared', 'guardian_confirmed')),
  birth_date_confirmed_by_uid VARCHAR(128) NULL REFERENCES users(uid) ON DELETE SET NULL,
  birth_date_confirmed_at TIMESTAMPTZ NULL,
  birth_date_updated_at TIMESTAMPTZ NULL,
  birth_date_change_count INTEGER NOT NULL DEFAULT 0
    CHECK (birth_date_change_count >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT users_birth_date_consistency_check CHECK (
    (birth_date IS NULL AND birth_date_status = 'unset')
    OR (
      birth_date IS NOT NULL
      AND birth_date >= DATE '1900-01-01'
      AND birth_date_status IN ('self_declared', 'guardian_confirmed')
    )
  )
);
ALTER TABLE users
  ADD COLUMN IF NOT EXISTS birth_date DATE NULL,
  ADD COLUMN IF NOT EXISTS birth_date_status VARCHAR(24) NOT NULL DEFAULT 'unset',
  ADD COLUMN IF NOT EXISTS birth_date_confirmed_by_uid VARCHAR(128) NULL REFERENCES users(uid) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS birth_date_confirmed_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS birth_date_updated_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS birth_date_change_count INTEGER NOT NULL DEFAULT 0;
CREATE INDEX IF NOT EXISTS idx_users_email_lower ON users (LOWER(email));
CREATE INDEX IF NOT EXISTS idx_users_role_status ON users (role, account_status);

DROP TRIGGER IF EXISTS trg_users_updated_at ON users;
CREATE TRIGGER trg_users_updated_at
  BEFORE UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 2. Gia đình (Thực thể trung tâm thay thế đồ thị vòng tròn bạn bè V1)
CREATE TABLE IF NOT EXISTS families (
  family_id VARCHAR(128) PRIMARY KEY,
  family_name VARCHAR(255) NOT NULL CHECK (LENGTH(TRIM(family_name)) >= 2),
  description TEXT NOT NULL DEFAULT '',
  avatar_url TEXT NULL,
  created_by_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE RESTRICT,
  -- Ngưỡng mặc định (phút) để Watchdog phát hiện con cái/người già mất tín hiệu định vị
  signal_lost_threshold_minutes INTEGER NOT NULL DEFAULT 10
    CHECK (signal_lost_threshold_minutes BETWEEN 1 AND 120),
  -- Kênh định tuyến cảnh báo mặc định: phụ huynh, nhóm chat gia đình, hoặc cả hai
  default_alert_scope VARCHAR(24) NOT NULL DEFAULT 'both'
    CHECK (default_alert_scope IN ('parents_only', 'family_group', 'both')),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_families_creator ON families (created_by_uid);
CREATE INDEX IF NOT EXISTS idx_families_active ON families (is_active) WHERE is_active = TRUE;

DROP TRIGGER IF EXISTS trg_families_updated_at ON families;
CREATE TRIGGER trg_families_updated_at
  BEFORE UPDATE ON families
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 3. Thành viên trong gia đình (Thay thế `circle_members` — CẤM tuyệt đối quan hệ bạn bè)
CREATE TABLE IF NOT EXISTS family_members (
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  user_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  family_role VARCHAR(24) NOT NULL DEFAULT 'member'
    CHECK (family_role IN ('head', 'parent', 'guardian', 'child', 'elder', 'member')),
  -- Ràng buộc CHECK cứng: CHỈ chấp nhận quan hệ huyết thống/gia đình (loại bỏ hoàn toàn 'Bạn bè')
  family_relation VARCHAR(32) NOT NULL DEFAULT 'nguoi_than'
    CHECK (
      family_relation IN (
        'bo', 'me', 'con', 'con_trai', 'con_gai',
        'ong', 'ba', 'chau', 'vo', 'chong',
        'anh_chi_em', 'nguoi_giam_ho', 'nguoi_than'
      )
    ),
  nickname VARCHAR(128) NULL,
  relation_label VARCHAR(64) NULL,
  -- Phụ huynh tạm ẩn vị trí (ghost) theo gia đình này; NULL/quá hạn = đang hiện
  ghost_until TIMESTAMPTZ NULL,
  -- Quy trình giám hộ (Phụ huynh giám hộ con cái/người cao tuổi trong cùng gia đình)
  guardian_uid VARCHAR(128) NULL,
  guardian_status VARCHAR(24) NOT NULL DEFAULT 'none'
    CHECK (guardian_status IN ('none', 'pending', 'accepted', 'revoked')),
  guardian_requested_by VARCHAR(128) NULL REFERENCES users(uid) ON DELETE SET NULL,
  guardian_locked BOOLEAN NOT NULL DEFAULT FALSE,
  location_break JSONB NOT NULL DEFAULT '{}'::jsonb,
  -- Quyền riêng tư & nhận cảnh báo
  can_view_location BOOLEAN NOT NULL DEFAULT TRUE,
  emergency_only_sharing BOOLEAN NOT NULL DEFAULT FALSE,
  alert_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  status VARCHAR(24) NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'muted', 'removed')),
  joined_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (family_id, user_uid),
  FOREIGN KEY (family_id, guardian_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE SET NULL (guardian_uid),
  CHECK (guardian_uid IS NULL OR guardian_uid <> user_uid),
  -- Nếu đã khóa giám hộ thì bắt buộc phải bật chia sẻ vị trí
  CHECK (NOT guardian_locked OR can_view_location = TRUE),
  CHECK (NOT guardian_locked OR emergency_only_sharing = FALSE),
  -- Đang khóa giám hộ thì tuyệt đối không được ẩn vị trí
  CHECK (ghost_until IS NULL OR guardian_locked = FALSE)
);
ALTER TABLE family_members
  ADD COLUMN IF NOT EXISTS emergency_only_sharing BOOLEAN NOT NULL DEFAULT FALSE;
CREATE INDEX IF NOT EXISTS idx_family_members_user_status ON family_members (user_uid, status);
CREATE INDEX IF NOT EXISTS idx_family_members_family_role ON family_members (family_id, family_role) WHERE status = 'active';
CREATE INDEX IF NOT EXISTS idx_family_members_guardian ON family_members (family_id, guardian_uid) WHERE guardian_uid IS NOT NULL;

DROP TRIGGER IF EXISTS trg_family_members_updated_at ON family_members;
CREATE TRIGGER trg_family_members_updated_at
  BEFORE UPDATE ON family_members
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 4. Lời mời & Mã tham gia Gia đình (Thay thế `invitations` + `pairing_codes` V1)
CREATE TABLE IF NOT EXISTS family_invitations (
  invitation_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  invited_by_uid VARCHAR(128) NOT NULL,
  invite_method VARCHAR(16) NOT NULL DEFAULT 'code'
    CHECK (invite_method IN ('code', 'email', 'direct_add')),
  -- Mã 6 chữ số CSPRNG (chỉ lưu hash SHA-256 hoặc mã ngắn có TTL, 1 lần dùng)
  join_code_hash CHAR(64) NULL UNIQUE CHECK (join_code_hash IS NULL OR join_code_hash ~ '^[a-f0-9]{64}$'),
  recipient_uid VARCHAR(128) NULL REFERENCES users(uid) ON DELETE SET NULL,
  recipient_email VARCHAR(255) NULL,
  assigned_role VARCHAR(24) NOT NULL DEFAULT 'member'
    CHECK (assigned_role IN ('parent', 'guardian', 'child', 'elder', 'member')),
  assigned_relation VARCHAR(32) NOT NULL DEFAULT 'nguoi_than'
    CHECK (
      assigned_relation IN (
        'bo', 'me', 'con', 'con_trai', 'con_gai',
        'ong', 'ba', 'chau', 'vo', 'chong',
        'anh_chi_em', 'nguoi_giam_ho', 'nguoi_than'
      )
    ),
  relation_label VARCHAR(64) NULL,
  status VARCHAR(24) NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'accepted', 'rejected', 'revoked', 'expired')),
  expires_at TIMESTAMPTZ NOT NULL,
  used_by_uid VARCHAR(128) NULL REFERENCES users(uid) ON DELETE SET NULL,
  used_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (family_id, invited_by_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  CHECK (
    (invite_method = 'code' AND join_code_hash IS NOT NULL)
    OR (invite_method = 'email' AND (recipient_email IS NOT NULL OR recipient_uid IS NOT NULL))
    OR (invite_method = 'direct_add' AND recipient_uid IS NOT NULL)
  )
);
CREATE INDEX IF NOT EXISTS idx_family_inv_family_status ON family_invitations (family_id, status);
CREATE INDEX IF NOT EXISTS idx_family_inv_recipient ON family_invitations (recipient_uid) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS idx_family_inv_email ON family_invitations (LOWER(recipient_email)) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS idx_family_inv_expiry ON family_invitations (expires_at) WHERE status = 'pending';

DROP TRIGGER IF EXISTS trg_family_invitations_updated_at ON family_invitations;
CREATE TRIGGER trg_family_invitations_updated_at
  BEFORE UPDATE ON family_invitations
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- =============================================================================
-- PHẦN 3: NHÓM B — NHÓM CHAT & GỌI THOẠI NỘI BỘ GIA ĐÌNH (FAMILY-ONLY COMMS)
-- =============================================================================

-- 5. Phòng chat nội bộ Gia đình (gồm 1 phòng nhóm chung 'group' và các phòng chat riêng 1-1 'direct' giữa thành viên cùng gia đình)
CREATE TABLE IF NOT EXISTS family_chats (
  chat_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  chat_type VARCHAR(16) NOT NULL DEFAULT 'group'
    CHECK (chat_type IN ('group', 'direct')),
  direct_pair_key VARCHAR(260) NULL,
  participant_a_uid VARCHAR(128) NULL REFERENCES users(uid) ON DELETE CASCADE,
  participant_b_uid VARCHAR(128) NULL REFERENCES users(uid) ON DELETE CASCADE,
  chat_name VARCHAR(255) NOT NULL,
  typing_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  last_read_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  last_message_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_family_chats_group_unique
  ON family_chats (family_id) WHERE chat_type = 'group';
CREATE UNIQUE INDEX IF NOT EXISTS idx_family_chats_direct_unique
  ON family_chats (family_id, direct_pair_key)
  WHERE chat_type = 'direct' AND direct_pair_key IS NOT NULL;

DROP TRIGGER IF EXISTS trg_family_chats_updated_at ON family_chats;
CREATE TRIGGER trg_family_chats_updated_at
  BEFORE UPDATE ON family_chats
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- =============================================================================
-- PHẦN 4: NHÓM C — GIAO VIỆC NHÀ & NHẮC NHỞ THEO THỜI GIAN (CHORES & REMINDERS)
-- =============================================================================

-- 6. Định nghĩa Việc nhà & Lịch nhắc nhở gia đình (VD: Ăn trưa 11:30 hằng ngày, rửa bát, uống thuốc)
CREATE TABLE IF NOT EXISTS family_tasks (
  task_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  created_by_uid VARCHAR(128) NOT NULL,
  assignee_uid VARCHAR(128) NOT NULL,
  title VARCHAR(255) NOT NULL CHECK (LENGTH(TRIM(title)) >= 1),
  description TEXT NOT NULL DEFAULT '',
  category VARCHAR(24) NOT NULL DEFAULT 'chore'
    CHECK (category IN ('meal', 'chore', 'study', 'medicine', 'sleep', 'errand', 'other')),
  priority VARCHAR(16) NOT NULL DEFAULT 'normal'
    CHECK (priority IN ('low', 'normal', 'high')),
  -- Lịch thực hiện & quy tắc lặp
  due_at TIMESTAMPTZ NULL,
  recurrence_type VARCHAR(16) NOT NULL DEFAULT 'once'
    CHECK (recurrence_type IN ('once', 'daily', 'weekdays', 'weekends', 'weekly', 'custom')),
  recurrence_days SMALLINT[] NULL
    CHECK (recurrence_days IS NULL OR recurrence_days <@ ARRAY[1,2,3,4,5,6,7]::SMALLINT[]),
  schedule_time TIME NULL, -- Giờ nhắc trong ngày (VD: 11:30:00)
  timezone VARCHAR(64) NOT NULL DEFAULT 'Asia/Ho_Chi_Minh',
  -- Cấu hình thời gian nhắc nhở
  remind_before_minutes INTEGER NOT NULL DEFAULT 10
    CHECK (remind_before_minutes BETWEEN 0 AND 1440),
  repeat_interval_minutes INTEGER NOT NULL DEFAULT 0
    CHECK (repeat_interval_minutes BETWEEN 0 AND 180),
  max_reminders INTEGER NOT NULL DEFAULT 3
    CHECK (max_reminders BETWEEN 1 AND 10),
  notify_scope VARCHAR(24) NOT NULL DEFAULT 'assignee_and_parents'
    CHECK (notify_scope IN ('assignee_only', 'assignee_and_parents', 'family_group')),
  require_parent_verify BOOLEAN NOT NULL DEFAULT FALSE,
  reward_points INTEGER NOT NULL DEFAULT 0 CHECK (reward_points >= 0),
  status VARCHAR(24) NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'paused', 'completed', 'cancelled')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  -- Composite FK: Cả người giao và người nhận đều BẮT BUỘC thuộc cùng gia đình
  FOREIGN KEY (family_id, created_by_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  FOREIGN KEY (family_id, assignee_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  -- Việc 1 lần cho phép không có due_at (việc nhà đơn giản); việc lặp cần schedule_time
  CHECK (
    (recurrence_type = 'once')
    OR (recurrence_type <> 'once' AND schedule_time IS NOT NULL)
  )
);
CREATE INDEX IF NOT EXISTS idx_family_tasks_family_status ON family_tasks (family_id, status);
CREATE INDEX IF NOT EXISTS idx_family_tasks_assignee_active ON family_tasks (assignee_uid, status) WHERE status = 'active';
CREATE INDEX IF NOT EXISTS idx_family_tasks_creator ON family_tasks (family_id, created_by_uid);

DROP TRIGGER IF EXISTS trg_family_tasks_updated_at ON family_tasks;
CREATE TRIGGER trg_family_tasks_updated_at
  BEFORE UPDATE ON family_tasks
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 7. Nhật ký từng lần thực hiện việc nhà (Chuẩn hóa 3NF cho lịch lặp hằng ngày/tuần)
CREATE TABLE IF NOT EXISTS task_occurrences (
  occurrence_id VARCHAR(128) PRIMARY KEY,
  task_id VARCHAR(128) NOT NULL REFERENCES family_tasks(task_id) ON DELETE CASCADE,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  assignee_uid VARCHAR(128) NOT NULL,
  scheduled_date DATE NOT NULL,
  due_at TIMESTAMPTZ NULL,
  status VARCHAR(24) NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'in_progress', 'completed', 'verified', 'overdue', 'missed', 'skipped')),
  completed_at TIMESTAMPTZ NULL,
  completion_note TEXT NULL,
  verified_by_uid VARCHAR(128) NULL,
  verified_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (task_id, scheduled_date),
  FOREIGN KEY (family_id, assignee_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  FOREIGN KEY (family_id, verified_by_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE SET NULL (verified_by_uid)
);
CREATE INDEX IF NOT EXISTS idx_task_occ_assignee_due ON task_occurrences (assignee_uid, due_at DESC);
CREATE INDEX IF NOT EXISTS idx_task_occ_family_date_status ON task_occurrences (family_id, scheduled_date, status);
CREATE INDEX IF NOT EXISTS idx_task_occ_pending_due ON task_occurrences (due_at) WHERE status IN ('pending', 'in_progress');

DROP TRIGGER IF EXISTS trg_task_occurrences_updated_at ON task_occurrences;
CREATE TRIGGER trg_task_occurrences_updated_at
  BEFORE UPDATE ON task_occurrences
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 8. Hàng đợi & lịch sử bắn thông báo nhắc nhở đúng giờ
CREATE TABLE IF NOT EXISTS task_reminders (
  reminder_id VARCHAR(128) PRIMARY KEY,
  occurrence_id VARCHAR(128) NOT NULL REFERENCES task_occurrences(occurrence_id) ON DELETE CASCADE,
  task_id VARCHAR(128) NOT NULL REFERENCES family_tasks(task_id) ON DELETE CASCADE,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  target_uid VARCHAR(128) NOT NULL,
  remind_at TIMESTAMPTZ NOT NULL,
  reminder_kind VARCHAR(24) NOT NULL DEFAULT 'at_time'
    CHECK (reminder_kind IN ('before_due', 'at_time', 'follow_up', 'overdue_to_parent')),
  channel VARCHAR(24) NOT NULL DEFAULT 'push'
    CHECK (channel IN ('push', 'in_app', 'family_chat')),
  status VARCHAR(24) NOT NULL DEFAULT 'scheduled'
    CHECK (status IN ('scheduled', 'sent', 'snoozed', 'acknowledged', 'cancelled')),
  snoozed_until TIMESTAMPTZ NULL,
  sent_at TIMESTAMPTZ NULL,
  acknowledged_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (family_id, target_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_task_reminders_dispatch ON task_reminders (remind_at) WHERE status IN ('scheduled', 'snoozed');
CREATE INDEX IF NOT EXISTS idx_task_reminders_target ON task_reminders (target_uid, status, remind_at DESC);

-- 9. Tin nhắn trong nhóm chat Gia đình (Zero-Knowledge E2EE đa thành viên — 0 cột plaintext)
CREATE TABLE IF NOT EXISTS family_messages (
  msg_id VARCHAR(128) PRIMARY KEY,
  chat_id VARCHAR(128) NOT NULL REFERENCES family_chats(chat_id) ON DELETE CASCADE,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  -- NULL nếu là tin nhắn cảnh báo/nhắc việc tự động từ hệ thống Watchdog
  sender_uid VARCHAR(128) NULL,
  msg_type VARCHAR(32) NOT NULL DEFAULT 'text'
    CHECK (msg_type IN ('text', 'image', 'audio', 'location_pin', 'system_alert', 'task_notice')),
  ciphertext TEXT NOT NULL,
  nonce VARCHAR(128) NOT NULL,
  mac VARCHAR(128) NOT NULL,
  -- Bản đồ { memberUid: wrappedSessionKeyBase64 } mã hóa bằng X25519 public key của từng thành viên
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  linked_task_id VARCHAR(128) NULL REFERENCES family_tasks(task_id) ON DELETE SET NULL,
  is_ephemeral BOOLEAN NOT NULL DEFAULT FALSE,
  ephemeral_duration INTEGER NULL CHECK (ephemeral_duration IS NULL OR ephemeral_duration > 0),
  ephemeral_until TIMESTAMPTZ NULL,
  status VARCHAR(24) NOT NULL DEFAULT 'sent'
    CHECK (status IN ('sent', 'delivered', 'read')),
  read_by_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (family_id, sender_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE SET NULL (sender_uid)
);
CREATE INDEX IF NOT EXISTS idx_family_msg_chat_time ON family_messages (chat_id, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_family_msg_family_type ON family_messages (family_id, msg_type, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_family_msg_ephemeral ON family_messages (ephemeral_until) WHERE is_ephemeral = TRUE AND ephemeral_until IS NOT NULL;

-- 10. Gọi thoại / Video WebRTC P2P nội bộ Gia đình
CREATE TABLE IF NOT EXISTS family_calls (
  call_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  caller_uid VARCHAR(128) NOT NULL,
  receiver_uid VARCHAR(128) NOT NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'ringing'
    CHECK (status IN ('ringing', 'connected', 'ended', 'missed', 'rejected', 'busy')),
  call_type VARCHAR(32) NOT NULL DEFAULT 'voice'
    CHECK (call_type IN ('voice', 'video', 'sos_call')),
  is_encrypted BOOLEAN NOT NULL DEFAULT TRUE,
  sdp_offer_json JSONB NULL,
  sdp_answer_json JSONB NULL,
  caller_candidates_json JSONB NOT NULL DEFAULT '[]'::jsonb,
  receiver_candidates_json JSONB NOT NULL DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  connected_at TIMESTAMPTZ NULL,
  ended_at TIMESTAMPTZ NULL,
  FOREIGN KEY (family_id, caller_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  FOREIGN KEY (family_id, receiver_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  CHECK (caller_uid <> receiver_uid)
);
CREATE INDEX IF NOT EXISTS idx_family_calls_receiver_status ON family_calls (receiver_uid, status);
CREATE INDEX IF NOT EXISTS idx_family_calls_family_time ON family_calls (family_id, created_at DESC);

-- =============================================================================
-- PHẦN 5: NHÓM D — ĐỊNH VỊ E2EE, VÙNG AN TOÀN, MẤT TÍN HIỆU & NHẬT KÝ MINH BẠCH
-- =============================================================================

-- 11. Tọa độ GPS mã hóa E2EE & Giám sát trạng thái tín hiệu định vị
CREATE TABLE IF NOT EXISTS locations (
  uid VARCHAR(128) PRIMARY KEY REFERENCES users(uid) ON DELETE CASCADE,
  family_id VARCHAR(128) NULL REFERENCES families(family_id) ON DELETE SET NULL,
  is_sharing BOOLEAN NOT NULL DEFAULT TRUE,
  encrypted_pos TEXT NULL,
  is_mocked BOOLEAN NOT NULL DEFAULT FALSE,
  battery INTEGER NULL CHECK (battery IS NULL OR (battery BETWEEN 0 AND 100)),
  session_key_id VARCHAR(255) NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  -- Trạng thái tín hiệu GPS / kết nối (phát hiện mất tín hiệu định vị)
  gps_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  network_status VARCHAR(16) NOT NULL DEFAULT 'online'
    CHECK (network_status IN ('online', 'poor', 'offline')),
  signal_status VARCHAR(16) NOT NULL DEFAULT 'ok'
    CHECK (signal_status IN ('ok', 'weak', 'gps_off', 'lost')),
  last_heartbeat_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  signal_lost_since TIMESTAMPTZ NULL,
  last_signal_alert_at TIMESTAMPTZ NULL,
  signal_timeout_minutes INTEGER NOT NULL DEFAULT 30
    CHECK (signal_timeout_minutes BETWEEN 0 AND 1440),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_locations_family_signal ON locations (family_id, signal_status, last_heartbeat_at);
CREATE INDEX IF NOT EXISTS idx_locations_heartbeat ON locations (last_heartbeat_at) WHERE is_sharing = TRUE;

DROP TRIGGER IF EXISTS trg_locations_updated_at ON locations;
CREATE TRIGGER trg_locations_updated_at
  BEFORE UPDATE ON locations
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 12. Vùng an toàn Gia đình (Thay thế `guardian_safe_zones` V1)
CREATE TABLE IF NOT EXISTS family_safe_zones (
  zone_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  guardian_uid VARCHAR(128) NOT NULL,
  target_uid VARCHAR(128) NOT NULL,
  zone_name VARCHAR(255) NOT NULL CHECK (LENGTH(TRIM(zone_name)) >= 1),
  zone_type VARCHAR(32) NOT NULL DEFAULT 'home'
    CHECK (zone_type IN ('home', 'school', 'tutoring', 'relative', 'hospital', 'custom')),
  encrypted_zone TEXT NOT NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  radius_km DOUBLE PRECISION NOT NULL DEFAULT 0.5 CHECK (radius_km > 0 AND radius_km <= 50),
  cooldown_minutes INTEGER NOT NULL DEFAULT 5 CHECK (cooldown_minutes >= 0),
  max_outside_minutes INTEGER NOT NULL DEFAULT 0 CHECK (max_outside_minutes BETWEEN 0 AND 1440),
  notify_scope VARCHAR(24) NOT NULL DEFAULT 'both'
    CHECK (notify_scope IN ('parents_only', 'family_group', 'both')),
  -- Khung giờ áp dụng tùy chọn: VD {"days":[1,2,3,4,5],"from":"07:00","to":"17:00"}
  active_schedule_json JSONB NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (family_id, guardian_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  FOREIGN KEY (family_id, target_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_safe_zones_family_target ON family_safe_zones (family_id, target_uid) WHERE is_active = TRUE;
CREATE INDEX IF NOT EXISTS idx_safe_zones_guardian ON family_safe_zones (family_id, guardian_uid) WHERE is_active = TRUE;

DROP TRIGGER IF EXISTS trg_family_safe_zones_updated_at ON family_safe_zones;
CREATE TRIGGER trg_family_safe_zones_updated_at
  BEFORE UPDATE ON family_safe_zones
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 13. Lịch sử sự kiện ra/vào vùng an toàn (Geofence) mã hóa E2EE
CREATE TABLE IF NOT EXISTS geofence_events (
  event_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  zone_id VARCHAR(128) NULL REFERENCES family_safe_zones(zone_id) ON DELETE SET NULL,
  subject_uid VARCHAR(128) NOT NULL,
  guardian_uid VARCHAR(128) NULL,
  fence_name VARCHAR(255) NOT NULL,
  action VARCHAR(32) NOT NULL
    CHECK (action IN ('enter', 'exit', 'exit_distance', 'outside_too_long')),
  encrypted_event TEXT NOT NULL,
  session_key_id VARCHAR(255) NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (family_id, subject_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  FOREIGN KEY (family_id, guardian_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE SET NULL (guardian_uid)
);
CREATE INDEX IF NOT EXISTS idx_geo_family_subject_time ON geofence_events (family_id, subject_uid, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_geo_zone_time ON geofence_events (zone_id, created_at DESC) WHERE zone_id IS NOT NULL;

-- 14. Nhật ký minh bạch xem vị trí (Transparency Log — Theo Đề cương Mục 3.3 & 5.1)
CREATE TABLE IF NOT EXISTS location_access_logs (
  log_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  viewer_uid VARCHAR(128) NOT NULL,
  subject_uid VARCHAR(128) NOT NULL,
  access_type VARCHAR(32) NOT NULL DEFAULT 'map_view'
    CHECK (access_type IN ('map_view', 'sos_view', 'journey_view', 'safe_zone_check')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (family_id, viewer_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  FOREIGN KEY (family_id, subject_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  CHECK (viewer_uid <> subject_uid)
);
CREATE INDEX IF NOT EXISTS idx_loc_access_subject_time ON location_access_logs (subject_uid, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_loc_access_family_time ON location_access_logs (family_id, created_at DESC);

-- =============================================================================
-- PHẦN 6: NHÓM E — SOS KHẨN CẤP, BẰNG CHỨNG BẤT BIẾN, HÀNH TRÌNH & CẢNH BÁO TỔNG HỢP
-- =============================================================================

-- 15. Sự kiện cảnh báo khẩn cấp SOS mã hóa E2EE (Chống Replay Attack ở tầng PostgreSQL)
CREATE TABLE IF NOT EXISTS sos_events (
  sos_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE RESTRICT,
  sender_uid VARCHAR(128) NOT NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'acknowledged', 'resolved', 'cancelled', 'false_alarm')),
  trigger_source TEXT NOT NULL DEFAULT 'manual'
    CHECK (trigger_source IN (
      'manual', 'duress_pin', 'dead_man_switch', 'shake', 'power_button',
      'widget', 'quick_tile', 'wearable', 'bluetooth_button',
      'fall_detection', 'crash_detection'
    )),
  encrypted_event TEXT NOT NULL,
  encrypted_location TEXT NOT NULL,
  encrypted_audio TEXT NULL,
  audio_duration_sec INTEGER NULL CHECK (audio_duration_sec IS NULL OR (audio_duration_sec BETWEEN 1 AND 300)),
  audio_mime_type VARCHAR(64) NULL,
  nonce VARCHAR(128) NULL,
  session_key_id VARCHAR(255) NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  resolved_at TIMESTAMPTZ NULL,
  FOREIGN KEY (family_id, sender_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS idx_sos_family_time ON sos_events (family_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_sos_sender_time ON sos_events (sender_uid, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_sos_active ON sos_events (status, created_at DESC) WHERE status = 'active';
-- Chống tấn công phát lại (Replay Attack) bền vững ngay ở tầng CSDL
CREATE UNIQUE INDEX IF NOT EXISTS idx_sos_sender_nonce_unique
  ON sos_events (sender_uid, nonce)
  WHERE nonce IS NOT NULL AND nonce <> '';

DROP TRIGGER IF EXISTS trg_sos_events_updated_at ON sos_events;
CREATE TRIGGER trg_sos_events_updated_at
  BEFORE UPDATE ON sos_events
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 16. Sổ cái bằng chứng SOS bất biến (WORM: Append-Only Hash-Chained + ECDSA P-256)
CREATE TABLE IF NOT EXISTS sos_evidence_ledger (
  id TEXT PRIMARY KEY,
  sos_id VARCHAR(128) NOT NULL REFERENCES sos_events(sos_id) ON DELETE RESTRICT,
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
  sender_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE RESTRICT,
  device_id TEXT NOT NULL,
  captured_at TIMESTAMPTZ NOT NULL,
  payload_hash CHAR(64) NOT NULL CHECK (payload_hash ~ '^[a-f0-9]{64}$'),
  prev_hash CHAR(64) NOT NULL CHECK (prev_hash ~ '^[a-f0-9]{64}$'),
  entry_hash CHAR(64) NOT NULL CHECK (entry_hash ~ '^[a-f0-9]{64}$'),
  signature TEXT NOT NULL,
  signer_type TEXT NOT NULL DEFAULT 'device_keystore'
    CHECK (signer_type IN ('device_keystore', 'server_watchdog')),
  signing_public_key_spki TEXT NULL,
  signing_key_fingerprint VARCHAR(128) NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (sos_id, seq)
);
CREATE INDEX IF NOT EXISTS idx_sos_evidence_ledger_sos_seq
  ON sos_evidence_ledger (sos_id, seq ASC);

-- 17. Công tắc Người Chết / Hẹn giờ Check-in an toàn (Hybrid Client + Server Watchdog)
CREATE TABLE IF NOT EXISTS dead_man_switches (
  id TEXT PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  user_id VARCHAR(128) NOT NULL,
  status TEXT NOT NULL DEFAULT 'armed'
    CHECK (status IN ('armed', 'checked_in', 'triggered', 'cancelled')),
  duration_sec INTEGER NOT NULL CHECK (duration_sec > 0),
  grace_period_sec INTEGER NOT NULL DEFAULT 60 CHECK (grace_period_sec >= 0),
  expires_at TIMESTAMPTZ NOT NULL,
  last_heartbeat_at TIMESTAMPTZ NULL,
  encrypted_location TEXT NULL,
  encrypted_note TEXT NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  trust_circle_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  triggered_sos_id VARCHAR(128) NULL REFERENCES sos_events(sos_id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  resolved_at TIMESTAMPTZ NULL,
  FOREIGN KEY (family_id, user_id)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_dms_armed_expires ON dead_man_switches (expires_at) WHERE status = 'armed';
CREATE INDEX IF NOT EXISTS idx_dms_family_user ON dead_man_switches (family_id, user_id, status);
CREATE UNIQUE INDEX IF NOT EXISTS idx_dms_one_armed_per_user ON dead_man_switches (user_id) WHERE status = 'armed';
CREATE INDEX IF NOT EXISTS idx_dms_orphaned_triggered ON dead_man_switches (updated_at) WHERE status = 'triggered' AND triggered_sos_id IS NULL;

DROP TRIGGER IF EXISTS trg_dead_man_switches_updated_at ON dead_man_switches;
CREATE TRIGGER trg_dead_man_switches_updated_at
  BEFORE UPDATE ON dead_man_switches
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 18. Trung tâm Cảnh báo Gia đình (Rời vùng an toàn, mất tín hiệu GPS, tắt GPS, pin yếu, SOS, quá hạn việc nhà)
CREATE TABLE IF NOT EXISTS family_alerts (
  alert_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  subject_uid VARCHAR(128) NOT NULL,
  alert_type VARCHAR(32) NOT NULL CHECK (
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
  ),
  severity VARCHAR(16) NOT NULL DEFAULT 'HIGH'
    CHECK (severity IN ('INFO', 'WARNING', 'HIGH', 'CRITICAL')),
  -- Định tuyến cảnh báo: chỉ phụ huynh, nhóm chat gia đình, hoặc cả hai
  notify_scope VARCHAR(24) NOT NULL DEFAULT 'both'
    CHECK (notify_scope IN ('parents_only', 'family_group', 'both')),
  title VARCHAR(255) NOT NULL,
  body TEXT NOT NULL DEFAULT '',
  metadata_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  read_by_json JSONB NOT NULL DEFAULT '[]'::jsonb,
  dedupe_key VARCHAR(255) NULL,
  encrypted_payload TEXT NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  zone_id VARCHAR(128) NULL REFERENCES family_safe_zones(zone_id) ON DELETE SET NULL,
  sos_id VARCHAR(128) NULL REFERENCES sos_events(sos_id) ON DELETE SET NULL,
  task_id VARCHAR(128) NULL REFERENCES family_tasks(task_id) ON DELETE SET NULL,
  posted_chat_msg_id VARCHAR(128) NULL REFERENCES family_messages(msg_id) ON DELETE SET NULL,
  status VARCHAR(24) NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'acknowledged', 'resolved', 'dismissed')),
  acknowledged_by_uid VARCHAR(128) NULL,
  acknowledged_at TIMESTAMPTZ NULL,
  resolved_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (family_id, subject_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE,
  FOREIGN KEY (family_id, acknowledged_by_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE SET NULL (acknowledged_by_uid)
);
CREATE INDEX IF NOT EXISTS idx_family_alerts_family_status ON family_alerts (family_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_family_alerts_subject_type ON family_alerts (subject_uid, alert_type, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_family_alerts_active ON family_alerts (family_id, severity, created_at DESC) WHERE status = 'active';
CREATE INDEX IF NOT EXISTS idx_family_alerts_dedupe ON family_alerts (dedupe_key, created_at DESC) WHERE dedupe_key IS NOT NULL;

-- 19. Chia sẻ hành trình thời gian thực mã hóa E2EE trong gia đình (+ mã 6 số tạm thời)
CREATE TABLE IF NOT EXISTS journeys (
  journey_id VARCHAR(128) PRIMARY KEY,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  user_id VARCHAR(128) NOT NULL,
  destination_name VARCHAR(255) NULL,
  encrypted_destination TEXT NULL,
  start_time TIMESTAMPTZ NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'completed', 'cancelled', 'expired')),
  adaptive_interval_seconds INTEGER NULL CHECK (adaptive_interval_seconds IS NULL OR adaptive_interval_seconds > 0),
  estimated_arrival TIMESTAMPTZ NULL,
  latest_speed DOUBLE PRECISION NULL,
  waypoint_count INTEGER NOT NULL DEFAULT 0 CHECK (waypoint_count >= 0),
  encrypted_waypoints TEXT NULL,
  nonce VARCHAR(128) NULL,
  mac VARCHAR(128) NULL,
  encrypted_latest_location TEXT NULL,
  recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  share_code_hash CHAR(64) NULL CHECK (share_code_hash IS NULL OR share_code_hash ~ '^[a-f0-9]{64}$'),
  expires_at TIMESTAMPTZ NULL,
  -- Đợt 2.1: có mã chia sẻ thì bắt buộc có thời hạn hữu hạn (backend đặt
  -- mặc định 60 phút, trần 24 giờ; DB chặn bản ghi mã không hạn).
  CONSTRAINT chk_journeys_share_code_requires_expiry
    CHECK (share_code_hash IS NULL OR expires_at IS NOT NULL),
  cancel_reason TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  completed_at TIMESTAMPTZ NULL,
  cancelled_at TIMESTAMPTZ NULL,
  FOREIGN KEY (family_id, user_id)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_journey_family_user_status ON journeys (family_id, user_id, status);
CREATE INDEX IF NOT EXISTS idx_journey_share_code_hash ON journeys (share_code_hash) WHERE share_code_hash IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_journey_active_expiry ON journeys (expires_at) WHERE status = 'active' AND expires_at IS NOT NULL;

DROP TRIGGER IF EXISTS trg_journeys_updated_at ON journeys;
CREATE TRIGGER trg_journeys_updated_at
  BEFORE UPDATE ON journeys
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- =============================================================================
-- PHẦN 7: NHÓM F — MẬT MÃ KHÓA, THIẾT BỊ RASP & MINI-SOC (AN TOÀN BẢO MẬT)
-- =============================================================================

-- 20. Sao lưu khóa riêng E2EE (PBKDF2 + AES-256-GCM + AAD) — Owner only
CREATE TABLE IF NOT EXISTS user_key_backups (
  uid VARCHAR(128) PRIMARY KEY REFERENCES users(uid) ON DELETE CASCADE,
  version VARCHAR(32) NOT NULL,
  alg VARCHAR(64) NOT NULL,
  iterations INTEGER NOT NULL CHECK (iterations >= 100000),
  salt TEXT NOT NULL,
  nonce TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  mac TEXT NOT NULL,
  public_key TEXT NULL,
  public_key_fingerprint VARCHAR(128) NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

DROP TRIGGER IF EXISTS trg_user_key_backups_updated_at ON user_key_backups;
CREATE TRIGGER trg_user_key_backups_updated_at
  BEFORE UPDATE ON user_key_backups
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 21. FCM Push Token thiết bị — Owner only
CREATE TABLE IF NOT EXISTS user_fcm_tokens (
  uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  device_id VARCHAR(128) NOT NULL,
  fcm_token TEXT NOT NULL,
  enabled BOOLEAN NOT NULL DEFAULT TRUE,
  PRIMARY KEY (uid, device_id),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
-- initDb runs this file before migrations on existing installations as well.
-- On the original single-device table migration 007 creates the index instead.
DO $$
BEGIN
  IF EXISTS (SELECT FROM pg_attribute WHERE attrelid='user_fcm_tokens'::regclass
             AND attname='enabled' AND NOT attisdropped) THEN
    CREATE UNIQUE INDEX IF NOT EXISTS uq_fcm_live_token ON user_fcm_tokens(fcm_token) WHERE enabled;
  END IF;
END $$;

DROP TRIGGER IF EXISTS trg_user_fcm_tokens_updated_at ON user_fcm_tokens;
CREATE TRIGGER trg_user_fcm_tokens_updated_at
  BEFORE UPDATE ON user_fcm_tokens
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 22. Danh bạ thiết bị người dùng & trạng thái RASP / Khóa ký số phần cứng ECDSA P-256
CREATE TABLE IF NOT EXISTS user_devices (
  device_id TEXT PRIMARY KEY,
  uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  device_name TEXT NULL,
  platform TEXT NOT NULL DEFAULT 'android' CHECK (platform IN ('android', 'ios', 'web')),
  app_version TEXT NULL,
  public_key_fingerprint VARCHAR(128) NULL,
  signing_public_key_spki TEXT NULL,
  signing_key_fingerprint VARCHAR(128) NULL,
  is_rooted BOOLEAN NOT NULL DEFAULT FALSE,
  rasp_flags_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  status TEXT NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'revoked', 'wipe_pending', 'wiped')),
  last_ip TEXT NULL,
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_user_devices_uid_last_seen ON user_devices (uid, last_seen_at DESC);
CREATE INDEX IF NOT EXISTS idx_user_devices_flagged ON user_devices (is_rooted, status) WHERE is_rooted = TRUE OR status <> 'active';

-- 23. Sự kiện Telemetry an ninh cho Mini-SOC (Zero-Knowledge)
CREATE TABLE IF NOT EXISTS security_events (
  event_id TEXT PRIMARY KEY,
  family_id VARCHAR(128) NULL REFERENCES families(family_id) ON DELETE SET NULL,
  uid VARCHAR(128) NULL REFERENCES users(uid) ON DELETE SET NULL,
  device_id TEXT NULL,
  event_type TEXT NOT NULL,
  severity TEXT NOT NULL CHECK (severity IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
  ip_address TEXT NULL,
  metadata_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_security_events_created_at ON security_events (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_security_events_sev_type ON security_events (severity, event_type, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_security_events_family ON security_events (family_id, created_at DESC) WHERE family_id IS NOT NULL;

-- 24. Lệnh điều khiển thiết bị từ xa (REVOKE_SESSION / REMOTE_WIPE)
CREATE TABLE IF NOT EXISTS remote_commands (
  command_id TEXT PRIMARY KEY,
  target_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  target_device_id TEXT NULL REFERENCES user_devices(device_id) ON DELETE SET NULL,
  issued_by_uid VARCHAR(128) NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
  command_type TEXT NOT NULL CHECK (command_type IN ('REVOKE_SESSION', 'REMOTE_WIPE')),
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'delivered', 'acknowledged')),
  reason TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  acknowledged_at TIMESTAMPTZ NULL
);
CREATE INDEX IF NOT EXISTS idx_remote_commands_target_pending ON remote_commands (target_uid, created_at DESC) WHERE status = 'pending';

-- 25. "Tôi đang tới": thành viên cùng gia đình xác nhận đang tới hỗ trợ một SOS
CREATE TABLE IF NOT EXISTS sos_responders (
  sos_id VARCHAR(128) NOT NULL REFERENCES sos_events(sos_id) ON DELETE CASCADE,
  family_id VARCHAR(128) NOT NULL REFERENCES families(family_id) ON DELETE CASCADE,
  responder_uid VARCHAR(128) NOT NULL,
  responder_name VARCHAR(255) NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'on_my_way'
    CHECK (status IN ('on_my_way', 'arrived', 'cancelled')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (sos_id, responder_uid),
  FOREIGN KEY (family_id, responder_uid)
    REFERENCES family_members(family_id, user_uid)
    ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_sos_responders_sos ON sos_responders (sos_id, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_sos_responders_family ON sos_responders (family_id, responder_uid);

DROP TRIGGER IF EXISTS trg_sos_responders_updated_at ON sos_responders;
CREATE TRIGGER trg_sos_responders_updated_at
  BEFORE UPDATE ON sos_responders
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 26. Ảnh đại diện tự tải lên trong app: lưu bytes trực tiếp trong PostgreSQL
-- (không cần object storage, sao lưu cùng database, mỗi uid một dòng ghi đè).
-- users.photo_url trỏ tới /api/avatars/<uid>?v=<tiền tố sha256> để phá cache.
CREATE TABLE IF NOT EXISTS user_avatars (
  uid VARCHAR(128) PRIMARY KEY REFERENCES users(uid) ON DELETE CASCADE,
  content_type VARCHAR(64) NOT NULL
    CHECK (content_type IN ('image/jpeg', 'image/png', 'image/webp')),
  byte_size INTEGER NOT NULL CHECK (byte_size > 0 AND byte_size <= 2097152),
  sha256 CHAR(64) NOT NULL CHECK (sha256 ~ '^[a-f0-9]{64}$'),
  data BYTEA NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

DROP TRIGGER IF EXISTS trg_user_avatars_updated_at ON user_avatars;
CREATE TRIGGER trg_user_avatars_updated_at
  BEFORE UPDATE ON user_avatars
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- 27. Trạng thái sức khỏe bảo vệ thiết bị (Protection Health Check — R3.3)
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

-- 28. Chế độ Thảm họa / Thiên tai gia đình & Check-in Tôi ổn / Cần giúp (R4.3)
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

-- 29. Check-in an toàn trong phiên Thảm họa (Tôi ổn / Cần giúp)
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

-- 30. Check-in buổi sáng hằng ngày cho Ông/Bà (R4.4)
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

-- 31. Vòng Tin Cậy (Trust Circle — liên hệ ngoài gia đình nhận chia sẻ SOS có TTL)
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

-- 32. Quyền truy cập SOS tự hết hạn cho Vòng Tin Cậy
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

-- 33. Diễn tập SOS hằng tháng (R4.6 — Tách biệt hoàn toàn khỏi sos_events)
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

-- 34. Biên nhận tham gia & thiết bị nhận thông báo diễn tập SOS (R4.6)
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

-- =============================================================================
-- PHẦN 8: TRIGGER NGHIỆP VỤ & BẢO MẬT CHUYÊN SÂU (DEFENSE-IN-DEPTH)
-- =============================================================================

-- Trigger 0: Kiểm tra tính hợp lệ của ngày sinh theo múi giờ Asia/Ho_Chi_Minh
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

-- Trigger 1: Tự động tạo Chủ hộ (`head`) và 1 Nhóm chat gia đình duy nhất khi tạo `families`
CREATE OR REPLACE FUNCTION fn_bootstrap_family_defaults()
RETURNS TRIGGER AS $$
BEGIN
  INSERT INTO family_members (
    family_id, user_uid, family_role, family_relation, can_view_location, alert_enabled
  )
  VALUES (
    NEW.family_id, NEW.created_by_uid, 'head', 'nguoi_giam_ho', TRUE, TRUE
  )
  ON CONFLICT (family_id, user_uid) DO NOTHING;

  INSERT INTO family_chats (chat_id, family_id, chat_name)
  VALUES ('chat_' || NEW.family_id, NEW.family_id, NEW.family_name)
  ON CONFLICT (family_id) WHERE chat_type = 'group' DO NOTHING;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_families_bootstrap ON families;
CREATE TRIGGER trg_families_bootstrap
  AFTER INSERT ON families
  FOR EACH ROW EXECUTE FUNCTION fn_bootstrap_family_defaults();

-- Trigger 2: Chặn UPDATE/DELETE trên Sổ cái bằng chứng SOS (WORM Forensic Immutability)
CREATE OR REPLACE FUNCTION fn_prevent_evidence_ledger_mutation()
RETURNS TRIGGER AS $$
BEGIN
  RAISE EXCEPTION 'FORENSIC_VIOLATION: sos_evidence_ledger is strictly append-only (% is forbidden)', TG_OP;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_sos_evidence_immutable ON sos_evidence_ledger;
CREATE TRIGGER trg_sos_evidence_immutable
  BEFORE UPDATE OR DELETE ON sos_evidence_ledger
  FOR EACH ROW EXECUTE FUNCTION fn_prevent_evidence_ledger_mutation();

-- Trigger 3: Bảo vệ khóa giám hộ — khi đang khóa (`guardian_locked = TRUE`), cấm tự rút khỏi gia đình
CREATE OR REPLACE FUNCTION fn_enforce_guardian_lock()
RETURNS TRIGGER AS $$
BEGIN
  IF OLD.guardian_locked = TRUE AND NEW.guardian_locked = TRUE THEN
    IF NEW.can_view_location = FALSE THEN
      RAISE EXCEPTION 'GUARDIAN_LOCKED: Cannot disable location sharing while guardian lock is active';
    END IF;
    IF NEW.status = 'removed' THEN
      RAISE EXCEPTION 'GUARDIAN_LOCKED: Cannot remove locked child/elder before guardian unlocks';
    END IF;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_family_members_guardian_lock ON family_members;
CREATE TRIGGER trg_family_members_guardian_lock
  BEFORE UPDATE ON family_members
  FOR EACH ROW EXECUTE FUNCTION fn_enforce_guardian_lock();

-- Trigger 3b: Ghost chỉ dành cho phụ huynh — trẻ/người cao tuổi/thành viên
-- thường và thành viên đang guardian_locked không được tự ẩn vị trí.
CREATE OR REPLACE FUNCTION fn_enforce_ghost_parent_only()
RETURNS TRIGGER AS $$
BEGIN
  IF NEW.ghost_until IS NOT NULL AND NEW.ghost_until > CURRENT_TIMESTAMP THEN
    IF NEW.guardian_locked = TRUE THEN
      RAISE EXCEPTION 'GUARDIAN_LOCKED: Cannot hide location while guardian lock is active';
    END IF;
    IF NEW.family_role NOT IN ('head', 'parent', 'guardian') THEN
      RAISE EXCEPTION 'GHOST_FORBIDDEN: Only head, parent, or guardian can hide location (got role=%)', NEW.family_role;
    END IF;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_family_members_ghost_parent_only ON family_members;
CREATE TRIGGER trg_family_members_ghost_parent_only
  BEFORE INSERT OR UPDATE OF ghost_until, family_role, guardian_locked ON family_members
  FOR EACH ROW EXECUTE FUNCTION fn_enforce_ghost_parent_only();

-- Trigger 4: RBAC giao việc nhà & duyệt hoàn thành — chỉ Chủ hộ / Phụ huynh / Người giám hộ
CREATE OR REPLACE FUNCTION fn_enforce_task_parent_role()
RETURNS TRIGGER AS $$
DECLARE
  v_role VARCHAR(24);
BEGIN
  SELECT family_role INTO v_role
  FROM family_members
  WHERE family_id = NEW.family_id AND user_uid = NEW.created_by_uid AND status = 'active';

  IF v_role IS NULL OR v_role NOT IN ('head', 'parent', 'guardian') THEN
    RAISE EXCEPTION 'RBAC_VIOLATION: Only head, parent, or guardian can assign family tasks (got role=%)', COALESCE(v_role, 'none');
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_family_tasks_parent_rbac ON family_tasks;
CREATE TRIGGER trg_family_tasks_parent_rbac
  BEFORE INSERT OR UPDATE OF created_by_uid ON family_tasks
  FOR EACH ROW EXECUTE FUNCTION fn_enforce_task_parent_role();

-- Trigger 5: RBAC tạo vùng an toàn — chỉ Chủ hộ / Phụ huynh / Người giám hộ
CREATE OR REPLACE FUNCTION fn_enforce_safe_zone_guardian_role()
RETURNS TRIGGER AS $$
DECLARE
  v_role VARCHAR(24);
BEGIN
  SELECT family_role INTO v_role
  FROM family_members
  WHERE family_id = NEW.family_id AND user_uid = NEW.guardian_uid AND status = 'active';

  IF v_role IS NULL OR v_role NOT IN ('head', 'parent', 'guardian') THEN
    RAISE EXCEPTION 'RBAC_VIOLATION: Only head, parent, or guardian can manage family safe zones (got role=%)', COALESCE(v_role, 'none');
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_safe_zones_guardian_rbac ON family_safe_zones;
CREATE TRIGGER trg_safe_zones_guardian_rbac
  BEFORE INSERT OR UPDATE OF guardian_uid ON family_safe_zones
  FOR EACH ROW EXECUTE FUNCTION fn_enforce_safe_zone_guardian_role();

-- Hàm 6: Chính sách tối thiểu hóa dữ liệu (Data Minimization & TTL Cleanup theo Đề cương Mục 3.3)
CREATE OR REPLACE FUNCTION fn_cleanup_expired_family_data()
RETURNS TABLE (
  expired_invitations INTEGER,
  deleted_ephemeral_messages INTEGER,
  expired_journeys INTEGER
) AS $$
DECLARE
  v_inv INTEGER := 0;
  v_msg INTEGER := 0;
  v_jny INTEGER := 0;
BEGIN
  UPDATE family_invitations
  SET status = 'expired'
  WHERE status = 'pending' AND expires_at < CURRENT_TIMESTAMP;
  GET DIAGNOSTICS v_inv = ROW_COUNT;

  DELETE FROM family_messages
  WHERE is_ephemeral = TRUE AND ephemeral_until IS NOT NULL AND ephemeral_until < CURRENT_TIMESTAMP;
  GET DIAGNOSTICS v_msg = ROW_COUNT;

  -- Bản ghi cũ có mã nhưng không hạn: chỉ thu hồi quyền guest (gỡ mã),
  -- bảo toàn hành trình gốc, không tự kết thúc hành trình gia đình.
  UPDATE journeys
  SET share_code_hash = NULL
  WHERE share_code_hash IS NOT NULL AND expires_at IS NULL;

  UPDATE journeys
  SET status = 'expired'
  WHERE status = 'active'
    AND expires_at IS NOT NULL AND expires_at < CURRENT_TIMESTAMP;
  GET DIAGNOSTICS v_jny = ROW_COUNT;

  RETURN QUERY SELECT v_inv, v_msg, v_jny;
END;
$$ LANGUAGE plpgsql;

-- =============================================================================
-- PHẦN 9: CÁC VIEW VẬN HÀNH, WATCHDOG & MINI-SOC (ZERO-KNOWLEDGE)
-- =============================================================================

-- View 1: Watchdog phát hiện con cái / người cao tuổi mất tín hiệu định vị hoặc tắt GPS
CREATE OR REPLACE VIEW v_monitored_signal_anomalies AS
SELECT
  fm.family_id,
  f.family_name,
  f.default_alert_scope,
  fm.user_uid AS subject_uid,
  u.display_name AS subject_name,
  fm.family_role,
  fm.family_relation,
  fm.guardian_uid,
  fm.guardian_locked,
  l.gps_enabled,
  l.network_status,
  l.signal_status,
  l.battery,
  l.last_heartbeat_at,
  l.signal_lost_since,
  l.last_signal_alert_at,
  COALESCE(l.signal_timeout_minutes, f.signal_lost_threshold_minutes) AS effective_timeout_minutes,
  ROUND(EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - l.last_heartbeat_at)) / 60.0, 1) AS minutes_since_heartbeat,
  CASE
    WHEN l.gps_enabled = FALSE THEN 'gps_disabled'
    WHEN COALESCE(l.signal_timeout_minutes, f.signal_lost_threshold_minutes) > 0
         AND EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - l.last_heartbeat_at)) >
         (COALESCE(l.signal_timeout_minutes, f.signal_lost_threshold_minutes) * 60) THEN 'location_signal_lost'
    WHEN l.battery IS NOT NULL AND l.battery <= 10 THEN 'battery_critical'
    ELSE 'ok'
  END AS detected_anomaly
FROM family_members fm
JOIN families f ON f.family_id = fm.family_id AND f.is_active = TRUE
JOIN users u ON u.uid = fm.user_uid
JOIN locations l ON l.uid = fm.user_uid
WHERE fm.status = 'active'
  AND fm.family_role IN ('child', 'elder')
  AND fm.alert_enabled = TRUE
  AND (
    l.gps_enabled = FALSE
    OR (COALESCE(l.signal_timeout_minutes, f.signal_lost_threshold_minutes) > 0
        AND EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - l.last_heartbeat_at)) >
            (COALESCE(l.signal_timeout_minutes, f.signal_lost_threshold_minutes) * 60))
    OR (l.battery IS NOT NULL AND l.battery <= 10)
  );

-- View 2: Hàng đợi thông báo nhắc việc nhà đến hạn bắn Push / Nhóm chat
CREATE OR REPLACE VIEW v_due_task_reminders AS
SELECT
  r.reminder_id,
  r.occurrence_id,
  r.task_id,
  r.family_id,
  fc.chat_id AS family_chat_id,
  r.target_uid,
  u_target.display_name AS target_name,
  ft.created_by_uid AS parent_uid,
  ft.title AS task_title,
  ft.category,
  ft.priority,
  ft.notify_scope,
  occ.scheduled_date,
  occ.due_at,
  occ.status AS occurrence_status,
  r.remind_at,
  r.reminder_kind,
  r.channel,
  r.status AS reminder_status
FROM task_reminders r
JOIN task_occurrences occ ON occ.occurrence_id = r.occurrence_id
JOIN family_tasks ft ON ft.task_id = r.task_id
JOIN family_chats fc ON fc.family_id = r.family_id
JOIN users u_target ON u_target.uid = r.target_uid
WHERE r.status IN ('scheduled', 'snoozed')
  AND COALESCE(r.snoozed_until, r.remind_at) <= CURRENT_TIMESTAMP
  AND occ.status IN ('pending', 'in_progress', 'overdue')
  AND ft.status = 'active';

-- View 3: Bảng tổng quan từng Gia đình (Family Dashboard Summary)
CREATE OR REPLACE VIEW v_family_dashboard_summary AS
SELECT
  f.family_id,
  f.family_name,
  fc.chat_id AS family_chat_id,
  (SELECT COUNT(*) FROM family_members fm WHERE fm.family_id = f.family_id AND fm.status = 'active') AS active_members,
  (SELECT COUNT(*) FROM family_safe_zones sz WHERE sz.family_id = f.family_id AND sz.is_active = TRUE) AS active_safe_zones,
  (SELECT COUNT(*) FROM family_alerts fa WHERE fa.family_id = f.family_id AND fa.status = 'active') AS unread_alerts,
  (SELECT COUNT(*) FROM sos_events se WHERE se.family_id = f.family_id AND se.status = 'active') AS active_sos_count,
  (SELECT COUNT(*) FROM task_occurrences occ WHERE occ.family_id = f.family_id AND occ.scheduled_date = CURRENT_DATE AND occ.status IN ('pending', 'in_progress', 'overdue')) AS today_open_tasks
FROM families f
LEFT JOIN family_chats fc ON fc.family_id = f.family_id
WHERE f.is_active = TRUE;

-- View 4: Mini-SOC SOS Metadata (Zero-Knowledge — TUYỆT ĐỐI không lộ ciphertext vị trí/âm thanh)
CREATE OR REPLACE VIEW v_soc_sos_metadata AS
SELECT
  s.sos_id,
  s.family_id,
  s.sender_uid,
  s.status,
  s.trigger_source,
  (s.encrypted_audio IS NOT NULL) AS has_audio,
  s.audio_duration_sec,
  s.created_at,
  s.resolved_at,
  (SELECT COUNT(*) FROM sos_evidence_ledger l WHERE l.sos_id = s.sos_id) AS evidence_entry_count
FROM sos_events s;
