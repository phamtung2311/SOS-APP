import crypto from 'node:crypto';
import { Router } from 'express';
import { notifyRecipients } from '../services/fcmService.js';
import { httpError } from '../middleware/errorHandler.js';

/**
 * Chat nhóm gia đình (Schema V2): mỗi gia đình có đúng một family_chats,
 * thành viên = toàn bộ thành viên active của nhà. Không còn chat 1-1 bạn bè:
 * POST { familyId } hoặc { peerUid } (peer phải cùng gia đình) đều trả về
 * nhóm chat của gia đình đó. Tin nhắn chỉ lưu ciphertext E2EE.
 */
export function createChatsRouter({ repos, realtime, fcmService }) {
  const router = Router();

  const ensureChatMember = async (chatId, uid) => {
    const chat = await repos.chats.getById(chatId);
    if (!chat) throw httpError(404, 'NOT_FOUND', 'Family chat not found');
    if (!chat.members.includes(uid)) {
      throw httpError(403, 'FORBIDDEN', 'Not a member of this family chat');
    }
    return chat;
  };

  async function resolveFamilyChat(body, uid) {
    const wantsDirect = body.direct === true || body.chatType === 'direct';
    if (wantsDirect) {
      const peerUid = body.peerUid
        ? String(body.peerUid).trim()
        : (Array.isArray(body.members)
          ? body.members.map((m) => String(m).trim()).find((m) => m && m !== uid)
          : null);
      if (!peerUid || peerUid === uid) {
        throw httpError(400, 'BAD_REQUEST', 'peerUid is required for direct family chat');
      }
      const familyId = await repos.families.resolveSharedFamilyId(uid, peerUid);
      if (!familyId) {
        throw httpError(403, 'NOT_SAME_FAMILY',
          'Direct chat is only allowed between members of the same family');
      }
      return repos.chats.getOrCreateDirectChat(familyId, uid, peerUid);
    }
    if (body.familyId) {
      const familyId = String(body.familyId).trim();
      const member = await repos.families.getMember(familyId, uid);
      if (!member) {
        throw httpError(403, 'NOT_SAME_FAMILY', 'Not a member of this family');
      }
      return repos.chats.getByFamilyId(familyId);
    }
    const peerUid = body.peerUid
      ? String(body.peerUid).trim()
      : (Array.isArray(body.members)
        ? body.members.map((m) => String(m).trim()).find((m) => m && m !== uid)
        : null);
    if (!peerUid || peerUid === uid) {
      throw httpError(400, 'BAD_REQUEST', 'familyId or peerUid is required');
    }
    const familyId = await repos.families.resolveSharedFamilyId(uid, peerUid);
    if (!familyId) {
      throw httpError(403, 'NOT_SAME_FAMILY',
        'Chat is only allowed between members of the same family');
    }
    return repos.chats.getByFamilyId(familyId);
  }

  router.post('/', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      if (body.chatId) {
        const existing = await repos.chats.getById(String(body.chatId).trim());
        if (existing) {
          if (!existing.members.includes(req.uid)) {
            return next(httpError(403, 'FORBIDDEN', 'Not a member of this family chat'));
          }
          return res.json({ chat: existing });
        }
      }
      const chat = await resolveFamilyChat(body, req.uid);
      if (!chat) return next(httpError(404, 'NOT_FOUND', 'Family chat not found'));
      // Nhóm chat đã tồn tại từ lúc tạo gia đình (trigger bootstrap).
      return res.status(200).json({ chat });
    } catch (err) { next(err); }
  });

  router.put('/:chatId', async (req, res, next) => {
    try {
      const chatId = String(req.params.chatId ?? '').trim();
      const body = req.body ?? {};
      const existing = await repos.chats.getById(chatId);
      if (!existing) {
        // chatId lạ: chỉ chấp nhận khi body xác định được gia đình chung,
        // và trả về nhóm chat thật của gia đình đó.
        const chat = await resolveFamilyChat(body, req.uid);
        if (!chat) return next(httpError(404, 'NOT_FOUND', 'Family chat not found'));
        return res.json({ chat });
      }
      if (!existing.members.includes(req.uid)) {
        return next(httpError(403, 'FORBIDDEN', 'Not a member of this family chat'));
      }
      if (Array.isArray(body.members)) {
        const requested = new Set(body.members.map((m) => String(m).trim()).filter(Boolean));
        const outside = [...requested].filter((m) => !existing.members.includes(m));
        if (outside.length) {
          return next(httpError(403, 'NOT_SAME_FAMILY',
            'Family chat members are exactly the active family members'));
        }
      }
      const hasTyping = 'typing' in body;
      const typingPayload = hasTyping
        ? (body.typing ? { uid: req.uid, at: new Date().toISOString() } : null)
        : undefined;
      const updated = await repos.chats.upsertChat(chatId, existing.members, {
        typing: typingPayload,
        hasTyping,
        familyId: existing.familyId,
      });
      realtime?.emitToRoom(`chat:${chatId}`, 'chat:updated', updated);
      realtime?.emitToUsers(updated.members, 'chat:updated', updated);
      return res.json({ chat: updated });
    } catch (err) { next(err); }
  });

  router.get('/:chatId', async (req, res, next) => {
    try {
      const chat = await ensureChatMember(req.params.chatId, req.uid);
      res.json({ chat });
    } catch (err) { next(err); }
  });

  router.get('/:chatId/messages', async (req, res, next) => {
    try {
      await ensureChatMember(req.params.chatId, req.uid);
      const messages = await repos.chats.listMessages(req.params.chatId);
      res.json({ messages });
    } catch (err) { next(err); }
  });

  router.post('/:chatId/messages', async (req, res, next) => {
    try {
      const chat = await ensureChatMember(req.params.chatId, req.uid);
      const body = req.body ?? {};
      if ('plaintext' in body && body.plaintext !== null && body.plaintext !== undefined) {
        return next(httpError(400, 'ZERO_KNOWLEDGE_VIOLATION',
          'Plaintext message content is forbidden on server'));
      }
      if (!body.ciphertextBase64 || !body.nonceBase64 || !body.macBase64) {
        return next(httpError(400, 'BAD_REQUEST',
          'ciphertextBase64, nonceBase64, and macBase64 are required'));
      }
      const message = await repos.chats.createMessage(chat.chatId, {
        id: String(body.id ?? crypto.randomUUID()).trim(),
        senderUid: req.uid,
        senderName: body.senderName ?? 'Thành viên',
        senderEmail: body.senderEmail ?? req.email ?? null,
        senderPhotoUrl: body.senderPhotoUrl ?? null,
        type: ['text', 'image', 'audio', 'location_pin'].includes(body.type) ? body.type : 'text',
        ciphertextBase64: String(body.ciphertextBase64),
        nonceBase64: String(body.nonceBase64),
        macBase64: String(body.macBase64),
        recipientKeys: (body.recipientKeys && typeof body.recipientKeys === 'object')
          ? body.recipientKeys : {},
        ephemeral: Boolean(body.ephemeral),
        ephemeralDuration: body.ephemeralDuration != null ? Number(body.ephemeralDuration) : null,
        ephemeralUntil: body.ephemeralUntil ?? null,
        status: 'sent',
        readBy: [],
      });
      realtime?.emitToRoom(`chat:${chat.chatId}`, 'chat:message', message);
      realtime?.emitToUsers(chat.members, 'chat:message', message);
      void notifyRecipients(repos.users, chat.members, req.uid, fcmService?.sendChatNotification,
        { chatId: chat.chatId, messageId: message.id, familyId: chat.familyId });
      res.status(201).json({ message });
    } catch (err) { next(err); }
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
    } catch (err) { next(err); }
  });

  router.delete('/:chatId/messages/:msgId', async (req, res, next) => {
    try {
      const chat = await ensureChatMember(req.params.chatId, req.uid);
      await repos.chats.deleteMessage(chat.chatId, req.params.msgId);
      const payload = { chatId: chat.chatId, msgId: req.params.msgId };
      realtime?.emitToRoom(`chat:${chat.chatId}`, 'chat:message_deleted', payload);
      realtime?.emitToUsers(chat.members, 'chat:message_deleted', payload);
      res.json({ ok: true });
    } catch (err) { next(err); }
  });

  return router;
}
