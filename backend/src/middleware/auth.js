import crypto from 'node:crypto';
import fs from 'node:fs';
import { getApps, initializeApp, cert } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { env, getAdminEmails, isDemoAuthEnabled } from '../config/env.js';
import { httpError } from './errorHandler.js';

const GOOGLE_CERTS_URL =
  'https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com';

let _customVerifier = null;
let _cachedCerts = null;
let _certsExpireAt = 0;
let _inflightCertsPromise = null;
let _demoWarningLogged = false;

export function configureVerifier(customVerifier) {
  _customVerifier = customVerifier;
}

function parseMaxAgeSeconds(cacheControl) {
  const match = /max-age=(\d+)/i.exec(cacheControl ?? '');
  return match ? Number(match[1]) : 3600;
}

async function fetchGooglePublicCerts() {
  const now = Date.now();
  if (_cachedCerts && now < _certsExpireAt) {
    return _cachedCerts;
  }
  if (_inflightCertsPromise) {
    return _inflightCertsPromise;
  }
  _inflightCertsPromise = (async () => {
    try {
      const res = await fetch(GOOGLE_CERTS_URL, {
        signal: AbortSignal.timeout(5000),
      });
      if (!res.ok) {
        throw new Error(`Failed to fetch Google public keys: HTTP ${res.status}`);
      }
      const maxAge = parseMaxAgeSeconds(res.headers.get('cache-control'));
      const certs = await res.json();
      _cachedCerts = certs;
      _certsExpireAt = Date.now() + maxAge * 1000;
      return certs;
    } catch (err) {
      if (_cachedCerts) {
        console.warn('[auth] Google certs refresh failed, using cached certs:', err.message);
        return _cachedCerts;
      }
      throw err;
    } finally {
      _inflightCertsPromise = null;
    }
  })();
  return _inflightCertsPromise;
}

function decodeBase64UrlJson(segment) {
  const jsonStr = Buffer.from(segment, 'base64url').toString('utf8');
  return JSON.parse(jsonStr);
}

/**
 * Fallback cryptographic verification of Firebase ID Token (RS256) directly
 * against Google's SecureToken X.509 certificates when a Firebase Admin
 * Service Account JSON file is not configured locally.
 */
export async function verifyFirebaseJwtWithGoogleCerts(token, projectId = env.firebaseProjectId) {
  const parts = token.split('.');
  if (parts.length !== 3) {
    throw new Error('Malformed JWT');
  }
  const [headerB64, payloadB64, signatureB64] = parts;
  const header = decodeBase64UrlJson(headerB64);
  const payload = decodeBase64UrlJson(payloadB64);

  if (header.alg !== 'RS256' || typeof header.kid !== 'string') {
    throw new Error('Unsupported JWT algorithm or missing kid');
  }

  const certs = await fetchGooglePublicCerts();
  const certPem = certs[header.kid];
  if (!certPem) {
    throw new Error('Unknown JWT signing key id');
  }

  const verifier = crypto.createVerify('RSA-SHA256');
  verifier.update(`${headerB64}.${payloadB64}`);
  verifier.end();
  const signature = Buffer.from(signatureB64, 'base64url');
  const valid = verifier.verify(certPem, signature);
  if (!valid) {
    throw new Error('Invalid JWT signature');
  }

  const nowSec = Math.floor(Date.now() / 1000);
  const expectedIssuer = `https://securetoken.google.com/${projectId}`;
  if (payload.aud !== projectId) throw new Error('Invalid aud');
  if (payload.iss !== expectedIssuer) throw new Error('Invalid iss');
  if (typeof payload.sub !== 'string' || payload.sub.length === 0 || payload.sub.length > 128) {
    throw new Error('Invalid sub');
  }
  if (typeof payload.exp !== 'number' || payload.exp <= nowSec) {
    throw new Error('Token expired');
  }
  if (typeof payload.iat !== 'number' || payload.iat > nowSec + 300) {
    throw new Error('Invalid iat');
  }

  return {
    uid: payload.sub,
    email: typeof payload.email === 'string' ? payload.email.toLowerCase() : null,
    name: typeof payload.name === 'string' ? payload.name : null,
    picture: typeof payload.picture === 'string' ? payload.picture : null,
    ...payload,
  };
}

export function ensureFirebaseAdmin() {
  if (getApps().length > 0) return true;
  const saPath =
    env.firebaseServiceAccountPath ||
    process.env.FIREBASE_SERVICE_ACCOUNT_PATH ||
    process.env.GOOGLE_APPLICATION_CREDENTIALS ||
    '';
  if (saPath && fs.existsSync(saPath)) {
    try {
      const serviceAccount = JSON.parse(fs.readFileSync(saPath, 'utf8'));
      initializeApp({
        credential: cert(serviceAccount),
        projectId: env.firebaseProjectId,
      });
      return true;
    } catch (err) {
      console.warn(
        '[auth] Failed to initialize Firebase Admin from service account:',
        err?.message ?? err,
      );
      return false;
    }
  }
  return false;
}

export async function verifyIdToken(token, customVerifier = _customVerifier) {
  if (!token || typeof token !== 'string') {
    throw httpError(401, 'UNAUTHORIZED', 'Bearer token required');
  }
  if (token.startsWith('demo:')) {
    if (!isDemoAuthEnabled()) {
      throw httpError(401, 'UNAUTHORIZED', 'Demo authentication is disabled');
    }
    if (!_demoWarningLogged && (process.env.NODE_ENV ?? env.nodeEnv) === 'development') {
      _demoWarningLogged = true;
      console.warn(
        '[auth] ⚠️ ALLOW_DEMO_AUTH is enabled in development mode — disable ALLOW_DEMO_AUTH=false in production.',
      );
    }
    const demoUid = token.slice(5).trim();
    if (demoUid === 'admin_soc') {
      return {
        uid: 'demo_admin_soc',
        email: 'admin@atbm.vn',
        name: 'SOC Admin',
        role: 'admin',
        isDemo: true,
      };
    }
    const demoMatch = /^demo_m([1-9]|[1-4][0-9]|50)$/.exec(demoUid);
    const testMatch = /^testUid[a-z0-9]{1,80}$/.exec(demoUid);
    if (!demoMatch && !testMatch) {
      throw httpError(401, 'UNAUTHORIZED', 'Invalid demo token');
    }
    return {
      uid: demoUid,
      email: demoMatch ? `m${demoMatch[1]}@gmail.com` : null,
      name: demoMatch ? `Thành viên M${demoMatch[1]}` : 'Người dùng kiểm thử',
      isDemo: true,
    };
  }
  if (customVerifier) {
    const decoded = await customVerifier(token);
    if (!decoded || !decoded.uid) {
      throw httpError(401, 'UNAUTHORIZED', 'Invalid Firebase ID token');
    }
    return {
      ...decoded,
      uid: String(decoded.uid),
      email: decoded.email ? String(decoded.email).trim().toLowerCase() : null,
    };
  }
  if (ensureFirebaseAdmin()) {
    const decoded = await getAuth().verifyIdToken(token);
    return {
      ...decoded,
      uid: decoded.uid,
      email: decoded.email ? decoded.email.trim().toLowerCase() : null,
    };
  }
  return verifyFirebaseJwtWithGoogleCerts(token, env.firebaseProjectId);
}

export async function resolveUserAuthContext(decoded, repos = null) {
  const uid = String(decoded.uid);
  const email = decoded.email ? String(decoded.email).trim().toLowerCase() : null;
  let dbUser = null;
  if (typeof repos?.users?.getByUid === 'function') {
    try {
      dbUser = await repos.users.getByUid(uid);
    } catch {
      dbUser = null;
    }
  }
  const effectiveEmail = email || (dbUser?.email ? String(dbUser.email).trim().toLowerCase() : null);
  const adminEmails = getAdminEmails();
  const isAdminByEmail = Boolean(effectiveEmail && adminEmails.includes(effectiveEmail));
  const role =
    decoded.role === 'admin' || isAdminByEmail
      ? 'admin'
      : (dbUser?.role ?? decoded.role ?? 'user');
  const accountStatus = dbUser?.accountStatus ?? 'active';

  return {
    uid,
    email: effectiveEmail,
    name: decoded.name ?? dbUser?.displayName ?? null,
    role,
    accountStatus,
  };
}

export function createAuthMiddleware(customVerifier, { repos = null } = {}) {
  return async function authMiddleware(req, res, next) {
    const header = req.get('authorization');
    if (!header?.startsWith('Bearer ')) {
      return next(httpError(401, 'UNAUTHORIZED', 'Bearer token required'));
    }
    const token = header.slice(7).trim();
    if (!token) {
      return next(httpError(401, 'UNAUTHORIZED', 'Bearer token required'));
    }
    let decoded;
    try {
      decoded = await verifyIdToken(token, customVerifier);
    } catch {
      return next(httpError(401, 'UNAUTHORIZED', 'Invalid Firebase ID token'));
    }

    const userContext = await resolveUserAuthContext(decoded, repos);
    if (userContext.accountStatus === 'locked') {
      return next(
        httpError(403, 'ACCOUNT_LOCKED', 'Account has been locked by administrator'),
      );
    }

    req.uid = userContext.uid;
    req.email = userContext.email ?? null;
    req.role = userContext.role;
    req.user = userContext;
    req.auth = {
      ...decoded,
      role: userContext.role,
      accountStatus: userContext.accountStatus,
    };
    return next();
  };
}

export const authMiddleware = createAuthMiddleware();
