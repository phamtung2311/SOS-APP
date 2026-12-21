import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

const ALLOWED_STATUSES = new Set(['pending', 'accepted', 'rejected', 'cancelled']);

function canAccessInvitation(inv, uid, email) {
  const normEmail = email ? email.trim().toLowerCase() : null;
  return (
    inv.senderUid === uid ||
    inv.recipientUid === uid ||
    (normEmail && (inv.toEmail ?? '').toLowerCase() === normEmail)
  );
}

export function createInvitationsRouter({ repos, realtime }) {
  const router = Router();

  router.get('/', async (req, res, next) => {
    try {
      const list = await repos.invitations.listForUser(req.uid, req.email);
      res.json({ invitations: list });
    } catch (err) {
      next(err);
    }
  });

  router.post('/', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const id = String(body.id ?? crypto.randomUUID()).trim();
      const toEmail = body.toEmail ? String(body.toEmail).trim().toLowerCase() : null;
      const recipientUid = body.toUid ?? body.recipientUid ?? null;
      if (!toEmail && !recipientUid) {
        return next(httpError(400, 'BAD_REQUEST', 'toEmail or toUid is required'));
      }

      const invitation = await repos.invitations.create({
        id,
        senderUid: req.uid,
        fromEmail: body.fromEmail ?? req.email ?? null,
        fromName: body.fromName ?? 'Người dùng',
        fromPhotoUrl: body.fromPhotoUrl ?? null,
        recipientUid,
        toEmail,
        toPhotoUrl: body.toPhotoUrl ?? null,
        relation: body.relation ?? 'Người thân',
        avatarColor: typeof body.avatarColor === 'number' ? body.avatarColor : null,
        status: 'pending',
      });

      const targets = [req.uid];
      if (invitation.recipientUid) {
        targets.push(invitation.recipientUid);
      } else if (toEmail) {
        const peer = await repos.users.getByEmail(toEmail);
        if (peer?.uid) targets.push(peer.uid);
      }
      realtime?.emitToUsers(targets, 'invitation:updated', invitation);

      res.status(201).json({ invitation });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:id', async (req, res, next) => {
    try {
      const id = String(req.params.id ?? '').trim();
      const status = String(req.body?.status ?? '').trim().toLowerCase();
      if (!ALLOWED_STATUSES.has(status)) {
        return next(httpError(400, 'BAD_REQUEST', `Invalid invitation status: ${status}`));
      }
      const existing = await repos.invitations.getById(id);
      if (!existing) {
        return next(httpError(404, 'NOT_FOUND', 'Invitation not found'));
      }
      if (!canAccessInvitation(existing, req.uid, req.email)) {
        return next(httpError(403, 'FORBIDDEN', 'Not authorized to update this invitation'));
      }
      if ((status === 'accepted' || status === 'rejected') && existing.senderUid === req.uid) {
        return next(
          httpError(403, 'FORBIDDEN', 'Sender cannot accept or reject their own invitation'),
        );
      }
      if (status === 'cancelled' && existing.senderUid !== req.uid) {
        return next(
          httpError(403, 'FORBIDDEN', 'Only sender can cancel this invitation'),
        );
      }

      const updated = await repos.invitations.updateStatus(id, status, req.uid);
      const targets = [updated.senderUid];
      if (updated.recipientUid) targets.push(updated.recipientUid);
      realtime?.emitToUsers(targets, 'invitation:updated', updated);
      if (status === 'accepted' && updated.senderUid && updated.recipientUid) {
        realtime?.emitToUsers(targets, 'circle:member_updated', {
          senderUid: updated.senderUid,
          recipientUid: updated.recipientUid,
        });
      }

      res.json({ invitation: updated });
    } catch (err) {
      next(err);
    }
  });

  router.delete('/:id', async (req, res, next) => {
    try {
      const id = String(req.params.id ?? '').trim();
      const existing = await repos.invitations.getById(id);
      if (!existing) {
        return next(httpError(404, 'NOT_FOUND', 'Invitation not found'));
      }
      if (existing.senderUid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only sender can delete an invitation'));
      }
      await repos.invitations.delete(id);
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
