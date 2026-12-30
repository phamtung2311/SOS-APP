-- Đợt 2.1.2 — Mã chia sẻ hiệu lực duy nhất.
-- Không tự chạy trên DB thật. Trùng cũ: giữ bản ghi hiệu lực MỚI NHẤT
-- (khớp hành vi lookup hiện tại), thu hồi mã của các bản còn lại;
-- không kết thúc/hủy hành trình gia đình hay SOS. Idempotent.

BEGIN;

WITH ranked AS (
  SELECT journey_id,
         ROW_NUMBER() OVER (
           PARTITION BY share_code_hash
           ORDER BY created_at DESC, journey_id DESC
         ) AS rn
  FROM journeys
  WHERE share_code_hash IS NOT NULL
    AND status = 'active'
    AND expires_at IS NOT NULL
    AND expires_at > CURRENT_TIMESTAMP
)
UPDATE journeys j
SET share_code_hash = NULL
FROM ranked r
WHERE j.journey_id = r.journey_id AND r.rn > 1;

-- Index hỗ trợ lookup + kiểm tra xung đột. Không dùng UNIQUE cứng theo
-- trạng thái/thời gian vì expires_at > now() không immutable và mã phải
-- tái sử dụng được sau hết hạn; tính duy nhất nguyên tử do advisory lock
-- theo hash trong transaction repository bảo đảm.
CREATE INDEX IF NOT EXISTS idx_journeys_share_code_hash_active
  ON journeys (share_code_hash)
  WHERE share_code_hash IS NOT NULL AND status = 'active';

COMMIT;

-- Rollback: DROP INDEX IF EXISTS idx_journeys_share_code_hash_active;
-- Mã đã thu hồi ở bước dedupe không khôi phục (fail-closed).
