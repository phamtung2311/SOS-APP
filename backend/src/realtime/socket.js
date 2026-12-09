import { Server } from 'socket.io';
import { verifyIdToken } from '../middleware/auth.js';

export function createRealtimeHub({ server, repos, tokenVerifier } = {}) {
  const io = server
    ? new Server(server, {
        cors: { origin: true, credentials: true },
        transports: ['websocket', 'polling'],
      })
    : null;

  if (io) {
    io.use(async (socket, next) => {
      try {
        const authToken =
          socket.handshake.auth?.token ??
          socket.handshake.headers?.authorization?.replace(/^Bearer\s+/i, '');
        const decoded = await verifyIdToken(authToken, tokenVerifier);
        socket.data.uid = decoded.uid;
        socket.data.email = decoded.email ?? null;
        return next();
      } catch {
        return next(new Error('UNAUTHORIZED'));
      }
    });

    io.on('connection', (socket) => {
      const uid = socket.data.uid;
      if (uid) {
        socket.join(`user:${uid}`);
      }

      socket.on('join', async (room, ack) => {
        try {
          if (typeof room !== 'string') {
            ack?.({ ok: false, error: 'INVALID_ROOM' });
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
  };
}
