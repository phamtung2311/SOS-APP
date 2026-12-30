import crypto from 'node:crypto';
import { Router } from 'express';
import { env } from '../config/env.js';
import { httpError } from '../middleware/errorHandler.js';
import { createSosAbuseGuard, createSosRateLimit } from '../middleware/rateLimit.js';
import { buildPublicGuestJourneyResponse } from '../services/guestJourneyPayload.js';
import { isShareCodeExpired } from '../services/journeySharePolicy.js';
import { createFcmService } from '../services/fcmService.js';
import { createFamilyAlert } from '../services/familyAlerts.js';
import {
  EVIDENCE_EVENT_TYPES,
  GENESIS_PREV_HASH,
  computeEntryHash,
  findForbiddenEvidenceKey,
  isValidHex64,
  normalizeCapturedAtIso,
  parseAndValidateP256Spki,
  verifyEcdsaP256P1363,
  verifyEvidenceChain,
} from '../services/evidenceLedgerService.js';

const VALID_TRIGGER_SOURCES = new Set([
  'manual',
  'duress_pin',
  'dead_man_switch',
  'widget',
  'quick_tile',
  'wearable',
  'bluetooth_button',
  'fall_detection',
  'crash_detection',
]);

function normalizeTriggerSource(raw, fallback = 'manual') {
  if (raw === undefined || raw === null || raw === '') return fallback;
  const val = String(raw).trim().toLowerCase();
  if (!VALID_TRIGGER_SOURCES.has(val)) return null;
  return val;
}

export function createSosEventsRouter({
  repos,
  realtime,
  fcmService = createFcmService(),
  telemetry = null,
  enableRateLimit = true,
  enableTrustCircle = env.features.trustCircle,
  sosRateLimitOptions,
} = {}) {
  const router = Router();
  const sosLimiter = createSosRateLimit({ ...sosRateLimitOptions, telemetry });
  const sosAbuseGuard = createSosAbuseGuard({ telemetry });
  const postMiddlewares = enableRateLimit
    ? [sosLimiter, sosAbuseGuard]
    : [sosAbuseGuard];

  async function validateEvidenceCandidate({ sosId, rawEvidence, actorUid, ipAddress }) {
    const body = rawEvidence && typeof rawEvidence === 'object' ? rawEvidence : null;
    if (!body) {
      throw httpError(400, 'BAD_REQUEST', 'Evidence payload is required');
    }

    const forbiddenKey = findForbiddenEvidenceKey(body);
    if (forbiddenKey) {
      throw httpError(
        400,
        'ZERO_KNOWLEDGE_VIOLATION',
        `Plaintext/sensitive key "${forbiddenKey}" is forbidden in SOS evidence ledger`,
      );
    }

    const eventType = String(body.eventType ?? '').trim().toUpperCase();
    if (!EVIDENCE_EVENT_TYPES.has(eventType)) {
      throw httpError(400, 'BAD_REQUEST', `Unsupported evidence eventType: ${eventType}`);
    }

    const seq = Number(body.seq);
    if (!Number.isInteger(seq) || seq < 0) {
      throw httpError(400, 'BAD_REQUEST', 'seq must be a non-negative integer');
    }

    const deviceId = String(body.deviceId ?? '').trim();
    if (!deviceId || deviceId.length > 256) {
      throw httpError(400, 'BAD_REQUEST', 'deviceId is required');
    }

    const capturedAtRaw = typeof body.capturedAt === 'string' ? body.capturedAt.trim() : '';
    const capturedAtIso = normalizeCapturedAtIso(capturedAtRaw);
    if (!capturedAtIso || capturedAtRaw !== capturedAtIso) {
      throw httpError(
        400,
        'BAD_REQUEST',
        'capturedAt must be a canonical UTC ISO-8601 string (e.g. 2026-12-17T03:45:00.000Z)',
      );
    }

    const payloadHash = String(body.payloadHash ?? '').trim().toLowerCase();
    const prevHash = String(body.prevHash ?? '').trim().toLowerCase();
    const entryHash = String(body.entryHash ?? '').trim().toLowerCase();
    const signature = typeof body.signature === 'string' ? body.signature.trim() : '';

    if (!isValidHex64(payloadHash) || !isValidHex64(prevHash) || !isValidHex64(entryHash)) {
      throw httpError(
        400,
        'BAD_REQUEST',
        'payloadHash, prevHash, and entryHash must be 64-character lowercase SHA-256 hex strings',
      );
    }
    if (!signature) {
      throw httpError(400, 'BAD_REQUEST', 'signature is required');
    }

    const latest = await repos.evidenceLedger.getLatestBySosId(sosId);
    const expectedSeq = latest ? latest.seq + 1 : 0;
    const expectedPrevHash = latest ? latest.entryHash : GENESIS_PREV_HASH;

    if (seq !== expectedSeq || prevHash !== expectedPrevHash) {
      await telemetry?.recordEvent?.({
        uid: actorUid,
        deviceId,
        eventType: 'EVIDENCE_TAMPER_ATTEMPT',
        severity: 'HIGH',
        ipAddress,
        metadata: {
          sosId,
          reason: seq !== expectedSeq ? 'SEQ_MISMATCH' : 'PREV_HASH_MISMATCH',
          expectedSeq,
          receivedSeq: seq,
        },
      });
      throw httpError(
        409,
        'EVIDENCE_CHAIN_CONFLICT',
        `Evidence chain conflict: expected seq=${expectedSeq} and matching prevHash`,
      );
    }

    const recomputedHash = computeEntryHash({
      sosId,
      seq,
      eventType,
      senderUid: actorUid,
      deviceId,
      capturedAt: capturedAtIso,
      payloadHash,
      prevHash,
    });
    if (recomputedHash !== entryHash) {
      await telemetry?.recordEvent?.({
        uid: actorUid,
        deviceId,
        eventType: 'EVIDENCE_TAMPER_ATTEMPT',
        severity: 'HIGH',
        ipAddress,
        metadata: {
          sosId,
          seq,
          reason: 'ENTRY_HASH_MISMATCH',
        },
      });
      throw httpError(
        400,
        'INVALID_EVIDENCE_SIGNATURE',
        'entryHash does not match canonical SHA-256 hash formula',
      );
    }

    const registeredDevice =
      typeof repos.devices?.getById === 'function'
        ? await repos.devices.getById(deviceId)
        : null;
    const rawSpki =
      (typeof body.signingPublicKeySpki === 'string' && body.signingPublicKeySpki.trim()
        ? body.signingPublicKeySpki.trim()
        : null) ?? registeredDevice?.signingPublicKeySpki ?? null;

    const parsedSpki = parseAndValidateP256Spki(rawSpki);
    if (!parsedSpki.valid) {
      await telemetry?.recordEvent?.({
        uid: actorUid,
        deviceId,
        eventType: 'EVIDENCE_TAMPER_ATTEMPT',
        severity: 'HIGH',
        ipAddress,
        metadata: {
          sosId,
          seq,
          reason: 'INVALID_SPKI_PUBLIC_KEY',
        },
      });
      throw httpError(
        400,
        'INVALID_EVIDENCE_SIGNATURE',
        parsedSpki.error || 'Valid ECDSA P-256 signingPublicKeySpki is required',
      );
    }

    if (
      typeof body.signingKeyFingerprint === 'string' &&
      body.signingKeyFingerprint.trim() &&
      body.signingKeyFingerprint.trim().toLowerCase() !== parsedSpki.fingerprint
    ) {
      await telemetry?.recordEvent?.({
        uid: actorUid,
        deviceId,
        eventType: 'EVIDENCE_TAMPER_ATTEMPT',
        severity: 'HIGH',
        ipAddress,
        metadata: {
          sosId,
          seq,
          reason: 'KEY_FINGERPRINT_MISMATCH',
        },
      });
      throw httpError(
        400,
        'INVALID_EVIDENCE_SIGNATURE',
        'signingKeyFingerprint does not match signingPublicKeySpki',
      );
    }

    const sigOk = verifyEcdsaP256P1363({
      entryHash,
      signatureBase64: signature,
      spkiBase64: parsedSpki.spkiBase64,
    });
    if (!sigOk) {
      await telemetry?.recordEvent?.({
        uid: actorUid,
        deviceId,
        eventType: 'EVIDENCE_TAMPER_ATTEMPT',
        severity: 'HIGH',
        ipAddress,
        metadata: {
          sosId,
          seq,
          reason: 'ECDSA_P256_SIGNATURE_INVALID',
        },
      });
      throw httpError(
        400,
        'INVALID_EVIDENCE_SIGNATURE',
        'ECDSA P-256 IEEE P1363 signature verification failed',
      );
    }

    return {
      id: `ev_${crypto.randomUUID()}`,
      sosId,
      seq,
      eventType,
      senderUid: actorUid,
      deviceId,
      capturedAt: capturedAtIso,
      payloadHash,
      prevHash,
      entryHash,
      signature,
      signerType: 'device_keystore',
      signingPublicKeySpki: parsedSpki.spkiBase64,
      signingKeyFingerprint: parsedSpki.fingerprint,
    };
  }

  async function validateAndAppendEvidence({ sosEvent, rawEvidence, actorUid, ipAddress }) {
    const validated = await validateEvidenceCandidate({
      sosId: sosEvent.sosId,
      rawEvidence,
      actorUid,
      ipAddress,
    });
    return repos.evidenceLedger.append(validated);
  }

  router.get('/', async (req, res, next) => {
    try {
      const events = await repos.sosEvents.listAccessible(req.uid);
      res.json({ events });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:sosId', async (req, res, next) => {
    try {
      const event = await repos.sosEvents.getById(req.params.sosId);
      if (!event) return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      const allowed = await repos.users.isCircleMember(event.senderUid, req.uid);
      if (!allowed) return next(httpError(403, 'FORBIDDEN', 'Not in the SOS family'));
      if (req.uid !== event.senderUid) {
        await repos.locationAccessLogs?.recordAccess?.({
          familyId: event.familyId ?? null,
          viewerUid: req.uid,
          subjectUid: event.senderUid,
          accessType: 'sos_view',
        }).catch(() => null);
      }
      const responders = (await repos.sosEvents.listResponders?.(event.sosId)) ?? [];
      res.json({ event: { ...event, responders }, responders });
    } catch (err) {
      next(err);
    }
  });

  router.post('/', ...postMiddlewares, async (req, res, next) => {
    try {
      const body = req.body ?? {};
      if (!body.encryptedEvent || !body.encryptedLocation) {
        return next(
          httpError(400, 'BAD_REQUEST', 'encryptedEvent and encryptedLocation are required'),
        );
      }
      const sosId = String(body.sosId ?? crypto.randomUUID()).trim();
      const existing = await repos.sosEvents.getById(sosId);
      if (existing) {
        return next(httpError(409, 'CONFLICT', 'SOS event with this sosId already exists'));
      }
      const triggerSource = normalizeTriggerSource(body.triggerSource, 'manual');
      if (!triggerSource) {
        return next(
          httpError(
            400,
            'BAD_REQUEST',
            `triggerSource must be one of: ${[...VALID_TRIGGER_SOURCES].join(', ')}`,
          ),
        );
      }

      let validatedInitialEvidence = null;
      if (body.initialEvidence && typeof body.initialEvidence === 'object') {
        validatedInitialEvidence = await validateEvidenceCandidate({
          sosId,
          rawEvidence: body.initialEvidence,
          actorUid: req.uid,
          ipAddress: req.ip ?? null,
        });
      }

      const familyId = await repos.families?.resolveFamilyId?.(
        req.uid, body.familyId ? String(body.familyId).trim() : null,
      );
      if (repos.families && !familyId) {
        return next(httpError(409, 'FAMILY_REQUIRED',
          'Create or join a family before sending SOS'));
      }
      const event = await repos.sosEvents.create({
        sosId,
        familyId,
        senderUid: req.uid,
        senderName: String(body.senderName ?? 'Thành viên'),
        senderEmail: body.senderEmail ?? req.email ?? null,
        status: 'active',
        triggerSource,
        encryptedEvent: String(body.encryptedEvent),
        encryptedLocation: String(body.encryptedLocation),
        encryptedAudio:
          typeof body.encryptedAudio === 'string' && body.encryptedAudio.trim()
            ? body.encryptedAudio.trim()
            : null,
        audioDurationSec:
          Number.isFinite(Number(body.audioDurationSec)) && Number(body.audioDurationSec) > 0
            ? Math.min(60, Math.round(Number(body.audioDurationSec)))
            : null,
        audioMimeType:
          typeof body.audioMimeType === 'string' && body.audioMimeType.trim()
            ? body.audioMimeType.trim().slice(0, 64)
            : null,
        nonce: body.nonce ?? null,
        sessionKeyId: body.sessionKeyId ?? null,
        recipientKeys: body.recipientKeys && typeof body.recipientKeys === 'object'
          ? body.recipientKeys
          : null,
      });

      let initialEvidenceEntry = null;
      if (validatedInitialEvidence) {
        initialEvidenceEntry = await repos.evidenceLedger.append(validatedInitialEvidence);
      }

      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'sos:updated', event);

      // R4.5 Trust Circle: chỉ phát hành grant ngoài gia đình khi tính năng được bật.
      // Khi tính năng tắt (mặc định), bỏ qua hoàn toàn trustCircleKeys từ client cũ.
      if (enableTrustCircle && typeof repos.trustCircle?.issueGrantsForSos === 'function') {
        const trustCircleKeys =
          body.trustCircleKeys &&
          typeof body.trustCircleKeys === 'object' &&
          !Array.isArray(body.trustCircleKeys)
            ? body.trustCircleKeys
            : {};
        try {
          const grants = await repos.trustCircle.issueGrantsForSos({
            sosId: event.sosId,
            ownerUid: req.uid,
            trustCircleKeys,
          });
          for (const grant of grants) {
            realtime?.emitToUsers?.([grant.trustedUid], 'trust_circle:sos', {
              grant,
              sosEvent: {
                sosId: event.sosId,
                senderUid: event.senderUid,
                senderName: event.senderName,
                status: event.status,
                triggerSource: event.triggerSource,
                encryptedEvent: event.encryptedEvent,
                encryptedLocation: event.encryptedLocation,
                createdAt: event.createdAt,
              },
            });
          }
        } catch (tcErr) {
          console.warn('[sosEvents] Non-fatal trust circle grant failure:', tcErr?.message ?? tcErr);
        }
      }
      // Cảnh báo SOS vào trung tâm cảnh báo gia đình (family_alerts).
      if (familyId && repos.families?.createAlert) {
        const realSenderName =
          typeof event.senderName === 'string' &&
          event.senderName.trim() &&
          event.senderName.trim() !== 'Thành viên'
            ? event.senderName.trim()
            : null;
        await createFamilyAlert({
          repos, realtime, fcmService,
          familyId,
          childUid: req.uid,
          type: 'sos_emergency',
          title: 'SOS khẩn cấp',
          body: `${event.senderName ?? 'Thành viên'} vừa phát SOS khẩn cấp.`,
          metadata: {
            sosId: event.sosId,
            triggerSource: event.triggerSource,
            senderUid: req.uid,
            ...(realSenderName ? { senderName: realSenderName } : {}),
          },
          recipientUids: members,
          // Push SOS chuyên dụng gửi riêng bên dưới, tránh 2 push trùng.
          skipFcm: true,
        }).catch(() => null);
      }
      telemetry?.emitSosAlert?.(event, {
        evidenceCount: initialEvidenceEntry ? 1 : 0,
        evidenceChainStatus: initialEvidenceEntry ? 'signed' : 'unsigned',
      });

      if (event.triggerSource === 'duress_pin') {
        await telemetry?.recordEvent?.({
          uid: req.uid,
          eventType: 'DURESS_SOS',
          severity: 'CRITICAL',
          ipAddress: req.ip ?? null,
          metadata: {
            sosId: event.sosId,
            source: 'sos_events_post',
            triggerSource: 'duress_pin',
          },
        });
      }

      // Notify any guest watching an active shared journey of this user
      if (realtime?.emitJourneyGuestUpdate && repos.journeys?.listActiveSharedByUserId) {
        try {
          const activeShared = await repos.journeys.listActiveSharedByUserId(req.uid);
          for (const j of activeShared) {
            if (!j.shareCodeHash) continue;
            const guestView = await repos.journeys.getPublicGuestViewByCodeHash?.(j.shareCodeHash);
            if (!guestView) continue;
            const guestPayload = buildPublicGuestJourneyResponse(guestView);
            if (guestPayload && guestPayload.status === 'active' &&
                guestPayload.journeyId === j.journeyId) {
              await realtime.emitJourneyGuestUpdate(j.journeyId, guestPayload,
                { expectedShareCodeHash: j.shareCodeHash });
            }
          }
        } catch {
          // Non-fatal guest broadcast
        }
      }

      try {
        const targetMemberUids = (Array.isArray(members) ? members : []).filter(
          (uid) => uid && uid !== req.uid,
        );
        const tokenRows = targetMemberUids.length
          ? await repos.users?.getFcmTokensByUids?.(targetMemberUids)
          : [];
        const targetTokens = (Array.isArray(tokenRows) ? tokenRows : [])
          .filter((row) => {
            if (typeof row === 'string') return true;
            return Boolean(row && row.uid !== req.uid);
          })
          .map((row) => (typeof row === 'string' ? row : row.fcmToken ?? row.fcm_token))
          .filter((t) => typeof t === 'string' && t.trim().length > 0);

        await fcmService?.sendSosNotification?.({
          tokens: targetTokens,
          event,
          senderUid: req.uid,
        });
      } catch (fcmErr) {
        console.warn(
          '[sosEvents] Non-fatal FCM dispatch failure:',
          fcmErr?.message ?? fcmErr,
        );
      }

      res.status(201).json({
        event,
        ...(initialEvidenceEntry ? { initialEvidence: initialEvidenceEntry } : {}),
      });
    } catch (err) {
      if (err?.code === '23505') {
        await telemetry?.recordEvent?.({
          uid: req.uid ?? null,
          eventType: 'REPLAY_BLOCKED',
          severity: 'HIGH',
          ipAddress: req.ip ?? null,
          metadata: {
            source: 'postgres_unique_nonce',
            sosId: req.body?.sosId ?? null,
          },
        });
        return next(
          httpError(
            409,
            'DUPLICATE_SOS_NONCE',
            'Duplicate SOS ID or nonce detected (potential replay attack).',
          ),
        );
      }
      next(err);
    }
  });

  // "Tôi đang tới": thành viên cùng gia đình của SOS xác nhận đang tới hỗ trợ.
  router.post('/:sosId/ack', async (req, res, next) => {
    try {
      const existing = await repos.sosEvents.getById(req.params.sosId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      if (existing.senderUid === req.uid) {
        return next(httpError(400, 'BAD_REQUEST', 'SOS sender cannot ack their own SOS'));
      }
      const ackMember = existing.familyId
        ? await repos.families.getMember(existing.familyId, req.uid)
        : null;
      const allowed = ackMember
        ?? (await repos.users.isCircleMember(existing.senderUid, req.uid));
      if (!allowed) return next(httpError(403, 'FORBIDDEN', 'Not in the SOS family'));
      if (existing.status !== 'active') {
        return next(httpError(409, 'SOS_NOT_ACTIVE', 'SOS is no longer active'));
      }
      const profile = await repos.users.getByUid(req.uid).catch(() => null);
      const responder = await repos.sosEvents.ackResponder(existing.sosId, {
        familyId: existing.familyId,
        responderUid: req.uid,
        responderName: String(req.body?.responderName ?? profile?.displayName ?? req.user?.name ?? 'Thành viên'),
      });
      const responders = await repos.sosEvents.listResponders(existing.sosId);
      const members = await repos.users.listCircleMemberUids(existing.senderUid);
      realtime?.emitToUsers([existing.senderUid, req.uid, ...members], 'sos:ack', {
        sosId: existing.sosId,
        responder,
        responders,
      });
      try {
        const tokenRows = await repos.users?.getFcmTokensByUids?.([existing.senderUid]);
        const tokens = (Array.isArray(tokenRows) ? tokenRows : [])
          .map((row) => (typeof row === 'string' ? row : row.fcmToken ?? row.fcm_token))
          .filter((t) => typeof t === 'string' && t.trim().length > 0);
        await fcmService?.sendFamilyAlertNotification?.({
          tokens,
          title: 'Có người đang tới hỗ trợ',
          body: `${responder.responderName ?? 'Thành viên'} đang tới chỗ bạn`,
          data: { type: 'sos_ack', sosId: existing.sosId },
        });
      } catch { /* FCM không bắt buộc */ }
      res.status(201).json({ responder, responders });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:sosId/audio', sosAbuseGuard, async (req, res, next) => {
    try {
      const existing = await repos.sosEvents.getById(req.params.sosId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      if (existing.senderUid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only SOS sender can attach audio'));
      }
      const encryptedAudio =
        typeof req.body?.encryptedAudio === 'string'
          ? req.body.encryptedAudio.trim()
          : '';
      if (!encryptedAudio) {
        return next(httpError(400, 'BAD_REQUEST', 'encryptedAudio is required'));
      }
      const rawDuration = Number(req.body?.audioDurationSec);
      const audioDurationSec =
        Number.isFinite(rawDuration) && rawDuration > 0
          ? Math.min(60, Math.round(rawDuration))
          : 15;
      const audioMimeType =
        typeof req.body?.audioMimeType === 'string' && req.body.audioMimeType.trim()
          ? req.body.audioMimeType.trim().slice(0, 64)
          : 'audio/mp4';

      const updated = await repos.sosEvents.updateAudio(existing.sosId, {
        encryptedAudio,
        audioDurationSec,
        audioMimeType,
      });
      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'sos:updated', updated);
      telemetry?.emitSosAlert?.(updated);
      res.json({ event: updated });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:sosId', async (req, res, next) => {
    try {
      const existing = await repos.sosEvents.getById(req.params.sosId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      if (existing.senderUid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only SOS sender can update status'));
      }
      const status = String(req.body?.status ?? '').trim().toLowerCase();
      if (!['active', 'resolved', 'cancelled'].includes(status)) {
        return next(httpError(400, 'BAD_REQUEST', 'Invalid SOS status'));
      }
      const triggerSource =
        req.body?.triggerSource !== undefined
          ? normalizeTriggerSource(req.body.triggerSource, null)
          : null;
      if (req.body?.triggerSource !== undefined && !triggerSource) {
        return next(
          httpError(
            400,
            'BAD_REQUEST',
            `triggerSource must be one of: ${[...VALID_TRIGGER_SOURCES].join(', ')}`,
          ),
        );
      }

      const updated = await repos.sosEvents.updateStatus(existing.sosId, status, {
        triggerSource,
      });
      if (
        (status === 'resolved' || status === 'cancelled') &&
        typeof repos.trustCircle?.revokeGrantsForSos === 'function'
      ) {
        await repos.trustCircle.revokeGrantsForSos(existing.sosId).catch(() => null);
      }
      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'sos:updated', updated);
      telemetry?.emitSosAlert?.(updated);

      if (status === 'resolved' && existing.familyId && repos.families) {
        const sender = await repos.users.getByUid(req.uid).catch(() => null);
        const senderName = sender?.displayName || 'Thành viên';
        await createFamilyAlert({
          repos,
          realtime,
          fcmService,
          familyId: existing.familyId,
          childUid: req.uid,
          type: 'sos_resolved',
          title: `${senderName} đã báo an toàn`,
          body: 'Tín hiệu khẩn cấp SOS đã được xác nhận kết thúc an toàn.',
          metadata: { sosId: updated.sosId },
          recipientUids: members,
        }).catch(() => null);
      }

      if (triggerSource === 'duress_pin') {
        await telemetry?.recordEvent?.({
          uid: req.uid,
          eventType: 'DURESS_SOS',
          severity: 'CRITICAL',
          ipAddress: req.ip ?? null,
          metadata: {
            sosId: updated.sosId,
            source: 'sos_events_patch',
            triggerSource: 'duress_pin',
          },
        });
      }

      if (realtime?.emitJourneyGuestUpdate && repos.journeys?.listActiveSharedByUserId) {
        try {
          const activeShared = await repos.journeys.listActiveSharedByUserId(req.uid);
          for (const j of activeShared) {
            if (!j.shareCodeHash) continue;
            const guestView = await repos.journeys.getPublicGuestViewByCodeHash?.(j.shareCodeHash);
            if (!guestView) continue;
            const guestPayload = buildPublicGuestJourneyResponse(guestView);
            if (guestPayload && guestPayload.status === 'active' &&
                guestPayload.journeyId === j.journeyId) {
              await realtime.emitJourneyGuestUpdate(j.journeyId, guestPayload,
                { expectedShareCodeHash: j.shareCodeHash });
            }
          }
        } catch {
          // Non-fatal guest broadcast
        }
      }
      res.json({ event: updated });
    } catch (err) {
      next(err);
    }
  });

  // ---------------------------------------------------------------------------
  // Task 3.2: Append-Only Hash-Chained & Signed SOS Evidence Ledger (Zero-Knowledge)
  // ---------------------------------------------------------------------------

  router.post('/:sosId/evidence', async (req, res, next) => {
    try {
      const existing = await repos.sosEvents.getById(req.params.sosId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      if (existing.senderUid !== req.uid) {
        return next(
          httpError(403, 'FORBIDDEN', 'Only SOS sender can append evidence entries'),
        );
      }

      const entry = await validateAndAppendEvidence({
        sosEvent: existing,
        rawEvidence: req.body,
        actorUid: req.uid,
        ipAddress: req.ip ?? null,
      });

      const evidenceCount = entry.seq + 1;
      telemetry?.emitSosAlert?.(existing, {
        evidenceCount,
        evidenceChainStatus: 'signed',
      });

      res.status(201).json({ entry, evidenceCount });
    } catch (err) {
      if (err?.code === '23505') {
        return next(
          httpError(409, 'EVIDENCE_CHAIN_CONFLICT', 'Evidence sequence number already exists'),
        );
      }
      next(err);
    }
  });

  router.get('/:sosId/evidence', async (req, res, next) => {
    try {
      const existing = await repos.sosEvents.getById(req.params.sosId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      const allowed = await repos.users.isCircleMember(existing.senderUid, req.uid);
      if (!allowed) {
        return next(httpError(403, 'FORBIDDEN', 'Not in the SOS family'));
      }
      const entries = await repos.evidenceLedger.listBySosId(existing.sosId);
      const verification = verifyEvidenceChain(entries);
      res.json({
        sosId: existing.sosId,
        entries,
        verification,
      });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
