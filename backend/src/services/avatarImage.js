import { createHash } from 'node:crypto';

// Giới hạn ảnh đại diện sau khi client đã nén (image_picker max 512px).
export const MAX_AVATAR_BYTES = 2 * 1024 * 1024;

/**
 * Nhận diện định dạng ảnh thật bằng magic bytes, không tin content-type
 * hay đuôi file do client khai. Trả về content-type chuẩn hoặc null.
 */
export function sniffAvatarImageType(buffer) {
  if (!Buffer.isBuffer(buffer) || buffer.length < 12) return null;
  // JPEG: FF D8 FF
  if (buffer[0] === 0xff && buffer[1] === 0xd8 && buffer[2] === 0xff) {
    return 'image/jpeg';
  }
  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (
    buffer[0] === 0x89 && buffer[1] === 0x50 && buffer[2] === 0x4e &&
    buffer[3] === 0x47 && buffer[4] === 0x0d && buffer[5] === 0x0a &&
    buffer[6] === 0x1a && buffer[7] === 0x0a
  ) {
    return 'image/png';
  }
  // WebP: "RIFF" .... "WEBP"
  if (
    buffer.toString('ascii', 0, 4) === 'RIFF' &&
    buffer.toString('ascii', 8, 12) === 'WEBP'
  ) {
    return 'image/webp';
  }
  return null;
}

/**
 * Giải mã base64 chặt chẽ: chấp nhận tiền tố data URL, từ chối chuỗi
 * chứa ký tự ngoài bảng base64 (Buffer.from mặc định bỏ qua ký tự lạ).
 * Trả về Buffer hoặc null nếu không hợp lệ.
 */
export function decodeAvatarBase64(input) {
  if (typeof input !== 'string') return null;
  let text = input.trim();
  const dataUrl = /^data:image\/(?:jpeg|png|webp);base64,/i.exec(text);
  if (dataUrl) text = text.slice(dataUrl[0].length);
  text = text.replace(/\s+/g, '');
  if (!text || text.length % 4 !== 0) return null;
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(text)) return null;
  const buffer = Buffer.from(text, 'base64');
  if (!buffer.length) return null;
  return buffer;
}

export function avatarPhotoUrl(uid, sha256) {
  return `/api/avatars/${encodeURIComponent(uid)}?v=${String(sha256).slice(0, 12)}`;
}

export function sha256Hex(buffer) {
  return createHash('sha256').update(buffer).digest('hex');
}
