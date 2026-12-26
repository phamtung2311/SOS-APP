import { randomUUID } from 'node:crypto';
import { httpError } from '../middleware/errorHandler.js';

export function publicBreak(value, now = new Date()) {
  const b = value ?? {};
  if (b.until && Date.parse(b.until) <= +now) return {};
  if (b.mode === 'request') return {};
  return b.mode ? { locationPaused: true, pauseUntil: b.until ?? null } : {};
}

export function breakDecision({ actor, owner, previous, body, now = Date.now() }) {
  const policy = owner.guardianPolicy;
  const { action, minutes } = body;
  const forbidden = () => { throw httpError(403, 'NOT_ALLOWED', 'Bạn không có quyền thực hiện thao tác này.'); };
  const invalid = () => { throw httpError(400, 'INVALID_PAUSE', 'Lựa chọn tạm dừng không hợp lệ.'); };
  const until = (n) => new Date(now + n * 60000).toISOString();
  if (action === 'approve' || action === 'deny') {
    if (actor.role !== 'parent' || actor.uid !== policy.guardianUid ||
        !policy.requiresGuardianApprovalForRoutinePause) forbidden();
    if (previous.guardian !== actor.uid || previous.mode !== 'request' || previous.id !== body.requestId ||
        Date.parse(previous.until) <= now) {
      throw httpError(409, 'STALE_REQUEST', 'Yêu cầu đã hết hạn hoặc được xử lý.');
    }
    return action === 'approve' ? { mode: 'pause', until: until(previous.minutes) } : {};
  }
  if (actor.uid !== owner.uid) forbidden();
  if (action === 'resume') return {};
  // A private stop does not send a reason, a push or a request to the guardian.
  if (action === 'safety') return { mode: 'off' };
  if (action === 'sos' && policy.canUseEmergencyOnlySharing) return { mode: 'sos' };
  if (action !== 'pause') invalid();
  if (![30, 60, 180, 0].includes(minutes)) invalid();
  if (policy.requiresGuardianApprovalForRoutinePause) {
    if (!minutes || !policy.guardianUid || publicBreak(previous, now).locationPaused) invalid();
    return { mode: 'request', id: randomUUID(), minutes, until: until(1440), guardian: policy.guardianUid };
  }
  return { mode: 'pause', until: minutes ? until(minutes) : null };
}
