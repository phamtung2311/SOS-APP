import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createPostgresDb } from '../src/config/db.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import {
  AGE_GROUPS,
  BIRTH_DATE_STATUSES,
  SUPERVISION_MODES,
  evaluateMemberGuardianPolicy,
  parseAndValidateBirthDate,
} from '../src/services/familyGuardianPolicy.js';

// Mốc thời gian chuẩn phía server để kiểm thử ranh giới sinh nhật nhất quán (Asia/Ho_Chi_Minh = UTC+7):
// 2026-12-26T12:00:00+07:00 = 2026-12-26T05:00:00.000Z -> Ngày hiện tại tại VN: 2026-12-26.
const FIXED_NOW_ISO = '2026-12-26T05:00:00.000Z';

function buildHarness({ nowIso = FIXED_NOW_ISO, customRepos = null } = {}) {
  let currentNow = new Date(nowIso);
  const nowProvider = () => currentNow;
  const setNow = (iso) => {
    currentNow = new Date(iso);
  };

  const accounts = new Map();
  const registerToken = (tokenKey, uid, email, name) => {
    accounts.set(tokenKey, { uid, email, name });
    return { token: tokenKey, uid, email, name };
  };

  const repos = customRepos ?? createMemoryRepositories({ nowProvider });
  const emitted = [];
  const realtime = {
    emitToUsers(uids, event, payload) {
      for (const u of new Set((uids ?? []).filter(Boolean))) {
        emitted.push({ target: `user:${u}`, event, payload });
      }
    },
    emitToRoom() {},
    emitToSoc() {},
  };

  const app = createApp({
    repos,
    realtime,
    nowProvider,
    enableRateLimit: false,
    tokenVerifier: async (token) => {
      const hit = accounts.get(token);
      if (!hit) throw new Error('INVALID_TOKEN');
      return hit;
    },
  });

  const auth = (tokenKey) => ({ Authorization: `Bearer ${tokenKey}` });

  return { app, repos, emitted, registerToken, auth, setNow, nowProvider };
}

async function bootstrapFamilyWithMembers(h, { parent, members = [] }) {
  await h.repos.users.upsertProfile(parent.uid, {
    email: parent.email,
    displayName: parent.name,
  });
  const createRes = await request(h.app)
    .post('/api/families')
    .set(h.auth(parent.token))
    .send({ name: 'Gia đình Kiểm Thử Chính Sách', relation: 'Bố' });
  assert.equal(createRes.status, 201);
  const familyId = createRes.body.family.id;

  for (const m of members) {
    await h.repos.users.upsertProfile(m.uid, {
      email: m.email,
      displayName: m.name,
    });
    const addRes = await request(h.app)
      .post(`/api/families/${familyId}/members`)
      .set(h.auth(parent.token))
      .send({ uid: m.uid, role: m.role ?? 'child', relation: m.relation ?? 'Con' });
    assert.equal(addRes.status, 201);
  }
  return familyId;
}

test('TEST 01: Người dùng 15 tuổi, có giám hộ đã xác nhận -> supervised, khóa tắt chia sẻ thường ngày và ẩn ngày sinh với người khác', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad', 'p1_t01_dad_uid00000001', 'dad01@test.vn', 'Bố Hùng');
  const mom = h.registerToken('mom', 'p1_t01_mom_uid00000002', 'mom01@test.vn', 'Mẹ Lan');
  const kid15 = h.registerToken('kid15', 'p1_t01_kid15_uid000003', 'kid15@test.vn', 'Bé Minh 15');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: dad,
    members: [
      { ...mom, role: 'parent', relation: 'Mẹ' },
      { ...kid15, role: 'child', relation: 'Con trai' },
    ],
  });

  // 1. Con tự khai ngày sinh (sinh 2011-05-10 -> 15 tuổi tại 2026-12-26)
  const setDob = await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(kid15.token))
    .send({ birthDate: '2011-05-10' });
  assert.equal(setDob.status, 200);
  assert.equal(setDob.body.birthDateProfile.ageGroup, AGE_GROUPS.SUPERVISED);
  assert.equal(setDob.body.birthDateProfile.birthDateStatus, BIRTH_DATE_STATUSES.SELF_DECLARED);

  // 2. Bố xác nhận ngày sinh & thiết lập quan hệ giám hộ có sự đồng ý 2 chiều
  const confirmDob = await request(h.app)
    .post(`/api/families/${familyId}/members/${kid15.uid}/birth-date/confirm`)
    .set(h.auth(dad.token))
    .send({ birthDate: '2011-05-10' });
  assert.equal(confirmDob.status, 200);
  assert.equal(confirmDob.body.confirmation.birthDateStatus, BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED);

  const reqG = await request(h.app)
    .post(`/api/users/circle/${kid15.uid}/guardian-request`)
    .set(h.auth(dad.token))
    .send({});
  assert.equal(reqG.status, 200);

  const accG = await request(h.app)
    .post(`/api/users/circle/${dad.uid}/guardian-respond`)
    .set(h.auth(kid15.token))
    .send({ accept: true });
  assert.equal(accG.status, 200);
  assert.equal(accG.body.guardian.guardianLocked, true);

  // 3. Kiểm tra policy trả về từ server
  const polRes = await request(h.app)
    .get(`/api/families/${familyId}/members/${kid15.uid}/guardian-policy`)
    .set(h.auth(dad.token));
  assert.equal(polRes.status, 200);
  const p = polRes.body.guardianPolicy;
  assert.equal(p.ageGroup, AGE_GROUPS.SUPERVISED);
  assert.equal(p.supervisionMode, SUPERVISION_MODES.SUPERVISED);
  assert.equal(p.hasConfirmedGuardian, true);
  assert.equal(p.isBirthDateConfirmed, true);
  assert.equal(p.guardianUid, dad.uid);
  assert.equal(p.effectiveGuardianLocked, true);
  assert.equal(p.canManageOwnLocationSharing, false);
  assert.equal(p.requiresGuardianApprovalForRoutinePause, true);
  assert.equal(p.canPauseForPersonalSafety, true);
  assert.equal(p.canUseEmergencyOnlySharing, false);
  assert.equal(p.canSendSos, true);
  // Tối thiểu hóa dữ liệu: không lộ trường birthDate cho thành viên khác
  assert.equal(Object.hasOwn(polRes.body, 'birthDate'), false);
  assert.equal(Object.hasOwn(p, 'birthDate'), false);

  // 4. Con 15 tuổi không tự tắt chia sẻ thường ngày với Người giám hộ đã xác nhận (Bố),
  // nhưng Mẹ (role=parent nhưng KHÔNG phải guardian đã xác nhận) không tự động có khóa cưỡng chế!
  const blockDad = await request(h.app)
    .patch(`/api/users/circle/${dad.uid}/privacy`)
    .set(h.auth(kid15.token))
    .send({ canViewLocation: false });
  assert.equal(blockDad.status, 403);
  assert.equal(blockDad.body.error, 'GUARDIAN_LOCKED');

  await request(h.app)
    .put('/api/locations/me')
    .set(h.auth(kid15.token))
    .send({ isSharing: false, keepPosForGuardian: true, encryptedPos: 'CIPHER_15YO' });

  const dadLoc = await request(h.app).get(`/api/locations/${kid15.uid}`).set(h.auth(dad.token));
  assert.equal(dadLoc.body.location.encryptedPos, 'CIPHER_15YO');

  const momLoc = await request(h.app).get(`/api/locations/${kid15.uid}`).set(h.auth(mom.token));
  assert.equal(momLoc.body.location.isSharing, false);
  assert.equal(momLoc.body.location.encryptedPos, null);
});

test('TEST 02: Người dùng vừa đủ 16 tuổi -> chuyển sang flexible, chủ động tạm dừng không cần duyệt & không báo mất tín hiệu', async () => {
  const h = buildHarness({ nowIso: '2026-12-26T05:00:00.000Z' }); // 2026-12-26 VN
  const dad = h.registerToken('dad', 'p1_t02_dad_uid00000001', 'dad02@test.vn', 'Bố');
  const teen16 = h.registerToken('teen16', 'p1_t02_teen16_uid00002', 'teen16@test.vn', 'Con 16');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: dad,
    members: [{ ...teen16, role: 'child', relation: 'Con gái' }],
  });

  // Sinh đúng 2010-12-26 -> vừa tròn 16 tuổi hôm nay (2026-12-26)
  await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(teen16.token))
    .send({ birthDate: '2010-12-26' });
  await request(h.app)
    .post(`/api/families/${familyId}/members/${teen16.uid}/birth-date/confirm`)
    .set(h.auth(dad.token))
    .send({});
  await request(h.app)
    .post(`/api/users/circle/${teen16.uid}/guardian-request`)
    .set(h.auth(dad.token))
    .send({});
  const acc16 = await request(h.app)
    .post(`/api/users/circle/${dad.uid}/guardian-respond`)
    .set(h.auth(teen16.token))
    .send({ accept: true });
  assert.equal(acc16.status, 200);
  // 16 tuổi thỏa thuận chia sẻ linh hoạt -> không khóa cứng
  assert.equal(acc16.body.guardian.guardianLocked, false);

  const pol16Res = await request(h.app)
    .get(`/api/families/${familyId}/members/${teen16.uid}/guardian-policy`)
    .set(h.auth(teen16.token));
  const p16 = pol16Res.body.guardianPolicy;
  assert.equal(p16.ageGroup, AGE_GROUPS.FLEXIBLE);
  assert.equal(p16.supervisionMode, SUPERVISION_MODES.FLEXIBLE);
  assert.equal(p16.canManageOwnLocationSharing, true);
  assert.equal(p16.requiresGuardianApprovalForRoutinePause, false);
  assert.equal(p16.notifyGuardianOnRoutinePause, true);
  assert.equal(p16.treatApprovedPauseAsSignalLoss, false);
  assert.equal(p16.canSendSos, true);

  // Teen 16 tuổi chủ động tạm dừng chia sẻ thường ngày mà không cần phụ huynh duyệt,
  // và watchdog quét sau 45 phút KHÔNG coi tạm dừng hợp lệ là mất tín hiệu bất thường.
  await request(h.app)
    .put('/api/locations/me')
    .set(h.auth(teen16.token))
    .send({ isSharing: false, encryptedPos: null });

  const pausePrivacy = await request(h.app)
    .patch(`/api/users/circle/${dad.uid}/privacy`)
    .set(h.auth(teen16.token))
    .send({ canViewLocation: false });
  assert.equal(pausePrivacy.status, 200);

  const sweep = await h.app.locals.familyWatchdog.runOnce(
    new Date('2026-12-26T06:00:00.000Z'),
  );
  assert.equal(
    sweep.signalLost.some((a) => a.childUid === teen16.uid),
    false,
  );
});

test('TEST 03: Người dùng 17 tuổi -> flexible, có quyền tự quản lý tạm dừng chia sẻ thường ngày nhưng chưa dùng emergencyOnlySharing của >= 18', async () => {
  const h = buildHarness({ nowIso: '2026-12-26T05:00:00.000Z' });
  const dad = h.registerToken('dad', 'p1_t03_dad_uid00000001', 'dad03@test.vn', 'Bố');
  const teen17 = h.registerToken('teen17', 'p1_t03_teen17_uid00002', 'teen17@test.vn', 'Con 17');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: dad,
    members: [{ ...teen17, role: 'child', relation: 'Con trai' }],
  });

  await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(teen17.token))
    .send({ birthDate: '2009-04-15' });
  const pol17Res = await request(h.app)
    .get(`/api/families/${familyId}/members/${teen17.uid}/guardian-policy`)
    .set(h.auth(teen17.token));
  const p17 = pol17Res.body.guardianPolicy;
  assert.equal(p17.ageGroup, AGE_GROUPS.FLEXIBLE);
  assert.equal(p17.supervisionMode, SUPERVISION_MODES.FLEXIBLE);
  assert.equal(p17.canManageOwnLocationSharing, true);
  assert.equal(p17.requiresGuardianApprovalForRoutinePause, false);
  assert.equal(p17.canUseEmergencyOnlySharing, false);

  const tryEmergencyOnly = await request(h.app)
    .patch(`/api/families/${familyId}/members/me/sharing-policy`)
    .set(h.auth(teen17.token))
    .send({ emergencyOnlySharing: true });
  assert.equal(tryEmergencyOnly.status, 403);
  assert.equal(tryEmergencyOnly.body.error, 'EMERGENCY_ONLY_SHARING_NOT_ALLOWED');
});

test('TEST 04: Người dùng vừa đủ 18 tuổi -> independent, kết thúc giám hộ bắt buộc và chặn áp đặt lại khóa giám hộ', async () => {
  const h = buildHarness({ nowIso: '2026-12-26T05:00:00.000Z' });
  const mom = h.registerToken('mom', 'p1_t04_mom_uid00000001', 'mom04@test.vn', 'Mẹ');
  const adult18 = h.registerToken('adult18', 'p1_t04_a18_uid00000002', 'a18@test.vn', 'Con 18');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: mom,
    members: [{ ...adult18, role: 'child', relation: 'Con gái' }],
  });

  await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(adult18.token))
    .send({ birthDate: '2008-12-26' });

  const pol18 = (
    await request(h.app)
      .get(`/api/families/${familyId}/members/${adult18.uid}/guardian-policy`)
      .set(h.auth(adult18.token))
  ).body.guardianPolicy;
  assert.equal(pol18.ageGroup, AGE_GROUPS.INDEPENDENT);
  assert.equal(pol18.supervisionMode, SUPERVISION_MODES.INDEPENDENT);
  assert.equal(pol18.canManageOwnLocationSharing, true);
  assert.equal(pol18.requiresGuardianApprovalForRoutinePause, false);
  assert.equal(pol18.canUseEmergencyOnlySharing, true);
  assert.equal(pol18.canSendSos, true);

  const tryGuard18 = await request(h.app)
    .post(`/api/users/circle/${adult18.uid}/guardian-request`)
    .set(h.auth(mom.token))
    .send({});
  assert.equal(tryGuard18.status, 403);
  assert.equal(tryGuard18.body.error, 'INDEPENDENT_ADULT_PRIVACY');
});

test('TEST 05: Người dùng 25 tuổi vẫn giữ vai trò child nhưng có quyền riêng tư độc lập & lựa chọn chỉ chia sẻ vị trí khi phát SOS', async () => {
  const h = buildHarness({ nowIso: '2026-12-26T05:00:00.000Z' });
  const mom = h.registerToken('mom', 'p1_t05_mom_uid00000001', 'mom05@test.vn', 'Mẹ');
  const adult25 = h.registerToken('adult25', 'p1_t05_a25_uid00000002', 'a25@test.vn', 'Con 25');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: mom,
    members: [{ ...adult25, role: 'child', relation: 'Con trai' }],
  });

  await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(adult25.token))
    .send({ birthDate: '2001-03-20' });

  const famRes = await request(h.app).get(`/api/families/${familyId}`).set(h.auth(adult25.token));
  const m25 = famRes.body.family.members.find((m) => m.uid === adult25.uid);
  assert.equal(m25.role, 'child');
  assert.equal(m25.relation, 'Con trai');
  assert.equal(m25.ageGroup, AGE_GROUPS.INDEPENDENT);
  assert.equal(m25.guardianPolicy.supervisionMode, SUPERVISION_MODES.INDEPENDENT);

  await request(h.app)
    .put('/api/locations/me')
    .set(h.auth(adult25.token))
    .send({ isSharing: true, encryptedPos: 'ROUTINE_CIPHER_25YO' });

  const setEmergencyOnly = await request(h.app)
    .patch(`/api/families/${familyId}/members/me/sharing-policy`)
    .set(h.auth(adult25.token))
    .send({ emergencyOnlySharing: true });
  assert.equal(setEmergencyOnly.status, 200);
  assert.equal(setEmergencyOnly.body.member.emergencyOnlySharing, true);

  const momViewRoutine = await request(h.app)
    .get(`/api/locations/${adult25.uid}`)
    .set(h.auth(mom.token));
  assert.equal(momViewRoutine.status, 200);
  assert.equal(momViewRoutine.body.location.isSharing, false);
  assert.equal(momViewRoutine.body.location.encryptedPos, null);
});

test('TEST 06: Tài khoản chưa có ngày sinh -> phân loại unknown, không tự coi là trẻ em hoặc tự tạo quyền giám hộ', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad', 'p1_t06_dad_uid00000001', 'dad06@test.vn', 'Bố');
  const memberNoDob = h.registerToken('nodob', 'p1_t06_nodob_uid000002', 'nodob@test.vn', 'Thành viên chưa khai');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: dad,
    members: [{ ...memberNoDob, role: 'child', relation: 'Con' }],
  });

  const meRes = await request(h.app).get('/api/users/me').set(h.auth(memberNoDob.token));
  assert.equal(meRes.status, 200);
  assert.equal(meRes.body.user.birthDate, null);
  assert.equal(meRes.body.user.birthDateStatus, BIRTH_DATE_STATUSES.UNSET);
  assert.equal(meRes.body.user.ageGroup, AGE_GROUPS.UNKNOWN);

  const polRes = await request(h.app)
    .get(`/api/families/${familyId}/members/${memberNoDob.uid}/guardian-policy`)
    .set(h.auth(dad.token));
  const p = polRes.body.guardianPolicy;
  assert.equal(p.ageGroup, AGE_GROUPS.UNKNOWN);
  assert.equal(p.supervisionMode, SUPERVISION_MODES.UNKNOWN);
  assert.equal(p.hasConfirmedGuardian, false);
  assert.equal(p.effectiveGuardianLocked, false);
  assert.equal(p.canManageOwnLocationSharing, true);
  assert.equal(p.requiresGuardianApprovalForRoutinePause, false);
  assert.equal(p.canSendSos, true);

  // Thành viên unknown tắt quyền xem vị trí với Bố -> thành công, Bố không xem được vị trí
  const blockRes = await request(h.app)
    .patch(`/api/users/circle/${dad.uid}/privacy`)
    .set(h.auth(memberNoDob.token))
    .send({ canViewLocation: false });
  assert.equal(blockRes.status, 200);
});

test('TEST 07: Ngày sinh tương lai, không hợp lệ bị từ chối và ngày nhuận 29/02 tính đúng ranh giới năm nhuận / không nhuận', async () => {
  const h = buildHarness({ nowIso: '2026-12-26T05:00:00.000Z' });
  const u = h.registerToken('u07', 'p1_t07_user_uid0000001', 'u07@test.vn', 'User 07');
  await h.repos.users.upsertProfile(u.uid, { email: u.email, displayName: u.name });

  for (const badDate of [
    '2026-12-27', // Tương lai (1 ngày sau hôm nay tại VN)
    '2030-01-01', // Tương lai xa
    '2025-02-29', // 2025 không phải năm nhuận
    '2024-02-30', // Không tồn tại ngày 30/02
    '2024-13-01', // Tháng 13
    '1850-01-01', // Trước 1900
    '15/05/2010', // Sai định dạng
    '',
  ]) {
    const res = await request(h.app)
      .put('/api/users/me/birth-date')
      .set(h.auth(u.token))
      .send({ birthDate: badDate });
    assert.equal(res.status, 400, `Expected 400 for invalid birthDate=${badDate}`);
    // Không làm lộ giá trị ngày sinh nhạy cảm trong message lỗi
    if (badDate.length >= 8) {
      assert.equal(String(res.body.message ?? '').includes(badDate), false);
    }
  }

  // Kiểm tra ngày nhuận hợp lệ 2008-02-29 ở các ranh giới:
  // - 2024-02-28 (năm nhuận, trước sinh nhật 1 ngày): 15 tuổi -> supervised
  const feb28Leap = parseAndValidateBirthDate('2008-02-29', {
    now: new Date('2024-02-28T05:00:00.000Z'),
  });
  assert.equal(feb28Leap.valid, true);
  assert.equal(feb28Leap.ageYears, 15);
  assert.equal(feb28Leap.ageGroup, AGE_GROUPS.SUPERVISED);

  // - 2024-02-29 (năm nhuận, đúng sinh nhật 29/02): 16 tuổi -> flexible
  const feb29Leap = parseAndValidateBirthDate('2008-02-29', {
    now: new Date('2024-02-29T05:00:00.000Z'),
  });
  assert.equal(feb29Leap.ageYears, 16);
  assert.equal(feb29Leap.ageGroup, AGE_GROUPS.FLEXIBLE);

  // - 2026-02-28 (năm không nhuận, chưa qua ngày 29/02): vẫn 17 tuổi -> flexible
  const feb28NonLeap = parseAndValidateBirthDate('2008-02-29', {
    now: new Date('2026-02-28T05:00:00.000Z'),
  });
  assert.equal(feb28NonLeap.ageYears, 17);
  assert.equal(feb28NonLeap.ageGroup, AGE_GROUPS.FLEXIBLE);

  // - 2026-03-01 (năm không nhuận, sang ngày 01/03): tròn 18 tuổi -> independent
  const mar01NonLeap = parseAndValidateBirthDate('2008-02-29', {
    now: new Date('2026-03-01T05:00:00.000Z'),
  });
  assert.equal(mar01NonLeap.ageYears, 18);
  assert.equal(mar01NonLeap.ageGroup, AGE_GROUPS.INDEPENDENT);

  // Ghi nhận ngày 29/02 hợp lệ qua API
  const okLeap = await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(u.token))
    .send({ birthDate: '2012-02-29' });
  assert.equal(okLeap.status, 200);
  assert.equal(okLeap.body.birthDateProfile.ageGroup, AGE_GROUPS.SUPERVISED);
});

test('TEST 08: Người dùng dưới 16 tuổi nhưng CHƯA có quan hệ giám hộ được xác nhận -> không tự động cấp quyền xem vị trí cho parent', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad', 'p1_t08_dad_uid00000001', 'dad08@test.vn', 'Bố');
  const kid14 = h.registerToken('kid14', 'p1_t08_kid14_uid000002', 'kid14@test.vn', 'Bé 14');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: dad,
    members: [{ ...kid14, role: 'child', relation: 'Con gái' }],
  });

  // Con tự khai 14 tuổi (2012-08-01), ngay cả khi Bố đã xác nhận ngày sinh nhưng CHƯA có quan hệ giám hộ được chấp nhận
  await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(kid14.token))
    .send({ birthDate: '2012-08-01' });
  await request(h.app)
    .post(`/api/families/${familyId}/members/${kid14.uid}/birth-date/confirm`)
    .set(h.auth(dad.token))
    .send({});

  // Chỉ mới gửi guardian-request (pending), con chưa chấp nhận
  await request(h.app)
    .post(`/api/users/circle/${kid14.uid}/guardian-request`)
    .set(h.auth(dad.token))
    .send({});

  const polRes = await request(h.app)
    .get(`/api/families/${familyId}/members/${kid14.uid}/guardian-policy`)
    .set(h.auth(dad.token));
  const p = polRes.body.guardianPolicy;
  assert.equal(p.ageGroup, AGE_GROUPS.SUPERVISED);
  assert.equal(p.hasConfirmedGuardian, false);
  assert.equal(p.supervisionMode, SUPERVISION_MODES.UNKNOWN);
  assert.equal(p.effectiveGuardianLocked, false);
  assert.equal(p.canManageOwnLocationSharing, true);

  // Con tắt chia sẻ với Bố -> Bố KHÔNG xem được vị trí chỉ vì có role='parent'
  const disableRes = await request(h.app)
    .patch(`/api/users/circle/${dad.uid}/privacy`)
    .set(h.auth(kid14.token))
    .send({ canViewLocation: false });
  assert.equal(disableRes.status, 200);

  await request(h.app)
    .put('/api/locations/me')
    .set(h.auth(kid14.token))
    .send({ isSharing: true, encryptedPos: 'CIPHER_KID14_PRIVATE' });

  const dadLoc = await request(h.app).get(`/api/locations/${kid14.uid}`).set(h.auth(dad.token));
  assert.equal(dadLoc.body.location.isSharing, false);
  assert.equal(dadLoc.body.location.encryptedPos, null);
});

test('TEST 09: Phụ huynh không thể tự cấp quyền theo dõi chỉ bằng cách thay đổi vai trò hoặc quan hệ xưng hô', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad', 'p1_t09_dad_uid00000001', 'dad09@test.vn', 'Bố');
  const aunt = h.registerToken('aunt', 'p1_t09_aunt_uid0000002', 'aunt09@test.vn', 'Cô Lan');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: dad,
    members: [{ ...aunt, role: 'parent', relation: 'Người thân' }],
  });

  // Cô Lan tắt chia sẻ vị trí với Bố
  const blockRes = await request(h.app)
    .patch(`/api/users/circle/${dad.uid}/privacy`)
    .set(h.auth(aunt.token))
    .send({ canViewLocation: false });
  assert.equal(blockRes.status, 200);

  await request(h.app)
    .put('/api/locations/me')
    .set(h.auth(aunt.token))
    .send({ isSharing: true, encryptedPos: 'CIPHER_AUNT_PRIVATE' });

  // Bố hạ vai trò Cô Lan xuống 'child' + đổi quan hệ thành 'Con gái' + gọi PATCH /circle/.../relation với isGuardian: true
  const changeRole = await request(h.app)
    .patch(`/api/families/${familyId}/members/${aunt.uid}`)
    .set(h.auth(dad.token))
    .send({ role: 'child', relation: 'Con gái' });
  assert.equal(changeRole.status, 200);
  assert.equal(changeRole.body.member.guardianLocked, false);
  assert.equal(changeRole.body.member.canViewLocation, false);

  const changeRel = await request(h.app)
    .patch(`/api/users/circle/${aunt.uid}/relation`)
    .set(h.auth(dad.token))
    .send({ relation: 'Con gái', isGuardian: true, alertEnabled: true });
  assert.equal(changeRel.status, 200);
  assert.equal(changeRel.body.settings.outgoingGuardianLocked, false);
  assert.equal(changeRel.body.settings.canViewLocation, false);

  // Bố vẫn bị chặn hoàn toàn, không thể đọc được tọa độ E2EE
  const dadPeek = await request(h.app).get(`/api/locations/${aunt.uid}`).set(h.auth(dad.token));
  assert.equal(dadPeek.body.location.isSharing, false);
  assert.equal(dadPeek.body.location.encryptedPos, null);
});

test('TEST 10: Chặn chỉnh sửa ngày sinh trái thẩm quyền (sửa hồ sơ người khác, phụ huynh sửa tuổi người lớn, tự sửa liên tục vượt chính sách)', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad', 'p1_t10_dad_uid00000001', 'dad10@test.vn', 'Bố');
  const adult = h.registerToken('adult', 'p1_t10_adult_uid000002', 'adult10@test.vn', 'Con Lớn 22');
  const minor = h.registerToken('minor', 'p1_t10_minor_uid000003', 'minor10@test.vn', 'Con Nhỏ 14');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: dad,
    members: [
      { ...adult, role: 'child', relation: 'Con trai' },
      { ...minor, role: 'child', relation: 'Con gái' },
    ],
  });

  await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(adult.token))
    .send({ birthDate: '2004-06-01' });

  await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(minor.token))
    .send({ birthDate: '2012-06-01' });

  // 1. Không ai được gọi PUT /api/users/:uid/birth-date của người khác
  const directEdit = await request(h.app)
    .put(`/api/users/${adult.uid}/birth-date`)
    .set(h.auth(dad.token))
    .send({ birthDate: '2014-01-01' });
  assert.equal(directEdit.status, 403);
  assert.equal(directEdit.body.error, 'BIRTH_DATE_OWNER_ONLY');

  // 2. Phụ huynh không thể tự sửa ngày sinh của người trưởng thành để áp đặt giám hộ
  const parentEditAdult = await request(h.app)
    .put(`/api/families/${familyId}/members/${adult.uid}/birth-date`)
    .set(h.auth(dad.token))
    .send({ birthDate: '2014-01-01' });
  assert.equal(parentEditAdult.status, 403);
  assert.equal(parentEditAdult.body.error, 'ADULT_BIRTH_DATE_PROTECTED');

  const parentConfirmAdult = await request(h.app)
    .post(`/api/families/${familyId}/members/${adult.uid}/birth-date/confirm`)
    .set(h.auth(dad.token))
    .send({});
  assert.equal(parentConfirmAdult.status, 403);
  assert.equal(parentConfirmAdult.body.error, 'ADULT_BIRTH_DATE_PROTECTED');

  // 3. Con không thể sửa hoặc xác nhận ngày sinh của phụ huynh / anh chị
  const childEditDad = await request(h.app)
    .put(`/api/families/${familyId}/members/${dad.uid}/birth-date`)
    .set(h.auth(minor.token))
    .send({ birthDate: '2015-01-01' });
  assert.equal(childEditDad.status, 403);

  // 4. Phụ huynh không thể truyền một ngày sinh khác khi gọi confirm của con nhỏ
  const mismatchConfirm = await request(h.app)
    .post(`/api/families/${familyId}/members/${minor.uid}/birth-date/confirm`)
    .set(h.auth(dad.token))
    .send({ birthDate: '2015-01-01' });
  assert.equal(mismatchConfirm.status, 403);
  assert.equal(mismatchConfirm.body.error, 'BIRTH_DATE_MODIFICATION_FORBIDDEN');

  // 5. Người dùng không thể tự sửa ngày sinh liên tục (chống đổi sang >=18 để vượt chính sách)
  const churnChange = await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(minor.token))
    .send({ birthDate: '2000-01-01' });
  assert.equal(churnChange.status, 403);
  assert.equal(churnChange.body.error, 'BIRTH_DATE_CHANGE_COOLDOWN');

  // 6. Sau khi phụ huynh xác nhận hợp lệ, kể cả qua 1 năm sau con cũng không thể tự ý đổi ngày sinh
  const okConfirm = await request(h.app)
    .post(`/api/families/${familyId}/members/${minor.uid}/birth-date/confirm`)
    .set(h.auth(dad.token))
    .send({ birthDate: '2012-06-01' });
  assert.equal(okConfirm.status, 200);

  h.setNow('2027-07-01T05:00:00.000Z');
  const changeAfterConfirmed = await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(minor.token))
    .send({ birthDate: '2000-01-01' });
  assert.equal(changeAfterConfirmed.status, 403);
  assert.equal(changeAfterConfirmed.body.error, 'BIRTH_DATE_CONFIRMED_LOCKED');
});

test('TEST 11: Tự động chuyển nhóm tuổi trên server đúng tại ranh giới sinh nhật (15 -> 16 -> 18) không cần sửa hồ sơ, bảo toàn gia đình', async () => {
  // Bắt đầu tại ngày 2024-12-25 (1 ngày trước sinh nhật 16 tuổi của bé sinh 2008-12-26)
  const h = buildHarness({ nowIso: '2024-12-25T05:00:00.000Z' });
  const mom = h.registerToken('mom', 'p1_t11_mom_uid00000001', 'mom11@test.vn', 'Mẹ');
  const child = h.registerToken('child', 'p1_t11_child_uid000002', 'child11@test.vn', 'Bé Lan');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: mom,
    members: [{ ...child, role: 'child', relation: 'Con gái' }],
  });

  await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(child.token))
    .send({ birthDate: '2008-12-26' });
  await request(h.app)
    .post(`/api/families/${familyId}/members/${child.uid}/birth-date/confirm`)
    .set(h.auth(mom.token))
    .send({});
  await request(h.app)
    .post(`/api/users/circle/${child.uid}/guardian-request`)
    .set(h.auth(mom.token))
    .send({});
  await request(h.app)
    .post(`/api/users/circle/${mom.uid}/guardian-respond`)
    .set(h.auth(child.token))
    .send({ accept: true });

  // Giai đoạn A: 2024-12-25 -> 15 tuổi (supervised, bị khóa tắt chia sẻ)
  let pol = (
    await request(h.app)
      .get(`/api/families/${familyId}/members/${child.uid}/guardian-policy`)
      .set(h.auth(child.token))
  ).body.guardianPolicy;
  assert.equal(pol.ageGroup, AGE_GROUPS.SUPERVISED);
  assert.equal(pol.supervisionMode, SUPERVISION_MODES.SUPERVISED);
  assert.equal(pol.effectiveGuardianLocked, true);

  // Giai đoạn B: Sang đúng ngày sinh nhật 16 tuổi tại VN (2024-12-26T00:05:00+07:00 = 2024-12-25T17:05:00.000Z)
  h.setNow('2024-12-25T17:05:00.000Z');
  pol = (
    await request(h.app)
      .get(`/api/families/${familyId}/members/${child.uid}/guardian-policy`)
      .set(h.auth(child.token))
  ).body.guardianPolicy;
  assert.equal(pol.ageGroup, AGE_GROUPS.FLEXIBLE);
  assert.equal(pol.supervisionMode, SUPERVISION_MODES.FLEXIBLE);
  assert.equal(pol.requiresGuardianApprovalForRoutinePause, false);
  assert.equal(pol.notifyGuardianOnRoutinePause, true);

  // Giai đoạn C: 1 ngày trước sinh nhật 18 tuổi (2026-12-25 tại VN) -> vẫn flexible
  h.setNow('2026-12-25T05:00:00.000Z');
  pol = (
    await request(h.app)
      .get(`/api/families/${familyId}/members/${child.uid}/guardian-policy`)
      .set(h.auth(child.token))
  ).body.guardianPolicy;
  assert.equal(pol.ageGroup, AGE_GROUPS.FLEXIBLE);

  // Giai đoạn D: Đúng ngày sinh nhật 18 tuổi tại VN (2026-12-26T00:05:00+07:00 = 2026-12-25T17:05:00.000Z)
  h.setNow('2026-12-25T17:05:00.000Z');
  const famAfter18 = (
    await request(h.app).get(`/api/families/${familyId}`).set(h.auth(child.token))
  ).body.family;
  const member18 = famAfter18.members.find((m) => m.uid === child.uid);
  assert.ok(member18, 'Không tự xóa thành viên khỏi gia đình khi đủ 18 tuổi');
  assert.equal(member18.relation, 'Con gái', 'Không tự ý đổi quan hệ xưng hô');
  assert.equal(member18.role, 'child');
  assert.equal(member18.ageGroup, AGE_GROUPS.INDEPENDENT);
  assert.equal(member18.guardianLocked, false);
  assert.equal(member18.guardianPolicy.supervisionMode, SUPERVISION_MODES.INDEPENDENT);
  assert.equal(member18.guardianPolicy.canUseEmergencyOnlySharing, true);

  // Khi đủ 18 tuổi, người dùng hoàn toàn tự tắt được quyền xem vị trí mà không bị chặn bởi cờ khóa cũ trong DB
  const offRes = await request(h.app)
    .patch(`/api/users/circle/${mom.uid}/privacy`)
    .set(h.auth(child.token))
    .send({ canViewLocation: false });
  assert.equal(offRes.status, 200);
  assert.equal(offRes.body.settings.canViewLocation, false);
});

test('TEST 12: Mọi nhóm tuổi đều có quyền phát SOS kể cả khi tắt chia sẻ thường ngày; kết thúc SOS không tự bật lại chia sẻ thường ngày', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad', 'p1_t12_dad_uid00000001', 'dad12@test.vn', 'Bố');
  const u15 = h.registerToken('u15', 'p1_t12_u15_uid00000002', 'u15@test.vn', 'Con 15');
  const u17 = h.registerToken('u17', 'p1_t12_u17_uid00000003', 'u17@test.vn', 'Con 17');
  const u22 = h.registerToken('u22', 'p1_t12_u22_uid00000004', 'u22@test.vn', 'Con 22');
  const uUnk = h.registerToken('uunk', 'p1_t12_unk_uid0000005', 'unk@test.vn', 'Con Unknown');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: dad,
    members: [
      { ...u15, role: 'child', relation: 'Con út' },
      { ...u17, role: 'child', relation: 'Con thứ' },
      { ...u22, role: 'child', relation: 'Con cả' },
      { ...uUnk, role: 'child', relation: 'Con nuôi' },
    ],
  });

  await request(h.app).put('/api/users/me/birth-date').set(h.auth(u15.token)).send({ birthDate: '2011-06-01' });
  await request(h.app).put('/api/users/me/birth-date').set(h.auth(u17.token)).send({ birthDate: '2009-06-01' });
  await request(h.app).put('/api/users/me/birth-date').set(h.auth(u22.token)).send({ birthDate: '2004-06-01' });

  // Con 22 tuổi tắt chia sẻ thường ngày + bật chỉ chia sẻ khi phát SOS
  await request(h.app)
    .put('/api/locations/me')
    .set(h.auth(u22.token))
    .send({ isSharing: false, encryptedPos: null });
  await request(h.app)
    .patch(`/api/families/${familyId}/members/me/sharing-policy`)
    .set(h.auth(u22.token))
    .send({ canViewLocation: false, emergencyOnlySharing: true });

  for (const [idx, sender] of [dad, u15, u17, u22, uUnk].entries()) {
    const sosId = `sos_p1_t12_${idx}`;
    const sosRes = await request(h.app)
      .post('/api/sos-events')
      .set(h.auth(sender.token))
      .send({
        sosId,
        familyId,
        triggerSource: 'manual',
        encryptedEvent: `ENC_SOS_EVENT_${idx}`,
        encryptedLocation: `ENC_SOS_LOC_OPTIONAL_GPS_${idx}`,
        nonce: `nonce_t12_${idx}`,
      });
    assert.equal(sosRes.status, 201, `SOS must succeed for ${sender.name}`);

    const resolveRes = await request(h.app)
      .patch(`/api/sos-events/${sosId}`)
      .set(h.auth(sender.token))
      .send({ status: 'resolved' });
    assert.equal(resolveRes.status, 200);
  }

  // Sau khi SOS kết thúc, chia sẻ thường ngày của u22 vẫn giữ nguyên trạng thái ĐÃ TẮT (không tự bật lại)
  const dadCheckU22Loc = await request(h.app)
    .get(`/api/locations/${u22.uid}`)
    .set(h.auth(dad.token));
  assert.equal(dadCheckU22Loc.body.location.isSharing, false);
  assert.equal(dadCheckU22Loc.body.location.encryptedPos, null);

  const famCheck = await request(h.app).get(`/api/families/${familyId}`).set(h.auth(u22.token));
  const m22 = famCheck.body.family.members.find((m) => m.uid === u22.uid);
  assert.equal(m22.canViewLocation, false);
  assert.equal(m22.emergencyOnlySharing, true);
});

test('TEST 13: Giữ nguyên chính sách hỗ trợ tự nguyện cho người cao tuổi (role=elder, 72 tuổi không bị hủy giám hộ bởi quy tắc tuổi trẻ em)', async () => {
  const h = buildHarness();
  const son = h.registerToken('son', 'p1_t13_son_uid00000001', 'son13@test.vn', 'Con Hùng');
  const grandma = h.registerToken('grandma', 'p1_t13_elder_uid00002', 'elder13@test.vn', 'Bà Nội');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: son,
    members: [{ ...grandma, role: 'elder', relation: 'Bà' }],
  });

  // Bà Nội 72 tuổi (sinh 1954-03-10 -> ageGroup = independent)
  await request(h.app)
    .put('/api/users/me/birth-date')
    .set(h.auth(grandma.token))
    .send({ birthDate: '1954-03-10' });

  // Vẫn cho phép thiết lập giám hộ hỗ trợ tự nguyện cho elder (không bị chặn bởi INDEPENDENT_ADULT_PRIVACY của role child)
  const reqG = await request(h.app)
    .post(`/api/users/circle/${grandma.uid}/guardian-request`)
    .set(h.auth(son.token))
    .send({});
  assert.equal(reqG.status, 200);

  const accG = await request(h.app)
    .post(`/api/users/circle/${son.uid}/guardian-respond`)
    .set(h.auth(grandma.token))
    .send({ accept: true });
  assert.equal(accG.status, 200);
  assert.equal(accG.body.guardian.guardianLocked, true);

  const polRes = await request(h.app)
    .get(`/api/families/${familyId}/members/${grandma.uid}/guardian-policy`)
    .set(h.auth(son.token));
  assert.equal(polRes.body.guardianPolicy.ageGroup, AGE_GROUPS.INDEPENDENT);
  assert.equal(polRes.body.guardianPolicy.supervisionMode, SUPERVISION_MODES.ELDER_SUPPORT);
  assert.equal(polRes.body.guardianPolicy.effectiveGuardianLocked, true);

  // Check-in buổi sáng của Ông/Bà vẫn hoạt động bình thường
  const checkinRes = await request(h.app)
    .post(`/api/families/${familyId}/elder-checkin`)
    .set(h.auth(grandma.token))
    .send({ note: 'Bà khỏe' });
  assert.ok([200, 201].includes(checkinRes.status));
  assert.equal(checkinRes.body.checkin.elderUid, grandma.uid);
});

test('TEST 14: PostgreSQL thật và Memory repository cho kết quả chính sách, phân quyền và ẩn ngày sinh hoàn toàn nhất quán', async () => {
  const pgDb = createPostgresDb();
  const canConnectPg = await pgDb.ping().catch(() => false);
  assert.equal(canConnectPg, true, 'PostgreSQL test connection must be available');

  const testPrefix = `p1_t14_${Date.now()}_`;
  const uidsToCleanup = [
    `${testPrefix}parent`,
    `${testPrefix}kid15`,
    `${testPrefix}teen17`,
    `${testPrefix}adult20`,
    `${testPrefix}legacy`,
  ];
  let createdPgFamilyId = null;

  async function runScenarioOnRepos(reposFactory, label) {
    let clock = new Date(FIXED_NOW_ISO);
    const repos = reposFactory(() => clock);
    const h = buildHarness({ customRepos: repos });
    const p = h.registerToken('p', uidsToCleanup[0], `${label}_p@test.vn`, 'Phụ huynh');
    const c15 = h.registerToken('c15', uidsToCleanup[1], `${label}_15@test.vn`, 'Con 15');
    const c17 = h.registerToken('c17', uidsToCleanup[2], `${label}_17@test.vn`, 'Con 17');
    const c20 = h.registerToken('c20', uidsToCleanup[3], `${label}_20@test.vn`, 'Con 20');
    const cLeg = h.registerToken('cLeg', uidsToCleanup[4], `${label}_leg@test.vn`, 'Con Legacy');

    const familyId = await bootstrapFamilyWithMembers(h, {
      parent: p,
      members: [
        { ...c15, role: 'child', relation: 'Con út' },
        { ...c17, role: 'child', relation: 'Con thứ' },
        { ...c20, role: 'child', relation: 'Con lớn' },
        { ...cLeg, role: 'child', relation: 'Con cũ' }, // TEST 15: dữ liệu cũ không có birth_date
      ],
    });
    if (label === 'pg') createdPgFamilyId = familyId;

    await request(h.app).put('/api/users/me/birth-date').set(h.auth(c15.token)).send({ birthDate: '2011-02-10' });
    await request(h.app).post(`/api/families/${familyId}/members/${c15.uid}/birth-date/confirm`).set(h.auth(p.token)).send({});
    await request(h.app).post(`/api/users/circle/${c15.uid}/guardian-request`).set(h.auth(p.token)).send({});
    await request(h.app).post(`/api/users/circle/${p.uid}/guardian-respond`).set(h.auth(c15.token)).send({ accept: true });

    const pausePath = '/api/families/' + familyId + '/location-break';
    const pause = body => request(h.app).post(pausePath).set(h.auth(c15.token)).send(body);
    await pause({action:'safety'}).expect(200);
    assert.equal(await h.repos.families.canViewerSeeRoutineLocation(p.uid,c15.uid),false);
    const own = await request(h.app).get('/api/families/me').set(h.auth(c15.token)).expect(200);
    assert.equal(own.body.families[0].members.find(m=>m.uid===c15.uid).hideEmergencyPosition,true);
    await pause({action:'resume'}).expect(200);
    assert.equal(await h.repos.families.canViewerSeeRoutineLocation(p.uid,c15.uid),true);

    await request(h.app).put('/api/users/me/birth-date').set(h.auth(c17.token)).send({ birthDate: '2009-09-09' });
    await request(h.app).put('/api/users/me/birth-date').set(h.auth(c20.token)).send({ birthDate: '2006-01-15' });
    await request(h.app)
      .patch(`/api/families/${familyId}/members/me/sharing-policy`)
      .set(h.auth(c20.token))
      .send({ emergencyOnlySharing: true });

    const famRes = await request(h.app).get(`/api/families/${familyId}`).set(h.auth(p.token));
    assert.equal(famRes.status, 200);

    // Chuẩn hóa snapshot chính sách để so sánh đối xứng 1-1 giữa Memory và PostgreSQL
    return famRes.body.family.members.map((m) => ({
      uid: m.uid,
      role: m.role,
      ageGroup: m.ageGroup,
      guardianLocked: m.guardianLocked,
      emergencyOnlySharing: m.emergencyOnlySharing,
      hasBirthDateFieldLeaked: Object.hasOwn(m, 'birthDate'),
      guardianPolicy: m.guardianPolicy,
    }));
  }

  try {
    const memSnapshot = await runScenarioOnRepos(
      (nowProvider) => createMemoryRepositories({ nowProvider }),
      'mem',
    );
    const pgSnapshot = await runScenarioOnRepos(
      (nowProvider) => createPostgresRepositories(pgDb, { nowProvider }),
      'pg',
    );

    assert.deepEqual(pgSnapshot, memSnapshot);
  } finally {
    // Dọn sạch dữ liệu kiểm thử cô lập trên PostgreSQL, tuyệt đối không chạm demo_m1 / demo_m2
    if (createdPgFamilyId) {
      await pgDb.query('DELETE FROM families WHERE family_id = $1', [createdPgFamilyId]).catch(() => {});
    }
    await pgDb.query('DELETE FROM users WHERE uid = ANY($1)', [uidsToCleanup]).catch(() => {});
    await pgDb.close?.().catch(() => {});
  }
});

test('TEST 15: Client cũ và dữ liệu cũ không có thông tin tuổi vẫn hoạt động an toàn (tương thích ngược)', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad', 'p1_t15_dad_uid00000001', 'dad15@test.vn', 'Bố');
  const legacyKid = h.registerToken('leg', 'p1_t15_leg_uid00000002', 'leg15@test.vn', 'Con Client Cũ');

  const familyId = await bootstrapFamilyWithMembers(h, {
    parent: dad,
    members: [{ ...legacyKid, role: 'child', relation: 'Con' }],
  });

  // Client cũ gọi PUT /api/users/me không kèm birthDate -> không lỗi, giữ unknown
  const putOldMe = await request(h.app)
    .put('/api/users/me')
    .set(h.auth(legacyKid.token))
    .send({ displayName: 'Con Client Cũ V1' });
  assert.equal(putOldMe.status, 200);
  assert.equal(putOldMe.body.user.ageGroup, AGE_GROUPS.UNKNOWN);
  assert.equal(putOldMe.body.user.birthDate, null);

  // Client cũ thiết lập giám hộ tường minh qua guardian-request / guardian-respond vẫn được bảo toàn
  const reqG = await request(h.app)
    .post(`/api/users/circle/${legacyKid.uid}/guardian-request`)
    .set(h.auth(dad.token))
    .send({});
  assert.equal(reqG.status, 200);
  const accG = await request(h.app)
    .post(`/api/users/circle/${dad.uid}/guardian-respond`)
    .set(h.auth(legacyKid.token))
    .send({ accept: true });
  assert.equal(accG.status, 200);
  assert.equal(accG.body.guardian.guardianLocked, true);

  // Đánh giá hàm thuần trên bản ghi cũ thiếu toàn bộ cột mới
  const rawLegacyPolicy = evaluateMemberGuardianPolicy({
    member: { uid: 'old_client_uid', role: 'child' },
    user: {},
    now: new Date(FIXED_NOW_ISO),
  });
  assert.equal(rawLegacyPolicy.ageGroup, AGE_GROUPS.UNKNOWN);
  assert.equal(rawLegacyPolicy.supervisionMode, SUPERVISION_MODES.UNKNOWN);
  assert.equal(rawLegacyPolicy.canSendSos, true);
  assert.ok(familyId);
});

test('Pause requests require the exact guardian, are single-use and never involve SOS', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad','pause_dad_uid00000001','dad@pause.vn','Bố');
  const mom = h.registerToken('mom','pause_mom_uid00000002','mom@pause.vn','Mẹ');
  const child = h.registerToken('kid','pause_kid_uid00000003','kid@pause.vn','Lan');
  const id = await bootstrapFamilyWithMembers(h,{parent:dad,members:[{...mom,role:'parent'},child]});
  const base = '/api/families/'+id;
  const post = (u, path, body) => request(h.app).post(path).set(h.auth(u.token)).send(body);
  const change = (u,body) => post(u,base+'/location-break',body);
  const dob = {birthDate:'2011-05-10'};
  await request(h.app).put('/api/users/me/birth-date').set(h.auth(child.token)).send(dob).expect(200);
  await post(dad,base+'/members/'+child.uid+'/birth-date/confirm',dob).expect(200);
  await post(dad,'/api/users/circle/'+child.uid+'/guardian-request',{}).expect(200);
  await post(child,'/api/users/circle/'+dad.uid+'/guardian-respond',{accept:true}).expect(200);
  const visible = () => h.repos.families.canViewerSeeRoutineLocation(dad.uid,child.uid);
  await change(child,{action:'pause',minutes:60}).expect(200);
  assert.equal(await visible(),true);
  const inbox = await request(h.app).get(base+'/location-break').set(h.auth(dad.token)).expect(200);
  const decision = {action:'approve',uid:child.uid,requestId:inbox.body.requests[0].id};
  await change(mom,decision).expect(403);
  await change(dad,decision).expect(200);
  await change(dad,decision).expect(409);
  assert.equal(await visible(),false);
  await change(child,{action:'resume'}).expect(200);
  assert.equal(await visible(),true);
  await change(child,{action:'safety'}).expect(200);
  assert.equal(await visible(),false);
  await change(dad,{uid:child.uid,action:'resume'}).expect(403);
});

test('Flexible pause notifies only the guardian and private stop keeps its reason private', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad','flex_dad_uid00000001','dad@flex.vn','Bố');
  const child = h.registerToken('kid','flex_kid_uid00000003','kid@flex.vn','Lan');
  const id = await bootstrapFamilyWithMembers(h,{parent:dad,members:[child]});
  const path = '/api/families/'+id+'/location-break';
  const post = (u, url, body) => request(h.app).post(url).set(h.auth(u.token)).send(body);
  await request(h.app).put('/api/users/me/birth-date').set(h.auth(child.token)).send({birthDate:'2009-04-15'}).expect(200);
  await post(dad,'/api/users/circle/'+child.uid+'/guardian-request',{}).expect(200);
  await post(child,'/api/users/circle/'+dad.uid+'/guardian-respond',{accept:true}).expect(200);
  await post(child,path,{action:'pause',minutes:0}).expect(200);
  const notices = () => h.emitted.filter(e=>e.event==='family:privacy-notice').map(e=>e.target);
  assert.deepEqual(notices(),['user:'+dad.uid]);
  assert.equal(await h.repos.families.canViewerSeeRoutineLocation(dad.uid,child.uid),false);
  await post(child,path,{action:'safety'}).expect(200);
  assert.equal(notices().length,1);
  await request(h.app).post('/api/geofence-events').set(h.auth(child.token))
    .send({action:'exit',fenceName:'Nhà',encryptedEvent:'sample'}).expect(204);
  const result = await request(h.app).put('/api/locations/me').set(h.auth(child.token))
    .send({isSharing:true,encryptedPos:'sample'}).expect(200);
  assert.equal(result.body.location.isSharing,false);
  assert.equal(result.body.location.encryptedPos,null);
  const member = async u => (await request(h.app).get('/api/families/me').set(h.auth(u.token)).expect(200)).body.families[0].members.find(m=>m.uid===child.uid);
  assert.equal((await member(child)).hideEmergencyPosition,true);
  assert.equal((await member(dad)).hideEmergencyPosition,undefined);
  await post(child,path,{action:'resume'}).expect(200);
  assert.equal(await h.repos.families.canViewerSeeRoutineLocation(dad.uid,child.uid),true);
});

test('Adult child can choose SOS only, restore and let a timed break expire', async () => {
  const h = buildHarness();
  const dad = h.registerToken('dad','adult_dad_uid00000001','dad@adult.vn','Bố');
  const child = h.registerToken('kid','adult_kid_uid00000003','kid@adult.vn','Lan');
  const id = await bootstrapFamilyWithMembers(h,{parent:dad,members:[child]});
  const path = '/api/families/'+id+'/location-break';
  const change = body => request(h.app).post(path).set(h.auth(child.token)).send(body);
  await request(h.app).put('/api/users/me/birth-date').set(h.auth(child.token)).send({birthDate:'2008-12-26'}).expect(200);
  const visible = () => h.repos.families.canViewerSeeRoutineLocation(dad.uid,child.uid);
  await change({action:'sos'}).expect(200);
  assert.equal(await visible(),false);
  await change({action:'resume'}).expect(200);
  assert.equal(await visible(),true);
  await change({action:'pause',minutes:10}).expect(400);
  await change({action:'pause',minutes:30}).expect(200);
  const pause = await h.repos.families.readLocationBreak(id,child.uid);
  h.setNow(new Date(Date.parse(pause.until)-1000).toISOString());
  assert.equal(await visible(),false);
  h.setNow(pause.until);
  assert.equal(await visible(),true);
  assert.ok(!h.emitted.some(e=>e.event==='family:privacy-notice'));
});
