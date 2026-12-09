import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

export function createChatsRouter({ repos, realtime }) {
  const router = Router();

  const ensureChatMember = async (chatId, uid) => {
    const chat = await repos.chats.getById(chatId);
    if (!chat) throw httpError(404, 'NOT_FOUND', 'Chat room not found');
    if (!chat.members.includes(uid)) {
      throw httpError(403, 'FORBIDDEN', 'Not a member of this chat room');
    }
    return chat;
  };

  router.put('/:chatId', async (req, res, next) => {
    try {
      const chatId = String(req.params.chatId ?? '').trim();
      const body = req.body ?? {};
      const existing = await repos.chats.getById(chatId);

      if (existing) {
        if (!existing.members.includes(req.uid)) {
          return next(httpError(403, 'FORBIDDEN', 'Not a member of this chat room'));
        }
        if (Array.isArray(body.members)) {
          const reqSorted = [...body.members].map(String).sort();
          const curSorted = [...existing.members].sort();
          if (
            reqSorted.length !== curSorted.length ||
            reqSorted.some((v, idx) => v !== curSorted[idx])
          ) {
            return next(
              httpError(403, 'IMMUTABLE_FIELD', 'Chat members cannot be modified after creation'),
            );
          }
        }
        const hasTyping = 'typing' in body;
        const typingPayload = hasTyping
          ? body.typing
            ? { uid: req.uid, at: new Date().toISOString() }
            : null
          : undefined;
        const updated = await repos.chats.upsertChat(chatId, existing.members, {
          typing: typingPayload,
          hasTyping,
        });
        realtime?.emitToRoom(`chat:${chatId}`, 'chat:updated', updated);
        realtime?.emitToUsers(updated.members, 'chat:updated', updated);
        return res.json({ chat: updated });
      }

      const rawMembers = Array.isArray(body.members)
        ? body.members.map((m) => String(m).trim()).filter(Boolean)
        : body.peerUid
          ? [req.uid, String(body.peerUid).trim()]
          : [];
      const uniqueMembers = Array.from(new Set(rawMembers));
      if (uniqueMembers.length !== 2 || !uniqueMembers.includes(req.uid)) {
        return next(
          httpError(400, 'BAD_REQUEST', 'Chat creation requires exactly 2 members including requester'),
        );
      }
      const created = await repos.chats.upsertChat(chatId, uniqueMembers, {
        typing: 'typing' in body ? body.typing : undefined,
        hasTyping: 'typing' in body,
      });
      res.status(200).json({ chat: created });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:chatId', async (req, res, next) => {
    try {
      const chat = await ensureChatMember(req.params.chatId, req.uid);
      res.json({ chat });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:chatId/messages', async (req, res, next) => {
    try {
      await ensureChatMember(req.params.chatId, req.uid);
      const messages = await repos.chats.listMessages(req.params.chatId);
      res.json({ messages });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:chatId/messages', async (req, res, next) => {
    try {
      const chat = await ensureChatMember(req.params.chatId, req.uid);
      const body = req.body ?? {};
      // Zero-Knowledge enforcement: reject plaintext fields on wire
      if ('plaintext' in body && body.plaintext !== null && body.plaintext !== undefined) {
        return next(
          httpError(400, 'ZERO_KNOWLEDGE_VIOLATION', 'Plaintext message content is forbidden on server'),
        );
      }
      if (!body.ciphertextBase64 || !body.nonceBase64 || !body.macBase64) {
        return next(
          httpError(400, 'BAD_REQUEST', 'ciphertextBase64, nonceBase64, and macBase64 are required'),
        );
      }

      const message = await repos.chats.createMessage(chat.chatId, {
        id: String(body.id ?? crypto.randomUUID()).trim(),
        senderUid: req.uid,
        senderId: req.uid,
        senderName: body.senderName ?? 'Thành viên',
        senderEmail: body.senderEmail ?? req.email ?? null,
        senderPhotoUrl: body.senderPhotoUrl ?? null,
        type: body.type === 'image' ? 'image' : 'text',
        ciphertextBase64: String(body.ciphertextBase64),
        nonceBase64: String(body.nonceBase64),
        macBase64: String(body.macBase64),
        ephemeral: Boolean(body.ephemeral),
        ephemeralDuration: body.ephemeralDuration != null ? Number(body.ephemeralDuration) : null,
        ephemeralUntil: body.ephemeralUntil ?? null,
        status: 'sent',
        readBy: [],
      });

      realtime?.emitToRoom(`chat:${chat.chatId}`, 'chat:message', message);
      realtime?.emitToUsers(chat.members, 'chat:message', message);
      res.status(201).json({ message });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:chatId/messages/:msgId', async (req, res, next) => {
    try {
      const chat = await ensureChatMember(req.params.chatId, req.uid);
      const status = req.body?.status ? String(req.body.status).trim().toLowerCase() : undefined;
      if (status && !['sent', 'delivered', 'read'].includes(status)) {
        return next(httpError(400, 'BAD_REQUEST', 'Invalid message status'));
      }
      const markRead = status === 'read' || req.body?.markRead === true;
      const updated = await repos.chats.updateMessageStatus(chat.chatId, req.params.msgId, {
        status,
        readByUid: markRead ? req.uid : null,
      });
      if (!updated) return next(httpError(404, 'NOT_FOUND', 'Message not found'));

      realtime?.emitToRoom(`chat:${chat.chatId}`, 'chat:message', updated);
      realtime?.emitToUsers(chat.members, 'chat:message', updated);
      res.json({ message: updated });
    } catch (err) {
      next(err);
    }
  });

  router.delete('/:chatId/messages/:msgId', async (req, res, next) => {
    try {
      const chat = await ensureChatMember(req.params.chatId, req.uid);
      await repos.chats.deleteMessage(chat.chatId, req.params.msgId);
      const payload = { chatId: chat.chatId, msgId: req.params.msgId };
      realtime?.emitToRoom(`chat:${chat.chatId}`, 'chat:message_deleted', payload);
      realtime?.emitToUsers(chat.members, 'chat:message_deleted', payload);
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
