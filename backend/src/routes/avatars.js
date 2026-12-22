import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

/**
 * Phục vụ ảnh đại diện công khai: GET /api/avatars/:uid
 *
 * Quyết định riêng tư: avatar xem được không cần đăng nhập, giống
 * photoUrl của Google/Firebase hiện tại — ảnh đại diện vốn hiển thị cho
 * mọi thành viên vòng tròn và URL chứa uid khó đoán với tài khoản thật.
 * Chỉ việc TẢI LÊN/XÓA mới yêu cầu auth và chỉ chủ tài khoản làm được
 * (xem routes/users.js). URL có ?v=<hash> nên cache dài hạn an toàn:
 * đổi ảnh là đổi URL.
 */
export function createAvatarsRouter({ repos }) {
  const router = Router();

  router.get('/:uid', async (req, res, next) => {
    try {
      const uid = String(req.params.uid ?? '').trim();
      if (!uid || uid.length > 128) {
        return next(httpError(404, 'NOT_FOUND', 'Avatar not found'));
      }
      const avatar = await repos.users.getAvatar(uid);
      if (!avatar) {
        return next(httpError(404, 'NOT_FOUND', 'Avatar not found'));
      }
      const etag = `"${avatar.sha256}"`;
      res.set({
        'Content-Type': avatar.contentType,
        'Content-Length': String(avatar.data.length),
        'Cache-Control': 'public, max-age=86400, immutable',
        ETag: etag,
        'X-Content-Type-Options': 'nosniff',
        'Content-Disposition': 'inline',
      });
      if (req.headers['if-none-match'] === etag) {
        return res.status(304).end();
      }
      return res.status(200).send(avatar.data);
    } catch (err) {
      return next(err);
    }
  });

  return router;
}
