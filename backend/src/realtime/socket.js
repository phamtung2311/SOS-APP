import { Server } from 'socket.io';
import { env, resolveCorsOriginOption } from '../config/env.js';
import {
  compileTrustedProxyPolicy,
  isRequestSecureViaTrustedProxy,
  resolvePeerTrustEvaluator,
  resolveTrustedClientIp,
} from '../config/proxyTrust.js';
import { resolveUserAuthContext, verifyIdToken } from '../middleware/auth.js';
import {
  createGuestCodeAttemptLimiter,
  createMemoryRateLimitStore,
} from '../middleware/rateLimit.js';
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
  guestJoinMaxTotalAttempts = 120,
  socketJoinMaxPerMinute = 60,
  socketConnectMaxPerMinute = 300,
  rateLimitStore = null,
  rateLimitNowProvider,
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

  const activeRateLimitStore = rateLimitStore ??
    createMemoryRateLimitStore({ nowProvider: rateLimitNowProvider });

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
          const clientIp = resolveTrustedClientIp(req, peerTrustEvaluator);
          const reservation = activeRateLimitStore.reserve([{
            scope: 'ip',
            windowMs: 60_000,
            max: socketConnectMaxPerMinute,
            key: `socket_connect:ip:${clientIp}`,
          }]);
          if (!reservation.ok) return callback('RATE_LIMITED', false);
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

  // Quota mã guest dùng chung REST public lookup + Socket guest join theo
  // IP tin cậy. Chính sách tính thất bại giữ như 2.1.5: join không thành
  // công (sai định dạng, mã không tồn tại, hết hạn, bị thu hồi, hành trình
  // đã kết thúc) đều tính; join đúng mã còn hiệu lực hoàn chỗ thất bại.
  // Lượt đang xử lý được đặt chỗ đồng bộ trước await repository nên
  // concurrent không vượt giới hạn. Tổng lượt guest cũng có trần chống spam.
  const guestCodeAttemptLimiter = createGuestCodeAttemptLimiter({
    store: activeRateLimitStore,
    telemetry,
    windowMs: guestJoinWindowMs,
    maxFailures: guestJoinMaxAttempts,
    maxTotal: guestJoinMaxTotalAttempts,
  });
  const reserveGuestJoinAttempt = (ip) => guestCodeAttemptLimiter.reserve(ip);

  // Thế hệ phòng guest theo hành trình: tăng mỗi lần đóng phòng (thu hồi/đổi
  // mã/kết thúc/hết hạn) để join đang await repository phát hiện trạng thái
  // đã đổi và xác thực lại thay vì vào phòng bằng quyền cũ.
  const journeyGuestGeneration = new Map();
  const guestGenerationOf = (journeyId) => journeyGuestGeneration.get(journeyId) ?? 0;

  function clearGuestTimer(socket) {
    if (socket.data.guestExpiryTimer) {
      clearTimeout(socket.data.guestExpiryTimer);
      socket.data.guestExpiryTimer = null;
    }
  }

  function scheduleGuestExpiry(socket, journeyId, codeHash, expiresAt) {
    clearGuestTimer(socket);
    socket.data.guestJourneyId = journeyId;
    socket.data.guestCodeHash = codeHash;
    const expiresMs = expiresAt ? new Date(expiresAt).getTime() : NaN;
    if (!Number.isFinite(expiresMs)) return;
    const delayMs = Math.max(0, expiresMs - Date.now());
    socket.data.guestExpiryTimer = setTimeout(() => {
      socket.data.guestExpiryTimer = null;
      if (socket.data.guestJourneyId !== journeyId ||
          socket.data.guestCodeHash !== codeHash) {
        return;
      }
      socket.data.guestJourneyId = null;
      socket.data.guestCodeHash = null;
      socket.emit('journey:ended', {
        journeyId,
        status: 'expired',
        expiresAt,
        endedAt: expiresAt,
        updatedAt: new Date().toISOString(),
      });
      socket.leave(`journey:${journeyId}`);
    }, delayMs);
    socket.data.guestExpiryTimer.unref?.();
  }

  function evictGuestSocket(socket, journeyId, payload) {
    clearGuestTimer(socket);
    if (socket.data.guestJourneyId === journeyId) {
      socket.data.guestJourneyId = null;
      socket.data.guestCodeHash = null;
    }
    if (payload) socket.emit('journey:ended', payload);
    socket.leave(`journey:${journeyId}`);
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
          clearGuestTimer(socket);
          socket.data.guestJourneyId = null;
          socket.data.guestCodeHash = null;
          for (const room of socket.rooms) {
            if (room.startsWith('journey:')) {
              socket.leave(room);
            }
          }
        });

        socket.on('guest:join_journey', async (payload, ack) => {
          const clientIp = resolveTrustedClientIp(socket.request, peerTrustEvaluator);
          // Đặt chỗ quota đồng bộ TRƯỚC mọi await: concurrent join không
          // vượt giới hạn dù repository chậm.
          const reservation = reserveGuestJoinAttempt(clientIp);
          if (!reservation.ok) {
            await telemetry?.recordEvent?.({
              uid: null,
              eventType: 'RATE_LIMIT_HIT',
              severity: 'HIGH',
              ipAddress: clientIp,
              metadata: {
                limiter: 'guest_socket_join_journey',
                scope: reservation.blockedScope,
              },
            });
            ack?.({
              ok: false,
              error: 'RATE_LIMITED',
              code: 'GUEST_CODE_RATE_LIMITED',
              retryAfterSeconds: reservation.retryAfterSeconds,
            });
            return;
          }
          let success = false;
          try {
            if (
              payload &&
              typeof payload === 'object' &&
              (Object.prototype.hasOwnProperty.call(payload, 'key') ||
                Object.prototype.hasOwnProperty.call(payload, 'decryptionKey'))
            ) {
              ack?.({ ok: false, error: 'ZERO_KNOWLEDGE_VIOLATION' });
              return;
            }
            const shareCode = String(payload?.shareCode ?? '').trim();
            if (!SHARE_CODE_RE.test(shareCode)) {
              ack?.({ ok: false, error: 'INVALID_SHARE_CODE' });
              return;
            }
            const codeHash = hashShareCode(shareCode);
            const lookup = () => (repos?.journeys?.getPublicGuestViewByCodeHash
              ? repos.journeys.getPublicGuestViewByCodeHash(codeHash)
              : null);
            const generationSnapshot = new Map(journeyGuestGeneration);
            let found = await lookup();
            const journeyId = found?.journey?.journeyId;
            if (journeyId &&
                (journeyGuestGeneration.get(journeyId) ?? 0) !==
                  (generationSnapshot.get(journeyId) ?? 0)) {
              // Phòng guest vừa bị đóng (revoke/rotate/complete) trong lúc
              // await: tra lại để không vào phòng bằng quyền đã mất.
              found = await lookup();
            }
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
              if (room.startsWith('journey:')) socket.leave(room);
            }
            socket.join(`journey:${guestPayload.journeyId}`);
            scheduleGuestExpiry(
              socket, guestPayload.journeyId, codeHash, guestPayload.expiresAt,
            );
            success = true;
            ack?.({ ok: true, journey: guestPayload });
          } catch {
            ack?.({ ok: false, error: 'INTERNAL_ERROR' });
          } finally {
            reservation.release(success);
          }
        });

        socket.on('disconnect', () => {
          clearGuestTimer(socket);
          socket.data.guestJourneyId = null;
          socket.data.guestCodeHash = null;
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
        // Đặt chỗ quota đồng bộ trước kiểm tra thành viên async; leave
        // không bị giới hạn để luôn rời phòng được.
        const joinReservation = activeRateLimitStore.reserve([{
          scope: 'uid',
          windowMs: 60_000,
          max: socketJoinMaxPerMinute,
          key: `socket_join:uid:${uid}`,
        }]);
        if (!joinReservation.ok) {
          ack?.({
            ok: false,
            error: 'RATE_LIMITED',
            code: 'SOCKET_JOIN_RATE_LIMITED',
            retryAfterSeconds: joinReservation.retryAfterSeconds,
          });
          return;
        }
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
    rateLimitStore: activeRateLimitStore,
    guestCodeAttemptLimiter,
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
    async emitJourneyGuestUpdate(journeyId, guestPayload, session = {}) {
      if (!io || !journeyId || !guestPayload) return;
      if (guestPayload.journeyId !== journeyId) return;
      const expectedShareCodeHash = session.expectedShareCodeHash ?? null;
      if (!expectedShareCodeHash) return;
      // Xác minh quyền/phiên hiện hành TRƯỚC cả update lẫn kết thúc:
      // payload phiên cũ (kể cả đã hết hạn) không được đóng phiên mới.
      const generationAtStart = guestGenerationOf(journeyId);
      let current = null;
      try {
        current = await repos?.journeys?.getById?.(journeyId);
        if (guestGenerationOf(journeyId) !== generationAtStart) return;
      } catch {
        return;
      }
      if (!current) return;
      if (current.shareCodeHash !== expectedShareCodeHash) {
        // Phiên đã rotate/revoke sang mã khác: payload cũ bị loại bỏ,
        // không phát update và không phát ended cho guest phiên mới.
        return;
      }
      const currentValid = current.status === 'active' &&
        current.expiresAt &&
        Date.now() < new Date(current.expiresAt).getTime();
      if (!currentValid) {
        // Expiry/revoke/kết thúc hợp lệ của đúng phiên này.
        this.emitJourneyGuestEnded(journeyId, {
          journeyId,
          status: current.status === 'active' ? 'expired' : current.status,
          expiresAt: current.expiresAt ?? null,
          endedAt: new Date().toISOString(),
          updatedAt: current.updatedAt ?? null,
        }, { expectedShareCodeHash });
        return;
      }
      // Phiên hiện hành còn hợp lệ: payload cũ hết hạn không đóng phiên,
      // chỉ bỏ qua payload đó; update hợp lệ kế tiếp vẫn phát bình thường.
      const payloadExpiresMs = guestPayload.expiresAt
        ? new Date(guestPayload.expiresAt).getTime()
        : NaN;
      if (guestPayload.status !== 'active' ||
          !Number.isFinite(payloadExpiresMs) ||
          payloadExpiresMs <= Date.now()) {
        return;
      }
      const room = `journey:${journeyId}`;
      for (const guestSocketId of [...(io.sockets.adapter.rooms.get(room) ?? [])]) {
        const target = io.sockets.sockets.get(guestSocketId);
        if (!target?.data?.isGuest || target.data.guestJourneyId !== journeyId) {
          continue;
        }
        if (target.data.guestCodeHash !== current.shareCodeHash ||
            target.data.guestCodeHash !== expectedShareCodeHash) {
          evictGuestSocket(target, journeyId, {
            journeyId, status: 'revoked',
            expiresAt: current.expiresAt,
            endedAt: new Date().toISOString(),
            updatedAt: current.updatedAt ?? null,
          });
          continue;
        }
        scheduleGuestExpiry(
          target, journeyId, target.data.guestCodeHash, current.expiresAt,
        );
        target.emit('journey:update', {
          ...guestPayload,
          expiresAt: current.expiresAt,
        });
      }
    },
    emitJourneyGuestEnded(journeyId, guestPayload, session = {}) {
      if (!io || !journeyId) return;
      journeyGuestGeneration.set(journeyId, guestGenerationOf(journeyId) + 1);
      const room = `journey:${journeyId}`;
      const payload = guestPayload ?? { journeyId, status: 'ended' };
      for (const guestSocketId of [...(io.sockets.adapter.rooms.get(room) ?? [])]) {
        const target = io.sockets.sockets.get(guestSocketId);
        if (!target) continue;
        // Ended ràng buộc phiên: chỉ đẩy guest của đúng mã bị kết thúc,
        // guest phiên mới cùng journeyId không bị đóng nhầm.
        if (session.expectedShareCodeHash &&
            target.data?.guestCodeHash !== session.expectedShareCodeHash) {
          continue;
        }
        evictGuestSocket(target, journeyId, payload);
      }
      // Dọn generation an toàn: chỉ xóa sau 60s nếu không có đóng phòng mới,
      // đủ cho join/update đang chờ phát hiện thay đổi.
      const generation = guestGenerationOf(journeyId);
      const cleanup = setTimeout(() => {
        if (guestGenerationOf(journeyId) === generation) {
          journeyGuestGeneration.delete(journeyId);
        }
      }, 60 * 1000);
      cleanup.unref?.();
    },
  };
}
