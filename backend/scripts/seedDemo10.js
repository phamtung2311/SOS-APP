import crypto from 'node:crypto';
import pg from 'pg';
import { env } from '../src/config/env.js';

const { Client } = pg;

// Prefix chuẩn PKCS8 DER cho khóa riêng X25519 (32 byte seed ở cuối)
const X25519_PKCS8_PREFIX = Buffer.from('302e020100300506032b656e04220420', 'hex');

// 10 tài khoản thử nghiệm với tên Việt & 10 tọa độ quanh Hà Nội
// Không thiết lập sẵn gia đình hay mối quan hệ nào để người dùng tự setup.
const DEMO_USERS = [
  { index: 1,  displayName: 'Nguyễn Văn Hùng (M1)',  spot: 'Hồ Hoàn Kiếm',       lat: 21.0285, lng: 105.8525, battery: 92 },
  { index: 2,  displayName: 'Trần Thị Lan (M2)',     spot: 'Công viên Cầu Giấy', lat: 21.0278, lng: 105.7903, battery: 86 },
  { index: 3,  displayName: 'Nguyễn Gia Minh (M3)',  spot: 'Hồ Tây',             lat: 21.0575, lng: 105.8185, battery: 74 },
  { index: 4,  displayName: 'Nguyễn Bảo An (M4)',    spot: 'ĐH Quốc Gia HN',     lat: 21.0381, lng: 105.7827, battery: 81 },
  { index: 5,  displayName: 'Bà Nguyễn Thị Hoa (M5)',spot: 'Lăng Bác (Ba Đình)', lat: 21.0368, lng: 105.8347, battery: 95 },
  { index: 6,  displayName: 'Phạm Thu Hương (M6)',   spot: 'Royal City',         lat: 21.0028, lng: 105.8152, battery: 68 },
  { index: 7,  displayName: 'Lê Minh Tuấn (M7)',     spot: 'Times City',         lat: 20.9953, lng: 105.8685, battery: 79 },
  { index: 8,  displayName: 'Lê Đăng Khoa (M8)',     spot: 'Sân vận động Mỹ Đình',lat: 21.0205, lng: 105.7639, battery: 63 },
  { index: 9,  displayName: 'Hoàng Văn Dũng (M9)',   spot: 'Aeon Mall Long Biên',lat: 21.0273, lng: 105.8992, battery: 88 },
  { index: 10, displayName: 'Đỗ Thị Mai (M10)',      spot: 'Hồ Văn Quán (Hà Đông)', lat: 20.9752, lng: 105.7885, battery: 72 },
];

function createDeterministicX25519(uid) {
  const seed = crypto
    .createHash('sha256')
    .update(`sos_safe_family_demo_x25519_v1:${uid}`, 'utf8')
    .digest();
  const pkcs8Der = Buffer.concat([X25519_PKCS8_PREFIX, seed]);
  const privateKey = crypto.createPrivateKey({
    key: pkcs8Der,
    format: 'der',
    type: 'pkcs8',
  });
  const publicKey = crypto.createPublicKey(privateKey);
  const spkiDer = publicKey.export({ format: 'der', type: 'spki' });
  const rawPub = spkiDer.subarray(spkiDer.length - 32);
  const publicKeyB64 = rawPub.toString('base64');
  const hash = crypto.createHash('sha256').update(rawPub).digest();
  const fingerprint = Array.from(hash.subarray(0, 8))
    .map((b) => b.toString(16).padStart(2, '0').toUpperCase())
    .join(':');
  return { privateKey, publicKey, publicKeyB64, fingerprint };
}

function deriveE2eeAesKey(myPrivateKey, theirPublicKey) {
  const sharedSecret = crypto.diffieHellman({
    privateKey: myPrivateKey,
    publicKey: theirPublicKey,
  });
  const derived = crypto.hkdfSync(
    'sha256',
    sharedSecret,
    Buffer.alloc(32),
    Buffer.from('sos_safe_family_aes_key', 'utf8'),
    32,
  );
  return Buffer.from(derived);
}

function encryptAesGcmTransport(rawBytes, aesKey) {
  const nonce = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', aesKey, nonce);
  const ciphertext = Buffer.concat([cipher.update(rawBytes), cipher.final()]);
  const tag = cipher.getAuthTag(); // 16 bytes
  return Buffer.concat([nonce, tag, ciphertext]).toString('base64');
}

function encryptLocationPayload(lat, lng, aesKey) {
  const payload = Buffer.from(
    JSON.stringify({ lat, lng, timestamp: Date.now() }),
    'utf8',
  );
  return encryptAesGcmTransport(payload, aesKey);
}

async function main() {
  const client = new Client(
    env.postgres.connectionString
      ? { connectionString: env.postgres.connectionString }
      : {
          host: env.postgres.host,
          port: env.postgres.port,
          database: env.postgres.database,
          user: env.postgres.user,
          password: env.postgres.password,
        },
  );
  await client.connect();

  try {
    await client.query('BEGIN');

    const accounts = DEMO_USERS.map((item) => {
      const uid = `demo_m${item.index}`;
      const email = `m${item.index}@gmail.com`;
      const keys = createDeterministicX25519(uid);
      return { ...item, uid, email, keys };
    });

    // 1. Seed 10 tài khoản trong bảng `users` (không tạo gia đình / quan hệ)
    for (const acc of accounts) {
      await client.query(
        `INSERT INTO users (uid, email, display_name, public_key, public_key_fingerprint, keystore_protected, role, account_status)
         VALUES ($1, $2, $3, $4, $5, TRUE, $6, 'active')
         ON CONFLICT (uid) DO UPDATE SET
           email = EXCLUDED.email,
           display_name = EXCLUDED.display_name,
           public_key = EXCLUDED.public_key,
           public_key_fingerprint = EXCLUDED.public_key_fingerprint,
           account_status = 'active',
           updated_at = CURRENT_TIMESTAMP`,
        [
          acc.uid,
          acc.email,
          acc.displayName,
          acc.keys.publicKeyB64,
          acc.keys.fingerprint,
          acc.index === 1 ? 'admin' : 'user',
        ],
      );
    }

    // 2. Seed vị trí E2EE tại Hà Nội (bọc khóa cho cả 10 tài khoản để ghép cặp nào cũng giải mã được ngay)
    for (const acc of accounts) {
      const sessionKey = crypto.randomBytes(32);
      const encryptedPos = encryptLocationPayload(acc.lat, acc.lng, sessionKey);
      const recipientKeys = {};
      for (const peer of accounts) {
        const pairKey = deriveE2eeAesKey(acc.keys.privateKey, peer.keys.publicKey);
        recipientKeys[peer.uid] = encryptAesGcmTransport(sessionKey, pairKey);
      }

      await client.query(
        `INSERT INTO locations (
           uid, family_id, is_sharing, encrypted_pos, is_mocked, battery,
           session_key_id, recipient_keys_json, gps_enabled, network_status,
           signal_status, last_heartbeat_at, signal_timeout_minutes
         )
         VALUES ($1, NULL, TRUE, $2, TRUE, $3, NULL, $4::jsonb, TRUE, 'online', 'ok', CURRENT_TIMESTAMP, 30)
         ON CONFLICT (uid) DO UPDATE SET
           is_sharing = TRUE,
           encrypted_pos = EXCLUDED.encrypted_pos,
           is_mocked = TRUE,
           battery = EXCLUDED.battery,
           recipient_keys_json = EXCLUDED.recipient_keys_json,
           gps_enabled = TRUE,
           network_status = 'online',
           signal_status = 'ok',
           last_heartbeat_at = CURRENT_TIMESTAMP,
           updated_at = CURRENT_TIMESTAMP`,
        [acc.uid, encryptedPos, acc.battery, JSON.stringify(recipientKeys)],
      );
    }

    await client.query('COMMIT');
    console.log('[db:seed10] Seeded 10 demo accounts (m1@gmail.com..m10@gmail.com) with E2EE keys & Hanoi locations (0 families/relations).');
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    await client.end();
  }
}

main().catch((err) => {
  console.error('[db:seed10] Failed:', err.message);
  process.exit(1);
});
