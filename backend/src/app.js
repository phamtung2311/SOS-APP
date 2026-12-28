import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import { createPostgresDb } from './config/db.js';
import { env, resolveCorsOriginOption } from './config/env.js';
import {
  compileTrustedProxyPolicy,
  isRequestSecureViaTrustedProxy,
  resolvePeerTrustEvaluator,
} from './config/proxyTrust.js';
import { createPostgresRepositories } from './repositories/index.js';
import { createAuthMiddleware } from './middleware/auth.js';
import { apiRateLimit } from './middleware/rateLimit.js';
import { errorHandler, httpError } from './middleware/errorHandler.js';
import { createHealthRouter } from './routes/health.js';
import { createUsersRouter } from './routes/users.js';
import { createKeyBackupsRouter } from './routes/keyBackups.js';
import { createLocationsRouter } from './routes/locations.js';
import { createGeofenceEventsRouter } from './routes/geofenceEvents.js';
import { createSafeZonesRouter } from './routes/safeZones.js';
import { createSosEventsRouter } from './routes/sosEvents.js';
import { createJourneysRouter } from './routes/journeys.js';
import { createChatsRouter } from './routes/chats.js';
import { createCallsRouter } from './routes/calls.js';
import { createDevicesRouter } from './routes/devices.js';
import { createSecurityEventsRouter } from './routes/securityEvents.js';
import { createAdminSocRouter } from './routes/adminSoc.js';
import { createPublicJourneysRouter } from './routes/publicJourneys.js';
import { createDeadManSwitchesRouter } from './routes/deadManSwitches.js';
import { createAvatarsRouter } from './routes/avatars.js';
import { createFamiliesRouter } from './routes/families.js';
import { createProtectionHealthRouter } from './routes/protectionHealth.js';
import { createDisasterModeRouter } from './routes/disasterMode.js';
import { createTrustCircleRouter } from './routes/trustCircle.js';
import { createSosDrillsRouter } from './routes/sosDrills.js';
import { createDeadManWatchdogService } from './services/deadManWatchdogService.js';
import { createFamilyWatchdogService } from './services/familyWatchdogService.js';
import { createFcmService } from './services/fcmService.js';
import { createSecurityTelemetryService } from './services/securityTelemetryService.js';

export function createApp({
  repos,
  db,
  realtime = null,
  fcmService = createFcmService(),
  telemetryService = null,
  deadManWatchdog = null,
  familyWatchdog = null,
  authMiddleware,
  tokenVerifier,
  enableRateLimit = true,
  enableTrustCircle = env.features.trustCircle,
  enableSosDrill = env.features.sosDrill,
  sosRateLimitOptions,
  guestLookupRateLimitOptions,
  avatarRateLimitOptions,
  trustProxySetting,
  enforceHttps,
  nowProvider,
} = {}) {
  const activeRepos =
    repos ?? createPostgresRepositories(db ?? createPostgresDb(), { nowProvider });
  const activeAuth =
    authMiddleware ?? createAuthMiddleware(tokenVerifier, { repos: activeRepos });
  const activeTelemetry =
    telemetryService ??
    createSecurityTelemetryService({ repos: activeRepos, realtime });
  const activeWatchdog =
    deadManWatchdog ??
    createDeadManWatchdogService({
      repos: activeRepos,
      realtime,
      fcmService,
      telemetry: activeTelemetry,
      enableTrustCircle,
    });
  const activeFamilyWatchdog =
    familyWatchdog ??
    createFamilyWatchdogService({ repos: activeRepos, realtime, fcmService });

  const app = express();
  app.disable('x-powered-by');
  const activeTrustProxyTls =
    enforceHttps !== undefined ? Boolean(enforceHttps) : env.tls.trustProxyTls;

  let peerTrustEvaluator = null;
  if (trustProxySetting !== undefined) {
    if (trustProxySetting !== false && trustProxySetting !== null) {
      peerTrustEvaluator = resolvePeerTrustEvaluator(trustProxySetting);
      app.set('trust proxy', peerTrustEvaluator.expressTrustFn);
    }
  } else if (activeTrustProxyTls) {
    const compiled = compileTrustedProxyPolicy({
      rawTrustProxy: env.tls.trustProxy,
      rawBindHost: env.bindHost || '127.0.0.1',
    });
    peerTrustEvaluator = compiled;
    app.set('trust proxy', compiled.expressTrustFn);
  }

  app.use(
    helmet({
      xContentTypeOptions: true,
      frameguard: { action: 'deny' },
      referrerPolicy: { policy: 'no-referrer' },
      hsts: {
        maxAge: 31536000,
        includeSubDomains: true,
        preload: true,
      },
    }),
  );

  if (activeTrustProxyTls) {
    app.use((req, res, next) => {
      if (!isRequestSecureViaTrustedProxy(req, peerTrustEvaluator)) {
        return res.status(426).json({
          error: 'HTTPS_REQUIRED',
          message: 'HTTPS transport via trusted TLS endpoint is strictly required.',
        });
      }
      return next();
    });
  }
  app.use(cors({ origin: resolveCorsOriginOption(), credentials: true }));
  app.use(express.json({ limit: '6mb' }));
  if (enableRateLimit) {
    app.use('/api', apiRateLimit);
  }

  app.use(createHealthRouter({ repos: activeRepos }));

  // Ảnh đại diện công khai (không auth, xem giải thích riêng tư trong
  // routes/avatars.js). Đặt trước router /api có auth.
  app.use('/api/avatars', createAvatarsRouter({ repos: activeRepos }));

  // Public Guest Live-Tracking API (Zero-Knowledge, no Firebase Auth, strict anti-brute-force rate limit)
  app.use(
    '/api/public/journeys',
    createPublicJourneysRouter({
      repos: activeRepos,
      telemetry: activeTelemetry,
      enableRateLimit,
      guestLookupRateLimitOptions,
    }),
  );

  const api = express.Router();
  api.use(activeAuth);
  api.use(createProtectionHealthRouter({ repos: activeRepos, realtime, fcmService }));
  api.use(createDisasterModeRouter({ repos: activeRepos, realtime, fcmService }));
  if (enableSosDrill) {
    api.use(createSosDrillsRouter({ repos: activeRepos, realtime, fcmService }));
  } else {
    const sosDrillDisabled = (_req, _res, next) =>
      next(httpError(404, 'FEATURE_DISABLED', 'Monthly SOS Drill feature is disabled'));
    api.use('/families/:familyId/drills', sosDrillDisabled);
  }
  api.use(
    '/users',
    createUsersRouter({
      repos: activeRepos,
      realtime,
      telemetry: activeTelemetry,
      enableRateLimit,
      avatarRateLimitOptions,
    }),
  );
  api.use('/key-backups', createKeyBackupsRouter({ repos: activeRepos, telemetry: activeTelemetry }));
  // Mô hình bạn bè V1 đã bỏ hẳn ở Schema Gia đình V2: endpoint cũ trả 410
  // rõ ràng thay vì 404 để client cũ biết đường chuyển sang /families.
  const removedFamilyModel = (req, res, next) =>
    next(httpError(410, 'REMOVED_FAMILY_MODEL',
      'This friend-model endpoint was removed; use the family APIs under /api/families'));
  api.use('/pairing-codes', removedFamilyModel);
  api.use('/invitations', removedFamilyModel);
  api.use('/buzzes', removedFamilyModel);
  api.use('/community-risks', removedFamilyModel);
  api.use('/locations', createLocationsRouter({ repos: activeRepos, realtime, familyWatchdog: activeFamilyWatchdog }));
  api.use('/geofence-events', createGeofenceEventsRouter({ repos: activeRepos, realtime, fcmService }));
  api.use('/geofences/zones', createSafeZonesRouter({ repos: activeRepos, realtime }));
  api.use(
    '/sos-events',
    createSosEventsRouter({
      repos: activeRepos,
      realtime,
      fcmService,
      telemetry: activeTelemetry,
      enableRateLimit,
      enableTrustCircle,
      sosRateLimitOptions,
    }),
  );
  api.use('/journeys', createJourneysRouter({ repos: activeRepos, realtime }));
  api.use(
    '/families',
    createFamiliesRouter({ repos: activeRepos, realtime, fcmService }),
  );
  api.use('/chats', createChatsRouter({ repos: activeRepos, realtime }));
  api.use('/calls', createCallsRouter({ repos: activeRepos, realtime }));
  api.use('/devices', createDevicesRouter({ repos: activeRepos, telemetry: activeTelemetry }));
  api.use(
    '/dead-man-switches',
    createDeadManSwitchesRouter({
      repos: activeRepos,
      watchdog: activeWatchdog,
      enableTrustCircle,
    }),
  );
  if (enableTrustCircle) {
    api.use(
      '/trust-circle',
      createTrustCircleRouter({
        repos: activeRepos,
        realtime,
        fcmService,
      }),
    );
  } else {
    api.use('/trust-circle', (_req, _res, next) =>
      next(httpError(404, 'FEATURE_DISABLED', 'Trust Circle feature is disabled')),
    );
  }
  api.use(
    '/security-events',
    createSecurityEventsRouter({
      telemetry: activeTelemetry,
      enableRateLimit,
    }),
  );
  api.use(
    '/admin',
    createAdminSocRouter({
      repos: activeRepos,
      realtime,
      telemetry: activeTelemetry,
    }),
  );
  api.use((req, res, next) => next(httpError(404, 'NOT_FOUND', 'API endpoint not found')));

  app.use('/api', api);
  app.use(errorHandler);
  app.locals.familyWatchdog = activeFamilyWatchdog;

  return app;
}
