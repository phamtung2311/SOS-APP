import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createFamilyWatchdogService } from '../src/services/familyWatchdogService.js';

const TOKENS = {
  'token-mom': { uid: 'mom', email: 'mom@example.com', name: 'Mẹ' },
  'token-dad': { uid: 'dad', email: 'dad@example.com', name: 'Bố' },
  'token-kid': { uid: 'kid', email: 'kid@example.com', name: 'Con' },
  'token-kid2': { uid: 'kid2', email: 'kid2@example.com', name: 'Con Hai' },
  'token-eve': { uid: 'eve', email: 'eve@example.com', name: 'Eve' },
};
const tokenVerifier = async (token) => {
  const user = TOKENS[token];
  if (!user) throw new Error('Invalid token');
  return user;
};

function setupApp() {
  const repos = createMemoryRepositories();
  const emitted = [];
  const realtime = {
    emitToUser(uid, event, payload) {
      emitted.push({ target: `user:${uid}`, event, payload });
    },
    emitToUsers(uids, event, payload) {
      for (const u of new Set(uids.filter(Boolean))) {
        emitted.push({ target: `user:${u}`, event, payload });
      }
    },
    emitToRoom(room, event, payload) {
      emitted.push({ target: room, event, payload });
    },
  };
  const app = createApp({ repos, realtime, tokenVerifier, enableRateLimit: false });
  const watchdog = createFamilyWatchdogService({ repos, realtime });
  return { app, repos, emitted, watchdog };
}

const auth = (req, who) => req.set('Authorization', `Bearer token-${who}`);

async function makeFamily(app, { kids = ['kid'] } = {}) {
  const created = await auth(request(app).post('/api/families'), 'mom').send({
    name: 'Nhà mình',
    relation: 'Mẹ',
  });
  assert.equal(created.status, 201);
  const familyId = created.body.family.id;
  for (const kid of kids) {
    const added = await auth(request(app).post(`/api/families/${familyId}/members`), 'mom').send({
      uid: kid,
      role: 'child',
    });
    assert.equal(added.status, 201);
  }
  return familyId;
}

test('Gia đình: tạo nhà, vai trò, /me và đồng bộ circle hai chiều', async () => {
  const { app, repos } = setupApp();
  const familyId = await makeFamily(app);

  const mine = await auth(request(app).get('/api/families/me'), 'mom');
  assert.equal(mine.status, 200);
  assert.equal(mine.body.families.length, 1);
  assert.equal(mine.body.families[0].myRole, 'parent');
  const kidMember = mine.body.families[0].members.find((m) => m.uid === 'kid');
  assert.equal(kidMember.role, 'child');
  assert.equal(kidMember.relation, 'Con');
  assert.ok(kidMember.joinedAt);

  const kidView = await auth(request(app).get('/api/families/me'), 'kid');
  assert.equal(kidView.body.families[0].myRole, 'child');

  // Circle đồng bộ: mẹ thấy con là 'Con', con thấy mẹ là 'Mẹ'.
  const momCircle = await repos.users.listCircleMembers('mom');
  assert.equal(momCircle.find((m) => m.uid === 'kid')?.relation, 'Con');
  assert.equal(momCircle.find((m) => m.uid === 'kid')?.isGuardian, true);
  const kidCircle = await repos.users.listCircleMembers('kid');
  assert.equal(kidCircle.find((m) => m.uid === 'mom')?.relation, 'Mẹ');

  // Tên rỗng bị 400; người ngoài không xem được nhà.
  assert.equal((await auth(request(app).post('/api/families'), 'mom').send({ name: ' ' })).status, 400);
  assert.equal((await auth(request(app).get(`/api/families/${familyId}`), 'eve')).status, 403);
});

test('Gia đình: mã mời 6 số dùng 1 lần, hết hạn/sai/đã là thành viên', async () => {
  const { app, repos } = setupApp();
  const familyId = await makeFamily(app, { kids: [] });

  // Con/người ngoài không tạo mã mời được (chỉ parent).
  assert.equal(
    (await auth(request(app).post(`/api/families/${familyId}/invite-codes`), 'eve').send({ role: 'child' })).status,
    403,
  );

  const invite = await auth(request(app).post(`/api/families/${familyId}/invite-codes`), 'mom').send({
    role: 'child',
    relation: 'Con gái',
  });
  assert.equal(invite.status, 201);
  assert.match(invite.body.code, /^\d{6}$/);
  assert.equal(invite.body.role, 'child');
  const ttlMs = new Date(invite.body.expiresAt).getTime() - Date.now();
  assert.ok(ttlMs > 9 * 60 * 1000 && ttlMs <= 10 * 60 * 1000);

  const joined = await auth(request(app).post('/api/families/join'), 'kid').send({
    code: invite.body.code,
  });
  assert.equal(joined.status, 200);
  assert.equal(joined.body.family.myRole, 'child');
  assert.equal(
    joined.body.family.members.find((m) => m.uid === 'kid')?.relation,
    'Con gái',
  );

  // Dùng lại mã -> 409; mã không tồn tại -> 404; sai định dạng -> 400.
  assert.equal(
    (await auth(request(app).post('/api/families/join'), 'kid2').send({ code: invite.body.code })).status,
    409,
  );
  assert.equal(
    (await auth(request(app).post('/api/families/join'), 'kid2').send({ code: '000000' })).status,
    // 000000 có thể trùng mã vừa tạo với xác suất rất thấp; khi đó là 409.
    invite.body.code === '000000' ? 409 : 404,
  );
  assert.equal(
    (await auth(request(app).post('/api/families/join'), 'kid2').send({ code: 'abc' })).status,
    400,
  );

  // Đã là thành viên -> 409 và mã không bị tiêu.
  const invite2 = await auth(request(app).post(`/api/families/${familyId}/invite-codes`), 'mom').send({
    role: 'parent',
  });
  assert.equal(
    (await auth(request(app).post('/api/families/join'), 'kid').send({ code: invite2.body.code })).status,
    409,
  );
  const dadJoin = await auth(request(app).post('/api/families/join'), 'dad').send({
    code: invite2.body.code,
  });
  assert.equal(dadJoin.status, 200);
  assert.equal(dadJoin.body.family.myRole, 'parent');

  // Mã hết hạn -> 400 INVITE_EXPIRED.
  await repos.families.createInviteCode({
    code: '135790',
    familyId,
    role: 'child',
    relation: null,
    createdBy: 'mom',
    expiresAt: new Date(Date.now() - 1000).toISOString(),
  });
  const expired = await auth(request(app).post('/api/families/join'), 'eve').send({ code: '135790' });
  assert.equal(expired.status, 400);
  assert.equal(expired.body.error, 'INVITE_EXPIRED');
});

test('Gia đình: phân quyền thêm/đổi vai trò/xóa/rời và phụ huynh cuối cùng', async () => {
  const { app, repos } = setupApp();
  const familyId = await makeFamily(app, { kids: ['kid', 'kid2'] });

  // Con không thêm/xóa/đổi vai trò được.
  assert.equal(
    (await auth(request(app).post(`/api/families/${familyId}/members`), 'kid').send({ uid: 'eve', role: 'child' })).status,
    403,
  );
  assert.equal(
    (await auth(request(app).patch(`/api/families/${familyId}/members/kid2`), 'kid').send({ role: 'parent' })).status,
    403,
  );
  assert.equal(
    (await auth(request(app).delete(`/api/families/${familyId}/members/kid2`), 'kid')).status,
    403,
  );

  // Thêm trùng -> 409.
  assert.equal(
    (await auth(request(app).post(`/api/families/${familyId}/members`), 'mom').send({ uid: 'kid', role: 'child' })).status,
    409,
  );

  // Hạ phụ huynh cuối cùng -> 409; phụ huynh cuối cùng rời khi còn con -> 409.
  assert.equal(
    (await auth(request(app).patch(`/api/families/${familyId}/members/mom`), 'mom').send({ role: 'child' })).status,
    409,
  );
  assert.equal(
    (await auth(request(app).delete(`/api/families/${familyId}/members/me`), 'mom')).status,
    409,
  );

  // Thêm bố (parent) thì mẹ hạ vai trò/rời được; ở đây bố xóa kid2, circle bị gỡ.
  await auth(request(app).post(`/api/families/${familyId}/members`), 'mom').send({
    uid: 'dad',
    role: 'parent',
    relation: 'Bố',
  });
  const removed = await auth(request(app).delete(`/api/families/${familyId}/members/kid2`), 'dad');
  assert.equal(removed.status, 200);
  assert.equal(await repos.users.isCircleMember('mom', 'kid2'), false);
  assert.equal(await repos.users.isCircleMember('kid2', 'mom'), false);
  assert.equal((await auth(request(app).get('/api/families/me'), 'kid2')).body.families.length, 0);

  // Con KHÔNG được tự rời gia đình (403 CHILD_CANNOT_LEAVE).
  const left = await auth(request(app).delete(`/api/families/${familyId}/members/me`), 'kid');
  assert.equal(left.status, 403);
  assert.equal(left.body.error, 'CHILD_CANNOT_LEAVE');
  assert.equal(await repos.users.isCircleMember('dad', 'kid'), true);

  // Đổi vai trò khi còn phụ huynh khác thì được.
  const demoted = await auth(request(app).patch(`/api/families/${familyId}/members/mom`), 'dad').send({
    role: 'child',
  });
  assert.equal(demoted.status, 200);
  assert.equal(demoted.body.member.role, 'child');
});

test('Chat gia đình: ngoài gia đình 403, cùng gia đình tạo được (POST và PUT)', async () => {
  const { app } = setupApp();
  await makeFamily(app);

  const outside = await auth(request(app).post('/api/chats'), 'mom').send({ peerUid: 'eve' });
  assert.equal(outside.status, 403);
  assert.equal(outside.body.error, 'NOT_SAME_FAMILY');

  const outsidePut = await auth(request(app).put('/api/chats/chat_mom_eve'), 'mom').send({
    members: ['mom', 'eve'],
  });
  assert.equal(outsidePut.status, 403);

  const inside = await auth(request(app).post('/api/chats'), 'mom').send({ peerUid: 'kid' });
  assert.equal(inside.status, 200);
  assert.deepEqual([...inside.body.chat.members].sort(), ['kid', 'mom']);
  assert.ok(inside.body.chat.chatId.startsWith('chat_'));

  const again = await auth(request(app).post('/api/chats'), 'kid').send({ peerUid: 'mom' });
  assert.equal(again.status, 200);
  assert.equal(again.body.chat.chatId, inside.body.chat.chatId);
});

test('Cảnh báo vùng an toàn: con ra vùng -> alert + chống spam 10 phút, vào vùng -> khôi phục', async () => {
  const { app, emitted } = setupApp();
  const familyId = await makeFamily(app);
  const geo = (action, eventId) =>
    auth(request(app).post('/api/geofence-events'), 'kid').send({
      eventId,
      encryptedEvent: 'cipher',
      fenceName: 'Nhà',
      zoneId: 'zone-home',
      action,
      senderName: 'Con',
    });

  const exit = await geo('exit', 'geo-1');
  assert.equal(exit.status, 201);
  assert.equal(exit.body.familyAlerts.length, 1);
  assert.equal(exit.body.familyAlerts[0].type, 'safe_zone_exit');
  assert.equal(exit.body.familyAlerts[0].deduped, false);
  assert.ok(
    emitted.some((e) => e.event === 'family:alert' && e.target === 'user:mom'),
    'phụ huynh nhận realtime family:alert',
  );

  const exitAgain = await geo('exit_distance', 'geo-2');
  assert.equal(exitAgain.body.familyAlerts.length, 1);
  assert.equal(exitAgain.body.familyAlerts[0].deduped, true);
  assert.equal(exitAgain.body.familyAlerts[0].id, exit.body.familyAlerts[0].id);

  const enter = await geo('enter', 'geo-3');
  assert.equal(enter.body.familyAlerts[0].type, 'safe_zone_enter');

  const alerts = await auth(request(app).get(`/api/families/${familyId}/alerts`), 'mom');
  assert.equal(alerts.status, 200);
  assert.equal(alerts.body.alerts.length, 2);
  assert.equal((await auth(request(app).get(`/api/families/${familyId}/alerts`), 'eve')).status, 403);

  const alertId = alerts.body.alerts[0].id;
  const read = await auth(
    request(app).post(`/api/families/${familyId}/alerts/${alertId}/read`),
    'mom',
  ).send({});
  assert.equal(read.status, 200);
  assert.ok(read.body.alert.readBy.includes('mom'));
});

test('Mất tín hiệu: ngưỡng, watchdog quét -> signal_lost tới cả nhà + tin nhắn nhóm chat, cập nhật vị trí -> signal_recovered', async () => {
  const { app, repos, watchdog, emitted } = setupApp();
  const familyId = await makeFamily(app, { kids: ['kid', 'kid2'] });

  // Chỉ parent đặt ngưỡng, chỉ cho con, 0 hoặc 1..1440.
  assert.equal(
    (await auth(request(app).put(`/api/families/${familyId}/members/kid/signal-settings`), 'kid').send({ thresholdMinutes: 15 })).status,
    403,
  );
  assert.equal(
    (await auth(request(app).put(`/api/families/${familyId}/members/kid/signal-settings`), 'mom').send({ thresholdMinutes: -1 })).status,
    400,
  );
  assert.equal(
    (await auth(request(app).put(`/api/families/${familyId}/members/mom/signal-settings`), 'mom').send({ thresholdMinutes: 15 })).status,
    400,
  );
  const set = await auth(
    request(app).put(`/api/families/${familyId}/members/kid/signal-settings`),
    'mom',
  ).send({ thresholdMinutes: 15 });
  assert.equal(set.status, 200);
  assert.equal(set.body.signalSettings.thresholdMinutes, 15);

  // Vị trí cũ 40 phút, đang chia sẻ -> quét thấy mất tín hiệu một lần.
  await repos.locations.upsert('kid', {
    isSharing: true,
    encryptedPos: 'cipher-pos',
    updatedAt: new Date(Date.now() - 40 * 60 * 1000).toISOString(),
  });
  const sweep1 = await watchdog.runOnce(new Date());
  assert.equal(sweep1.signalLost.length, 1);
  assert.equal(sweep1.signalLost[0].type, 'signal_lost');
  // Cả phụ huynh (mom) lẫn anh/chị/em (kid2) đều nhận được cảnh báo + đồng bộ family:updated + tin nhắn nhóm chat.
  assert.ok(emitted.some((e) => e.event === 'family:alert' && e.target === 'user:mom'));
  assert.ok(emitted.some((e) => e.event === 'family:alert' && e.target === 'user:kid2'));
  assert.ok(!emitted.some((e) => e.event === 'family:alert' && e.target === 'user:kid' && e.payload?.type === 'signal_lost'));
  assert.ok(emitted.some((e) => e.event === 'family:updated' && e.target === 'user:kid2'));
  assert.ok(emitted.some((e) => e.event === 'chat:message' && e.target === 'user:mom' && e.payload?.type === 'system_alert'));
  assert.ok(emitted.some((e) => e.event === 'chat:message' && e.target === 'user:kid2' && e.payload?.type === 'system_alert'));

  // Kiểm tra tin nhắn cảnh báo đã lưu trong nhóm chat gia đình.
  const groupChat = await repos.chats.getByFamilyId(familyId);
  const msgs = await repos.chats.listMessages(groupChat.chatId);
  assert.ok(msgs.some((m) => m.type === 'system_alert' && m.recipientKeys?.alertType === 'signal_lost'));

  // Chị/anh (kid2) thấy cảnh báo signal_lost của em (kid), còn kid không thấy của chính mình.
  const kid2Alerts = await auth(request(app).get(`/api/families/${familyId}/alerts`), 'kid2');
  assert.ok(kid2Alerts.body.alerts.some((a) => a.type === 'signal_lost' && a.childUid === 'kid'));
  const kidAlerts = await auth(request(app).get(`/api/families/${familyId}/alerts`), 'kid');
  assert.ok(!kidAlerts.body.alerts.some((a) => a.type === 'signal_lost' && a.childUid === 'kid'));

  const sweep2 = await watchdog.runOnce(new Date());
  assert.equal(sweep2.signalLost.length, 0, 'không tạo cảnh báo trùng khi đang mở');

  // Con cập nhật vị trí qua API -> khôi phục ngay.
  const putLoc = await auth(request(app).put('/api/locations/me'), 'kid').send({
    isSharing: true,
    encryptedPos: 'cipher-pos-2',
  });
  assert.equal(putLoc.status, 200);
  const alerts = await auth(request(app).get(`/api/families/${familyId}/alerts`), 'mom');
  const types = alerts.body.alerts.map((a) => a.type);
  assert.ok(types.includes('signal_lost'));
  assert.ok(types.includes('signal_recovered'));
});

test('Việc nhà: giao việc, nhắc/quá hạn bằng watchdog, done/confirm và lặp', async () => {
  const { app, watchdog, emitted } = setupApp();
  const familyId = await makeFamily(app, { kids: ['kid', 'kid2'] });
  const now = Date.now();
  const iso = (ms) => new Date(ms).toISOString();

  // Con không giao việc; không giao cho phụ huynh/người ngoài.
  assert.equal(
    (await auth(request(app).post(`/api/families/${familyId}/tasks`), 'kid').send({ assigneeUid: 'kid2', title: 'Quét nhà' })).status,
    403,
  );
  assert.equal(
    (await auth(request(app).post(`/api/families/${familyId}/tasks`), 'mom').send({ assigneeUid: 'mom', title: 'Nấu cơm' })).status,
    400,
  );
  assert.equal(
    (await auth(request(app).post(`/api/families/${familyId}/tasks`), 'mom').send({ assigneeUid: 'eve', title: 'X' })).status,
    404,
  );

  const remindTask = await auth(request(app).post(`/api/families/${familyId}/tasks`), 'mom').send({
    assigneeUid: 'kid',
    title: 'Học bài',
    remindAt: iso(now - 60 * 1000),
    dueAt: iso(now + 60 * 60 * 1000),
    repeat: 'daily',
  });
  assert.equal(remindTask.status, 201);
  assert.equal(remindTask.body.task.status, 'pending');

  const overdueTask = await auth(request(app).post(`/api/families/${familyId}/tasks`), 'mom').send({
    assigneeUid: 'kid2',
    title: 'Rửa bát',
    dueAt: iso(now - 60 * 1000),
  });
  assert.equal(overdueTask.status, 201);

  const sweep = await watchdog.runOnce(new Date());
  assert.equal(sweep.taskReminders.length, 1);
  assert.equal(sweep.taskReminders[0].type, 'task_reminder');
  assert.equal(sweep.taskOverdue.length, 1);
  assert.equal(sweep.taskOverdue[0].type, 'task_overdue');
  assert.ok(emitted.some((e) => e.event === 'family:task' && e.target === 'user:kid'));

  const sweepAgain = await watchdog.runOnce(new Date());
  assert.equal(sweepAgain.taskReminders.length, 0);
  assert.equal(sweepAgain.taskOverdue.length, 0, 'quá hạn chỉ báo một lần');

  // Danh sách: phụ huynh thấy tất cả, con chỉ việc của mình; lọc status.
  const momTasks = await auth(request(app).get(`/api/families/${familyId}/tasks`), 'mom');
  assert.equal(momTasks.body.tasks.length, 2);
  assert.equal(
    momTasks.body.tasks.find((t) => t.id === overdueTask.body.task.id)?.status,
    'overdue',
  );
  const kidTasks = await auth(request(app).get(`/api/families/${familyId}/tasks`), 'kid');
  assert.equal(kidTasks.body.tasks.length, 1);
  assert.equal(kidTasks.body.tasks[0].assigneeUid, 'kid');
  const overdueOnly = await auth(
    request(app).get(`/api/families/${familyId}/tasks?status=overdue`),
    'mom',
  );
  assert.equal(overdueOnly.body.tasks.length, 1);

  // Chỉ con được giao mới done; phụ huynh confirm; việc daily sinh kỳ tiếp.
  const taskId = remindTask.body.task.id;
  assert.equal(
    (await auth(request(app).post(`/api/families/${familyId}/tasks/${taskId}/done`), 'kid2').send({})).status,
    403,
  );
  assert.equal(
    (await auth(request(app).post(`/api/families/${familyId}/tasks/${taskId}/confirm`), 'mom').send({})).status,
    409,
    'chưa done thì chưa confirm',
  );
  const done = await auth(request(app).post(`/api/families/${familyId}/tasks/${taskId}/done`), 'kid').send({});
  assert.equal(done.status, 200);
  assert.equal(done.body.task.status, 'done');
  assert.ok(done.body.nextTask, 'việc lặp daily tạo kỳ tiếp theo khi done');
  assert.equal(done.body.nextTask.status, 'pending');
  assert.equal(
    new Date(done.body.nextTask.dueAt).getTime() - new Date(remindTask.body.task.dueAt).getTime(),
    24 * 60 * 60 * 1000,
  );

  const confirmed = await auth(
    request(app).post(`/api/families/${familyId}/tasks/${taskId}/confirm`),
    'mom',
  ).send({});
  assert.equal(confirmed.status, 200);
  assert.equal(confirmed.body.task.status, 'confirmed');
  assert.equal(confirmed.body.nextTask, null, 'confirm không sinh thêm kỳ nữa');

  const alerts = await auth(request(app).get(`/api/families/${familyId}/alerts`), 'mom');
  assert.ok(alerts.body.alerts.some((a) => a.type === 'task_done'));

  // Sửa + hủy việc (parent).
  const patched = await auth(
    request(app).patch(`/api/families/${familyId}/tasks/${overdueTask.body.task.id}`),
    'mom',
  ).send({ dueAt: iso(now + 2 * 60 * 60 * 1000) });
  assert.equal(patched.status, 200);
  assert.equal(patched.body.task.status, 'pending', 'gia hạn việc quá hạn -> pending lại');
  const deleted = await auth(
    request(app).delete(`/api/families/${familyId}/tasks/${overdueTask.body.task.id}`),
    'mom',
  );
  assert.equal(deleted.status, 200);
});

test('Việc nhà đơn giản (Redesign): dueAt/remindAt null không tạo deadline giả, không overdue/reminder, cô lập nhiều con & thông báo gọn', async () => {
  const { app, watchdog, emitted } = setupApp();
  const familyId = await makeFamily(app, { kids: ['kid', 'kid2'] });

  // Bố/Mẹ giao việc nhà đơn giản không đặt giờ nhắc, không deadline, không lặp.
  const created = await auth(request(app).post(`/api/families/${familyId}/tasks`), 'mom').send({
    assigneeUid: 'kid',
    title: 'Phơi quần áo',
    category: 'chore',
    description: '',
    repeat: 'none',
    remindAt: null,
    dueAt: null,
  });
  assert.equal(created.status, 201);
  const chore = created.body.task;
  assert.equal(chore.title, 'Phơi quần áo');
  assert.equal(chore.category, 'chore');
  assert.equal(chore.repeat, 'none');
  assert.equal(chore.remindAt, null, 'không được tự điền remindAt');
  assert.equal(chore.dueAt, null, 'không được tạo deadline giả dueAt');
  assert.equal(chore.status, 'pending');

  // Chỉ phụ huynh + kid nhận realtime family:task; kid2 KHÔNG nhận.
  assert.ok(
    emitted.some((e) => e.event === 'family:task' && e.target === 'user:kid' && e.payload?.task?.id === chore.id),
  );
  assert.ok(
    !emitted.some((e) => e.event === 'family:task' && e.target === 'user:kid2' && e.payload?.task?.id === chore.id),
    'anh/chị/em khác không được nhận realtime việc nhà của kid',
  );

  // Thông báo giao việc chỉ gửi cho kid với nội dung tự nhiên.
  const kidAlerts = await auth(request(app).get(`/api/families/${familyId}/alerts`), 'kid');
  const assignedAlert = kidAlerts.body.alerts.find((a) => a.type === 'task_assigned' && a.metadata?.taskId === chore.id);
  assert.ok(assignedAlert, 'kid phải nhận thông báo task_assigned');
  assert.ok(assignedAlert.title.includes('giao việc cho con'));
  assert.equal(assignedAlert.body, 'Phơi quần áo nhé!');

  const kid2Alerts = await auth(request(app).get(`/api/families/${familyId}/alerts`), 'kid2');
  assert.ok(
    !kid2Alerts.body.alerts.some((a) => a.metadata?.taskId === chore.id),
    'kid2 không được nhận thông báo việc nhà của kid',
  );

  // Chạy watchdog sau 48 giờ: KHÔNG tạo task_overdue hoặc task_reminder cho việc nhà không có dueAt.
  const future48h = new Date(Date.now() + 48 * 60 * 60 * 1000);
  const sweep = await watchdog.runOnce(future48h);
  assert.equal(sweep.taskReminders.length, 0);
  assert.equal(sweep.taskOverdue.length, 0);

  // kid2 không thể đánh dấu hoàn thành việc của kid.
  assert.equal(
    (await auth(request(app).post(`/api/families/${familyId}/tasks/${chore.id}/done`), 'kid2').send({})).status,
    403,
  );

  // Bố/Mẹ sửa tên công việc: không tạo trùng và giữ nguyên dueAt = null.
  const edited = await auth(request(app).patch(`/api/families/${familyId}/tasks/${chore.id}`), 'mom').send({
    title: 'Phơi quần áo ngoài ban công',
  });
  assert.equal(edited.status, 200);
  assert.equal(edited.body.task.id, chore.id);
  assert.equal(edited.body.task.title, 'Phơi quần áo ngoài ban công');
  assert.equal(edited.body.task.dueAt, null);

  // kid hoàn thành: không tạo nextTask lặp lại; phụ huynh nhận thông báo gọn không còn "Bố mẹ vào khen con nhé!".
  const done = await auth(request(app).post(`/api/families/${familyId}/tasks/${chore.id}/done`), 'kid').send({});
  assert.equal(done.status, 200);
  assert.equal(done.body.task.status, 'done');
  assert.equal(done.body.nextTask, null, 'việc repeat=none không được sinh việc lặp');

  const momAlerts = await auth(request(app).get(`/api/families/${familyId}/alerts`), 'mom');
  const doneAlert = momAlerts.body.alerts.find((a) => a.type === 'task_done' && a.metadata?.taskId === chore.id);
  assert.ok(doneAlert, 'phụ huynh phải nhận thông báo task_done');
  assert.ok(doneAlert.title.includes('đã làm xong việc'));
  assert.equal(doneAlert.body, 'Phơi quần áo ngoài ban công.');
  assert.ok(!doneAlert.body.includes('khen con'), 'đã loại bỏ lời nhắc khen con');

  // Xóa việc mới: phát realtime deletedTaskId chỉ cho phụ huynh + kid.
  const created2 = await auth(request(app).post(`/api/families/${familyId}/tasks`), 'mom').send({
    assigneeUid: 'kid',
    title: 'Đổ rác',
  });
  assert.equal(created2.status, 201);
  const delId = created2.body.task.id;
  const delRes = await auth(request(app).delete(`/api/families/${familyId}/tasks/${delId}`), 'mom');
  assert.equal(delRes.status, 200);
  assert.ok(
    emitted.some((e) => e.event === 'family:task' && e.target === 'user:kid' && e.payload?.deletedTaskId === delId),
  );
  assert.ok(
    !emitted.some((e) => e.event === 'family:task' && e.target === 'user:kid2' && e.payload?.deletedTaskId === delId),
  );
});

test('Buzz đã bỏ (410); nhắc trong gia đình đi qua việc nhà + cảnh báo', async () => {
  const { app, watchdog } = setupApp();
  const familyId = await makeFamily(app, { kids: ['kid', 'kid2'] });

  const buzz = await auth(request(app).post('/api/buzzes'), 'kid').send({ recipientUid: 'mom' });
  assert.equal(buzz.status, 410);
  assert.equal(buzz.body.error, 'REMOVED_FAMILY_MODEL');

  // "Nhắc" thay thế: phụ huynh giao việc ăn trưa tới giờ, watchdog nhắc con.
  const task = await auth(request(app).post(`/api/families/${familyId}/tasks`), 'mom').send({
    assigneeUid: 'kid',
    title: 'Ăn trưa',
    category: 'meal',
    remindAt: new Date(Date.now() - 60 * 1000).toISOString(),
    dueAt: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  });
  assert.equal(task.status, 201);
  const sweep = await watchdog.runOnce(new Date());
  assert.equal(sweep.taskReminders.length, 1);
  assert.equal(sweep.taskReminders[0].type, 'task_reminder');
  const alerts = await auth(request(app).get(`/api/families/${familyId}/alerts`), 'kid');
  assert.ok(alerts.body.alerts.some((a) => a.type === 'task_reminder'));
});

test('Ghost: con và người ngoài gia đình bị 403, phụ huynh ẩn tạm được', async () => {
  const { app } = setupApp();
  await makeFamily(app);

  const kidGhost = await auth(request(app).put('/api/users/me/ghost'), 'kid').send({
    durationMinutes: 60,
  });
  assert.equal(kidGhost.status, 403);
  assert.equal(kidGhost.body.error, 'CHILD_GHOST_FORBIDDEN');

  // Tắt ghost thì con vẫn gọi được.
  const kidOff = await auth(request(app).put('/api/users/me/ghost'), 'kid').send({ enabled: false });
  assert.equal(kidOff.status, 200);

  const momGhost = await auth(request(app).put('/api/users/me/ghost'), 'mom').send({
    durationMinutes: 60,
  });
  assert.equal(momGhost.status, 200);
  assert.equal(momGhost.body.ghost.isGhost, true);

  const eveGhost = await auth(request(app).put('/api/users/me/ghost'), 'eve').send({
    durationMinutes: 60,
  });
  assert.equal(eveGhost.status, 403);
  assert.equal(eveGhost.body.error, 'GHOST_PARENT_ONLY');
});
