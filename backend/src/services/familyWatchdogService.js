import { createFamilyAlert } from './familyAlerts.js';

/**
 * Watchdog gia đình: quét mất tín hiệu định vị của con + nhắc/quá hạn việc nhà.
 * `runOnce(now)` nhận thời gian giả để test không cần chờ thật; backend thật
 * chạy interval qua `startWatchdog`.
 */
export function createFamilyWatchdogService({ repos, realtime = null, fcmService = null } = {}) {
  async function sweepSignal(now, onlyUid = null) {
    const lost = [];
    const recovered = [];
    if (!repos?.families?.listSignalMembers) return { lost, recovered };
    const candidates = await repos.families.listSignalMembers();
    for (const c of candidates) {
      if (onlyUid && c.childUid !== onlyUid) continue;
      const updatedMs = c.locationUpdatedAt ? new Date(c.locationUpdatedAt).getTime() : null;

      if (c.signalLostSince) {
        // Tắt ngưỡng (0) khi đang mở cảnh báo: đóng lặng, không báo "đã khôi phục".
        if (c.thresholdMinutes === 0) {
          await repos.families.setSignalState(c.familyId, c.childUid, {
            signalLostSince: null,
            signalAlertId: null,
          });
          continue;
        }
        const lostMs = new Date(c.signalLostSince).getTime();
        if (c.isSharing && updatedMs !== null && updatedMs > lostMs) {
          await repos.families.setSignalState(c.familyId, c.childUid, {
            signalLostSince: null,
            signalAlertId: null,
          });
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
            createdAt: now.toISOString(),
          });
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
          createdAt: now.toISOString(),
        });
        await repos.families.setSignalState(c.familyId, c.childUid, {
          signalLostSince: now.toISOString(),
          signalAlertId: alert.id,
        });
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
      const memberUids = members.map((m) => m.uid);
      const parentUids = members.filter((m) => m.role === 'parent').map((m) => m.uid);
      const assignee = members.find((m) => m.uid === task.assigneeUid);

      if (task.remindAt && !task.remindedAt && new Date(task.remindAt).getTime() <= now.getTime()) {
        const alert = await createFamilyAlert({
          repos,
          realtime,
          fcmService,
          familyId: task.familyId,
          childUid: task.assigneeUid,
          type: 'task_reminder',
          title: 'Nhắc việc nhà',
          body: `Đến giờ làm việc: ${task.title}`,
          metadata: { taskId: task.id },
          recipientUids: [task.assigneeUid],
          createdAt: now.toISOString(),
        });
        const updated = await repos.families.updateTask(task.familyId, task.id, {
          remindedAt: now.toISOString(),
        });
        realtime?.emitToUsers(memberUids, 'family:task', { task: updated, alert });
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
          title: 'Việc nhà quá hạn',
          body: `${assignee?.displayName ?? 'Con'} chưa hoàn thành việc "${task.title}" đúng hạn.`,
          metadata: { taskId: task.id },
          recipientUids: parentUids,
          createdAt: now.toISOString(),
        });
        realtime?.emitToUsers(memberUids, 'family:task', { task: updated, alert });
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
