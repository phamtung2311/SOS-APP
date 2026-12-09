import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import { createPostgresDb } from './config/db.js';
import { createPostgresRepositories } from './repositories/index.js';
import { createAuthMiddleware } from './middleware/auth.js';
import { apiRateLimit } from './middleware/rateLimit.js';
import { errorHandler, httpError } from './middleware/errorHandler.js';
import { createHealthRouter } from './routes/health.js';
import { createUsersRouter } from './routes/users.js';
import { createKeyBackupsRouter } from './routes/keyBackups.js';
import { createPairingCodesRouter } from './routes/pairingCodes.js';
import { createInvitationsRouter } from './routes/invitations.js';
import { createLocationsRouter } from './routes/locations.js';
import { createGeofenceEventsRouter } from './routes/geofenceEvents.js';
import { createSafeZonesRouter } from './routes/safeZones.js';
import { createSosEventsRouter } from './routes/sosEvents.js';
import { createJourneysRouter } from './routes/journeys.js';
import { createChatsRouter } from './routes/chats.js';
import { createCallsRouter } from './routes/calls.js';

export function createApp({
  repos,
  db,
  realtime = null,
  authMiddleware,
  tokenVerifier,
  enableRateLimit = true,
  sosRateLimitOptions,
} = {}) {
  const activeRepos = repos ?? createPostgresRepositories(db ?? createPostgresDb());
  const activeAuth = authMiddleware ?? createAuthMiddleware(tokenVerifier);

  const app = express();
  app.use(
    helmet({
      hsts: {
        maxAge: 31536000,
        includeSubDomains: true,
        preload: true,
      },
    }),
  );
  app.use(cors({ origin: true, credentials: true }));
  app.use(express.json({ limit: '6mb' }));
  if (enableRateLimit) {
    app.use('/api', apiRateLimit);
  }

  app.use(createHealthRouter({ repos: activeRepos }));

  const api = express.Router();
  api.use(activeAuth);
  api.use('/users', createUsersRouter({ repos: activeRepos, realtime }));
  api.use('/key-backups', createKeyBackupsRouter({ repos: activeRepos }));
  api.use('/pairing-codes', createPairingCodesRouter({ repos: activeRepos, realtime }));
  api.use('/invitations', createInvitationsRouter({ repos: activeRepos, realtime }));
  api.use('/locations', createLocationsRouter({ repos: activeRepos, realtime }));
  api.use('/geofence-events', createGeofenceEventsRouter({ repos: activeRepos, realtime }));
  api.use('/geofences/zones', createSafeZonesRouter({ repos: activeRepos, realtime }));
  api.use(
    '/sos-events',
    createSosEventsRouter({
      repos: activeRepos,
      realtime,
      enableRateLimit,
      sosRateLimitOptions,
    }),
  );
  api.use('/journeys', createJourneysRouter({ repos: activeRepos, realtime }));
  api.use('/chats', createChatsRouter({ repos: activeRepos, realtime }));
  api.use('/calls', createCallsRouter({ repos: activeRepos, realtime }));
  api.use((req, res, next) => next(httpError(404, 'NOT_FOUND', 'API endpoint not found')));

  app.use('/api', api);
  app.use(errorHandler);

  return app;
}
