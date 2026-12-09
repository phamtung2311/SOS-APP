import crypto from 'node:crypto';
import pg from 'pg';
import { env } from '../src/config/env.js';

const { Client } = pg;

// Prefix chuẩn PKCS8 DER cho khóa riêng X25519 (32 byte seed ở cuối)
const X25519_PKCS8_PREFIX = Buffer.from('302e020100300506032b656e04220420', 'hex');

// 50 tọa độ mẫu rải đều quanh Hà Nội (Hồ Tây, Hoàn Kiếm, Văn Quán, Cầu Giấy, Mỹ Đình, Long Biên...)
const HANOI_SPOTS = [
  { name: 'Hồ Tây (Phủ Tây Hồ)', lat: 21.0575, lng: 105.8185 },
  { name: 'Hồ Văn Quán (Hà Đông)', lat: 20.9752, lng: 105.7885 },
  { name: 'Hồ Hoàn Kiếm', lat: 21.0285, lng: 105.8525 },
  { name: 'Lăng Bác (Ba Đình)', lat: 21.0368, lng: 105.8347 },
  { name: 'Công viên Cầu Giấy', lat: 21.0278, lng: 105.7903 },
  { name: 'Sân vận động Mỹ Đình', lat: 21.0205, lng: 105.7639 },
  { name: 'Ngã Tư Sở (Đống Đa)', lat: 21.0033, lng: 105.8201 },
  { name: 'Royal City (Thanh Xuân)', lat: 21.0028, lng: 105.8152 },
  { name: 'Times City (Hai Bà Trưng)', lat: 20.9953, lng: 105.8685 },
  { name: 'Aeon Mall Long Biên', lat: 21.0273, lng: 105.8992 },
  { name: 'Công viên Thống Nhất', lat: 21.0147, lng: 105.8442 },
  { name: 'Hồ Trúc Bạch', lat: 21.0454, lng: 105.8398 },
  { name: 'Cầu Nhật Tân', lat: 21.0938, lng: 105.8213 },
  { name: 'Cầu Long Biên', lat: 21.0432, lng: 105.8594 },
  { name: 'Bến xe Giáp Bát', lat: 20.9794, lng: 105.8414 },
  { name: 'Hồ Linh Đàm', lat: 20.9648, lng: 105.8266 },
  { name: 'KĐT Ecopark', lat: 20.9602, lng: 105.9367 },
  { name: 'Vinhomes Ocean Park', lat: 20.9935, lng: 105.9445 },
  { name: 'ĐH Bách Khoa Hà Nội', lat: 21.0049, lng: 105.8431 },
  { name: 'ĐH Quốc Gia (Xuân Thủy)', lat: 21.0381, lng: 105.7827 },
  { name: 'KĐT Ciputra (Tây Hồ)', lat: 21.0764, lng: 105.7995 },
  { name: 'Keangnam Landmark 72', lat: 21.0169, lng: 105.7839 },
  { name: 'Big C Thăng Long', lat: 21.0067, lng: 105.7932 },
  { name: 'Bến xe Mỹ Đình', lat: 21.0286, lng: 105.7785 },
  { name: 'Công viên Hòa Bình', lat: 21.0642, lng: 105.7878 },
  { name: 'Bệnh viện Bạch Mai', lat: 21.0022, lng: 105.8410 },
  { name: 'Văn Miếu Quốc Tử Giám', lat: 21.0276, lng: 105.8355 },
  { name: 'Nhà hát Lớn Hà Nội', lat: 21.0243, lng: 105.8576 },
  { name: 'Chợ Đồng Xuân', lat: 21.0382, lng: 105.8495 },
  { name: 'Bến xe Nước Ngầm', lat: 20.9649, lng: 105.8432 },
  { name: 'Bưu điện Hà Đông', lat: 20.9718, lng: 105.7779 },
  { name: 'Aeon Mall Hà Đông', lat: 20.9896, lng: 105.7517 },
  { name: 'Thiên đường Bảo Sơn', lat: 21.0047, lng: 105.7277 },
  { name: 'KĐT Smart City (Tây Mỗ)', lat: 21.0036, lng: 105.7418 },
  { name: 'Hồ Đống Đa (Hoàng Cầu)', lat: 21.0185, lng: 105.8245 },
  { name: 'Hồ Ngọc Khánh', lat: 21.0279, lng: 105.8112 },
  { name: 'Hồ Thành Công', lat: 21.0209, lng: 105.8147 },
  { name: 'Hồ Giảng Võ', lat: 21.0265, lng: 105.8206 },
  { name: 'Công viên Thủ Lệ', lat: 21.0308, lng: 105.8035 },
  { name: 'Bảo tàng Dân tộc học', lat: 21.0405, lng: 105.7988 },
  { name: 'Công viên Yên Sở', lat: 20.9614, lng: 105.8562 },
  { name: 'Cầu Vĩnh Tuy', lat: 21.0048, lng: 105.8758 },
  { name: 'Cầu Chương Dương', lat: 21.0358, lng: 105.8622 },
  { name: 'Cầu Thăng Long', lat: 21.0985, lng: 105.7862 },
  { name: 'Sân bay Nội Bài (Ga T1)', lat: 21.2187, lng: 105.8042 },
  { name: 'Thị trấn Đông Anh', lat: 21.1394, lng: 105.8473 },
  { name: 'KĐT Việt Hưng (Long Biên)', lat: 21.0598, lng: 105.9062 },
  { name: 'Vinhomes Riverside', lat: 21.0445, lng: 105.9182 },
  { name: 'Làng gốm Bát Tràng', lat: 20.9765, lng: 105.9134 },
  { name: 'Học viện An ninh nhân dân', lat: 20.9806, lng: 105.7962 },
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

function encryptLocationPayload(lat, lng, aesKey) {
  const payload = JSON.stringify({
    lat,
    lng,
    timestamp: Date.now(),
  });
  const nonce = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', aesKey, nonce);
  const ciphertext = Buffer.concat([
    cipher.update(payload, 'utf8'),
    cipher.final(),
  ]);
  const tag = cipher.getAuthTag(); // 16 bytes
  return Buffer.concat([nonce, tag, ciphertext]).toString('base64');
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

    const accounts = [];
    for (let i = 1; i <= 50; i++) {
      const uid = `demo_m${i}`;
      const email = `m${i}@gmail.com`;
      const spot = HANOI_SPOTS[i - 1];
      const displayName = `Thành viên M${i} (${spot.name.split('(')[0].trim()})`;
      const keys = createDeterministicX25519(uid);
      accounts.push({ index: i, uid, email, displayName, spot, keys });

      await client.query(
        `INSERT INTO users (uid, email, display_name, public_key, public_key_fingerprint, keystore_protected)
         VALUES ($1, $2, $3, $4, $5, TRUE)
         ON CONFLICT (uid) DO UPDATE SET
           email = EXCLUDED.email,
           display_name = EXCLUDED.display_name,
           public_key = EXCLUDED.public_key,
           public_key_fingerprint = EXCLUDED.public_key_fingerprint,
           updated_at = CURRENT_TIMESTAMP`,
        [uid, email, displayName, keys.publicKeyB64, keys.fingerprint],
      );
    }

    // Không tự động tạo quan hệ bạn bè (circle_members) cho các tài khoản demo
    // Để các tài khoản demo mặc định không có bạn bè
    await client.query(
      `DELETE FROM circle_members WHERE user_uid LIKE 'demo_m%' OR member_uid LIKE 'demo_m%'`,
    );

    // Seed vị trí fake quanh Hà Nội (mã hóa E2EE chuẩn AES-256-GCM)
    const m1 = accounts[0];
    for (const acc of accounts) {
      const peerForKey = acc.index === 1 ? accounts[1] : m1;
      const aesKey = deriveE2eeAesKey(acc.keys.privateKey, peerForKey.keys.publicKey);
      const encryptedPos = encryptLocationPayload(acc.spot.lat, acc.spot.lng, aesKey);
      const battery = 50 + ((acc.index * 7) % 50);

      await client.query(
        `INSERT INTO locations (uid, is_sharing, encrypted_pos, is_mocked, battery, sender_email, session_key_id)
         VALUES ($1, TRUE, $2, TRUE, $3, $4, NULL)
         ON CONFLICT (uid) DO UPDATE SET
           is_sharing = TRUE,
           encrypted_pos = EXCLUDED.encrypted_pos,
           is_mocked = TRUE,
           battery = EXCLUDED.battery,
           sender_email = EXCLUDED.sender_email,
           updated_at = CURRENT_TIMESTAMP`,
        [acc.uid, encryptedPos, battery, acc.email],
      );
    }

    await client.query('COMMIT');
    console.log('[db:seed50] Seeded 50 demo accounts (m1@gmail.com..m50@gmail.com), circle links, and 50 Hanoi E2EE locations.');
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    await client.end();
  }
}

main().catch((err) => {
  console.error('[db:seed50] Failed:', err.message);
  process.exit(1);
});
