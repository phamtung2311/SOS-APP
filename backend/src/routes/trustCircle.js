import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

export function createTrustCircleRouter({
  repos,
  realtime = null,
  fcmService = null,
} = {}) {
  const router = Router();

  router.get('/contacts', async (req, res, next) => {
    try {
      const data = await repos.trustCircle.listContactsForUser(req.uid);
      res.json(data);
    } catch (err) {
      next(err);
    }
  });

  router.post('/contacts', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const trustedUidRaw =
        typeof body.trustedUid === 'string' ? body.trustedUid.trim() : '';
      const trustedEmailRaw =
        typeof body.trustedEmail === 'string' ? body.trustedEmail.trim().toLowerCase() : '';

      if (!trustedUidRaw && !trustedEmailRaw) {
        return next(
          httpError(400, 'BAD_REQUEST', 'trustedUid or trustedEmail is required'),
        );
      }

      const targetUser = trustedUidRaw
        ? await repos.users.getByUid(trustedUidRaw)
        : await repos.users.getByEmail(trustedEmailRaw);

      if (!targetUser) {
        return next(
          httpError(404, 'TRUSTED_USER_NOT_FOUND', 'Trusted user account not found'),
        );
      }
      if (targetUser.uid === req.uid) {
        return next(
          httpError(400, 'CANNOT_TRUST_SELF', 'Cannot add yourself to your trust circle'),
        );
      }

      const familyId = await repos.families?.resolveFamilyId?.(
        req.uid,
        body.familyId ? String(body.familyId).trim() : null,
      );
      if (!familyId) {
        return next(
          httpError(409, 'FAMILY_REQUIRED', 'Create or join a family before adding trust circle contacts'),
        );
      }

      const rawTtl =
        body.defaultTtlMinutes !== undefined ? Math.round(Number(body.defaultTtlMinutes)) : 120;
      if (!Number.isFinite(rawTtl) || rawTtl < 5 || rawTtl > 1440) {
        return next(
          httpError(400, 'INVALID_TTL', 'defaultTtlMinutes must be between 5 and 1440 minutes'),
        );
      }

      const contactName =
        typeof body.contactName === 'string' && body.contactName.trim()
          ? body.contactName.trim().slice(0, 120)
          : targetUser.displayName || targetUser.email || 'Người tin cậy';

      const relationshipLabel =
        typeof body.relationshipLabel === 'string' && body.relationshipLabel.trim()
          ? body.relationshipLabel.trim().slice(0, 64)
          : 'Hàng xóm / Người thân';

      const contact = await repos.trustCircle.createOrReactivateContact({
        contactId: `tcc_${crypto.randomUUID()}`,
        ownerUid: req.uid,
        familyId,
        trustedUid: targetUser.uid,
        contactName,
        relationshipLabel,
        defaultTtlMinutes: rawTtl,
      });

      realtime?.emitToUsers?.([targetUser.uid], 'trust_circle:invite', { contact });
      try {
        const rows = await repos.users?.getFcmTokensByUids?.([targetUser.uid]);
        if (rows?.length) {
          await fcmService?.sendFamilyAlertNotification?.({
            tokens: rows.map(row => row.fcmToken),
            title: 'Lời mời Vòng Tin Cậy',
            body: `${contact.ownerDisplayName ?? 'Người dùng'} muốn thêm bạn vào Vòng Tin Cậy khẩn cấp.`,
            data: { type: 'trust_circle_invite', contactId: contact.contactId },
          });
        }
      } catch {
        // Non-fatal FCM failure
      }

      res.status(201).json({ ok: true, contact });
    } catch (err) {
      next(err);
    }
  });

  router.post('/contacts/:contactId/respond', async (req, res, next) => {
    try {
      const action = String(req.body?.action ?? '').trim().toLowerCase();
      if (action !== 'accept' && action !== 'decline') {
        return next(httpError(400, 'BAD_REQUEST', "action must be 'accept' or 'decline'"));
      }
      const result = await repos.trustCircle.respondContact(
        String(req.params.contactId ?? '').trim(),
        req.uid,
        action,
      );
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Trust circle contact not found'));
      if (result.forbidden) {
        return next(httpError(403, 'FORBIDDEN', 'Only the invited trusted contact can respond'));
      }
      if (result.notPending) {
        return next(httpError(409, 'CONFLICT', 'Trust circle invitation is no longer pending'));
      }

      realtime?.emitToUsers?.([result.contact.ownerUid], 'trust_circle:updated', {
        contact: result.contact,
      });
      res.json({ ok: true, contact: result.contact });
    } catch (err) {
      next(err);
    }
  });

  router.delete('/contacts/:contactId', async (req, res, next) => {
    try {
      const contactId = String(req.params.contactId ?? '').trim();
      const result = await repos.trustCircle.revokeContact(contactId, req.uid);
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Trust circle contact not found'));
      if (result.forbidden) {
        return next(httpError(403, 'FORBIDDEN', 'Only owner or trusted contact can revoke'));
      }
      res.json({ ok: true, contactId });
    } catch (err) {
      next(err);
    }
  });

  router.get('/sos-feed', async (req, res, next) => {
    try {
      const grants = await repos.trustCircle.listActiveFeedForTrusted(req.uid);
      res.json({ grants });
    } catch (err) {
      next(err);
    }
  });

  router.get('/sos-feed/:sosId', async (req, res, next) => {
    try {
      const sosId = String(req.params.sosId ?? '').trim();
      const record = await repos.trustCircle.getGrantForSosAndTrusted(sosId, req.uid);
      if (
        !record ||
        record.grant.status !== 'active' ||
        record.grant.contactStatus !== 'active' ||
        new Date(record.grant.expiresAt).getTime() <= Date.now() ||
        record.sosEvent.status !== 'active'
      ) {
        return next(
          httpError(
            403,
            'TRUST_GRANT_EXPIRED',
            'Trust circle SOS access grant is missing, expired, or revoked',
          ),
        );
      }
      res.json({ grant: record.grant, sosEvent: record.sosEvent });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
