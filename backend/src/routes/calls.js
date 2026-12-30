import crypto from 'node:crypto';
import { Router } from 'express';
import { notifyRecipients } from '../services/fcmService.js';
import { httpError } from '../middleware/errorHandler.js';

const IMMUTABLE_CALL_FIELDS = ['callerUid', 'receiverUid', 'callId', 'createdAt'];
const ALLOWED_CALL_STATUSES = new Set(['ringing', 'connected', 'ended', 'rejected', 'busy']);

export function createCallsRouter({ repos, realtime, fcmService }) {
  const router = Router();

  router.get('/incoming', async (req, res, next) => {
    try {
      const calls = await repos.calls.listIncoming(req.uid);
      res.json({ calls });
    } catch (err) {
      next(err);
    }
  });

  router.get('/outgoing', async (req, res, next) => {
    try {
      const calls = await repos.calls.listOutgoing(req.uid);
      res.json({ calls });
    } catch (err) {
      next(err);
    }
  });

  router.post('/', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const receiverUid = String(body.receiverUid ?? '').trim();
      if (!receiverUid || receiverUid === req.uid) {
        return next(httpError(400, 'BAD_REQUEST', 'Valid receiverUid is required'));
      }
      const familyId = await repos.families.resolveSharedFamilyId(
        req.uid, receiverUid, body.familyId ? String(body.familyId).trim() : null,
      );
      if (!familyId) {
        return next(httpError(403, 'NOT_SAME_FAMILY',
          'Calls are only allowed between members of the same family'));
      }
      const call = await repos.calls.create({
        callId: String(body.callId ?? crypto.randomUUID()).trim(),
        familyId,
        callerUid: req.uid,
        callerName: String(body.callerName ?? 'Người gọi'),
        callerPhotoUrl: body.callerPhotoUrl ?? null,
        receiverUid,
        receiverName: String(body.receiverName ?? 'Người nhận'),
        receiverPhotoUrl: body.receiverPhotoUrl ?? null,
        status: 'ringing',
        type: body.type === 'video' ? 'video' : 'voice',
        isEncrypted: body.isEncrypted !== false,
      });

      realtime?.emitToRoom(`call:${call.callId}`, 'call:updated', call);
      realtime?.emitToUsers([call.callerUid, call.receiverUid], 'call:updated', call);
      void notifyRecipients(repos.users, [call.receiverUid], req.uid,
        fcmService?.sendCallNotification, { callId: call.callId });
      res.status(201).json({ call });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:callId', async (req, res, next) => {
    try {
      const call = await repos.calls.getById(req.params.callId);
      if (!call) return next(httpError(404, 'NOT_FOUND', 'Call not found'));
      if (call.callerUid !== req.uid && call.receiverUid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Not a participant of this call'));
      }
      res.json({ call });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:callId', async (req, res, next) => {
    try {
      const existing = await repos.calls.getById(req.params.callId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'Call not found'));
      if (existing.callerUid !== req.uid && existing.receiverUid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Not a participant of this call'));
      }
      const body = req.body ?? {};
      for (const field of IMMUTABLE_CALL_FIELDS) {
        if (field in body && body[field] !== existing[field]) {
          return next(httpError(403, 'IMMUTABLE_FIELD', `Field ${field} is immutable`));
        }
      }
      if (body.status !== undefined && !ALLOWED_CALL_STATUSES.has(String(body.status))) {
        return next(httpError(400, 'BAD_REQUEST', 'Invalid call status'));
      }

      const updated = await repos.calls.update(existing.callId, {
        status: body.status,
        sdpOffer: body.sdpOffer,
        sdpAnswer: body.sdpAnswer,
        appendCallerCandidate: body.appendCallerCandidate,
        appendReceiverCandidate: body.appendReceiverCandidate,
      });

      realtime?.emitToRoom(`call:${updated.callId}`, 'call:updated', updated);
      realtime?.emitToUsers([updated.callerUid, updated.receiverUid], 'call:updated', updated);
      res.json({ call: updated });
    } catch (err) {
      next(err);
    }
  });

  router.delete('/:callId', async (req, res, next) => {
    try {
      const existing = await repos.calls.getById(req.params.callId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'Call not found'));
      if (existing.callerUid !== req.uid && existing.receiverUid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Not a participant of this call'));
      }
      await repos.calls.delete(existing.callId);
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
