import crypto from 'node:crypto';
import { createFcmService } from './fcmService.js';
import { buildPublicGuestJourneyResponse } from './guestJourneyPayload.js';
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
} = {}) {
  async function triggerTimer({
    timer,
    triggerSource = 'dead_man_switch',
    overrideEncryptedLocation = undefined,
    overrideEncryptedNote = undefined,
    overrideEncryptedEvent = undefined,
    overrideRecipientKeys = undefined,
    ipAddress = null,
  }) {
    if (!timer || !repos?.deadManSwitches || !repos?.sosEvents) return null;

    const sosId = `sos_${triggerSource === 'duress_pin' ? 'duress' : 'dms'}_${crypto.randomUUID()}`;
    const claimed = await repos.deadManSwitches.claimAndTrigger(timer.id, sosId);
    if (!claimed) {
      // Already triggered, checked-in, or cancelled (idempotent guard)
      return null;
    }

    const owner = (await repos.users?.getByUid?.(timer.userId)) ?? null;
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

    const event = await repos.sosEvents.create({
      sosId,
      familyId: claimed.familyId ?? timer.familyId ?? null,
      senderUid: timer.userId,
      senderName,
      senderEmail,
      status: 'active',
      triggerSource,
      encryptedEvent,
      encryptedLocation,
      nonce: `dms_${timer.id}_${crypto.randomUUID().slice(0, 8)}`,
      recipientKeys,
    });

    // Task 3.2: Tạo mắt xích seq=0 ký bởi Server Watchdog ECDSA P-256 (khi thiết bị offline / watchdog kích hoạt)
    let watchdogEvidence = null;
    if (typeof repos.evidenceLedger?.append === 'function') {
      try {
        const signed = buildSignedWatchdogEvidence({
          sosId: event.sosId,
          seq: 0,
          eventType: triggerSource === 'duress_pin' ? 'DURESS_ESCALATED' : 'DEAD_MAN_TRIGGERED',
          senderUid: timer.userId,
          encryptedEvent,
          encryptedLocation,
          encryptedAudio: '',
          triggerSource,
        });
        watchdogEvidence = await repos.evidenceLedger.append(signed);
      } catch (evErr) {
        console.warn(
          '[deadManWatchdog] Non-fatal watchdog evidence ledger append failure:',
          evErr?.message ?? evErr,
        );
      }
    }

    await repos.deadManSwitches.linkTriggeredSos?.(timer.id, event.sosId).catch(() => null);
    const members = (await repos.users?.listCircleMemberUids?.(timer.userId)) ?? [];
    if (event.familyId && repos.families?.createAlert) {
      await createFamilyAlert({
        repos, realtime, fcmService,
        familyId: event.familyId,
        childUid: timer.userId,
        type: 'dead_man_triggered',
        title: 'Cảnh báo khẩn cấp tự động',
        body: `${senderName} không xác nhận an toàn đúng hẹn.`,
        metadata: { sosId: event.sosId, timerId: timer.id, triggerSource },
        recipientUids: members,
      }).catch(() => null);
    }
    realtime?.emitToUsers?.([timer.userId, ...members], 'sos:updated', event);
    telemetry?.emitSosAlert?.(event, {
      evidenceCount: watchdogEvidence ? 1 : 0,
      evidenceChainStatus: watchdogEvidence ? 'signed' : 'unsigned',
    });

    await telemetry?.recordEvent?.({
      uid: timer.userId,
      eventType: triggerSource === 'duress_pin' ? 'DURESS_SOS' : 'DEAD_MAN_TRIGGERED',
      severity: 'CRITICAL',
      ipAddress,
      metadata: {
        sosId: event.sosId,
        timerId: timer.id,
        triggerSource,
        durationSec: timer.durationSec,
      },
    });

    // Notify any active guest tracking session
    if (realtime?.emitJourneyGuestUpdate && repos.journeys?.listActiveSharedByUserId) {
      try {
        const activeShared = await repos.journeys.listActiveSharedByUserId(timer.userId);
        for (const j of activeShared) {
          if (!j.shareCodeHash) continue;
          const guestView = await repos.journeys.getPublicGuestViewByCodeHash?.(j.shareCodeHash);
          const guestPayload = buildPublicGuestJourneyResponse(
            guestView ?? { journey: j, hasActiveSos: true, isExpired: false },
          );
          if (guestPayload && guestPayload.status === 'active') {
            realtime.emitJourneyGuestUpdate(j.journeyId, guestPayload);
          }
        }
      } catch {
        // Non-fatal guest broadcast
      }
    }

    // Dispatch Zero-Knowledge FCM push to family circle (excluding sender)
    try {
      const targetMemberUids = (Array.isArray(members) ? members : []).filter(
        (uid) => uid && uid !== timer.userId,
      );
      const tokenRows = targetMemberUids.length
        ? await repos.users?.getFcmTokensByUids?.(targetMemberUids)
        : [];
      const targetTokens = (Array.isArray(tokenRows) ? tokenRows : [])
        .filter((row) => (typeof row === 'string' ? true : Boolean(row && row.uid !== timer.userId)))
        .map((row) => (typeof row === 'string' ? row : row.fcmToken ?? row.fcm_token))
        .filter((t) => typeof t === 'string' && t.trim().length > 0);

      await fcmService?.sendSosNotification?.({
        tokens: targetTokens,
        event,
        senderUid: timer.userId,
      });
    } catch (fcmErr) {
      console.warn('[deadManWatchdog] Non-fatal FCM failure:', fcmErr?.message ?? fcmErr);
    }

    return { timer: claimed, sosEvent: event };
  }

  async function processExpiredTimers({ now = new Date(), limit = 100 } = {}) {
    if (!repos?.deadManSwitches?.listExpiredArmed) return [];
    const expired = await repos.deadManSwitches.listExpiredArmed({ now, limit });
    const triggered = [];
    for (const timer of expired) {
      const result = await triggerTimer({
        timer,
        triggerSource: 'dead_man_switch',
      });
      if (result) {
        triggered.push(result);
      }
    }
    return triggered;
  }

  function startWatchdog({ intervalMs = 15000 } = {}) {
    let running = false;
    const handle = setInterval(async () => {
      if (running) return;
      running = true;
      try {
        await processExpiredTimers();
      } catch (err) {
        console.warn('[deadManWatchdog] Sweep failed:', err?.message ?? err);
      } finally {
        running = false;
      }
    }, intervalMs);

    if (typeof handle.unref === 'function') {
      handle.unref();
    }

    return {
      stop() {
        clearInterval(handle);
      },
    };
  }

  return {
    triggerTimer,
    processExpiredTimers,
    startWatchdog,
  };
}
