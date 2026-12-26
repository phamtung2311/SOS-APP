import { publicBreak } from './locationBreak.js';
import crypto from 'node:crypto';
import { createFamilyAlert } from './familyAlerts.js';

/**
 * Watchdog gia đình: quét mất tín hiệu định vị của con + nhắc/quá hạn việc nhà.
 * `runOnce(now)` nhận thời gian giả để test không cần chờ thật; backend thật
 * chạy interval qua `startWatchdog`.
 */
export function createFamilyWatchdogService({ repos, realtime = null, fcmService = null } = {}) {
  async function emitFamilyUpdated(familyId, members) {
    if (!realtime || !repos?.families?.getFamily) return;
    try {
      const freshFamily = await repos.families.getFamily(familyId);
      if (!freshFamily) return;
      const uids = (members ?? freshFamily.members ?? []).map((m) => m.uid).filter(Boolean);
      if (uids.length > 0) {
        realtime.emitToUsers(uids, 'family:updated', freshFamily);
      }
    } catch {
      // Best-effort realtime sync
    }
  }

  async function postGroupSystemAlert(familyId, text, meta = {}) {
    if (!repos?.chats?.getByFamilyId || !repos?.chats?.createMessage) return null;
    try {
      const groupChat = await repos.chats.getByFamilyId(familyId);
      if (!groupChat) return null;
      const msg = await repos.chats.createMessage(groupChat.chatId, {
        id: `sys_${crypto.randomUUID()}`,
        senderUid: null,
        senderName: 'Hệ thống cảnh báo',
        senderEmail: null,
        senderPhotoUrl: null,
        type: 'system_alert',
        ciphertextBase64: Buffer.from(text, 'utf8').toString('base64'),
        nonceBase64: 'SYSTEM_ALERT',
        macBase64: 'SYSTEM_ALERT',
        recipientKeys: {
          ...meta,
          text,
        },
        ephemeral: false,
        status: 'sent',
        readBy: [],
      });
      if (msg) {
        realtime?.emitToRoom(`chat:${groupChat.chatId}`, 'chat:message', msg);
        if (Array.isArray(groupChat.members) && groupChat.members.length > 0) {
          realtime?.emitToUsers(groupChat.members, 'chat:message', msg);
        }
      }
      return msg;
    } catch (err) {
      console.warn('[familyWatchdog] Failed to post group system alert:', err?.message ?? err);
      return null;
    }
  }

  async function sweepSignal(now, onlyUid = null) {
    const lost = [];
    const recovered = [];
    if (!repos?.families?.listSignalMembers) return { lost, recovered };
    const candidates = await repos.families.listSignalMembers();
    for (const c of candidates) {
      if (onlyUid && c.childUid !== onlyUid) continue;
      const pause = await repos.families.readLocationBreak?.(c.familyId, c.childUid);
      if (publicBreak(pause, now).locationPaused) continue;
      const updatedMs = c.locationUpdatedAt ? new Date(c.locationUpdatedAt).getTime() : null;

      if (c.signalLostSince) {
        // Tắt ngưỡng (0) khi đang mở cảnh báo: đóng lặng, không báo "đã khôi phục".
        if (c.thresholdMinutes === 0) {
          await repos.families.setSignalState(c.familyId, c.childUid, {
            signalLostSince: null,
            signalAlertId: null,
          });
          await emitFamilyUpdated(c.familyId);
          continue;
        }
        const lostMs = new Date(c.signalLostSince).getTime();
        if (c.isSharing && updatedMs !== null && updatedMs > lostMs) {
          await repos.families.setSignalState(c.familyId, c.childUid, {
            signalLostSince: null,
            signalAlertId: null,
          });
          const members = await repos.families.listMembers(c.familyId).catch(() => []);
          const otherUids = members
            .filter((m) => m.uid !== c.childUid)
            .map((m) => m.uid);
          const alert = await createFamilyAlert({
            repos,
            realtime,
            fcmService,
            familyId: c.familyId,
            childUid: c.childUid,
            type: 'signal_recovered',
            title: 'Đã có lại tín hiệu định vị',
            body: `${c.displayName} đã cập nhật vị trí trở lại.`,
            metadata: { thresholdMinutes: c.thresholdMinutes },
            recipientUids: otherUids,
            createdAt: now.toISOString(),
          });
          await emitFamilyUpdated(c.familyId, members);
          await postGroupSystemAlert(
            c.familyId,
            `✅ ĐÃ CÓ LẠI TÍN HIỆU: ${c.displayName} đã cập nhật vị trí trở lại.`,
            {
              alertType: 'signal_recovered',
              childUid: c.childUid,
              childName: c.displayName,
              alertId: alert.id,
            },
          );
          recovered.push(alert);
        }
        continue;
      }

      if (
        c.thresholdMinutes > 0 &&
        c.isSharing &&
        updatedMs !== null &&
        now.getTime() - updatedMs > c.thresholdMinutes * 60 * 1000
      ) {
        const members = await repos.families.listMembers(c.familyId).catch(() => []);
        const otherUids = members
          .filter((m) => m.uid !== c.childUid)
          .map((m) => m.uid);
        const alert = await createFamilyAlert({
          repos,
          realtime,
          fcmService,
          familyId: c.familyId,
          childUid: c.childUid,
          type: 'signal_lost',
          title: 'Mất tín hiệu định vị',
          body: `${c.displayName} chưa cập nhật vị trí hơn ${c.thresholdMinutes} phút.`,
          metadata: {
            thresholdMinutes: c.thresholdMinutes,
            lastLocationUpdatedAt: c.locationUpdatedAt,
          },
          recipientUids: otherUids,
          createdAt: now.toISOString(),
        });
        await repos.families.setSignalState(c.familyId, c.childUid, {
          signalLostSince: now.toISOString(),
          signalAlertId: alert.id,
        });
        await emitFamilyUpdated(c.familyId, members);
        await postGroupSystemAlert(
          c.familyId,
          `⚠️ CẢNH BÁO MẤT ĐỊNH VỊ: ${c.displayName} đã mất tín hiệu định vị hơn ${c.thresholdMinutes} phút! Mọi người hãy kiểm tra vị trí cuối cùng trên bản đồ ngay.`,
          {
            alertType: 'signal_lost',
            childUid: c.childUid,
            childName: c.displayName,
            thresholdMinutes: c.thresholdMinutes,
            lastLocationUpdatedAt: c.locationUpdatedAt,
            alertId: alert.id,
          },
        );
        lost.push(alert);
      }
    }
    return { lost, recovered };
  }

  async function sweepTasks(now) {
    const reminders = [];
    const overdue = [];
    if (!repos?.families?.listWatchdogTasks) return { reminders, overdue };
    const tasks = await repos.families.listWatchdogTasks();
    for (const task of tasks) {
      const members = await repos.families.listMembers(task.familyId).catch(() => []);
      const parentUids = members.filter((m) => m.role === 'parent').map((m) => m.uid);
      const taskAudienceUids = [...new Set([...parentUids, task.assigneeUid].filter(Boolean))];
      const assignee = members.find((m) => m.uid === task.assigneeUid);

      if (task.remindAt && !task.remindedAt && new Date(task.remindAt).getTime() <= now.getTime()) {
        const alert = await createFamilyAlert({
          repos,
          realtime,
          fcmService,
          familyId: task.familyId,
          childUid: task.assigneeUid,
          type: 'task_reminder',
          title: 'Đến giờ rồi con ơi!',
          body: `Bố mẹ nhắc nhẹ: đến giờ "${task.title}" rồi nhé!`,
          metadata: { taskId: task.id },
          recipientUids: [task.assigneeUid],
          createdAt: now.toISOString(),
        });
        const updated = await repos.families.updateTask(task.familyId, task.id, {
          remindedAt: now.toISOString(),
        });
        realtime?.emitToUsers(taskAudienceUids, 'family:task', { task: updated, alert });
        reminders.push(alert);
      }

      if (task.dueAt && new Date(task.dueAt).getTime() < now.getTime() && !task.overdueAlertedAt) {
        const updated = await repos.families.updateTask(task.familyId, task.id, {
          status: 'overdue',
          overdueAlertedAt: now.toISOString(),
        });
        const alert = await createFamilyAlert({
          repos,
          realtime,
          fcmService,
          familyId: task.familyId,
          childUid: task.assigneeUid,
          type: 'task_overdue',
          title: `Nhắc nhẹ về việc của ${assignee?.displayName ?? 'con'}`,
          body: `Hình như ${assignee?.displayName ?? 'con'} vẫn chưa xong "${task.title}", bố mẹ hỏi thăm con nhé.`,
          metadata: { taskId: task.id },
          recipientUids: parentUids,
          createdAt: now.toISOString(),
        });
        realtime?.emitToUsers(taskAudienceUids, 'family:task', { task: updated, alert });
        overdue.push(alert);
      }
    }
    return { reminders, overdue };
  }

  async function runOnce(now = new Date()) {
    const at = now instanceof Date ? now : new Date(now);
    const signal = await sweepSignal(at);
    const tasks = await sweepTasks(at);
    return {
      signalLost: signal.lost,
      signalRecovered: signal.recovered,
      taskReminders: tasks.reminders,
      taskOverdue: tasks.overdue,
    };
  }

  // Gọi khi một thành viên vừa cập nhật vị trí: đóng cảnh báo mất tín hiệu ngay
  // thay vì chờ lượt quét interval tiếp theo.
  async function onLocationUpdated(uid, now = new Date()) {
    const at = now instanceof Date ? now : new Date(now);
    return sweepSignal(at, uid);
  }

  function startWatchdog({ intervalMs = 30000 } = {}) {
    let running = false;
    const handle = setInterval(async () => {
      if (running) return;
      running = true;
      try {
        await runOnce();
      } catch (err) {
        console.warn('[familyWatchdog] Sweep failed:', err?.message ?? err);
      } finally {
        running = false;
      }
    }, intervalMs);
    if (typeof handle.unref === 'function') handle.unref();
    return {
      stop() {
        clearInterval(handle);
      },
    };
  }

  return { runOnce, onLocationUpdated, startWatchdog, start: startWatchdog };
}
