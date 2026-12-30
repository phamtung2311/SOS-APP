// Chính sách thời hạn mã chia sẻ hành trình (đợt 2.1).
//
// Backend là nơi kiểm soát thời hạn, không tin client:
// - Mã chia sẻ (shareCodeHash) luôn phải có expiresAt hữu hạn.
// - Client không gửi expiresAt khi tạo/đổi mã: backend tự đặt mặc định 60 phút
//   (khớp TTL hiện tại của Flutter TripShareService.defaultTtl).
// - Client gửi expiresAt tường minh: phải là chuỗi ISO-8601, ở tương lai và
//   không vượt quá 24 giờ kể từ thời điểm backend xử lý. UI hiện tại chỉ dùng
//   60 phút nên trần 24 giờ không phá tương thích, đồng thời chặn mã sống
//   nhiều ngày/tuần nếu client bị sửa.
// - Bản ghi cũ có mã nhưng expiresAt null bị coi là ĐÃ HẾT HẠN (fail-closed)
//   ở mọi đường đọc, không phát vị trí vô thời hạn.

export const SHARE_CODE_DEFAULT_TTL_MS = 60 * 60 * 1000;
export const SHARE_CODE_MAX_TTL_MS = 24 * 60 * 60 * 1000;

// Bắt buộc timezone tường minh (Z hoặc offset ±HH:MM): timestamp thiếu múi giờ
// bị từ chối thay vì diễn giải theo múi giờ máy chủ. Client hiện tại gửi UTC
// (toUtc().toIso8601String()); client cũ gửi giờ local không offset sẽ nhận
// 400 SHARE_EXPIRY_INVALID và phải cập nhật — không âm thầm lệch TTL 7 giờ.
const ISO_TIMESTAMP_RE =
  /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2})(\.\d{1,9})?)?(Z|[+-]\d{2}:?\d{2})$/;

/**
 * Phân tích expiresAt do client gửi.
 * Trả về { kind: 'absent' } khi không gửi, { kind: 'null' } khi gửi null/rỗng,
 * { kind: 'value', iso, ms } khi hợp lệ về định dạng, { kind: 'invalid' } còn lại.
 */
export function parseShareExpiresAtInput(raw) {
  if (raw === undefined) return { kind: 'absent' };
  if (raw === null || raw === '') return { kind: 'null' };
  if (typeof raw !== 'string') return { kind: 'invalid' };
  const match = ISO_TIMESTAMP_RE.exec(raw.trim());
  if (!match) return { kind: 'invalid' };
  const [, y, mo, d, h, mi, sec] = match;
  const [year, month, day, hour, minute, second] = [y, mo, d, h, mi, sec ?? '0'].map(Number);
  // Từ chối ngày lịch không tồn tại (30/02, 31/04, giờ 24...) mà Date tự cuộn.
  const probe = new Date(Date.UTC(year, month - 1, day, hour, minute, second));
  if (
    probe.getUTCFullYear() !== year || probe.getUTCMonth() !== month - 1 ||
    probe.getUTCDate() !== day || probe.getUTCHours() !== hour ||
    probe.getUTCMinutes() !== minute || probe.getUTCSeconds() !== second
  ) {
    return { kind: 'invalid' };
  }
  const ms = new Date(raw.trim()).getTime();
  if (Number.isNaN(ms)) return { kind: 'invalid' };
  return { kind: 'value', iso: new Date(ms).toISOString(), ms };
}

/**
 * Kiểm tra một mốc hết hạn tường minh theo chính sách.
 * Trả về mã lỗi (string) hoặc null nếu hợp lệ.
 */
export function shareExpiryPolicyError(expiresMs, nowMs = Date.now()) {
  if (!Number.isFinite(expiresMs)) return 'SHARE_EXPIRY_INVALID';
  if (expiresMs <= nowMs) return 'SHARE_EXPIRY_IN_PAST';
  if (expiresMs > nowMs + SHARE_CODE_MAX_TTL_MS) return 'SHARE_EXPIRY_TOO_LONG';
  return null;
}

export function defaultShareExpiryIso(nowMs = Date.now()) {
  return new Date(nowMs + SHARE_CODE_DEFAULT_TTL_MS).toISOString();
}

/**
 * Mã chia sẻ của một hành trình đã hết hiệu lực chưa (fail-closed):
 * có mã nhưng thiếu/sai expiresAt, hoặc expiresAt đã qua, đều là hết hạn.
 * Hành trình không dùng mã chia sẻ trả về false.
 */
export function isShareCodeExpired(journey, nowMs = Date.now()) {
  if (!journey?.shareCodeHash) return false;
  if (!journey.expiresAt) return true;
  const ms = new Date(journey.expiresAt).getTime();
  return Number.isNaN(ms) || ms <= nowMs;
}
