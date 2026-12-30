-- Đợt 2.1.1 — Bắt buộc thời hạn cho mã chia sẻ hành trình.
-- KHÔNG tự chạy trên database thật trong đợt này; vận hành chạy thủ công
-- sau khi review. Backend đã fail-closed ở tầng ứng dụng trước migration:
-- bản ghi có share_code_hash mà expires_at NULL bị coi là đã hết hạn.
--
-- Nguyên tắc: chỉ THU HỒI QUYỀN GUEST của mã cũ thiếu hạn, bảo toàn hành
-- trình gốc (không kết thúc/hủy hành trình gia đình). Idempotent: chạy lại
-- nhiều lần cho cùng kết quả; tương thích fresh schema (đã có CHECK) và
-- upgrade từ baseline 7681760 (chưa có CHECK).

BEGIN;

-- 1. Thu hồi mã chia sẻ thiếu thời hạn ở mọi trạng thái, giữ nguyên
--    status/dữ liệu hành trình.
UPDATE journeys
SET share_code_hash = NULL
WHERE share_code_hash IS NOT NULL
  AND expires_at IS NULL;

-- 2. Ràng buộc cứng: có mã chia sẻ thì bắt buộc có expires_at.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'chk_journeys_share_code_requires_expiry'
      AND conrelid = 'journeys'::regclass
  ) THEN
    ALTER TABLE journeys
      ADD CONSTRAINT chk_journeys_share_code_requires_expiry
      CHECK (share_code_hash IS NULL OR expires_at IS NOT NULL) NOT VALID;
  END IF;
END $$;

ALTER TABLE journeys
  VALIDATE CONSTRAINT chk_journeys_share_code_requires_expiry;

COMMIT;

-- Rollback (thủ công, chỉ khi cần): mã đã thu hồi không khôi phục được
-- (đó là chủ đích bảo mật); chỉ gỡ ràng buộc nếu phải quay lại schema cũ:
--   ALTER TABLE journeys DROP CONSTRAINT IF EXISTS chk_journeys_share_code_requires_expiry;
