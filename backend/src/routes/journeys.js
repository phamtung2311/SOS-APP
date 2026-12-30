import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { buildPublicGuestJourneyResponse } from '../services/guestJourneyPayload.js';
import {
  defaultShareExpiryIso,
  isShareCodeExpired,
  parseShareExpiresAtInput,
  shareExpiryPolicyError,
} from '../services/journeySharePolicy.js';
import { createCodeAttemptRateLimit } from '../middleware/rateLimit.js';

const SHA256_HEX_RE = /^[a-f0-9]{64}$/i;

function parseShareCodeHash(raw) {
  if (raw === null || raw === '') return null;
  const normalized = String(raw).trim().toLowerCase();
  if (!SHA256_HEX_RE.test(normalized)) {
    throw httpError(
      400,
      'BAD_REQUEST',
      'shareCodeHash must be a 64-character SHA-256 hex digest',
    );
  }
  return normalized;
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

function parseOptionalRecipientKeys(raw) {
  if (raw === undefined) return undefined;
  if (raw === null) return null;
  if (!isPlainObject(raw)) {
    throw httpError(400, 'BAD_REQUEST', 'recipientKeys must be a plain object');
  }
  return raw;
}

function shareExpiryError(code) {
  const messages = {
    SHARE_EXPIRY_REQUIRED:
      'expiresAt is required while a journey share code is active',
    SHARE_EXPIRY_INVALID: 'expiresAt must be a valid ISO-8601 timestamp',
    SHARE_EXPIRY_IN_PAST: 'expiresAt must be in the future',
    SHARE_EXPIRY_TOO_LONG: 'expiresAt exceeds the maximum share-code TTL (24 hours)',
    SHARE_CODE_EXPIRED_ROTATE_REQUIRED:
      'Share code has expired; create a new share code instead of reviving the old one',
  };
  return httpError(400, code, messages[code] ?? messages.SHARE_EXPIRY_INVALID);
}

/**
 * Xác định expiresAt cuối cùng cho create/update dựa trên trạng thái cuối.
 * Phân biệt rõ ba trường hợp (H-01):
 * - Mã MỚI (create, hoặc đổi sang hash khác): client bỏ trống hạn thì backend
 *   cấp mặc định 60 phút; gửi tường minh thì kiểm tra chính sách.
 * - GIA HẠN mã đang còn hiệu lực: giữ hạn cũ nếu hợp lệ, hoặc nhận mốc mới
 *   trong trần 24 giờ.
 * - Mã ĐÃ HẾT HẠN / legacy thiếu hạn: không hồi sinh cùng mã dưới bất kỳ hình
 *   thức nào (kể cả gửi hạn mới hay kích hoạt lại hành trình) — phải đổi mã.
 * Hạn cũ vượt trần 24 giờ không được giữ nguyên âm thầm.
 */
function resolveFinalShareExpiry({ finalShareCodeHash, rawExpiresAt, existing, nowMs }) {
  if (!finalShareCodeHash) return null;
  const parsed = parseShareExpiresAtInput(rawExpiresAt);
  if (parsed.kind === 'null') throw shareExpiryError('SHARE_EXPIRY_REQUIRED');
  if (parsed.kind === 'invalid') throw shareExpiryError('SHARE_EXPIRY_INVALID');

  const sameCode = Boolean(existing && existing.shareCodeHash === finalShareCodeHash);
  if (sameCode && isShareCodeExpired(existing, nowMs)) {
    throw shareExpiryError('SHARE_CODE_EXPIRED_ROTATE_REQUIRED');
  }

  if (parsed.kind === 'value') {
    const err = shareExpiryPolicyError(parsed.ms, nowMs);
    if (err) throw shareExpiryError(err);
    return parsed.iso;
  }

  // absent
  if (sameCode) {
    const existingMs = new Date(existing.expiresAt).getTime();
    if (shareExpiryPolicyError(existingMs, nowMs)) {
      throw shareExpiryError('SHARE_EXPIRY_TOO_LONG');
    }
    return new Date(existingMs).toISOString();
  }
  return defaultShareExpiryIso(nowMs);
}

export function createJourneysRouter({
  repos,
  realtime,
  telemetry = null,
  enableRateLimit = true,
  byCodeRateLimitOptions = {},
}) {
  const router = Router();

  router.get('/', async (req, res, next) => {
    try {
      const journeys = await repos.journeys.listAccessible(req.uid);
      res.json({ journeys });
    } catch (err) {
      next(err);
    }
  });

  const byCodeLimiter = enableRateLimit
    ? createCodeAttemptRateLimit({
        limiterName: 'journey_by_code',
        telemetry,
        ...byCodeRateLimitOptions,
      })
    : null;

  router.get(
    '/by-code/:codeHash',
    ...(byCodeLimiter ?? []),
    async (req, res, next) => {
    try {
      const rawHash = String(req.params.codeHash ?? '').trim().toLowerCase();
      if (!SHA256_HEX_RE.test(rawHash)) {
        return next(
          httpError(400, 'BAD_REQUEST', 'codeHash must be a 64-character SHA-256 hex digest'),
        );
      }
      const found = await repos.journeys.getByShareCodeHash(rawHash, req.uid);
      if (!found) {
        return next(httpError(404, 'SHARE_CODE_NOT_FOUND', 'Shared journey not found'));
      }
      const journey = found.journey ?? found;
      // Fail-closed: mã cũ không có expiresAt cũng bị coi là đã hết hạn.
      const isExpired = found.isExpired ?? isShareCodeExpired(journey);

      const allowed =
        found.authorized !== undefined
          ? Boolean(found.authorized)
          : await repos.users.isCircleMember(journey.userId, req.uid);
      if (!allowed) {
        return next(httpError(403, 'FORBIDDEN', 'Not in the same family'));
      }
      if (isExpired) {
        return next(httpError(410, 'SHARE_CODE_EXPIRED', 'Journey share code has expired'));
      }
      if (journey.status !== 'active') {
        return next(httpError(410, 'SHARE_JOURNEY_ENDED', 'Journey has ended'));
      }
      if (req.uid !== journey.userId && journey.familyId) {
        try {
          await repos.locationAccessLogs?.recordAccess?.({
            familyId: journey.familyId,
            viewerUid: req.uid,
            subjectUid: journey.userId,
            accessType: 'journey_view',
          });
        } catch {
          // Best-effort access log
        }
      }
      res.json({ journey });
    } catch (err) {
      next(err);
    }
    },
  );

  router.get('/:journeyId', async (req, res, next) => {
    try {
      const journey = await repos.journeys.getById(req.params.journeyId);
      if (!journey) return next(httpError(404, 'NOT_FOUND', 'Journey not found'));
      const allowed = await repos.users.isCircleMember(journey.userId, req.uid);
      if (!allowed) return next(httpError(403, 'FORBIDDEN', 'Not in the same family'));
      if (req.uid !== journey.userId && journey.familyId) {
        try {
          await repos.locationAccessLogs?.recordAccess?.({
            familyId: journey.familyId,
            viewerUid: req.uid,
            subjectUid: journey.userId,
            accessType: 'journey_view',
          });
        } catch {
          // Best-effort access log
        }
      }
      res.json({ journey });
    } catch (err) {
      next(err);
    }
  });

  router.post('/', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const encryptedDestination =
        typeof body.encryptedDestination === 'string' && body.encryptedDestination.trim()
          ? body.encryptedDestination.trim()
          : null;
      const destinationName = encryptedDestination ? null : (body.destinationName ?? null);
      const shareCodeHash =
        body.shareCodeHash !== undefined ? parseShareCodeHash(body.shareCodeHash) : null;
      const expiresAt = resolveFinalShareExpiry({
        finalShareCodeHash: shareCodeHash,
        rawExpiresAt: body.expiresAt,
        existing: null,
        nowMs: Date.now(),
      });
      const recipientKeys = parseOptionalRecipientKeys(body.recipientKeys) ?? null;

      const familyId = await repos.families.resolveFamilyId(
        req.uid, body.familyId ? String(body.familyId).trim() : null,
      );
      if (!familyId) {
        return next(httpError(409, 'FAMILY_REQUIRED',
          'Create or join a family before sharing a journey'));
      }
      let journey;
      try {
        journey = await repos.journeys.create({
        journeyId: String(body.id ?? body.journeyId ?? crypto.randomUUID()).trim(),
        familyId,
        userId: req.uid,
        destinationName,
        encryptedDestination,
        startTime: body.startTime ?? new Date().toISOString(),
        status: body.status ?? 'active',
        adaptiveIntervalSeconds: body.adaptiveIntervalSeconds ?? null,
        estimatedArrival: body.estimatedArrival ?? null,
        waypointCount: body.waypointCount ?? 0,
        encryptedWaypoints: body.encryptedWaypoints ?? null,
        nonce: body.nonce ?? null,
        mac: body.mac ?? null,
        encryptedLatestLocation: body.encryptedLatestLocation ?? null,
        recipientKeys,
        shareCodeHash,
        expiresAt,
        });
      } catch (err) {
        if (err?.code === 'SHARE_CODE_IN_USE') {
          return next(httpError(
            409, 'SHARE_CODE_IN_USE',
            'Share code is already in use by an active journey',
          ));
        }
        throw err;
      }

      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'journey:updated', journey);
      res.status(201).json({ journey });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:journeyId', async (req, res, next) => {
    try {
      const existing = await repos.journeys.getById(req.params.journeyId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'Journey not found'));
      if (existing.userId !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only journey owner can update journey'));
      }
      const body = req.body ?? {};
      const shareCodeHash =
        body.shareCodeHash !== undefined ? parseShareCodeHash(body.shareCodeHash) : undefined;
      const recipientKeys = parseOptionalRecipientKeys(body.recipientKeys);

      // Kiểm tra theo trạng thái cuối cùng. Chỉ cưỡng chế khi request đụng tới
      // mã/hạn hoặc kích hoạt lại hành trình; cập nhật vị trí/kết thúc hành
      // trình đã hết hạn (kể cả bản ghi cũ không hạn) vẫn phải chạy được.
      const finalShareCodeHash =
        shareCodeHash !== undefined ? shareCodeHash : existing.shareCodeHash ?? null;
      const touchesShare =
        body.shareCodeHash !== undefined || body.expiresAt !== undefined;
      const reactivates = body.status === 'active' && existing.status !== 'active';
      let expiresAt;
      if (touchesShare || reactivates) {
        expiresAt = resolveFinalShareExpiry({
          finalShareCodeHash,
          rawExpiresAt: body.expiresAt,
          existing,
          nowMs: Date.now(),
        });
      }

      // Thu hồi đúng phiên đang hiển thị: client gửi hash kỳ vọng, lệch thì
      // 409 thay vì thu hồi nhầm mã mới đã rotate.
      if (body.expectedShareCodeHash !== undefined &&
          (existing.shareCodeHash ?? null) !== body.expectedShareCodeHash) {
        return next(httpError(
          409, 'JOURNEY_SHARE_CONFLICT',
          'Share code changed since it was displayed; reload and retry',
        ));
      }
      let updated;
      try {
        updated = await repos.journeys.update(existing.journeyId, {
        status: body.status,
        adaptiveIntervalSeconds: body.adaptiveIntervalSeconds,
        estimatedArrival: body.estimatedArrival,
        latestSpeed: body.latestSpeed,
        waypointCount: body.waypointCount,
        encryptedWaypoints: body.encryptedWaypoints,
        nonce: body.nonce,
        mac: body.mac,
        encryptedLatestLocation: body.encryptedLatestLocation,
        recipientKeys,
        shareCodeHash,
        expiresAt,
        cancelReason: body.cancelReason,
      }, (touchesShare || reactivates)
        ? {
            expectedShareCodeHash: existing.shareCodeHash ?? null,
            expectedExpiresAt: existing.expiresAt ?? null,
          }
        : undefined);
      } catch (err) {
        if (err?.code === 'SHARE_CODE_IN_USE') {
          return next(httpError(
            409, 'SHARE_CODE_IN_USE',
            'Share code is already in use by an active journey',
          ));
        }
        throw err;
      }
      if (!updated) {
        return next(httpError(
          409,
          'JOURNEY_SHARE_CONFLICT',
          'Journey share state changed concurrently; reload and retry',
        ));
      }

      // Thu hồi/đổi mã: guest của mã cũ phải rời phòng ngay, không nhận tiếp
      // cập nhật của mã mới. Hủy/kết thúc hành trình cũng đóng phòng guest.
      const codeRevokedOrRotated =
        existing.shareCodeHash &&
        updated?.shareCodeHash !== existing.shareCodeHash;
      if (realtime && (codeRevokedOrRotated || (existing.shareCodeHash && updated?.status !== 'active'))) {
        realtime.emitJourneyGuestEnded?.(updated.journeyId, {
          journeyId: updated.journeyId,
          status: codeRevokedOrRotated && updated?.status === 'active'
            ? 'revoked'
            : (updated?.status ?? 'ended'),
          expiresAt: updated?.expiresAt ?? null,
          endedAt: new Date().toISOString(),
          updatedAt: updated?.updatedAt ?? null,
        }, { expectedShareCodeHash: existing.shareCodeHash });
      }

      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'journey:updated', updated);

      // Push guest: không fallback dữ liệu cũ, đối chiếu journeyId, chờ phát
      // xong (hub xác thực lại quyền từng guest trước khi gửi).
      if (updated?.shareCodeHash && updated?.status === 'active' && realtime) {
        const guestView = repos.journeys.getPublicGuestViewByCodeHash
          ? await repos.journeys.getPublicGuestViewByCodeHash(updated.shareCodeHash)
          : null;
        const guestPayload = guestView
          ? buildPublicGuestJourneyResponse(guestView)
          : null;
        if (guestPayload && guestPayload.journeyId === updated.journeyId) {
          if (guestPayload.status !== 'active') {
            // Xác minh phiên hiện hành sau await lookup: PATCH cũ không được
            // đóng guest phiên mới đã rotate trong lúc chờ.
            const current = await repos.journeys.getById(updated.journeyId);
            if (current?.shareCodeHash === updated.shareCodeHash) {
              realtime.emitJourneyGuestEnded?.(
                updated.journeyId, guestPayload,
                { expectedShareCodeHash: updated.shareCodeHash },
              );
            }
          } else {
            await realtime.emitJourneyGuestUpdate?.(updated.journeyId, guestPayload,
              { expectedShareCodeHash: updated.shareCodeHash });
          }
        }
      }

      res.json({ journey: updated });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
