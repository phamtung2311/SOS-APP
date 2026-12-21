import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { createSecurityTelemetryService } from '../src/services/securityTelemetryService.js';

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'alice-token') {
      return { uid: 'alice_uid', email: 'alice@family.vn', name: 'Alice Nguyen' };
    }
    if (token === 'bob-token') {
      return { uid: 'bob_uid', email: 'bob@family.vn', name: 'Bob Tran' };
    }
    if (token === 'admin-token') {
      return { uid: 'admin_uid', email: 'admin@atbm.vn', name: 'SOC Admin' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

test('Community Risks lifecycle: pending -> XSS sanitization -> Admin approve (anonymous public view) -> revoke', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('alice_uid', {
    email: 'alice@family.vn',
    displayName: 'Alice Nguyen',
  });
  await repos.users.upsertProfile('bob_uid', {
    email: 'bob@family.vn',
    displayName: 'Bob Tran',
  });
  await repos.users.upsertProfile('admin_uid', {
    email: 'admin@atbm.vn',
    displayName: 'SOC Admin',
  });
  await repos.users.setRole('admin_uid', 'admin');

  const emittedSocPending = [];
  const emittedCommunityUpdates = [];
  const realtime = {
    emitToUsers() {},
    emitToSoc(event, payload) {
      if (event === 'soc:community_risk_pending') emittedSocPending.push(payload);
    },
    emitCommunityRiskUpdate(payload) {
      emittedCommunityUpdates.push(payload);
    },
  };
  const telemetry = createSecurityTelemetryService({ repos, realtime });
  const app = createApp({
    repos,
    realtime,
    telemetryService: telemetry,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  // 1) Invalid inputs rejected with 400
  const badCat = await request(app)
    .post('/api/community-risks')
    .set('Authorization', 'Bearer alice-token')
    .send({
      category: 'alien_invasion',
      severity: 'HIGH',
      title: 'Invalid category',
      lat: 21.0285,
      lng: 105.8542,
    });
  assert.equal(badCat.status, 400);

  const badCoord = await request(app)
    .post('/api/community-risks')
    .set('Authorization', 'Bearer alice-token')
    .send({
      category: 'flood',
      severity: 'HIGH',
      title: 'Out of bounds coord',
      lat: 120.5,
      lng: 105.8542,
    });
  assert.equal(badCoord.status, 400);

  // 2) Submit valid report with HTML/XSS payload -> sanitized and starts as `pending`
  const createRes = await request(app)
    .post('/api/community-risks')
    .set('Authorization', 'Bearer alice-token')
    .send({
      category: 'flood',
      severity: 'HIGH',
      title: '<script>alert(1)</script>Ngập sâu <b>Nguyễn Trãi</b>',
      description: '<img src=x onerror=alert(2)>Nước ngập 50cm giờ cao điểm',
      lat: 20.9955,
      lng: 105.8051,
      radiusMeters: 300,
    });
  assert.equal(createRes.status, 201);
  const reportId = createRes.body.report.id;
  assert.equal(createRes.body.report.status, 'pending');
  assert.equal(createRes.body.report.title, 'Ngập sâu Nguyễn Trãi');
  assert.equal(createRes.body.report.description, 'Nước ngập 50cm giờ cao điểm');
  assert.equal(emittedSocPending.length, 1);

  // 3) Pending report MUST NOT appear in public GET /api/community-risks
  const publicBefore = await request(app)
    .get('/api/community-risks')
    .set('Authorization', 'Bearer bob-token');
  assert.equal(publicBefore.status, 200);
  assert.equal(publicBefore.body.risks.length, 0);

  // Reporter can view own pending report
  const mineRes = await request(app)
    .get('/api/community-risks/mine')
    .set('Authorization', 'Bearer alice-token');
  assert.equal(mineRes.status, 200);
  assert.equal(mineRes.body.reports.length, 1);
  assert.equal(mineRes.body.reports[0].status, 'pending');

  // 4) Regular user blocked from Admin moderation endpoint with 403
  const bobAdminRes = await request(app)
    .get('/api/admin/community-risks')
    .set('Authorization', 'Bearer bob-token');
  assert.equal(bobAdminRes.status, 403);

  // 5) Admin views pending list (with reporterUid for anti-spam) & approves
  const adminList = await request(app)
    .get('/api/admin/community-risks?status=pending')
    .set('Authorization', 'Bearer admin-token');
  assert.equal(adminList.status, 200);
  assert.equal(adminList.body.reports.length, 1);
  assert.equal(adminList.body.reports[0].reporterUid, 'alice_uid');

  const approveRes = await request(app)
    .patch(`/api/admin/community-risks/${reportId}/review`)
    .set('Authorization', 'Bearer admin-token')
    .send({ status: 'approved', reviewNote: 'Đã xác minh thực tế' });
  assert.equal(approveRes.status, 200);
  assert.equal(approveRes.body.report.status, 'approved');
  assert.equal(approveRes.body.report.reviewedBy, 'admin_uid');
  assert.equal(emittedCommunityUpdates.length, 1);
  assert.equal(emittedCommunityUpdates[0].action, 'approved');

  // 6) Public GET returns approved risk in coarse bbox WITHOUT reporterUid / email / name
  const publicAfter = await request(app)
    .get('/api/community-risks?minLat=20.95&maxLat=21.05&minLng=105.75&maxLng=105.85')
    .set('Authorization', 'Bearer bob-token');
  assert.equal(publicAfter.status, 200);
  assert.equal(publicAfter.body.risks.length, 1);
  const pubRisk = publicAfter.body.risks[0];
  assert.equal(pubRisk.id, reportId);
  assert.equal(pubRisk.reporterUid, undefined);
  assert.equal(pubRisk.reporter_uid, undefined);
  assert.equal(pubRisk.email, undefined);
  assert.equal(JSON.stringify(pubRisk).includes('alice_uid'), false);

  // Verify audit telemetry COMMUNITY_RISK_REVIEWED recorded
  const auditEvents = await repos.securityEvents.list({
    eventType: 'COMMUNITY_RISK_REVIEWED',
  });
  assert.equal(auditEvents.length, 1);
  assert.equal(auditEvents[0].severity, 'LOW');

  // 7) Admin revokes -> immediately disappears from public GET
  const revokeRes = await request(app)
    .patch(`/api/admin/community-risks/${reportId}/review`)
    .set('Authorization', 'Bearer admin-token')
    .send({ status: 'revoked', reviewNote: 'Nước đã rút' });
  assert.equal(revokeRes.status, 200);
  assert.equal(revokeRes.body.report.status, 'revoked');

  const publicAfterRevoke = await request(app)
    .get('/api/community-risks')
    .set('Authorization', 'Bearer bob-token');
  assert.equal(publicAfterRevoke.status, 200);
  assert.equal(publicAfterRevoke.body.risks.length, 0);
});

test('Community Risks anti-spam rate limit returns 429 and emits RATE_LIMIT_HIT telemetry', async () => {
  const repos = createMemoryRepositories();
  const telemetry = createSecurityTelemetryService({ repos });
  const app = createApp({
    repos,
    telemetryService: telemetry,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: true,
    communityRiskRateLimitOptions: { windowMs: 60_000, max: 2 },
  });

  const payload = {
    category: 'poor_lighting',
    severity: 'MEDIUM',
    title: 'Đoạn đường tối thiếu đèn',
    lat: 21.01,
    lng: 105.82,
  };

  const r1 = await request(app)
    .post('/api/community-risks')
    .set('Authorization', 'Bearer alice-token')
    .send(payload);
  assert.equal(r1.status, 201);

  const r2 = await request(app)
    .post('/api/community-risks')
    .set('Authorization', 'Bearer alice-token')
    .send(payload);
  assert.equal(r2.status, 201);

  const r3 = await request(app)
    .post('/api/community-risks')
    .set('Authorization', 'Bearer alice-token')
    .send(payload);
  assert.equal(r3.status, 429);
  assert.equal(r3.body.error, 'COMMUNITY_RISK_RATE_LIMITED');

  const rlEvents = await repos.securityEvents.list({ eventType: 'RATE_LIMIT_HIT' });
  assert.ok(rlEvents.length >= 1);
  assert.equal(rlEvents[0].metadata.limiter, 'community_risk_submit');
});

test('postgresRepositories.communityRisks executes parameterized SQL and strips reporter_uid on public query', async () => {
  const queries = [];
  const mockDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (/INSERT INTO community_risk_reports/i.test(sql)) {
        return [{
          id: params[0],
          reporter_uid: params[1],
          category: params[2],
          severity: params[3],
          title: params[4],
          description: params[5],
          lat: params[6],
          lng: params[7],
          radius_meters: params[8],
          status: 'pending',
          reviewed_by: null,
          review_note: null,
          reviewed_at: null,
          expires_at: params[9],
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        }];
      }
      if (/FROM community_risk_reports/i.test(sql) && /status = 'approved'/i.test(sql)) {
        return [{
          id: 'risk_pg_1',
          category: 'accident',
          severity: 'HIGH',
          title: 'Va chạm giao thông',
          description: 'Kẹt xe cục bộ',
          lat: 21.0285,
          lng: 105.8542,
          radius_meters: 250,
          expires_at: new Date(Date.now() + 86400_000).toISOString(),
          created_at: new Date().toISOString(),
        }];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(mockDb);
    },
  };

  const pgRepos = createPostgresRepositories(mockDb);
  const created = await pgRepos.communityRisks.create({
    id: 'risk_pg_1',
    reporterUid: 'alice_uid',
    category: 'accident',
    severity: 'HIGH',
    title: 'Va chạm giao thông',
    description: 'Kẹt xe cục bộ',
    lat: 21.0285,
    lng: 105.8542,
    radiusMeters: 250,
    expiresAt: new Date(Date.now() + 86400_000).toISOString(),
  });
  assert.equal(created.id, 'risk_pg_1');
  assert.equal(created.status, 'pending');

  const publicRisks = await pgRepos.communityRisks.listApprovedActive({
    minLat: 21.0,
    maxLat: 21.05,
    minLng: 105.8,
    maxLng: 105.9,
  });
  assert.equal(publicRisks.length, 1);
  assert.equal(publicRisks[0].reporterUid, undefined);
  assert.ok(queries.some((q) => /SELECT id, category, severity/i.test(q.sql)));
});
