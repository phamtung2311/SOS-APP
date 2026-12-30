import crypto from 'node:crypto';
import { env } from '../config/env.js';
import { createFcmService } from './fcmService.js';
import { buildPublicGuestJourneyResponse } from './guestJourneyPayload.js';
import { isShareCodeExpired } from './journeySharePolicy.js';
import { buildSignedWatchdogEvidence } from './evidenceLedgerService.js';
import { createFamilyAlert } from './familyAlerts.js';

/**
 * Hybrid Server-Backed Dead Man's Switch Watchdog & Covert Duress Trigger Service.
 *
 * Strictly Zero-Knowledge: never inspects or decrypts `encryptedLocation`, `encryptedNote`,
 * or `recipientKeys` — forwards pre-encrypted ciphertext blobs straight into `sos_events`.
 */
export function createDeadManWatchdogService({
  repos,
  realtime = null,
  fcmService = createFcmService(),
  telemetry = null,
  enableTrustCircle = env.features.trustCircle,
} = {}) {
  async function triggerTimer({
    timer,
    triggerSource = 'dead_man_switch',
    overrideEncryptedLocation = undefined,
    overrideEncryptedNote = undefined,
    overrideEncryptedEvent = undefined,
    overrideRecipientKeys = undefined,
    overrideTrustCircleKeys = undefined,
    ipAddress = null,
    enforceExpired = false,
    now = undefined,
  }) {
    if (!timer || !repos?.deadManSwitches || !repos?.sosEvents) return null;

    const triggerResult = await repos.deadManSwitches.triggerAtomic(
      timer.id,
      async (claimed) => {
        const owner = (await repos.users?.getByUid?.(claimed.userId)) ?? null;
        const senderName = owner?.displayName || 'Thành viên';
        const senderEmail = owner?.email || null;

        const encryptedLocation =
          (typeof overrideEncryptedLocation === 'string' && overrideEncryptedLocation.trim()
            ? overrideEncryptedLocation.trim()
            : null) ??
          claimed.encryptedLocation ??
          'E2EE_LOCATION_UNAVAILABLE';

        const encryptedEvent =
          (typeof overrideEncryptedEvent === 'string' && overrideEncryptedEvent.trim()
            ? overrideEncryptedEvent.trim()
            : null) ??
          (typeof overrideEncryptedNote === 'string' && overrideEncryptedNote.trim()
            ? overrideEncryptedNote.trim()
            : null) ??
          claimed.encryptedNote ??
          encryptedLocation;

        const recipientKeys =
          overrideRecipientKeys && typeof overrideRecipientKeys === 'object'
            ? overrideRecipientKeys
            : claimed.recipientKeys && Object.keys(claimed.recipientKeys).length > 0
              ? claimed.recipientKeys
              : null;

        return {
          sosId: `sos_${triggerSource === 'duress_pin' ? 'duress' : 'dms'}_${crypto.randomUUID()}`,
          familyId: claimed.familyId ?? timer.familyId ?? null,
          senderUid: claimed.userId,
          senderName,
          senderEmail,
          status: 'active',
          triggerSource,
          encryptedEvent,
          encryptedLocation,
          nonce: `dms_trigger_${claimed.id}`,
          recipientKeys,
        };
      },
      { enforceExpired, now: now ?? new Date() },
    );

    if (!triggerResult) {
      // Already triggered (and linked), checked-in, or cancelled (idempotent guard)
      return null;
    }

    const { timer: claimed, sosEvent: event, reusedExistingSos } = triggerResult;
    const senderName = event.senderName || 'Thành viên';

    // Task 3.2: Tạo mắt xích seq=0 ký bởi Server Watchdog ECDSA P-256 (khi thiết bị offline / watchdog kích hoạt)
    let watchdogEvidence = null;
    if (typeof repos.evidenceLedger?.append === 'function') {
      try {
        const existingLatest = await repos.evidenceLedger.getLatestBySosId?.(event.sosId);
        if (!existingLatest) {
          const signed = buildSignedWatchdogEvidence({
            sosId: event.sosId,
            seq: 0,
            eventType: triggerSource === 'duress_pin' ? 'DURESS_ESCALATED' : 'DEAD_MAN_TRIGGERED',
            senderUid: claimed.userId,
            encryptedEvent: event.encryptedEvent,
            encryptedLocation: event.encryptedLocation,
            encryptedAudio: '',
            triggerSource,
          });
          watchdogEvidence = await repos.evidenceLedger.append(signed);
        }
      } catch (evErr) {
        console.warn(
          '[deadManWatchdog] Non-fatal watchdog evidence ledger append failure:',
          evErr?.message ?? evErr,
        );
      }
    }

    if (reusedExistingSos) {
      return { timer: claimed, sosEvent: event };
    }

    const members = (await repos.users?.listCircleMemberUids?.(claimed.userId)) ?? [];
    if (event.familyId && repos.families?.createAlert) {
      const realSenderName =
        typeof event.senderName === 'string' &&
        event.senderName.trim() &&
        event.senderName.trim() !== 'Thành viên'
          ? event.senderName.trim()
          : null;
      await createFamilyAlert({
        repos, realtime, fcmService,
        familyId: event.familyId,
        childUid: claimed.userId,
        type: 'dead_man_triggered',
        title: 'Cảnh báo khẩn cấp tự động',
        body: `${senderName} không xác nhận an toàn đúng hẹn.`,
        metadata: {
          sosId: event.sosId,
          timerId: claimed.id,
          triggerSource,
          senderUid: claimed.userId,
          ...(realSenderName ? { senderName: realSenderName } : {}),
        },
        dedupeKey: `dms:${claimed.id}`,
        recipientUids: members,
      }).catch(() => null);
    }
    realtime?.emitToUsers?.([claimed.userId, ...members], 'sos:updated', event);

    // R4.5 Trust Circle: chỉ cấp grant ngoài gia đình khi tính năng đang bật.
    // Khi tính năng tắt (mặc định), KHÔNG dùng trustCircleKeys đã lưu từ timer cũ để cấp grant mới.
    if (enableTrustCircle && typeof repos.trustCircle?.issueGrantsForSos === 'function') {
      const trustCircleKeys =
        overrideTrustCircleKeys &&
        typeof overrideTrustCircleKeys === 'object' &&
        !Array.isArray(overrideTrustCircleKeys)
          ? overrideTrustCircleKeys
          : claimed.trustCircleKeys ?? {};
      try {
        const grants = await repos.trustCircle.issueGrantsForSos({
          sosId: event.sosId,
          ownerUid: claimed.userId,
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
        console.warn('[deadManWatchdog] Non-fatal trust circle grant failure:', tcErr?.message ?? tcErr);
      }
    }
    telemetry?.emitSosAlert?.(event, {
      evidenceCount: watchdogEvidence ? 1 : 0,
      evidenceChainStatus: watchdogEvidence ? 'signed' : 'unsigned',
    });

    await telemetry?.recordEvent?.({
      uid: claimed.userId,
      eventType: triggerSource === 'duress_pin' ? 'DURESS_SOS' : 'DEAD_MAN_TRIGGERED',
      severity: 'CRITICAL',
      ipAddress,
      metadata: {
        sosId: event.sosId,
        timerId: claimed.id,
        triggerSource,
        durationSec: claimed.durationSec,
      },
    });

    // Notify any active guest tracking session
    if (realtime?.emitJourneyGuestUpdate && repos.journeys?.listActiveSharedByUserId) {
      try {
        const activeShared = await repos.journeys.listActiveSharedByUserId(claimed.userId);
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

    // Dispatch Zero-Knowledge FCM push to family circle (excluding sender)
    try {
      const targetMemberUids = (Array.isArray(members) ? members : []).filter(
        (uid) => uid && uid !== claimed.userId,
      );
      const tokenRows = targetMemberUids.length
        ? await repos.users?.getFcmTokensByUids?.(targetMemberUids)
        : [];
      const targetTokens = (Array.isArray(tokenRows) ? tokenRows : [])
        .filter((row) => (typeof row === 'string' ? true : Boolean(row && row.uid !== claimed.userId)))
        .map((row) => (typeof row === 'string' ? row : row.fcmToken ?? row.fcm_token))
        .filter((t) => typeof t === 'string' && t.trim().length > 0);

      await fcmService?.sendSosNotification?.({
        tokens: targetTokens,
        event,
        senderUid: claimed.userId,
      });
    } catch (fcmErr) {
      console.warn('[deadManWatchdog] Non-fatal FCM failure:', fcmErr?.message ?? fcmErr);
    }

    return { timer: claimed, sosEvent: event };
  }

  async function processExpiredTimers({ now = new Date(), limit = 100 } = {}) {
    if (!repos?.deadManSwitches?.listExpiredArmed) return [];
    const expired = await repos.deadManSwitches.listExpiredArmed({ now, limit });
    const orphans =
      typeof repos.deadManSwitches.listOrphanedTriggered === 'function'
        ? await repos.deadManSwitches.listOrphanedTriggered({ limit })
        : [];

    const seenIds = new Set();
    const candidates = [];
    for (const timer of [...expired, ...orphans]) {
      if (!timer || !timer.id || seenIds.has(timer.id)) continue;
      seenIds.add(timer.id);
      candidates.push(timer);
    }

    const triggered = [];
    for (const timer of candidates) {
      const result = await triggerTimer({
        timer,
        triggerSource: 'dead_man_switch',
        enforceExpired: true,
        now,
      });
      if (result) {
        triggered.push(result);
      }
    }
    return triggered;
  }

  function startWatchdog({ intervalMs = 15000, runImmediately = true } = {}) {
    let running = false;
    let stopped = false;
    let handle = null;

    const runSweep = async () => {
      if (stopped || running) return [];
      running = true;
      try {
        return await processExpiredTimers();
      } catch (err) {
        console.warn('[deadManWatchdog] Sweep failed:', err?.message ?? err);
        return [];
      } finally {
        running = false;
      }
    };

    const scheduleInterval = () => {
      if (stopped || handle) return;
      handle = setInterval(() => {
        void runSweep();
      }, intervalMs);
      if (typeof handle.unref === 'function') {
        handle.unref();
      }
    };

    const readyPromise = runImmediately
      ? runSweep().finally(() => {
          if (!stopped) scheduleInterval();
        })
      : (() => {
          scheduleInterval();
          return Promise.resolve([]);
        })();

    return {
      readyPromise,
      stop() {
        stopped = true;
        if (handle) {
          clearInterval(handle);
          handle = null;
        }
      },
    };
  }

  return {
    triggerTimer,
    processExpiredTimers,
    startWatchdog,
  };
}
