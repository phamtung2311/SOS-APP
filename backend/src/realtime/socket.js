import { Server } from 'socket.io';
import { env, resolveCorsOriginOption } from '../config/env.js';
import {
  compileTrustedProxyPolicy,
  isRequestSecureViaTrustedProxy,
  resolvePeerTrustEvaluator,
} from '../config/proxyTrust.js';
import { resolveUserAuthContext, verifyIdToken } from '../middleware/auth.js';
import {
  buildPublicGuestJourneyResponse,
  hashShareCode,
  SHARE_CODE_RE,
} from '../services/guestJourneyPayload.js';

export function createRealtimeHub({
  server,
  repos,
  tokenVerifier,
  telemetry = null,
  guestJoinMaxAttempts = 10,
  guestJoinWindowMs = 15 * 60 * 1000,
  enforceHttps,
  trustProxySetting,
} = {}) {
  const activeEnforceHttps =
    enforceHttps !== undefined ? Boolean(enforceHttps) : env.tls.trustProxyTls;

  let peerTrustEvaluator = null;
  if (trustProxySetting !== undefined) {
    if (trustProxySetting !== false && trustProxySetting !== null) {
      peerTrustEvaluator = resolvePeerTrustEvaluator(trustProxySetting);
    }
  } else if (activeEnforceHttps) {
    peerTrustEvaluator = compileTrustedProxyPolicy({
      rawTrustProxy: env.tls.trustProxy,
      rawBindHost: env.bindHost || '127.0.0.1',
    });
  }

  const io = server
    ? new Server(server, {
        cors: { origin: resolveCorsOriginOption(), credentials: true },
        transports: ['websocket', 'polling'],
        allowRequest: (req, callback) => {
          if (
            activeEnforceHttps &&
            !isRequestSecureViaTrustedProxy(req, peerTrustEvaluator)
          ) {
            return callback('HTTPS_REQUIRED', false);
          }
          return callback(null, true);
        },
      })
    : null;

  // Áp dụng cùng chính sách xác minh peer + X-Forwarded-Proto cho MỌI request Engine.IO
  // (bao gồm cả các polling GET/POST tiếp theo mang `sid` đã cấp và WebSocket Upgrade).
  if (io && activeEnforceHttps) {
    const rawHandleRequest = io.engine.handleRequest.bind(io.engine);
    io.engine.handleRequest = (req, res) => {
      if (!isRequestSecureViaTrustedProxy(req, peerTrustEvaluator)) {
        res.statusCode = 426;
        res.setHeader('Content-Type', 'application/json; charset=utf-8');
        res.end(
          JSON.stringify({
            error: 'HTTPS_REQUIRED',
            message: 'HTTPS transport via trusted TLS endpoint is strictly required.',
          }),
        );
        return;
      }
      rawHandleRequest(req, res);
    };

    const rawHandleUpgrade = io.engine.handleUpgrade.bind(io.engine);
    io.engine.handleUpgrade = (req, socket, head) => {
      if (!isRequestSecureViaTrustedProxy(req, peerTrustEvaluator)) {
        try {
          socket.write(
            'HTTP/1.1 426 Upgrade Required\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\nHTTPS_REQUIRED',
          );
        } catch {
          // ignore write error on closing socket
        }
        socket.destroy();
        return;
      }
      rawHandleUpgrade(req, socket, head);
    };
  }

  const guestJoinAttemptsByIp = new Map();

  function checkAndRecordGuestAttempt(ip) {
    const key = ip || 'anonymous';
    const now = Date.now();
    const record = guestJoinAttemptsByIp.get(key);
    if (!record || now - record.windowStart > guestJoinWindowMs) {
      guestJoinAttemptsByIp.set(key, { count: 1, windowStart: now });
      return { allowed: true, count: 1 };
    }
    record.count += 1;
    if (record.count > guestJoinMaxAttempts) {
      return { allowed: false, count: record.count };
    }
    return { allowed: true, count: record.count };
  }

  if (io) {
    io.use(async (socket, next) => {
      try {
        if (
          activeEnforceHttps &&
          !isRequestSecureViaTrustedProxy(socket.request, peerTrustEvaluator)
        ) {
          return next(new Error('HTTPS_REQUIRED'));
        }

        const authToken =
          socket.handshake.auth?.token ??
          socket.handshake.headers?.authorization?.replace(/^Bearer\s+/i, '');

        // Isolated Guest Live-Tracking mode (no Firebase JWT, zero access to user/soc rooms)
        if (!authToken && socket.handshake.auth?.mode === 'guest') {
          socket.data.isGuest = true;
          socket.data.uid = null;
          socket.data.email = null;
          socket.data.role = 'guest';
          socket.user = null;
          return next();
        }

        const decoded = await verifyIdToken(authToken, tokenVerifier);
        const userContext = await resolveUserAuthContext(decoded, repos);
        if (userContext.accountStatus === 'locked') {
          return next(new Error('ACCOUNT_LOCKED'));
        }
        socket.data.isGuest = false;
        socket.data.uid = userContext.uid;
        socket.data.email = userContext.email ?? null;
        socket.data.role = userContext.role;
        socket.user = userContext;
        return next();
      } catch {
        return next(new Error('UNAUTHORIZED'));
      }
    });

    io.on('connection', (socket) => {
      // --- STRICTLY ISOLATED GUEST SOCKET ---
      if (socket.data.isGuest) {
        socket.on('join', (_room, ack) => {
          ack?.({ ok: false, error: 'FORBIDDEN_GUEST' });
        });

        socket.on('guest:leave_journey', () => {
          for (const room of socket.rooms) {
            if (room.startsWith('journey:')) {
              socket.leave(room);
            }
          }
        });

        socket.on('guest:join_journey', async (payload, ack) => {
          try {
            const clientIp =
              socket.handshake.headers?.['x-forwarded-for']?.split(',')[0]?.trim() ||
              socket.handshake.address ||
              'anonymous';

            if (
              payload &&
              typeof payload === 'object' &&
              (Object.prototype.hasOwnProperty.call(payload, 'key') ||
                Object.prototype.hasOwnProperty.call(payload, 'decryptionKey'))
            ) {
              ack?.({ ok: false, error: 'ZERO_KNOWLEDGE_VIOLATION' });
              return;
            }

            const rateCheck = checkAndRecordGuestAttempt(clientIp);
            if (!rateCheck.allowed) {
              await telemetry?.recordEvent?.({
                uid: null,
                eventType: 'RATE_LIMIT_HIT',
                severity: 'HIGH',
                ipAddress: clientIp,
                metadata: {
                  limiter: 'guest_socket_join_journey',
                  attempts: rateCheck.count,
                },
              });
              ack?.({ ok: false, error: 'RATE_LIMITED' });
              return;
            }

            const shareCode = String(payload?.shareCode ?? '').trim();
            if (!SHARE_CODE_RE.test(shareCode)) {
              ack?.({ ok: false, error: 'INVALID_SHARE_CODE' });
              return;
            }

            const codeHash = hashShareCode(shareCode);
            const found = repos?.journeys?.getPublicGuestViewByCodeHash
              ? await repos.journeys.getPublicGuestViewByCodeHash(codeHash)
              : null;

            if (!found) {
              ack?.({ ok: false, error: 'JOURNEY_NOT_FOUND' });
              return;
            }

            const guestPayload = buildPublicGuestJourneyResponse(found);
            if (!guestPayload || guestPayload.status !== 'active') {
              ack?.({
                ok: false,
                error: 'JOURNEY_ENDED',
                status: guestPayload?.status ?? 'ended',
                journey: guestPayload,
              });
              return;
            }

            for (const room of socket.rooms) {
              if (room.startsWith('journey:')) {
                socket.leave(room);
              }
            }

            const targetRoom = `journey:${guestPayload.journeyId}`;
            socket.join(targetRoom);
            ack?.({ ok: true, journey: guestPayload });
          } catch {
            ack?.({ ok: false, error: 'INTERNAL_ERROR' });
          }
        });

        return;
      }

      // --- AUTHENTICATED USER / ADMIN SOCKET ---
      const uid = socket.data.uid;
      if (uid) {
        socket.join(`user:${uid}`);
        socket.join('community:risks');
      }

      socket.on('join', async (room, ack) => {
        try {
          if (typeof room !== 'string') {
            ack?.({ ok: false, error: 'INVALID_ROOM' });
            return;
          }
          if (room === 'soc:monitor') {
            if (socket.user?.role !== 'admin') {
              ack?.({ ok: false, error: 'FORBIDDEN' });
              return;
            }
            socket.join('soc:monitor');
            ack?.({ ok: true });
            return;
          }
          if (room === `user:${uid}`) {
            socket.join(room);
            ack?.({ ok: true });
            return;
          }
          if (room.startsWith('chat:')) {
            const chatId = room.slice(5);
            const allowed = repos ? await repos.chats.isMember(chatId, uid) : false;
            if (!allowed) {
              ack?.({ ok: false, error: 'FORBIDDEN' });
              return;
            }
            socket.join(room);
            ack?.({ ok: true });
            return;
          }
          if (room.startsWith('call:')) {
            const callId = room.slice(5);
            const allowed = repos ? await repos.calls.isParticipant(callId, uid) : false;
            if (!allowed) {
              ack?.({ ok: false, error: 'FORBIDDEN' });
              return;
            }
            socket.join(room);
            ack?.({ ok: true });
            return;
          }
          ack?.({ ok: false, error: 'FORBIDDEN' });
        } catch {
          ack?.({ ok: false, error: 'INTERNAL_ERROR' });
        }
      });

      socket.on('leave', (room) => {
        if (typeof room === 'string' && room !== `user:${uid}`) {
          socket.leave(room);
        }
      });
    });
  }

  return {
    io,
    emitToUser(uid, event, payload) {
      if (!io || !uid) return;
      io.to(`user:${uid}`).emit(event, payload);
    },
    emitToUsers(uids, event, payload) {
      if (!io || !Array.isArray(uids)) return;
      const unique = new Set(uids.filter(Boolean));
      for (const uid of unique) {
        io.to(`user:${uid}`).emit(event, payload);
      }
    },
    emitToRoom(room, event, payload) {
      if (!io || !room) return;
      io.to(room).emit(event, payload);
    },
    emitToSoc(event, payload) {
      if (!io || !event) return;
      io.to('soc:monitor').emit(event, payload);
    },
    emitDeviceCommand(targetUid, command) {
      if (!io || !targetUid) return;
      io.to(`user:${targetUid}`).emit('device:command', command);
    },
    emitJourneyGuestUpdate(journeyId, guestPayload) {
      if (!io || !journeyId || !guestPayload) return;
      io.to(`journey:${journeyId}`).emit('journey:update', guestPayload);
    },
    emitJourneyGuestEnded(journeyId, guestPayload) {
      if (!io || !journeyId) return;
      const room = `journey:${journeyId}`;
      io.to(room).emit('journey:ended', guestPayload ?? { journeyId, status: 'ended' });
      io.in(room).socketsLeave(room);
    },
  };
}
