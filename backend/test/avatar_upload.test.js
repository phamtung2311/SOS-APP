import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { makeFamily } from './helpers/family.js';

const TOKENS = {
  'token-alice': { uid: 'alice', email: 'alice@example.com', name: 'Alice' },
  'token-bob': { uid: 'bob', email: 'bob@example.com', name: 'Bob' },
};
const tokenVerifier = async (token) => {
  const user = TOKENS[token];
  if (!user) throw new Error('Invalid token');
  return user;
};

function setupApp(opts = {}) {
  const repos = createMemoryRepositories();
  const emitted = [];
  const realtime = {
    emitToUsers(uids, event, payload) {
      for (const u of new Set(uids.filter(Boolean))) {
        emitted.push({ target: `user:${u}`, event, payload });
      }
    },
  };
  const app = createApp({ repos, realtime, tokenVerifier, ...opts });
  return { app, repos, emitted };
}

const auth = (req, who) => req.set('Authorization', `Bearer token-${who}`);

// Ảnh thật 8x8 tạo bằng PIL (PNG đỏ, JPEG xanh dương, WebP xanh lá).
const PNG_B64 =
  'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEklEQVR4nGP8z4AdMOEQH6QSAM1BAQ/oQeJvAAAAAElFTkSuQmCC';
const JPEG_B64 =
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAAIAAgDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDHooor9MPz0//Z';
const WEBP_B64 = 'UklGRjYAAABXRUJQVlA4ICoAAACwAQCdASoIAAgAAUAmJaACdLoABKoAAJv18AU9Uf/f6r/v6r/v6r/aEAA=';

test('Đợt B1: tải avatar PNG/JPEG/WebP hợp lệ, GET công khai trả đúng bytes', async () => {
  const { app, repos } = setupApp();
  await makeFamily(repos, 'alice', ['bob']);

  for (const [b64, type] of [
    [PNG_B64, 'image/png'],
    [JPEG_B64, 'image/jpeg'],
    [WEBP_B64, 'image/webp'],
  ]) {
    const up = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
      imageBase64: b64,
    });
    assert.equal(up.status, 201, type);
    assert.equal(up.body.avatar.contentType, type);
    assert.match(up.body.avatar.photoUrl, /^\/api\/avatars\/alice\?v=[0-9a-f]{12}$/);

    // GET không cần auth, đúng content-type và bytes gốc.
    const got = await request(app).get('/api/avatars/alice').buffer(true).parse((res, cb) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => cb(null, Buffer.concat(chunks)));
    });
    assert.equal(got.status, 200);
    assert.equal(got.headers['content-type'], type);
    assert.ok(got.body.equals(Buffer.from(b64, 'base64')));
    assert.match(got.headers['cache-control'], /immutable/);
    assert.ok(got.headers.etag);
  }

  // photoUrl cập nhật vào hồ sơ và danh sách thành viên của người cùng vòng.
  const me = await auth(request(app).get('/api/users/me'), 'alice');
  assert.match(me.body.user.photoUrl, /^\/api\/avatars\/alice\?v=/);
  const members = await auth(request(app).get('/api/users/me/members'), 'bob');
  const alice = members.body.members.find((m) => m.uid === 'alice');
  assert.equal(alice.photoUrl, me.body.user.photoUrl);

  // ETag khớp -> 304.
  const first = await request(app).get('/api/avatars/alice');
  const cached = await request(app)
    .get('/api/avatars/alice')
    .set('If-None-Match', first.headers.etag);
  assert.equal(cached.status, 304);
});

test('Đợt B2: file giả, base64 hỏng, quá khổ đều bị từ chối', async () => {
  const { app } = setupApp();
  // Text đội lốt ảnh.
  const fake = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
    imageBase64: Buffer.from('day khong phai anh, chi la text thuong').toString('base64'),
  });
  assert.equal(fake.status, 400);
  assert.equal(fake.body.error, 'INVALID_IMAGE');
  // GIF không nằm trong danh sách cho phép.
  const gif = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
    imageBase64: Buffer.from('GIF89a1234567890').toString('base64'),
  });
  assert.equal(gif.status, 400);
  // Base64 hỏng / thiếu trường.
  const broken = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
    imageBase64: '!!!khong-phai-base64!!!',
  });
  assert.equal(broken.status, 400);
  const missing = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({});
  assert.equal(missing.status, 400);
  // PNG thật nhưng đệm quá 2MB -> 413.
  const big = Buffer.concat([Buffer.from(PNG_B64, 'base64'), Buffer.alloc(2 * 1024 * 1024)]);
  const tooBig = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
    imageBase64: big.toString('base64'),
  });
  assert.equal(tooBig.status, 413);
  assert.equal(tooBig.body.error, 'PAYLOAD_TOO_LARGE');
  // Chưa có avatar nào được lưu.
  const got = await request(app).get('/api/avatars/alice');
  assert.equal(got.status, 404);
});

test('Đợt B3: chỉ chủ tài khoản đổi/xóa được avatar của mình', async () => {
  const { app, repos } = setupApp();
  await auth(request(app).post('/api/users/me/avatar'), 'alice').send({ imageBase64: PNG_B64 });

  // Bob tải avatar của Bob không đụng avatar Alice.
  await auth(request(app).post('/api/users/me/avatar'), 'bob').send({ imageBase64: JPEG_B64 });
  const aliceAvatar = await repos.users.getAvatar('alice');
  assert.equal(aliceAvatar.contentType, 'image/png');
  // Không có endpoint đổi avatar theo uid người khác.
  const hack = await auth(request(app).post('/api/users/alice/avatar'), 'bob').send({
    imageBase64: JPEG_B64,
  });
  assert.equal(hack.status, 404);
  const hackDelete = await auth(request(app).delete('/api/users/alice/avatar'), 'bob');
  assert.equal(hackDelete.status, 404);
  // Không auth -> 401.
  const anon = await request(app).post('/api/users/me/avatar').send({ imageBase64: PNG_B64 });
  assert.equal(anon.status, 401);
  // Tài khoản bị khóa -> 403 ACCOUNT_LOCKED.
  await repos.users.setAccountStatus('alice', 'locked');
  const locked = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
    imageBase64: PNG_B64,
  });
  assert.equal(locked.status, 403);
  assert.equal(locked.body.error, 'ACCOUNT_LOCKED');
});

test('Đợt B4: thay ảnh đổi URL phá cache, xóa avatar về chữ cái, đồng bộ Google không ghi đè', async () => {
  const { app } = setupApp();
  const up1 = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
    imageBase64: PNG_B64,
  });
  const up2 = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
    imageBase64: `data:image/jpeg;base64,${JPEG_B64}`,
  });
  assert.equal(up2.status, 201);
  assert.notEqual(up1.body.avatar.photoUrl, up2.body.avatar.photoUrl);

  // Đồng bộ hồ sơ kèm ảnh Google không được ghi đè avatar tự tải lên.
  await auth(request(app).put('/api/users/me'), 'alice').send({
    displayName: 'Alice',
    photoUrl: 'https://lh3.googleusercontent.com/google-photo',
  });
  const me = await auth(request(app).get('/api/users/me'), 'alice');
  assert.equal(me.body.user.photoUrl, up2.body.avatar.photoUrl);

  const del = await auth(request(app).delete('/api/users/me/avatar'), 'alice');
  assert.equal(del.status, 200);
  assert.equal(del.body.avatar.deleted, true);
  assert.equal(del.body.avatar.photoUrl, null);
  const got = await request(app).get('/api/avatars/alice');
  assert.equal(got.status, 404);
  const meAfter = await auth(request(app).get('/api/users/me'), 'alice');
  assert.equal(meAfter.body.user.photoUrl, null);
  // Xóa lần nữa vẫn 200 (idempotent).
  const delAgain = await auth(request(app).delete('/api/users/me/avatar'), 'alice');
  assert.equal(delAgain.status, 200);
  assert.equal(delAgain.body.avatar.deleted, false);
});

test('Đợt B5: rate limit tải avatar', async () => {
  const { app } = setupApp({ avatarRateLimitOptions: { windowMs: 60 * 1000, max: 3 } });
  for (let i = 0; i < 3; i++) {
    const res = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
      imageBase64: PNG_B64,
    });
    assert.equal(res.status, 201);
  }
  const fourth = await auth(request(app).post('/api/users/me/avatar'), 'alice').send({
    imageBase64: PNG_B64,
  });
  assert.equal(fourth.status, 429);
  assert.equal(fourth.body.error, 'AVATAR_RATE_LIMITED');
  // Người khác không bị ảnh hưởng.
  const bob = await auth(request(app).post('/api/users/me/avatar'), 'bob').send({
    imageBase64: PNG_B64,
  });
  assert.equal(bob.status, 201);
});
