import { publicBreak } from '../services/locationBreak.js';
import crypto from 'node:crypto';
import {
  AGE_GROUPS,
  BIRTH_DATE_STATUSES,
  canViewerAccessRoutineLocation,
  evaluateGuardianBirthDateConfirmation,
  evaluateGuardianshipEstablishment,
  evaluateMemberGuardianPolicy,
  evaluateOwnerLocationPrivacyChange,
  normalizeBirthDateStatus,
  normalizeStoredBirthDate,
} from '../services/familyGuardianPolicy.js';
import {
  alertSeverityForDbType,
  alertTypeFromDb,
  alertTypeToDb,
  apiRoleFromDb,
  circleRelationFor,
  computeDrillCadence,
  dbRoleFromApi,
  defaultRelationForRole,
  isGhostUntilActive,
  relationCodeForLabel,
  relationLabelFor,
  taskStatusFromDb,
  taskStatusToDb,
  toIsoOrNull,
} from './familyShared.js';

function parseJson(value, fallback) {
  if (value === null || value === undefined) return fallback;
  if (typeof value === 'object') return value;
  try { return JSON.parse(String(value)); } catch { return fallback; }
}

const sha256Hex = (text) => crypto.createHash('sha256').update(String(text)).digest('hex');

const mapRawMemberRow = (r) => ({
  uid: r.user_uid,
  displayName: r.display_name ?? 'Người dùng',
  email: r.email ?? '',
  photoUrl: r.photo_url ?? null,
  role: apiRoleFromDb(r.family_role),
  dbRole: r.family_role,
  relation: relationLabelFor(r.family_relation, r.relation_label),
  relationCode: r.family_relation,
  nickname: r.nickname ?? null,
  rawGuardianUid: r.guardian_uid ?? null,
  rawGuardianStatus: r.guardian_status ?? 'none',
  locationBreak: r.location_break,
  rawGuardianLocked: Boolean(r.guardian_locked),
  rawEmergencyOnlySharing: Boolean(r.emergency_only_sharing),
  rawBirthDate: normalizeStoredBirthDate(r.birth_date),
  rawBirthDateStatus: normalizeBirthDateStatus(
    r.birth_date_status,
    Boolean(normalizeStoredBirthDate(r.birth_date)),
  ),
  canViewLocation: r.can_view_location !== false,
  alertEnabled: r.alert_enabled !== false,
  isGhost: isGhostUntilActive(r.ghost_until),
  ghostUntil: isGhostUntilActive(r.ghost_until) ? toIsoOrNull(r.ghost_until) : null,
  joinedAt: toIsoOrNull(r.joined_at),
  signalThresholdMinutes: Number(r.signal_timeout_minutes ?? 30),
  signalLostSince: toIsoOrNull(r.signal_lost_since),
});

const finalizeMemberWithPolicy = (base, familyMembers = null, now = new Date()) => {
  const guardianPolicy = evaluateMemberGuardianPolicy({
    member: {
      uid: base.uid,
      role: base.role,
      dbRole: base.dbRole,
      relation: base.relation,
      guardianUid: base.rawGuardianUid,
      guardianStatus: base.rawGuardianStatus,
      guardianLocked: base.rawGuardianLocked,
      canViewLocation: base.canViewLocation,
      alertEnabled: base.alertEnabled,
      emergencyOnlySharing: base.rawEmergencyOnlySharing,
    },
    user: {
      birthDate: base.rawBirthDate,
      birthDateStatus: base.rawBirthDateStatus,
    },
    familyMembers,
    now,
  });

  const agedOutChild =
    base.role === 'child' && guardianPolicy.ageGroup === AGE_GROUPS.INDEPENDENT;
  const visibleGuardianUid = agedOutChild ? null : base.rawGuardianUid;
  const visibleGuardianStatus = agedOutChild ? 'none' : base.rawGuardianStatus;

  return {
    ...publicBreak(base.locationBreak, now),
    uid: base.uid,
    displayName: base.displayName,
    email: base.email,
    photoUrl: base.photoUrl,
    role: base.role,
    dbRole: base.dbRole,
    relation: base.relation,
    relationCode: base.relationCode,
    nickname: base.nickname,
    guardianUid: visibleGuardianUid,
    guardianStatus: visibleGuardianStatus,
    guardianLocked: guardianPolicy.effectiveGuardianLocked,
    canViewLocation: base.canViewLocation,
    emergencyOnlySharing: guardianPolicy.emergencyOnlySharing,
    alertEnabled: base.alertEnabled,
    isGhost: base.isGhost,
    ghostUntil: base.ghostUntil,
    joinedAt: base.joinedAt,
    signalThresholdMinutes: base.signalThresholdMinutes,
    signalLostSince: base.signalLostSince,
    ageGroup: guardianPolicy.ageGroup,
    guardianPolicy,
  };
};

const mapAlertRow = (r) => ({
  id: r.alert_id,
  familyId: r.family_id,
  childUid: r.subject_uid ?? null,
  subjectUid: r.subject_uid ?? null,
  type: alertTypeFromDb(r.alert_type),
  dbType: r.alert_type,
  severity: r.severity,
  notifyScope: r.notify_scope,
  title: r.title,
  body: r.body ?? '',
  metadata: parseJson(r.metadata_json, {}),
  readBy: parseJson(r.read_by_json, []),
  status: r.status,
  zoneId: r.zone_id ?? null,
  sosId: r.sos_id ?? null,
  taskId: r.task_id ?? null,
  createdAt: toIsoOrNull(r.created_at),
});

const mapInviteRow = (r, code = null) => ({
  code,
  invitationId: r.invitation_id,
  familyId: r.family_id,
  role: apiRoleFromDb(r.assigned_role),
  relation: relationLabelFor(r.assigned_relation, r.relation_label),
  createdBy: r.invited_by_uid,
  status: r.status === 'pending' ? 'active' : r.status === 'accepted' ? 'used' : r.status,
  usedByUid: r.used_by_uid ?? null,
  usedAt: toIsoOrNull(r.used_at),
  createdAt: toIsoOrNull(r.created_at),
  expiresAt: toIsoOrNull(r.expires_at),
});

// Hàng việc nhà API = một task_occurrence gắn với family_tasks (định nghĩa).
const mapTaskRow = (r) => ({
  id: r.occurrence_id,
  occurrenceId: r.occurrence_id,
  taskId: r.task_id,
  familyId: r.family_id,
  createdBy: r.created_by_uid,
  assigneeUid: r.assignee_uid,
  title: r.title,
  description: r.description ?? '',
  category: r.category,
  remindAt: toIsoOrNull(r.remind_at),
  dueAt: toIsoOrNull(r.due_at),
  repeat: r.recurrence_type === 'once' ? 'none' : r.recurrence_type,
  status: taskStatusFromDb(r.occ_status),
  doneAt: toIsoOrNull(r.completed_at),
  confirmedAt: toIsoOrNull(r.verified_at),
  confirmedBy: r.verified_by_uid ?? null,
  remindedAt: toIsoOrNull(r.reminded_at),
  overdueAlertedAt: toIsoOrNull(r.overdue_alerted_at),
  nextTaskId: r.next_occurrence_id ?? null,
  createdAt: toIsoOrNull(r.occ_created_at),
  updatedAt: toIsoOrNull(r.occ_updated_at),
});

const TASK_SELECT = `
  SELECT occ.occurrence_id, occ.task_id, occ.family_id, occ.assignee_uid,
         occ.scheduled_date, occ.due_at, occ.status AS occ_status,
         occ.completed_at, occ.verified_by_uid, occ.verified_at,
         occ.created_at AS occ_created_at, occ.updated_at AS occ_updated_at,
         ft.created_by_uid, ft.title, ft.description, ft.category,
         ft.recurrence_type,
         (SELECT MIN(rem.remind_at) FROM task_reminders rem
           WHERE rem.occurrence_id = occ.occurrence_id
             AND rem.reminder_kind IN ('before_due', 'at_time')
             AND rem.status IN ('scheduled', 'snoozed', 'sent')) AS remind_at,
         (SELECT MAX(rem.sent_at) FROM task_reminders rem
           WHERE rem.occurrence_id = occ.occurrence_id
             AND rem.reminder_kind IN ('before_due', 'at_time')
             AND rem.status = 'sent') AS reminded_at,
         (SELECT MAX(rem.sent_at) FROM task_reminders rem
           WHERE rem.occurrence_id = occ.occurrence_id
             AND rem.reminder_kind = 'overdue_to_parent'
             AND rem.status = 'sent') AS overdue_alerted_at,
         (SELECT nxt.occurrence_id FROM task_occurrences nxt
           WHERE nxt.task_id = occ.task_id
             AND nxt.scheduled_date > occ.scheduled_date
           ORDER BY nxt.scheduled_date ASC LIMIT 1) AS next_occurrence_id
  FROM task_occurrences occ
  INNER JOIN family_tasks ft ON ft.task_id = occ.task_id`;

/**
 * Repository gia đình PostgreSQL theo Schema V2 (backend/sql/schema.sql là
 * bản chính thức; không tự tạo bảng nữa). Mọi truy cập đều qua family_members
 * trạng thái active, FK composite ở CSDL chặn ghi chéo gia đình.
 */
export function createPostgresFamiliesRepo({
  db,
  ensureUserExists,
  nowProvider = () => new Date(),
}) {
  const MEMBER_SELECT = `SELECT fm.*, u.display_name, u.email, u.photo_url,
      u.birth_date, u.birth_date_status,
      l.signal_timeout_minutes, l.signal_lost_since
    FROM family_members fm
    INNER JOIN users u ON u.uid = fm.user_uid
    LEFT JOIN locations l ON l.uid = fm.user_uid`;

  async function listMembersRaw(executor, familyId) {
    const rows = await executor.query(
      `${MEMBER_SELECT} WHERE fm.family_id = $1 AND fm.status = 'active'
       ORDER BY fm.joined_at ASC, fm.user_uid ASC`,
      [familyId],
    );
    const bases = rows.map(mapRawMemberRow);
    const now = nowProvider();
    return bases.map((b) => finalizeMemberWithPolicy(b, bases, now));
  }

  async function getFamilyWith(executor, familyId, viewerUid = null) {
    const rows = await executor.query(
      `SELECT f.*, fc.chat_id FROM families f
       LEFT JOIN family_chats fc ON fc.family_id = f.family_id
       WHERE f.family_id = $1 AND f.is_active = TRUE LIMIT 1`,
      [familyId],
    );
    if (!rows.length) return null;
    const members = await listMembersRaw(executor, familyId);
    const mine = viewerUid ? members.find((m) => m.uid === viewerUid) : null;
    return {
      id: rows[0].family_id,
      name: rows[0].family_name,
      description: rows[0].description ?? '',
      createdBy: rows[0].created_by_uid,
      chatId: rows[0].chat_id ?? `chat_${familyId}`,
      signalLostThresholdMinutes: Number(rows[0].signal_lost_threshold_minutes ?? 10),
      defaultAlertScope: rows[0].default_alert_scope,
      createdAt: toIsoOrNull(rows[0].created_at),
      updatedAt: toIsoOrNull(rows[0].updated_at),
      myRole: mine?.role ?? null,
      members,
    };
  }

  async function memberRow(executor, familyId, uid) {
    const all = await listMembersRaw(executor, familyId);
    if (all.length) {
      return all.find((m) => m.uid === uid) ?? null;
    }
    const rows = await executor.query(
      `${MEMBER_SELECT} WHERE fm.family_id = $1 AND fm.user_uid = $2 AND fm.status = 'active' LIMIT 1`,
      [familyId, uid],
    );
    return rows.length
      ? finalizeMemberWithPolicy(mapRawMemberRow(rows[0]), null, nowProvider())
      : null;
  }

  async function sharedFamilyRows(executor, uidA, uidB) {
    return executor.query(
      `SELECT a.family_id, a.family_role AS a_role, b.family_role AS b_role
       FROM family_members a
       INNER JOIN family_members b ON b.family_id = a.family_id AND b.status = 'active'
       WHERE a.user_uid = $1 AND b.user_uid = $2 AND a.status = 'active'
       ORDER BY a.joined_at ASC`,
      [uidA, uidB],
    );
  }

  const repo = {
    async readLocationBreak(id, uid) {
      const [row] = await db.query(`SELECT location_break FROM family_members
        WHERE family_id=$1 AND user_uid=$2 AND status='active'`, [id, uid]);
      return row?.location_break ?? {};
    },
    async saveLocationBreak(id, uid, old, next) {
      const rows = await db.query(`UPDATE family_members SET location_break=$4::jsonb
        WHERE family_id=$1 AND user_uid=$2 AND status='active' AND location_break=$3::jsonb
        RETURNING user_uid`, [id, uid, JSON.stringify(old), JSON.stringify(next)]);
      return rows.length === 1;
    },

    // Schema V2 nạp từ backend/sql/schema.sql; không migrate tự động nữa.
    async ensureSchema() { return true; },

    async createFamily({ id, name, createdBy, relation = null }) {
      return db.withTransaction(async (tx) => {
        await ensureUserExists(tx, createdBy);
        // Trigger trg_families_bootstrap tự tạo chủ hộ (head) + nhóm chat.
        await tx.query(
          'INSERT INTO families (family_id, family_name, created_by_uid) VALUES ($1, $2, $3)',
          [id, name, createdBy],
        );
        const label = relation || defaultRelationForRole('parent');
        await tx.query(
          `UPDATE family_members SET relation_label = $3, family_relation = $4
           WHERE family_id = $1 AND user_uid = $2`,
          [id, createdBy, label, relationCodeForLabel(label, 'parent')],
        );
        return getFamilyWith(tx, id, createdBy);
      });
    },

    async getFamily(familyId, viewerUid = null) {
      return getFamilyWith(db, familyId, viewerUid);
    },

    async listForUser(uid) {
      const rows = await db.query(
        `SELECT f.family_id FROM families f
         INNER JOIN family_members fm ON fm.family_id = f.family_id
           AND fm.user_uid = $1 AND fm.status = 'active'
         WHERE f.is_active = TRUE ORDER BY f.created_at ASC`,
        [uid],
      );
      const out = [];
      for (const r of rows) out.push(await getFamilyWith(db, r.family_id, uid));
      return out;
    },

    async getMember(familyId, uid) {
      return memberRow(db, familyId, uid);
    },

    async listMembers(familyId) {
      return listMembersRaw(db, familyId);
    },

    async addMember({ familyId, uid, role, relation = null }) {
      return db.withTransaction(async (tx) => {
        const fam = await tx.query(
          'SELECT family_id FROM families WHERE family_id = $1 AND is_active = TRUE LIMIT 1',
          [familyId],
        );
        if (!fam.length) return null;
        const existing = await tx.query(
          'SELECT status FROM family_members WHERE family_id = $1 AND user_uid = $2 LIMIT 1',
          [familyId, uid],
        );
        if (existing.length && existing[0].status === 'active') return { conflict: true };
        await ensureUserExists(tx, uid);
        const label = relation || defaultRelationForRole(role);
        const dbRole = dbRoleFromApi(role);
        if (existing.length) {
          // Từng bị xóa mềm (status=removed): kích hoạt lại cùng một dòng.
          await tx.query(
            `UPDATE family_members
             SET status = 'active', family_role = $3, family_relation = $4,
                 relation_label = $5, ghost_until = NULL, joined_at = CURRENT_TIMESTAMP
             WHERE family_id = $1 AND user_uid = $2`,
            [familyId, uid, dbRole, relationCodeForLabel(label, role), label],
          );
        } else {
          await tx.query(
            `INSERT INTO family_members
               (family_id, user_uid, family_role, family_relation, relation_label)
             VALUES ($1, $2, $3, $4, $5)`,
            [familyId, uid, dbRole, relationCodeForLabel(label, role), label],
          );
        }
        return memberRow(tx, familyId, uid);
      });
    },

    async updateMember(familyId, uid, { role, relation } = {}) {
      const current = await memberRow(db, familyId, uid);
      if (!current) return null;
      const nextRole = role ?? current.role;
      // Chủ hộ giữ 'head' khi vẫn là phụ huynh; hạ xuống con/ông bà thì mất quyền ghost ngay.
      const dbRole = nextRole === 'parent'
        ? (current.dbRole === 'head' ? 'head' : 'parent')
        : nextRole === 'elder'
          ? 'elder'
          : 'child';
      const label = relation ?? current.relation;
      // Đổi vai trò hoặc quan hệ xưng hô KHÔNG BAO GIỜ tự cấp quyền giám hộ hay bật lại can_view_location.
      // Nếu nâng thành viên lên parent thì gỡ mọi khóa giám hộ cũ (nếu có).
      await db.query(
        `UPDATE family_members
         SET family_role = $3::text, family_relation = $4, relation_label = $5,
             ghost_until = CASE WHEN $3::text IN ('child', 'elder') THEN NULL ELSE ghost_until END,
             guardian_locked = CASE WHEN $3::text IN ('head', 'parent', 'guardian') THEN FALSE ELSE guardian_locked END,
             guardian_uid = CASE WHEN $3::text IN ('head', 'parent', 'guardian') THEN NULL ELSE guardian_uid END,
             guardian_status = CASE WHEN $3::text IN ('head', 'parent', 'guardian') THEN 'none' ELSE guardian_status END
         WHERE family_id = $1 AND user_uid = $2 AND status = 'active'`,
        [familyId, uid, dbRole, relationCodeForLabel(label, nextRole), label],
      );
      return memberRow(db, familyId, uid);
    },

    async removeMember(familyId, uid) {
      return db.withTransaction(async (tx) => {
        const target = await memberRow(tx, familyId, uid);
        if (!target) return null;
        if (target.guardianLocked) {
          return { forbidden: true, reason: 'GUARDIAN_LOCKED', member: target };
        }
        // Nếu DB còn cờ guardian_locked cũ của người đã sang >= 18 tuổi, nhả khóa trước khi xóa mềm.
        await tx.query(
          `UPDATE family_members
           SET guardian_locked = FALSE, status = 'removed', ghost_until = NULL
           WHERE family_id = $1 AND user_uid = $2`,
          [familyId, uid],
        );
        const remaining = await tx.query(
          `SELECT COUNT(*)::int AS n FROM family_members
           WHERE family_id = $1 AND status = 'active'`,
          [familyId],
        );
        let familyDeleted = false;
        if (Number(remaining[0]?.n ?? 0) === 0) {
          try {
            await tx.query('DELETE FROM families WHERE family_id = $1', [familyId]);
            familyDeleted = true;
          } catch {
            // SOS/bằng chứng tham chiếu RESTRICT: giữ lại, chỉ vô hiệu hóa nhà.
            await tx.query('UPDATE families SET is_active = FALSE WHERE family_id = $1', [familyId]);
          }
        }
        return { member: target, familyDeleted };
      });
    },

    // Mã mời 6 số: CSDL chỉ lưu SHA-256 của mã (family_invitations.join_code_hash).
    async createInviteCode(invite) {
      const label = invite.relation ?? null;
      const rows = await db.query(
        `INSERT INTO family_invitations
           (invitation_id, family_id, invited_by_uid, invite_method, join_code_hash,
            assigned_role, assigned_relation, relation_label, expires_at)
         VALUES ($1, $2, $3, 'code', $4, $5, $6, $7, $8)
         ON CONFLICT (join_code_hash) DO NOTHING
         RETURNING *`,
        [
          `finv_${crypto.randomUUID()}`, invite.familyId, invite.createdBy,
          sha256Hex(invite.code), dbRoleFromApi(invite.role),
          relationCodeForLabel(label, invite.role), label, toIsoOrNull(invite.expiresAt),
        ],
      );
      return rows.length ? mapInviteRow(rows[0], invite.code) : null;
    },

    async getInviteCode(code) {
      const rows = await db.query(
        'SELECT * FROM family_invitations WHERE join_code_hash = $1 LIMIT 1',
        [sha256Hex(code)],
      );
      return rows.length ? mapInviteRow(rows[0], code) : null;
    },

    async consumeInviteCode(code, uid) {
      await ensureUserExists(db, uid);
      const rows = await db.query(
        `UPDATE family_invitations
         SET status = 'accepted', used_by_uid = $2, used_at = CURRENT_TIMESTAMP
         WHERE join_code_hash = $1 AND status = 'pending' AND expires_at > CURRENT_TIMESTAMP
         RETURNING *`,
        [sha256Hex(code), uid],
      );
      return rows.length ? mapInviteRow(rows[0], code) : null;
    },

    // --- Lời mời trực tiếp theo Email (người nhận bấm Chấp nhận / Từ chối) ---
    async createEmailInvitation({
      familyId, invitedByUid, recipientEmail, recipientUid = null, role, relation = null, expiresAt,
    }) {
      const normEmail = String(recipientEmail ?? '').trim().toLowerCase();
      let resolvedUid = recipientUid;
      if (!resolvedUid && normEmail) {
        const uRows = await db.query('SELECT uid FROM users WHERE LOWER(email) = $1 LIMIT 1', [normEmail]);
        if (uRows.length) resolvedUid = uRows[0].uid;
      }
      if (resolvedUid) {
        const memRows = await db.query(
          `SELECT 1 FROM family_members WHERE family_id = $1 AND user_uid = $2 AND status = 'active' LIMIT 1`,
          [familyId, resolvedUid],
        );
        if (memRows.length) return { conflict: 'ALREADY_MEMBER' };
      }
      const dupRows = await db.query(
        `SELECT 1 FROM family_invitations
         WHERE family_id = $1 AND invite_method = 'email' AND status = 'pending'
           AND expires_at > CURRENT_TIMESTAMP
           AND (LOWER(recipient_email) = $2 OR ($3::text IS NOT NULL AND recipient_uid = $3))
         LIMIT 1`,
        [familyId, normEmail, resolvedUid],
      );
      if (dupRows.length) return { conflict: 'ALREADY_INVITED' };

      const id = `finv_${crypto.randomUUID()}`;
      const label = relation ?? null;
      const rows = await db.query(
        `INSERT INTO family_invitations
           (invitation_id, family_id, invited_by_uid, invite_method, recipient_uid, recipient_email,
            assigned_role, assigned_relation, relation_label, status, expires_at)
         VALUES ($1, $2, $3, 'email', $4, $5, $6, $7, $8, 'pending', $9)
         RETURNING *`,
        [
          id, familyId, invitedByUid, resolvedUid, normEmail,
          dbRoleFromApi(role), relationCodeForLabel(label, role), label, toIsoOrNull(expiresAt),
        ],
      );
      if (!rows.length) return null;
      const detailRows = await db.query(
        `SELECT fi.*, f.family_name, u_inv.display_name AS inviter_name, u_inv.email AS inviter_email,
                u_rec.display_name AS recipient_name
         FROM family_invitations fi
         JOIN families f ON f.family_id = fi.family_id
         LEFT JOIN users u_inv ON u_inv.uid = fi.invited_by_uid
         LEFT JOIN users u_rec ON u_rec.uid = fi.recipient_uid
         WHERE fi.invitation_id = $1 LIMIT 1`,
        [id],
      );
      const r = detailRows[0] ?? rows[0];
      return {
        id: r.invitation_id,
        familyId: r.family_id,
        familyName: r.family_name ?? 'Gia đình',
        invitedByUid: r.invited_by_uid,
        inviterName: r.inviter_name ?? 'Phụ huynh',
        inviterEmail: r.inviter_email ?? null,
        recipientUid: r.recipient_uid ?? null,
        recipientEmail: r.recipient_email ?? normEmail,
        recipientName: r.recipient_name ?? null,
        role: apiRoleFromDb(r.assigned_role),
        relation: relationLabelFor(r.assigned_relation, r.relation_label),
        status: r.status,
        createdAt: toIsoOrNull(r.created_at),
        expiresAt: toIsoOrNull(r.expires_at),
      };
    },

    async listIncomingInvitations(uid, email = null) {
      const normEmail = email ? String(email).trim().toLowerCase() : null;
      const rows = await db.query(
        `SELECT fi.*, f.family_name, u_inv.display_name AS inviter_name, u_inv.email AS inviter_email
         FROM family_invitations fi
         JOIN families f ON f.family_id = fi.family_id AND f.is_active = TRUE
         LEFT JOIN users u_inv ON u_inv.uid = fi.invited_by_uid
         WHERE fi.invite_method = 'email'
           AND fi.status = 'pending'
           AND fi.expires_at > CURRENT_TIMESTAMP
           AND (fi.recipient_uid = $1 OR ($2::text IS NOT NULL AND LOWER(fi.recipient_email) = $2))
         ORDER BY fi.created_at DESC`,
        [uid, normEmail],
      );
      return rows.map((r) => ({
        id: r.invitation_id,
        familyId: r.family_id,
        familyName: r.family_name ?? 'Gia đình',
        invitedByUid: r.invited_by_uid,
        inviterName: r.inviter_name ?? 'Phụ huynh',
        inviterEmail: r.inviter_email ?? null,
        recipientUid: r.recipient_uid ?? uid,
        recipientEmail: r.recipient_email ?? normEmail,
        role: apiRoleFromDb(r.assigned_role),
        relation: relationLabelFor(r.assigned_relation, r.relation_label),
        status: r.status,
        createdAt: toIsoOrNull(r.created_at),
        expiresAt: toIsoOrNull(r.expires_at),
      }));
    },

    async listFamilyInvitations(familyId) {
      const rows = await db.query(
        `SELECT fi.*, f.family_name, u_inv.display_name AS inviter_name,
                u_rec.display_name AS recipient_name
         FROM family_invitations fi
         JOIN families f ON f.family_id = fi.family_id
         LEFT JOIN users u_inv ON u_inv.uid = fi.invited_by_uid
         LEFT JOIN users u_rec ON u_rec.uid = fi.recipient_uid
         WHERE fi.family_id = $1 AND fi.invite_method = 'email'
           AND fi.status = 'pending' AND fi.expires_at > CURRENT_TIMESTAMP
         ORDER BY fi.created_at DESC`,
        [familyId],
      );
      return rows.map((r) => ({
        id: r.invitation_id,
        familyId: r.family_id,
        familyName: r.family_name ?? 'Gia đình',
        invitedByUid: r.invited_by_uid,
        inviterName: r.inviter_name ?? 'Phụ huynh',
        recipientUid: r.recipient_uid ?? null,
        recipientEmail: r.recipient_email ?? '',
        recipientName: r.recipient_name ?? null,
        role: apiRoleFromDb(r.assigned_role),
        relation: relationLabelFor(r.assigned_relation, r.relation_label),
        status: r.status,
        createdAt: toIsoOrNull(r.created_at),
        expiresAt: toIsoOrNull(r.expires_at),
      }));
    },

    async getEmailInvitationById(invitationId) {
      const rows = await db.query(
        `SELECT fi.*, f.family_name
         FROM family_invitations fi
         JOIN families f ON f.family_id = fi.family_id
         WHERE fi.invitation_id = $1 AND fi.invite_method = 'email' LIMIT 1`,
        [invitationId],
      );
      if (!rows.length) return null;
      const r = rows[0];
      return {
        id: r.invitation_id,
        familyId: r.family_id,
        familyName: r.family_name ?? 'Gia đình',
        invitedByUid: r.invited_by_uid,
        recipientUid: r.recipient_uid ?? null,
        recipientEmail: r.recipient_email ?? null,
        role: apiRoleFromDb(r.assigned_role),
        relation: relationLabelFor(r.assigned_relation, r.relation_label),
        status: r.status,
        expiresAt: toIsoOrNull(r.expires_at),
      };
    },

    async respondEmailInvitation(invitationId, uid, accept) {
      await ensureUserExists(db, uid);
      const nextStatus = accept ? 'accepted' : 'rejected';
      const rows = await db.query(
        `UPDATE family_invitations
         SET status = $2, used_by_uid = $3, used_at = CURRENT_TIMESTAMP,
             recipient_uid = COALESCE(recipient_uid, $3)
         WHERE invitation_id = $1 AND invite_method = 'email'
           AND status = 'pending' AND expires_at > CURRENT_TIMESTAMP
         RETURNING *`,
        [invitationId, nextStatus, uid],
      );
      if (!rows.length) return null;
      const r = rows[0];
      return {
        id: r.invitation_id,
        familyId: r.family_id,
        invitedByUid: r.invited_by_uid,
        recipientUid: r.recipient_uid ?? uid,
        recipientEmail: r.recipient_email ?? null,
        role: apiRoleFromDb(r.assigned_role),
        relation: relationLabelFor(r.assigned_relation, r.relation_label),
        status: r.status,
      };
    },

    async revokeEmailInvitation(familyId, invitationId) {
      const rows = await db.query(
        `UPDATE family_invitations
         SET status = 'revoked'
         WHERE invitation_id = $1 AND family_id = $2
           AND invite_method = 'email' AND status = 'pending'
         RETURNING invitation_id, recipient_uid, recipient_email`,
        [invitationId, familyId],
      );
      return rows.length
        ? { id: rows[0].invitation_id, recipientUid: rows[0].recipient_uid, recipientEmail: rows[0].recipient_email }
        : null;
    },

    async membershipsForUser(uid) {
      const rows = await db.query(
        `SELECT family_id, user_uid, family_role, family_relation, relation_label
         FROM family_members WHERE user_uid = $1 AND status = 'active'
         ORDER BY joined_at ASC`,
        [uid],
      );
      return rows.map((r) => ({
        familyId: r.family_id,
        uid: r.user_uid,
        role: apiRoleFromDb(r.family_role),
        dbRole: r.family_role,
        relation: relationLabelFor(r.family_relation, r.relation_label),
      }));
    },

    async isChild(uid) {
      const rows = await db.query(
        `SELECT 1 AS ok FROM family_members
         WHERE user_uid = $1 AND status = 'active'
           AND family_role IN ('child', 'elder', 'member') LIMIT 1`,
        [uid],
      );
      return rows.length > 0;
    },

    async isParent(uid) {
      const rows = await db.query(
        `SELECT 1 AS ok FROM family_members
         WHERE user_uid = $1 AND status = 'active'
           AND family_role IN ('head', 'parent', 'guardian') LIMIT 1`,
        [uid],
      );
      return rows.length > 0;
    },

    async sharedMemberships(uidA, uidB) {
      const rows = await sharedFamilyRows(db, uidA, uidB);
      return rows.map((r) => ({
        familyId: r.family_id,
        myRole: apiRoleFromDb(r.a_role),
        peerRole: apiRoleFromDb(r.b_role),
      }));
    },

    // Gia đình đích cho SOS/hành trình/dead-man/vùng an toàn: ưu tiên
    // familyId client gửi (phải là thành viên), không thì nhà đầu tiên.
    async resolveFamilyId(uid, preferredFamilyId = null) {
      if (preferredFamilyId) {
        const rows = await db.query(
          `SELECT family_id FROM family_members
           WHERE family_id = $1 AND user_uid = $2 AND status = 'active' LIMIT 1`,
          [preferredFamilyId, uid],
        );
        return rows.length ? rows[0].family_id : null;
      }
      const rows = await db.query(
        `SELECT family_id FROM family_members
         WHERE user_uid = $1 AND status = 'active' ORDER BY joined_at ASC LIMIT 1`,
        [uid],
      );
      return rows.length ? rows[0].family_id : null;
    },

    async resolveSharedFamilyId(uidA, uidB, preferredFamilyId = null) {
      const rows = await sharedFamilyRows(db, uidA, uidB);
      if (!rows.length) return null;
      if (preferredFamilyId) {
        const hit = rows.find((r) => r.family_id === preferredFamilyId);
        return hit ? hit.family_id : null;
      }
      return rows[0].family_id;
    },

    // --- Ghost phụ huynh (family_members.ghost_until) ---
    async setGhost(uid, ghostUntil) {
      await ensureUserExists(db, uid);
      if (ghostUntil) {
        const rows = await db.query(
          `UPDATE family_members SET ghost_until = $2
           WHERE user_uid = $1 AND status = 'active'
             AND family_role IN ('head', 'parent', 'guardian')
             AND guardian_locked = FALSE
           RETURNING ghost_until`,
          [uid, toIsoOrNull(ghostUntil)],
        );
        if (!rows.length) return null;
      } else {
        await db.query(
          'UPDATE family_members SET ghost_until = NULL WHERE user_uid = $1',
          [uid],
        );
      }
      return repo.getGhost(uid);
    },

    async getGhost(uid) {
      const rows = await db.query(
        `SELECT MAX(ghost_until) AS ghost_until FROM family_members
         WHERE user_uid = $1 AND status = 'active'`,
        [uid],
      );
      const until = rows[0]?.ghost_until ?? null;
      const active = isGhostUntilActive(until);
      return { uid, isGhost: active, ghostUntil: active ? toIsoOrNull(until) : null };
    },

    // --- Thành viên cùng gia đình (thay circle_members V1) ---
    async listCoMemberUids(uid) {
      const rows = await db.query(
        `SELECT DISTINCT b.user_uid FROM family_members a
         INNER JOIN family_members b ON b.family_id = a.family_id AND b.status = 'active'
         WHERE a.user_uid = $1 AND a.status = 'active' AND b.user_uid <> $1`,
        [uid],
      );
      return rows.map((r) => r.user_uid);
    },

    async isCoMember(ownerUid, candidateUid) {
      if (ownerUid === candidateUid) return true;
      const rows = await sharedFamilyRows(db, ownerUid, candidateUid);
      return rows.length > 0;
    },

    async listCoMembers(uid) {
      const familyIds = (await repo.membershipsForUser(uid)).map((m) => m.familyId);
      const byUid = new Map();
      for (const familyId of familyIds) {
        const members = await listMembersRaw(db, familyId);
        const me = members.find((m) => m.uid === uid);
        for (const other of members) {
          if (other.uid === uid || byUid.has(other.uid)) continue;
          const userRows = await db.query('SELECT * FROM users WHERE uid = $1 LIMIT 1', [other.uid]);
          const u = userRows[0] ?? {};
          const otherIsIndependentChild =
            other.role === 'child' && other.ageGroup === AGE_GROUPS.INDEPENDENT;
          const meLockedByOther = Boolean(
            me.guardianPolicy.effectiveGuardianLocked &&
              me.guardianPolicy.guardianUid === other.uid,
          );
          const otherLockedByMe = Boolean(
            other.guardianPolicy.effectiveGuardianLocked &&
              other.guardianPolicy.guardianUid === uid,
          );
          byUid.set(other.uid, {
            uid: other.uid,
            email: u.email ?? '',
            displayName: u.display_name ?? other.displayName,
            photoUrl: u.photo_url ?? null,
            publicKey: u.public_key ?? null,
            fingerprint: u.public_key_fingerprint ?? null,
            publicKeyFingerprint: u.public_key_fingerprint ?? null,
            keystoreProtected: Boolean(u.keystore_protected),
            role: u.role ?? 'user',
            accountStatus: u.account_status ?? 'active',
            familyId,
            familyRole: other.role,
            relation: circleRelationFor(me, other),
            isGuardian: !otherIsIndependentChild && (
              (me.role === 'parent' && (other.role === 'child' || other.role === 'elder'))
              || other.guardianUid === uid
            ),
            alertEnabled: me.alertEnabled,
            canViewLocation: other.canViewLocation,
            emergencyOnlySharing: other.emergencyOnlySharing,
            isGuardedByMember: meLockedByOther,
            guardianStatus: me.guardianUid === other.uid ? me.guardianStatus : 'none',
            guardianRequestedBy: null,
            peerCanShareWithMe: canViewerAccessRoutineLocation({
              viewerUid: uid,
              subjectMember: other,
              subjectPolicy: other.guardianPolicy,
              isRoutineSharing: true,
              isGhost: other.isGhost,
            }),
            isGhost: other.isGhost,
            ghostUntil: other.ghostUntil,
            outgoingGuardianStatus: other.guardianUid === uid ? other.guardianStatus : 'none',
            outgoingGuardianLocked: otherLockedByMe,
            ageGroup: other.ageGroup,
            guardianPolicy: other.guardianPolicy,
            createdAt: toIsoOrNull(u.created_at),
            updatedAt: toIsoOrNull(u.updated_at),
          });
        }
      }
      return [...byUid.values()];
    },

    async getCoMemberSettings(viewerUid, targetUid) {
      const familyId = await repo.resolveSharedFamilyId(viewerUid, targetUid);
      if (!familyId) return null;
      const members = await listMembersRaw(db, familyId);
      const viewer = members.find((m) => m.uid === viewerUid);
      const target = members.find((m) => m.uid === targetUid);
      if (!viewer || !target) return null;
      const targetIsIndependentChild =
        target.role === 'child' && target.ageGroup === AGE_GROUPS.INDEPENDENT;
      const viewerLockedByTarget = Boolean(
        viewer.guardianPolicy.effectiveGuardianLocked &&
          viewer.guardianPolicy.guardianUid === targetUid,
      );
      const targetLockedByViewer = Boolean(
        target.guardianPolicy.effectiveGuardianLocked &&
          target.guardianPolicy.guardianUid === viewerUid,
      );
      return {
        userUid: viewerUid,
        memberUid: targetUid,
        familyId,
        relation: circleRelationFor(viewer, target),
        isGuardian: !targetIsIndependentChild && (
          (viewer.role === 'parent' && (target.role === 'child' || target.role === 'elder'))
          || target.guardianUid === viewerUid
        ),
        alertEnabled: viewer.alertEnabled,
        canViewLocation: target.canViewLocation,
        emergencyOnlySharing: target.emergencyOnlySharing,
        guardianLocked: viewerLockedByTarget,
        guardianStatus: viewer.guardianUid === targetUid ? viewer.guardianStatus : 'none',
        guardianRequestedBy: null,
        outgoingGuardianStatus: target.guardianUid === viewerUid ? target.guardianStatus : 'none',
        outgoingGuardianLocked: targetLockedByViewer,
        ageGroup: target.ageGroup,
        guardianPolicy: target.guardianPolicy,
      };
    },

    async canViewerSeeRoutineLocation(viewerUid, ownerUid, { isSharing = true } = {}) {
      if (!viewerUid || viewerUid === ownerUid) return true;
      const ghost = await repo.getGhost(ownerUid);
      if (ghost.isGhost) return false;
      const familyId = await repo.resolveSharedFamilyId(viewerUid, ownerUid);
      if (!familyId) return false;
      const members = await listMembersRaw(db, familyId);
      const owner = members.find((m) => m.uid === ownerUid);
      if (!owner) return false;
      return canViewerAccessRoutineLocation({
        viewerUid,
        subjectMember: owner,
        subjectPolicy: owner.guardianPolicy,
        isRoutineSharing: isSharing,
        isGhost: owner.isGhost || ghost.isGhost,
      });
    },

    async updateCoMemberSettings(viewerUid, targetUid, settings = {}) {
      const familyId = await repo.resolveSharedFamilyId(viewerUid, targetUid);
      if (!familyId) return null;
      if (settings.relation) {
        const target = await memberRow(db, familyId, targetUid);
        await db.query(
          `UPDATE family_members SET relation_label = $3, family_relation = $4
           WHERE family_id = $1 AND user_uid = $2`,
          [familyId, targetUid, settings.relation,
            relationCodeForLabel(settings.relation, target?.role)],
        );
      }
      if (settings.alertEnabled !== undefined) {
        await db.query(
          'UPDATE family_members SET alert_enabled = $3 WHERE family_id = $1 AND user_uid = $2',
          [familyId, viewerUid, Boolean(settings.alertEnabled)],
        );
      }
      // Lưu ý bảo mật (TEST 09): Đổi quan hệ / cài đặt hiển thị TUYỆT ĐỐI không tự gán guardian_uid,
      // không tạo guardian_locked và không thay đổi can_view_location của thành viên kia.
      if (settings.isGuardian === false) {
        await db.query(
          `UPDATE family_members
           SET guardian_uid = NULL, guardian_status = 'none',
               guardian_requested_by = NULL, guardian_locked = FALSE
           WHERE family_id = $1 AND user_uid = $2 AND guardian_uid = $3`,
          [familyId, targetUid, viewerUid],
        );
        await db.query(
          'DELETE FROM family_safe_zones WHERE family_id = $1 AND guardian_uid = $2 AND target_uid = $3',
          [familyId, viewerUid, targetUid],
        );
      }
      return repo.getCoMemberSettings(viewerUid, targetUid);
    },

    async updateMemberPrivacy(ownerUid, viewerUid, { canViewLocation, emergencyOnlySharing } = {}) {
      const familyId = await repo.resolveSharedFamilyId(ownerUid, viewerUid);
      if (!familyId) return { notFound: true };
      const rows = await db.query(
        `${MEMBER_SELECT} WHERE fm.family_id = $1 AND fm.status = 'active'
         ORDER BY fm.joined_at ASC, fm.user_uid ASC`,
        [familyId],
      );
      const bases = rows.map(mapRawMemberRow);
      const rawOwner = bases.find((m) => m.uid === ownerUid);
      if (!rawOwner) return { notFound: true };

      const decision = evaluateOwnerLocationPrivacyChange({
        ownerMember: {
          uid: rawOwner.uid,
          role: rawOwner.role,
          dbRole: rawOwner.dbRole,
          guardianUid: rawOwner.rawGuardianUid,
          guardianStatus: rawOwner.rawGuardianStatus,
          guardianLocked: rawOwner.rawGuardianLocked,
          canViewLocation: rawOwner.canViewLocation,
          emergencyOnlySharing: rawOwner.rawEmergencyOnlySharing,
        },
        ownerUser: {
          birthDate: rawOwner.rawBirthDate,
          birthDateStatus: rawOwner.rawBirthDateStatus,
        },
        viewerUid,
        canViewLocation,
        emergencyOnlySharing,
        familyMembers: bases,
        now: nowProvider(),
      });

      if (!decision.allowed) {
        return {
          forbidden: true,
          status: decision.status,
          reason: decision.code,
          message: decision.message,
        };
      }

      const nextCanView =
        canViewLocation !== undefined ? Boolean(canViewLocation) : rawOwner.canViewLocation;
      const nextEmergencyOnly =
        emergencyOnlySharing !== undefined
          ? Boolean(emergencyOnlySharing)
          : rawOwner.rawEmergencyOnlySharing;

      if (decision.shouldReleaseStaleLock && (!nextCanView || nextEmergencyOnly)) {
        await db.query(
          `UPDATE family_members
           SET guardian_locked = FALSE, can_view_location = $3, emergency_only_sharing = $4
           WHERE family_id = $1 AND user_uid = $2`,
          [familyId, ownerUid, nextCanView, nextEmergencyOnly],
        );
      } else {
        await db.query(
          `UPDATE family_members
           SET can_view_location = $3, emergency_only_sharing = $4
           WHERE family_id = $1 AND user_uid = $2`,
          [familyId, ownerUid, nextCanView, nextEmergencyOnly],
        );
      }

      const refreshed = await memberRow(db, familyId, ownerUid);
      return {
        settings: {
          userUid: ownerUid,
          memberUid: viewerUid,
          familyId,
          canViewLocation: nextCanView,
          emergencyOnlySharing: refreshed?.emergencyOnlySharing ?? nextEmergencyOnly,
          guardianLocked: Boolean(
            refreshed?.guardianPolicy.effectiveGuardianLocked &&
              refreshed?.guardianPolicy.guardianUid === viewerUid,
          ),
          guardianStatus: refreshed?.guardianUid === viewerUid ? refreshed.guardianStatus : 'none',
          ageGroup: refreshed?.ageGroup ?? decision.policy.ageGroup,
          guardianPolicy: refreshed?.guardianPolicy ?? decision.policy,
        },
      };
    },

    async updateOwnFamilySharingPolicy(familyId, ownerUid, { canViewLocation, emergencyOnlySharing } = {}) {
      const rows = await db.query(
        `${MEMBER_SELECT} WHERE fm.family_id = $1 AND fm.status = 'active'
         ORDER BY fm.joined_at ASC, fm.user_uid ASC`,
        [familyId],
      );
      const bases = rows.map(mapRawMemberRow);
      const rawOwner = bases.find((m) => m.uid === ownerUid);
      if (!rawOwner) return { notFound: true };

      const decision = evaluateOwnerLocationPrivacyChange({
        ownerMember: {
          uid: rawOwner.uid,
          role: rawOwner.role,
          dbRole: rawOwner.dbRole,
          guardianUid: rawOwner.rawGuardianUid,
          guardianStatus: rawOwner.rawGuardianStatus,
          guardianLocked: rawOwner.rawGuardianLocked,
          canViewLocation: rawOwner.canViewLocation,
          emergencyOnlySharing: rawOwner.rawEmergencyOnlySharing,
        },
        ownerUser: {
          birthDate: rawOwner.rawBirthDate,
          birthDateStatus: rawOwner.rawBirthDateStatus,
        },
        viewerUid: rawOwner.rawGuardianUid,
        canViewLocation,
        emergencyOnlySharing,
        familyMembers: bases,
        now: nowProvider(),
      });

      if (!decision.allowed) {
        return {
          forbidden: true,
          status: decision.status,
          reason: decision.code,
          message: decision.message,
        };
      }

      const nextCanView =
        canViewLocation !== undefined ? Boolean(canViewLocation) : rawOwner.canViewLocation;
      const nextEmergencyOnly =
        emergencyOnlySharing !== undefined
          ? Boolean(emergencyOnlySharing)
          : rawOwner.rawEmergencyOnlySharing;

      if (decision.shouldReleaseStaleLock && (!nextCanView || nextEmergencyOnly)) {
        await db.query(
          `UPDATE family_members
           SET guardian_locked = FALSE, can_view_location = $3, emergency_only_sharing = $4
           WHERE family_id = $1 AND user_uid = $2`,
          [familyId, ownerUid, nextCanView, nextEmergencyOnly],
        );
      } else {
        await db.query(
          `UPDATE family_members
           SET can_view_location = $3, emergency_only_sharing = $4
           WHERE family_id = $1 AND user_uid = $2`,
          [familyId, ownerUid, nextCanView, nextEmergencyOnly],
        );
      }

      const refreshed = await memberRow(db, familyId, ownerUid);
      return { member: refreshed, guardianPolicy: refreshed?.guardianPolicy ?? decision.policy };
    },

    async confirmMemberBirthDate(familyId, actorUid, targetUid, { expectedBirthDate } = {}) {
      const members = await listMembersRaw(db, familyId);
      const actorMember = members.find((m) => m.uid === actorUid);
      const targetMember = members.find((m) => m.uid === targetUid);
      const uRows = await db.query(
        'SELECT uid, birth_date, birth_date_status FROM users WHERE uid = $1 LIMIT 1',
        [targetUid],
      );
      const decision = evaluateGuardianBirthDateConfirmation({
        actorMember,
        targetMember,
        targetUser: uRows[0] ?? null,
        expectedBirthDate,
        now: nowProvider(),
      });
      if (!decision.allowed) {
        return {
          error: true,
          status: decision.status,
          code: decision.code,
          message: decision.message,
        };
      }
      await db.query(
        `UPDATE users
         SET birth_date_status = $2,
             birth_date_confirmed_by_uid = $3,
             birth_date_confirmed_at = $4::timestamptz
         WHERE uid = $1`,
        [
          targetUid,
          BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED,
          decision.confirmedByUid,
          decision.confirmedAt,
        ],
      );
      const refreshed = await memberRow(db, familyId, targetUid);
      return {
        ok: true,
        confirmation: {
          uid: targetUid,
          familyId,
          birthDateStatus: BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED,
          ageGroup: refreshed?.ageGroup ?? decision.ageGroup,
          confirmedByUid: decision.confirmedByUid,
          confirmedAt: decision.confirmedAt,
        },
        member: refreshed,
      };
    },

    async hasActiveGuardianLockForUser(uid) {
      const memberships = await repo.membershipsForUser(uid);
      for (const m of memberships) {
        const full = await memberRow(db, m.familyId, uid);
        if (full?.guardianPolicy?.effectiveGuardianLocked) return true;
      }
      return false;
    },

    async requestGuardian(guardianUid, targetUid) {
      const familyId = await repo.resolveSharedFamilyId(guardianUid, targetUid);
      if (!familyId) return null;
      const members = await listMembersRaw(db, familyId);
      const guardian = members.find((m) => m.uid === guardianUid);
      const target = members.find((m) => m.uid === targetUid);
      const uRows = await db.query(
        'SELECT uid, birth_date, birth_date_status FROM users WHERE uid = $1 LIMIT 1',
        [targetUid],
      );
      const check = evaluateGuardianshipEstablishment({
        guardianMember: guardian,
        targetMember: target,
        targetUser: uRows[0] ?? null,
        familyMembers: members,
        now: nowProvider(),
      });
      if (!check.allowed) {
        return {
          forbidden: true,
          status: check.status,
          reason: check.code,
          message: check.message,
        };
      }
      const alreadyLocked = Boolean(target.guardianLocked && target.guardianUid === guardianUid);
      await db.query(
        `UPDATE family_members
         SET guardian_uid = $3, guardian_requested_by = $3,
             guardian_status = CASE WHEN guardian_locked AND guardian_uid = $3::varchar
                                    THEN 'accepted' ELSE 'pending' END
         WHERE family_id = $1 AND user_uid = $2`,
        [familyId, targetUid, guardianUid],
      );
      return {
        guardianUid, targetUid, familyId,
        guardianStatus: alreadyLocked ? 'active' : 'pending',
        guardianLocked: alreadyLocked,
      };
    },

    async respondGuardian(targetUid, guardianUid, accept) {
      const familyId = await repo.resolveSharedFamilyId(targetUid, guardianUid);
      if (!familyId) return null;
      const members = await listMembersRaw(db, familyId);
      const guardian = members.find((m) => m.uid === guardianUid);
      const target = members.find((m) => m.uid === targetUid);
      if (!target) return null;
      if (accept) {
        const uRows = await db.query(
          'SELECT uid, birth_date, birth_date_status FROM users WHERE uid = $1 LIMIT 1',
          [targetUid],
        );
        const check = evaluateGuardianshipEstablishment({
          guardianMember: guardian,
          targetMember: target,
          targetUser: uRows[0] ?? null,
          familyMembers: members,
          now: nowProvider(),
        });
        if (!check.allowed) {
          return {
            forbidden: true,
            status: check.status,
            reason: check.code,
            message: check.message,
          };
        }
        await db.query(
          `UPDATE family_members
           SET guardian_uid = $3, guardian_status = 'accepted',
               guardian_locked = $4, can_view_location = TRUE,
               emergency_only_sharing = FALSE, ghost_until = NULL,
               guardian_requested_by = $3
           WHERE family_id = $1 AND user_uid = $2`,
          [familyId, targetUid, guardianUid, Boolean(check.shouldLock)],
        );
        const refreshed = await memberRow(db, familyId, targetUid);
        return {
          guardianUid,
          targetUid,
          familyId,
          guardianStatus: 'active',
          guardianLocked: refreshed?.guardianLocked ?? Boolean(check.shouldLock),
          canViewLocation: true,
          ageGroup: refreshed?.ageGroup,
          guardianPolicy: refreshed?.guardianPolicy,
        };
      }
      if (target.guardianLocked) return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
      await db.query(
        `UPDATE family_members
         SET guardian_uid = NULL, guardian_status = 'none',
             guardian_requested_by = NULL, guardian_locked = FALSE
         WHERE family_id = $1 AND user_uid = $2`,
        [familyId, targetUid],
      );
      return { guardianUid, targetUid, familyId, guardianStatus: 'none', guardianLocked: false };
    },

    async revokeGuardian(guardianUid, targetUid) {
      const familyId = await repo.resolveSharedFamilyId(guardianUid, targetUid);
      if (!familyId) return null;
      const guardian = await memberRow(db, familyId, guardianUid);
      const target = await memberRow(db, familyId, targetUid);
      const callerIsGuardian = (target.guardianUid === guardianUid
          && ['pending', 'accepted'].includes(target.guardianStatus))
        || (guardian.role === 'parent' && (target.role === 'child' || target.role === 'elder'));
      if (!callerIsGuardian) {
        if (guardian.guardianLocked && guardian.guardianUid === targetUid) {
          return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
        }
        return { forbidden: true, reason: 'NOT_GUARDIAN' };
      }
      await db.query(
        `UPDATE family_members
         SET guardian_uid = NULL, guardian_status = 'none',
             guardian_requested_by = NULL, guardian_locked = FALSE
         WHERE family_id = $1 AND user_uid = $2`,
        [familyId, targetUid],
      );
      const deleted = await db.query(
        `DELETE FROM family_safe_zones
         WHERE family_id = $1 AND guardian_uid = $2 AND target_uid = $3 RETURNING zone_id`,
        [familyId, guardianUid, targetUid],
      );
      return {
        guardianUid, targetUid, familyId,
        guardianStatus: 'none', guardianLocked: false, isGuardian: false,
        revokedByGuardian: true,
        deletedZoneIds: deleted.map((r) => r.zone_id),
      };
    },

    // --- Cảnh báo gia đình ---
    async createAlert(alert) {
      const dbType = alertTypeToDb(alert.type);
      const metadata = alert.metadata ?? {};
      const subjectUid = alert.childUid ?? alert.subjectUid ?? null;
      let zoneId = metadata.zoneId ?? alert.zoneId ?? null;
      let sosId = metadata.sosId ?? alert.sosId ?? null;
      let taskId = metadata.taskId ?? alert.taskId ?? null;
      // Chỉ gắn FK khi bản ghi đích thật sự tồn tại (zoneId client tự đặt...).
      if (zoneId) {
        const z = await db.query('SELECT zone_id FROM family_safe_zones WHERE zone_id = $1', [zoneId]);
        if (!z.length) zoneId = null;
      }
      if (sosId) {
        const s = await db.query('SELECT sos_id FROM sos_events WHERE sos_id = $1', [sosId]);
        if (!s.length) sosId = null;
      }
      if (taskId) {
        const t = await db.query(
          'SELECT task_id FROM family_tasks WHERE task_id = $1 UNION SELECT task_id FROM task_occurrences WHERE occurrence_id = $1 LIMIT 1',
          [taskId],
        );
        taskId = t.length ? t[0].task_id : null;
      }
      const notifyScope = ['parents_only', 'family_group', 'both'].includes(alert.notifyScope)
        ? alert.notifyScope
        : (dbType === 'protection_health_degraded' || dbType === 'gps_disabled'
          ? 'parents_only'
          : 'both');
      const rows = await db.query(
        `INSERT INTO family_alerts
           (alert_id, family_id, subject_uid, alert_type, severity, notify_scope,
            title, body, metadata_json, dedupe_key, zone_id, sos_id, task_id, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9::jsonb, $10, $11, $12, $13,
                 COALESCE($14::timestamptz, CURRENT_TIMESTAMP))
         RETURNING *`,
        [
          alert.id, alert.familyId, subjectUid, dbType, alertSeverityForDbType(dbType),
          notifyScope, alert.title, alert.body ?? '', JSON.stringify(metadata),
          alert.dedupeKey ?? null, zoneId, sosId, taskId, toIsoOrNull(alert.createdAt),
        ],
      );
      const { dedupeKey, ...pub } = { ...mapAlertRow(rows[0]), dedupeKey: rows[0].dedupe_key };
      return pub;
    },

    async listAlerts(familyId, { limit = 50, viewerRole = null } = {}) {
      const safeLimit = Math.max(1, Math.min(100, Number(limit) || 50));
      const hideParentsOnly = Boolean(viewerRole && viewerRole !== 'parent');
      const rows = await db.query(
        `SELECT * FROM family_alerts
         WHERE family_id = $1${hideParentsOnly ? " AND notify_scope <> 'parents_only'" : ''}
         ORDER BY created_at DESC LIMIT $2`,
        [familyId, safeLimit],
      );
      return rows.map(mapAlertRow);
    },

    async getAlert(familyId, alertId) {
      const rows = await db.query(
        'SELECT * FROM family_alerts WHERE family_id = $1 AND alert_id = $2 LIMIT 1',
        [familyId, alertId],
      );
      return rows.length ? mapAlertRow(rows[0]) : null;
    },

    async markAlertRead(familyId, alertId, uid) {
      const rows = await db.query(
        `UPDATE family_alerts
         SET read_by_json = CASE
               WHEN read_by_json @> to_jsonb($3::text) THEN read_by_json
               ELSE read_by_json || to_jsonb($3::text) END,
             acknowledged_by_uid = COALESCE(acknowledged_by_uid, $3),
             acknowledged_at = COALESCE(acknowledged_at, CURRENT_TIMESTAMP),
             status = CASE WHEN status = 'active' THEN 'acknowledged' ELSE status END
         WHERE family_id = $1 AND alert_id = $2
         RETURNING *`,
        [familyId, alertId, uid],
      );
      return rows.length ? mapAlertRow(rows[0]) : null;
    },

    async findRecentAlert({ dedupeKey, sinceIso, activeOnly = false }) {
      if (!dedupeKey) return null;
      const rows = await db.query(
        `SELECT * FROM family_alerts
         WHERE dedupe_key = $1 AND created_at >= $2::timestamptz
           ${activeOnly ? "AND status NOT IN ('resolved', 'dismissed')" : ''}
         ORDER BY created_at DESC LIMIT 1`,
        [dedupeKey, sinceIso],
      );
      return rows.length ? mapAlertRow(rows[0]) : null;
    },

    // --- Mất tín hiệu: ngưỡng theo con lưu ở locations.signal_timeout_minutes ---
    async setSignalSettings(familyId, uid, thresholdMinutes) {
      await ensureUserExists(db, uid);
      await db.query(
        `INSERT INTO locations (uid, family_id, signal_timeout_minutes)
         VALUES ($1, $2, $3)
         ON CONFLICT (uid) DO UPDATE
           SET family_id = EXCLUDED.family_id,
               signal_timeout_minutes = EXCLUDED.signal_timeout_minutes`,
        [uid, familyId, thresholdMinutes],
      );
      return memberRow(db, familyId, uid);
    },

    async listSignalMembers() {
      const rows = await db.query(
        `SELECT fm.family_id, fm.user_uid AS child_uid, u.display_name,
                COALESCE(l.signal_timeout_minutes, 30) AS threshold_minutes,
                l.signal_lost_since, l.is_sharing, l.last_heartbeat_at,
                (SELECT fa.alert_id FROM family_alerts fa
                  WHERE fa.family_id = fm.family_id AND fa.subject_uid = fm.user_uid
                    AND fa.alert_type = 'location_signal_lost' AND fa.status = 'active'
                  ORDER BY fa.created_at DESC LIMIT 1) AS signal_alert_id
         FROM family_members fm
         INNER JOIN users u ON u.uid = fm.user_uid
         LEFT JOIN locations l ON l.uid = fm.user_uid
         WHERE fm.status = 'active' AND fm.family_role IN ('child', 'elder')`,
      );
      return rows.map((r) => ({
        familyId: r.family_id,
        childUid: r.child_uid,
        displayName: r.display_name ?? 'Con',
        thresholdMinutes: Number(r.threshold_minutes ?? 30),
        signalLostSince: toIsoOrNull(r.signal_lost_since),
        signalAlertId: r.signal_alert_id ?? null,
        isSharing: Boolean(r.is_sharing),
        locationUpdatedAt: toIsoOrNull(r.last_heartbeat_at),
      }));
    },

    async setSignalState(familyId, uid, { signalLostSince, signalAlertId }) {
      await ensureUserExists(db, uid);
      await db.query(
        `INSERT INTO locations (uid, family_id, signal_lost_since, last_signal_alert_at, signal_status)
         VALUES ($1, $2, $3, CASE WHEN $4::text IS NULL THEN NULL ELSE CURRENT_TIMESTAMP END,
                 CASE WHEN $3::timestamptz IS NULL THEN 'ok' ELSE 'lost' END)
         ON CONFLICT (uid) DO UPDATE
           SET signal_lost_since = EXCLUDED.signal_lost_since,
               last_signal_alert_at = COALESCE(EXCLUDED.last_signal_alert_at, locations.last_signal_alert_at),
               signal_status = EXCLUDED.signal_status`,
        [uid, familyId, toIsoOrNull(signalLostSince), signalAlertId ?? null],
      );
      if (!signalLostSince) {
        await db.query(
          `UPDATE family_alerts SET status = 'resolved', resolved_at = CURRENT_TIMESTAMP
           WHERE family_id = $1 AND subject_uid = $2
             AND alert_type = 'location_signal_lost' AND status = 'active'`,
          [familyId, uid],
        );
      }
      return memberRow(db, familyId, uid);
    },

    // --- Việc nhà: family_tasks (định nghĩa) + task_occurrences + task_reminders ---
    async createTask(task) {
      const dueAt = toIsoOrNull(task.dueAt);
      const remindAt = toIsoOrNull(task.remindAt);
      const repeat = task.repeat ?? 'none';
      const recurrence = repeat === 'none' ? 'once' : repeat;
      const remindBefore = remindAt && dueAt
        ? Math.max(0, Math.min(1440, Math.round((new Date(dueAt) - new Date(remindAt)) / 60000)))
        : 0;
      const scheduleTime = recurrence === 'once'
        ? null
        : new Date(dueAt ?? remindAt ?? Date.now()).toISOString().slice(11, 19);
      return db.withTransaction(async (tx) => {
        await tx.query(
          `INSERT INTO family_tasks
             (task_id, family_id, created_by_uid, assignee_uid, title, description,
              category, due_at, recurrence_type, schedule_time,
              remind_before_minutes, require_parent_verify)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, FALSE)`,
          [
            task.id, task.familyId, task.createdBy, task.assigneeUid, task.title,
            task.description ?? '', task.category ?? 'chore',
            recurrence === 'once' ? dueAt : null, recurrence, scheduleTime, remindBefore,
          ],
        );
        const occurrenceId = task.occurrenceId ?? task.id;
        await tx.query(
          `INSERT INTO task_occurrences
             (occurrence_id, task_id, family_id, assignee_uid, scheduled_date, due_at)
           VALUES ($1, $2, $3, $4, (COALESCE($5::timestamptz, CURRENT_TIMESTAMP) AT TIME ZONE 'Asia/Ho_Chi_Minh')::date, $5::timestamptz)`,
          [occurrenceId, task.id, task.familyId, task.assigneeUid, dueAt],
        );
        if (remindAt) {
          await tx.query(
            `INSERT INTO task_reminders
               (reminder_id, occurrence_id, task_id, family_id, target_uid, remind_at, reminder_kind)
             VALUES ($1, $2, $3, $4, $5, $6, $7)`,
            [
              `trem_${crypto.randomUUID()}`, occurrenceId, task.id, task.familyId,
              task.assigneeUid, remindAt, dueAt && remindAt < dueAt ? 'before_due' : 'at_time',
            ],
          );
        }
        const rows = await tx.query(`${TASK_SELECT} WHERE occ.occurrence_id = $1`, [occurrenceId]);
        return mapTaskRow(rows[0]);
      });
    },

    async getTask(familyId, taskId) {
      const rows = await db.query(
        `${TASK_SELECT} WHERE occ.family_id = $1 AND occ.occurrence_id = $2 LIMIT 1`,
        [familyId, taskId],
      );
      return rows.length ? mapTaskRow(rows[0]) : null;
    },

    async listTasks(familyId) {
      const rows = await db.query(
        `${TASK_SELECT} WHERE occ.family_id = $1 ORDER BY occ.created_at ASC, occ.due_at ASC`,
        [familyId],
      );
      return rows.map(mapTaskRow);
    },

    async updateTask(familyId, taskId, patch = {}) {
      const current = await repo.getTask(familyId, taskId);
      if (!current) return null;
      return db.withTransaction(async (tx) => {
        const defSets = [];
        const defVals = [];
        const defCols = {
          title: 'title', description: 'description', assigneeUid: 'assignee_uid',
          category: 'category',
        };
        for (const [key, col] of Object.entries(defCols)) {
          if (key in patch) { defVals.push(patch[key]); defSets.push(`${col} = $${defVals.length}`); }
        }
        if ('repeat' in patch) {
          const recurrence = patch.repeat === 'none' ? 'once' : patch.repeat;
          defVals.push(recurrence);
          defSets.push(`recurrence_type = $${defVals.length}`);
          if (recurrence !== 'once') {
            defVals.push(new Date(patch.dueAt ?? current.dueAt ?? current.remindAt ?? Date.now()).toISOString().slice(11, 19));
            defSets.push(`schedule_time = $${defVals.length}`);
          }
        }
        if ('dueAt' in patch && (patch.repeat ?? current.repeat) === 'none') {
          defVals.push(toIsoOrNull(patch.dueAt));
          defSets.push(`due_at = $${defVals.length}::timestamptz`);
        }
        if (defSets.length) {
          defVals.push(current.taskId);
          await tx.query(
            `UPDATE family_tasks SET ${defSets.join(', ')} WHERE task_id = $${defVals.length}`,
            defVals,
          );
        }
        const occSets = [];
        const occVals = [];
        if ('assigneeUid' in patch) { occVals.push(patch.assigneeUid); occSets.push(`assignee_uid = $${occVals.length}`); }
        if ('dueAt' in patch) {
          const nextDueAt = toIsoOrNull(patch.dueAt);
          if (nextDueAt) {
            occVals.push(nextDueAt);
            occSets.push(
              `due_at = $${occVals.length}::timestamptz`,
              `scheduled_date = ($${occVals.length}::timestamptz AT TIME ZONE 'Asia/Ho_Chi_Minh')::date`,
            );
          } else {
            occSets.push('due_at = NULL');
          }
        }
        if ('status' in patch) { occVals.push(taskStatusToDb(patch.status)); occSets.push(`status = $${occVals.length}`); }
        if ('doneAt' in patch) { occVals.push(toIsoOrNull(patch.doneAt)); occSets.push(`completed_at = $${occVals.length}`); }
        if ('confirmedAt' in patch) { occVals.push(toIsoOrNull(patch.confirmedAt)); occSets.push(`verified_at = $${occVals.length}`); }
        if ('confirmedBy' in patch) { occVals.push(patch.confirmedBy ?? null); occSets.push(`verified_by_uid = $${occVals.length}`); }
        if (occSets.length) {
          occVals.push(taskId);
          await tx.query(
            `UPDATE task_occurrences SET ${occSets.join(', ')} WHERE occurrence_id = $${occVals.length}`,
            occVals,
          );
        }
        if ('remindAt' in patch) {
          await tx.query(
            `DELETE FROM task_reminders WHERE occurrence_id = $1
               AND reminder_kind IN ('before_due', 'at_time') AND status = 'scheduled'`,
            [taskId],
          );
          const remindAt = toIsoOrNull(patch.remindAt);
          if (remindAt) {
            const dueAt = toIsoOrNull(patch.dueAt) ?? current.dueAt;
            await tx.query(
              `INSERT INTO task_reminders
                 (reminder_id, occurrence_id, task_id, family_id, target_uid, remind_at, reminder_kind)
               VALUES ($1, $2, $3, $4, $5, $6, $7)`,
              [
                `trem_${crypto.randomUUID()}`, taskId, current.taskId, familyId,
                patch.assigneeUid ?? current.assigneeUid, remindAt,
                dueAt && remindAt < dueAt ? 'before_due' : 'at_time',
              ],
            );
          }
        }
        if ('remindedAt' in patch) {
          if (patch.remindedAt) {
            await tx.query(
              `UPDATE task_reminders SET status = 'sent', sent_at = $2
               WHERE occurrence_id = $1 AND reminder_kind IN ('before_due', 'at_time')
                 AND status IN ('scheduled', 'snoozed')`,
              [taskId, toIsoOrNull(patch.remindedAt)],
            );
          } else {
            await tx.query(
              `UPDATE task_reminders SET status = 'scheduled', sent_at = NULL
               WHERE occurrence_id = $1 AND reminder_kind IN ('before_due', 'at_time')
                 AND status = 'sent'`,
              [taskId],
            );
          }
        }
        if ('overdueAlertedAt' in patch) {
          if (patch.overdueAlertedAt) {
            await tx.query(
              `INSERT INTO task_reminders
                 (reminder_id, occurrence_id, task_id, family_id, target_uid,
                  remind_at, reminder_kind, status, sent_at)
               VALUES ($1, $2, $3, $4, $5, $6, 'overdue_to_parent', 'sent', $6)`,
              [
                `trem_${crypto.randomUUID()}`, taskId, current.taskId, familyId,
                current.createdBy, toIsoOrNull(patch.overdueAlertedAt),
              ],
            );
          } else {
            await tx.query(
              `DELETE FROM task_reminders WHERE occurrence_id = $1
                 AND reminder_kind = 'overdue_to_parent'`,
              [taskId],
            );
          }
        }
        const rows = await tx.query(`${TASK_SELECT} WHERE occ.occurrence_id = $1`, [taskId]);
        return mapTaskRow(rows[0]);
      });
    },

    async deleteTask(familyId, taskId) {
      const current = await repo.getTask(familyId, taskId);
      if (!current) return false;
      await db.query('DELETE FROM task_occurrences WHERE occurrence_id = $1', [taskId]);
      const left = await db.query(
        'SELECT COUNT(*)::int AS n FROM task_occurrences WHERE task_id = $1',
        [current.taskId],
      );
      if (Number(left[0]?.n ?? 0) === 0) {
        await db.query('DELETE FROM family_tasks WHERE task_id = $1', [current.taskId]);
      }
      return true;
    },

    async listWatchdogTasks() {
      const rows = await db.query(
        `${TASK_SELECT}
         WHERE occ.status = 'pending'
           AND (
             occ.due_at IS NOT NULL
             OR EXISTS (
               SELECT 1 FROM task_reminders rem
               WHERE rem.occurrence_id = occ.occurrence_id
                 AND rem.reminder_kind IN ('before_due', 'at_time')
                 AND rem.status IN ('scheduled', 'snoozed')
             )
           )
         ORDER BY occ.due_at ASC NULLS LAST
         LIMIT 500`,
      );
      return rows.map(mapTaskRow);
    },

    // Kỳ tiếp theo của việc lặp: occurrence mới cùng định nghĩa (+1/+7 ngày).
    // Đã có kỳ đó rồi thì trả null (done sinh kỳ, confirm không sinh trùng).
    async spawnNextOccurrence(task) {
      if (!task || task.repeat === 'none') return null;
      const stepMs = (task.repeat === 'daily' ? 1 : 7) * 24 * 60 * 60 * 1000;
      const shift = (iso) => (iso ? new Date(new Date(iso).getTime() + stepMs).toISOString() : null);
      const nextDue = shift(task.dueAt) ?? new Date(Date.now() + stepMs).toISOString();
      const nextRemind = shift(task.remindAt);
      const occurrenceId = `ftask_${crypto.randomUUID()}`;
      const inserted = await db.query(
        `INSERT INTO task_occurrences
           (occurrence_id, task_id, family_id, assignee_uid, scheduled_date, due_at)
         VALUES ($1, $2, $3, $4, ($5::timestamptz AT TIME ZONE 'Asia/Ho_Chi_Minh')::date, $5::timestamptz)
         ON CONFLICT (task_id, scheduled_date) DO NOTHING
         RETURNING occurrence_id`,
        [occurrenceId, task.taskId ?? task.id, task.familyId, task.assigneeUid, nextDue],
      );
      if (!inserted.length) return null;
      if (nextRemind) {
        await db.query(
          `INSERT INTO task_reminders
             (reminder_id, occurrence_id, task_id, family_id, target_uid, remind_at, reminder_kind)
           VALUES ($1, $2, $3, $4, $5, $6, $7)`,
          [
            `trem_${crypto.randomUUID()}`, occurrenceId, task.taskId ?? task.id,
            task.familyId, task.assigneeUid, nextRemind,
            nextRemind < nextDue ? 'before_due' : 'at_time',
          ],
        );
      }
      return repo.getTask(task.familyId, occurrenceId);
    },

    // --- Protection Health (R3.3) ---
    async upsertProtectionHealth(uid, data) {
      await ensureUserExists(db, uid);
      const checkedAt = toIsoOrNull(data.checkedAt) ?? new Date().toISOString();
      const issues = Array.isArray(data.issues) ? data.issues : [];
      const rows = await db.query(
        `INSERT INTO protection_health_snapshots
           (user_uid, status, issues_json, oem_manufacturer, battery_opt_exempt,
            gps_enabled, background_location_granted, notifications_enabled,
            background_service_running, checked_at)
         VALUES ($1, $2, $3::jsonb, $4, $5, $6, $7, $8, $9, $10::timestamptz)
         ON CONFLICT (user_uid) DO UPDATE SET
           status = EXCLUDED.status,
           issues_json = EXCLUDED.issues_json,
           oem_manufacturer = EXCLUDED.oem_manufacturer,
           battery_opt_exempt = EXCLUDED.battery_opt_exempt,
           gps_enabled = EXCLUDED.gps_enabled,
           background_location_granted = EXCLUDED.background_location_granted,
           notifications_enabled = EXCLUDED.notifications_enabled,
           background_service_running = EXCLUDED.background_service_running,
           checked_at = EXCLUDED.checked_at
         RETURNING *`,
        [
          uid,
          data.status,
          JSON.stringify(issues),
          data.oemManufacturer ?? null,
          data.batteryOptExempt !== false,
          data.gpsEnabled !== false,
          data.backgroundLocationGranted !== false,
          data.notificationsEnabled !== false,
          data.backgroundServiceRunning !== false,
          checkedAt,
        ],
      );
      const r = rows[0];
      return {
        uid: r.user_uid,
        status: r.status,
        issues: parseJson(r.issues_json, []),
        oemManufacturer: r.oem_manufacturer ?? null,
        batteryOptExempt: Boolean(r.battery_opt_exempt),
        gpsEnabled: Boolean(r.gps_enabled),
        backgroundLocationGranted: Boolean(r.background_location_granted),
        notificationsEnabled: Boolean(r.notifications_enabled),
        backgroundServiceRunning: Boolean(r.background_service_running),
        checkedAt: toIsoOrNull(r.checked_at),
        updatedAt: toIsoOrNull(r.updated_at),
      };
    },

    async getProtectionHealth(uid) {
      const rows = await db.query(
        'SELECT * FROM protection_health_snapshots WHERE user_uid = $1 LIMIT 1',
        [uid],
      );
      if (!rows.length) return null;
      const r = rows[0];
      return {
        uid: r.user_uid,
        status: r.status,
        issues: parseJson(r.issues_json, []),
        oemManufacturer: r.oem_manufacturer ?? null,
        batteryOptExempt: Boolean(r.battery_opt_exempt),
        gpsEnabled: Boolean(r.gps_enabled),
        backgroundLocationGranted: Boolean(r.background_location_granted),
        notificationsEnabled: Boolean(r.notifications_enabled),
        backgroundServiceRunning: Boolean(r.background_service_running),
        checkedAt: toIsoOrNull(r.checked_at),
        updatedAt: toIsoOrNull(r.updated_at),
      };
    },

    async listProtectionHealthForFamily(familyId) {
      const rows = await db.query(
        `SELECT fm.user_uid, fm.family_role, u.display_name,
                phs.status AS health_status, phs.issues_json, phs.oem_manufacturer,
                phs.battery_opt_exempt, phs.gps_enabled,
                phs.background_location_granted, phs.notifications_enabled,
                phs.background_service_running, phs.checked_at
         FROM family_members fm
         INNER JOIN users u ON u.uid = fm.user_uid
         LEFT JOIN protection_health_snapshots phs ON phs.user_uid = fm.user_uid
         WHERE fm.family_id = $1 AND fm.status = 'active'
         ORDER BY fm.joined_at ASC, fm.user_uid ASC`,
        [familyId],
      );
      return rows.map((r) => ({
        uid: r.user_uid,
        displayName: r.display_name ?? 'Người dùng',
        familyRole: apiRoleFromDb(r.family_role),
        status: r.health_status ?? 'unknown',
        issues: r.health_status ? parseJson(r.issues_json, []) : [],
        oemManufacturer: r.oem_manufacturer ?? null,
        batteryOptExempt: r.health_status ? Boolean(r.battery_opt_exempt) : null,
        gpsEnabled: r.health_status ? Boolean(r.gps_enabled) : null,
        backgroundLocationGranted: r.health_status ? Boolean(r.background_location_granted) : null,
        notificationsEnabled: r.health_status ? Boolean(r.notifications_enabled) : null,
        backgroundServiceRunning: r.health_status ? Boolean(r.background_service_running) : null,
        checkedAt: toIsoOrNull(r.checked_at),
      }));
    },

    async resolveProtectionHealthAlerts(familyId, subjectUid) {
      const rows = await db.query(
        `UPDATE family_alerts
         SET status = 'resolved', resolved_at = COALESCE(resolved_at, CURRENT_TIMESTAMP)
         WHERE family_id = $1
           AND subject_uid = $2
           AND alert_type IN ('protection_health_degraded', 'gps_disabled')
           AND status IN ('active', 'acknowledged')
         RETURNING alert_id`,
        [familyId, subjectUid],
      );
      return rows.length;
    },

    // --- Disaster Mode (R4.3) ---
    async getDisasterOverview(familyId) {
      const sessionRows = await db.query(
        `SELECT * FROM family_disaster_sessions
         WHERE family_id = $1 AND status = 'active'
         ORDER BY activated_at DESC LIMIT 1`,
        [familyId],
      );
      const mapSession = (r) => (r ? {
        sessionId: r.session_id,
        familyId: r.family_id,
        activatedByUid: r.activated_by_uid,
        title: r.title,
        disasterType: r.disaster_type,
        status: r.status,
        meetingPointName: r.meeting_point_name ?? null,
        encryptedMeetingPoint: r.encrypted_meeting_point ?? null,
        recipientKeys: parseJson(r.recipient_keys_json, {}),
        activatedAt: toIsoOrNull(r.activated_at),
        resolvedAt: toIsoOrNull(r.resolved_at),
        createdAt: toIsoOrNull(r.created_at),
        updatedAt: toIsoOrNull(r.updated_at),
      } : null);

      const activeSession = sessionRows.length ? mapSession(sessionRows[0]) : null;
      const memberRows = await listMembersRaw(db, familyId);
      let checkins = [];

      if (activeSession) {
        const cRows = await db.query(
          `SELECT dc.*, u.display_name
           FROM family_disaster_checkins dc
           INNER JOIN users u ON u.uid = dc.user_uid
           WHERE dc.session_id = $1
           ORDER BY dc.updated_at DESC`,
          [activeSession.sessionId],
        );
        checkins = cRows.map((c) => ({
          sessionId: c.session_id,
          familyId: c.family_id,
          userUid: c.user_uid,
          displayName: c.display_name ?? 'Thành viên',
          status: c.status,
          encryptedLocation: c.encrypted_location ?? null,
          recipientKeys: parseJson(c.recipient_keys_json, {}),
          note: c.note ?? null,
          updatedAt: toIsoOrNull(c.updated_at),
        }));
      }

      const byUid = new Map(checkins.map((c) => [c.userUid, c]));
      const members = memberRows.map((m) => {
        const c = byUid.get(m.uid);
        return {
          uid: m.uid,
          displayName: m.displayName,
          familyRole: m.role,
          status: c?.status ?? 'unknown',
          encryptedLocation: c?.encryptedLocation ?? null,
          recipientKeys: c?.recipientKeys ?? {},
          note: c?.note ?? null,
          updatedAt: c?.updatedAt ?? null,
        };
      });

      return { activeSession, checkins, members };
    },

    async activateDisasterSession({
      sessionId,
      familyId,
      activatedByUid,
      title,
      disasterType = 'general',
      meetingPointName = null,
      encryptedMeetingPoint = null,
      recipientKeys = {},
    }) {
      return db.withTransaction(async (tx) => {
        await tx.query(
          `UPDATE family_disaster_sessions
           SET status = 'resolved', resolved_at = COALESCE(resolved_at, CURRENT_TIMESTAMP)
           WHERE family_id = $1 AND status = 'active'`,
          [familyId],
        );
        const rows = await tx.query(
          `INSERT INTO family_disaster_sessions
             (session_id, family_id, activated_by_uid, title, disaster_type, status,
              meeting_point_name, encrypted_meeting_point, recipient_keys_json)
           VALUES ($1, $2, $3, $4, $5, 'active', $6, $7, $8::jsonb)
           RETURNING *`,
          [
            sessionId,
            familyId,
            activatedByUid,
            title,
            disasterType,
            meetingPointName,
            encryptedMeetingPoint,
            JSON.stringify(recipientKeys ?? {}),
          ],
        );
        const r = rows[0];
        return {
          sessionId: r.session_id,
          familyId: r.family_id,
          activatedByUid: r.activated_by_uid,
          title: r.title,
          disasterType: r.disaster_type,
          status: r.status,
          meetingPointName: r.meeting_point_name ?? null,
          encryptedMeetingPoint: r.encrypted_meeting_point ?? null,
          recipientKeys: parseJson(r.recipient_keys_json, {}),
          activatedAt: toIsoOrNull(r.activated_at),
          resolvedAt: toIsoOrNull(r.resolved_at),
          createdAt: toIsoOrNull(r.created_at),
          updatedAt: toIsoOrNull(r.updated_at),
        };
      });
    },

    async resolveDisasterSession(familyId) {
      const rows = await db.query(
        `UPDATE family_disaster_sessions
         SET status = 'resolved', resolved_at = CURRENT_TIMESTAMP
         WHERE family_id = $1 AND status = 'active'
         RETURNING *`,
        [familyId],
      );
      if (!rows.length) return null;
      const r = rows[0];
      return {
        sessionId: r.session_id,
        familyId: r.family_id,
        activatedByUid: r.activated_by_uid,
        title: r.title,
        disasterType: r.disaster_type,
        status: r.status,
        meetingPointName: r.meeting_point_name ?? null,
        encryptedMeetingPoint: r.encrypted_meeting_point ?? null,
        recipientKeys: parseJson(r.recipient_keys_json, {}),
        activatedAt: toIsoOrNull(r.activated_at),
        resolvedAt: toIsoOrNull(r.resolved_at),
        createdAt: toIsoOrNull(r.created_at),
        updatedAt: toIsoOrNull(r.updated_at),
      };
    },

    async upsertDisasterCheckin({
      sessionId,
      familyId,
      userUid,
      status,
      encryptedLocation = null,
      recipientKeys = {},
      note = null,
    }) {
      const rows = await db.query(
        `INSERT INTO family_disaster_checkins
           (session_id, family_id, user_uid, status, encrypted_location, recipient_keys_json, note)
         VALUES ($1, $2, $3, $4, $5, $6::jsonb, $7)
         ON CONFLICT (session_id, user_uid) DO UPDATE SET
           status = EXCLUDED.status,
           encrypted_location = COALESCE(EXCLUDED.encrypted_location, family_disaster_checkins.encrypted_location),
           recipient_keys_json = CASE
             WHEN EXCLUDED.recipient_keys_json = '{}'::jsonb THEN family_disaster_checkins.recipient_keys_json
             ELSE EXCLUDED.recipient_keys_json END,
           note = COALESCE(EXCLUDED.note, family_disaster_checkins.note)
         RETURNING *`,
        [
          sessionId,
          familyId,
          userUid,
          status,
          encryptedLocation,
          JSON.stringify(recipientKeys ?? {}),
          note,
        ],
      );
      const u = await db.query('SELECT display_name FROM users WHERE uid = $1', [userUid]);
      const c = rows[0];
      return {
        sessionId: c.session_id,
        familyId: c.family_id,
        userUid: c.user_uid,
        displayName: u[0]?.display_name ?? 'Thành viên',
        status: c.status,
        encryptedLocation: c.encrypted_location ?? null,
        recipientKeys: parseJson(c.recipient_keys_json, {}),
        note: c.note ?? null,
        updatedAt: toIsoOrNull(c.updated_at),
      };
    },

    // --- Grandparent Morning Check-in (R4.4) ---
    async recordElderCheckin({ checkinId, familyId, elderUid, checkinDate, note = null }) {
      const inserted = await db.query(
        `INSERT INTO elder_daily_checkins
           (checkin_id, family_id, elder_uid, checkin_date, note)
         VALUES ($1, $2, $3, $4::date, $5)
         ON CONFLICT (family_id, elder_uid, checkin_date) DO NOTHING
         RETURNING *`,
        [checkinId, familyId, elderUid, checkinDate, note],
      );
      const alreadyCheckedIn = inserted.length === 0;
      const rows = inserted.length
        ? inserted
        : await db.query(
            `SELECT * FROM elder_daily_checkins
             WHERE family_id = $1 AND elder_uid = $2 AND checkin_date = $3::date
             LIMIT 1`,
            [familyId, elderUid, checkinDate],
          );
      const r = rows[0];
      const u = await db.query('SELECT display_name FROM users WHERE uid = $1', [elderUid]);
      return {
        alreadyCheckedIn,
        checkin: {
          checkinId: r.checkin_id,
          familyId: r.family_id,
          elderUid: r.elder_uid,
          elderName: u[0]?.display_name ?? 'Ông/Bà',
          checkinDate: typeof r.checkin_date === 'string'
            ? r.checkin_date.slice(0, 10)
            : new Date(r.checkin_date).toISOString().slice(0, 10),
          checkedInAt: toIsoOrNull(r.checked_in_at),
          note: r.note ?? null,
        },
      };
    },

    async listElderCheckinsForDate(familyId, checkinDate) {
      const rows = await db.query(
        `SELECT ec.*, u.display_name
         FROM elder_daily_checkins ec
         INNER JOIN users u ON u.uid = ec.elder_uid
         WHERE ec.family_id = $1 AND ec.checkin_date = $2::date
         ORDER BY ec.checked_in_at DESC`,
        [familyId, checkinDate],
      );
      return rows.map((r) => ({
        checkinId: r.checkin_id,
        familyId: r.family_id,
        elderUid: r.elder_uid,
        elderName: r.display_name ?? 'Ông/Bà',
        checkinDate: typeof r.checkin_date === 'string'
          ? r.checkin_date.slice(0, 10)
          : new Date(r.checkin_date).toISOString().slice(0, 10),
        checkedInAt: toIsoOrNull(r.checked_in_at),
        note: r.note ?? null,
      }));
    },

    // --- Monthly SOS Drill (R4.6) ---
    async createSosDrill({ drillId, familyId, initiatedByUid, title }) {
      const drill = await db.withTransaction(async (tx) => {
        const rows = await tx.query(
          `INSERT INTO sos_drills (drill_id, family_id, initiated_by_uid, title, status, is_drill)
           VALUES ($1, $2, $3, $4, 'active', TRUE)
           RETURNING *`,
          [drillId, familyId, initiatedByUid, title],
        );
        const members = await listMembersRaw(tx, familyId);
        for (const m of members) {
          const isInitiator = m.uid === initiatedByUid;
          await tx.query(
            `INSERT INTO sos_drill_receipts
               (drill_id, family_id, user_uid, delivered_at, participated_at)
             VALUES ($1, $2, $3,
                     CASE WHEN $4 THEN CURRENT_TIMESTAMP ELSE NULL END,
                     CASE WHEN $4 THEN CURRENT_TIMESTAMP ELSE NULL END)
             ON CONFLICT (drill_id, user_uid) DO NOTHING`,
            [drillId, familyId, m.uid, isInitiator],
          );
        }
        const r = rows[0];
        return {
          drillId: r.drill_id,
          familyId: r.family_id,
          initiatedByUid: r.initiated_by_uid,
          title: r.title,
          status: r.status,
          isDrill: Boolean(r.is_drill),
          createdAt: toIsoOrNull(r.created_at),
          completedAt: toIsoOrNull(r.completed_at),
        };
      });
      const report = await repo.getSosDrillReport(familyId, drill.drillId);
      return { drill, report };
    },

    async listSosDrills(familyId, { now = new Date() } = {}) {
      const rows = await db.query(
        `SELECT * FROM sos_drills WHERE family_id = $1 ORDER BY created_at DESC LIMIT 50`,
        [familyId],
      );
      const drills = rows.map((r) => ({
        drillId: r.drill_id,
        familyId: r.family_id,
        initiatedByUid: r.initiated_by_uid,
        title: r.title,
        status: r.status,
        isDrill: Boolean(r.is_drill),
        createdAt: toIsoOrNull(r.created_at),
        completedAt: toIsoOrNull(r.completed_at),
      }));
      const cadence = computeDrillCadence(drills, now);
      const latestReport = drills.length
        ? await repo.getSosDrillReport(familyId, drills[0].drillId, { now, drills })
        : null;
      return { drills, latestReport, cadence };
    },

    async ackSosDrill({
      familyId,
      drillId,
      userUid,
      ackType,
      healthSnapshot = null,
      deviceLabel = null,
    }) {
      const drillRows = await db.query(
        'SELECT * FROM sos_drills WHERE family_id = $1 AND drill_id = $2 LIMIT 1',
        [familyId, drillId],
      );
      if (!drillRows.length) return null;

      const isParticipated = ackType === 'participated';
      const snapJson = healthSnapshot ? JSON.stringify(healthSnapshot) : null;
      const rows = await db.query(
        `INSERT INTO sos_drill_receipts
           (drill_id, family_id, user_uid, delivered_at, participated_at,
            health_snapshot_json, device_label)
         VALUES ($1, $2, $3, CURRENT_TIMESTAMP,
                 CASE WHEN $4 THEN CURRENT_TIMESTAMP ELSE NULL END,
                 $5::jsonb, $6)
         ON CONFLICT (drill_id, user_uid) DO UPDATE SET
           delivered_at = COALESCE(sos_drill_receipts.delivered_at, CURRENT_TIMESTAMP),
           participated_at = CASE
             WHEN $4 THEN COALESCE(sos_drill_receipts.participated_at, CURRENT_TIMESTAMP)
             ELSE sos_drill_receipts.participated_at END,
           health_snapshot_json = COALESCE($5::jsonb, sos_drill_receipts.health_snapshot_json),
           device_label = COALESCE($6, sos_drill_receipts.device_label)
         RETURNING *`,
        [drillId, familyId, userUid, isParticipated, snapJson, deviceLabel],
      );

      const members = await listMembersRaw(db, familyId);
      const receiptRows = await db.query(
        'SELECT * FROM sos_drill_receipts WHERE drill_id = $1',
        [drillId],
      );
      const participatedUids = new Set(
        receiptRows.filter((r) => r.participated_at).map((r) => r.user_uid),
      );
      if (members.length > 0 && members.every((m) => participatedUids.has(m.uid))) {
        await db.query(
          `UPDATE sos_drills
           SET status = 'completed', completed_at = COALESCE(completed_at, CURRENT_TIMESTAMP)
           WHERE drill_id = $1`,
          [drillId],
        );
      }

      const r = rows[0];
      const receipt = {
        drillId: r.drill_id,
        familyId: r.family_id,
        userUid: r.user_uid,
        deliveredAt: toIsoOrNull(r.delivered_at),
        participatedAt: toIsoOrNull(r.participated_at),
        healthSnapshot: parseJson(r.health_snapshot_json, null),
        deviceLabel: r.device_label ?? null,
        updatedAt: toIsoOrNull(r.updated_at),
      };
      const report = await repo.getSosDrillReport(familyId, drillId);
      return { receipt, report };
    },

    async getSosDrillReport(familyId, drillId, { now = new Date(), drills = null } = {}) {
      const drillRows = await db.query(
        'SELECT * FROM sos_drills WHERE family_id = $1 AND drill_id = $2 LIMIT 1',
        [familyId, drillId],
      );
      if (!drillRows.length) return null;
      const d = drillRows[0];
      const drill = {
        drillId: d.drill_id,
        familyId: d.family_id,
        initiatedByUid: d.initiated_by_uid,
        title: d.title,
        status: d.status,
        isDrill: Boolean(d.is_drill),
        createdAt: toIsoOrNull(d.created_at),
        completedAt: toIsoOrNull(d.completed_at),
      };

      const members = await listMembersRaw(db, familyId);
      const receiptRows = await db.query(
        'SELECT * FROM sos_drill_receipts WHERE drill_id = $1',
        [drillId],
      );
      const byUid = new Map(receiptRows.map((r) => [r.user_uid, r]));

      const memberEntries = [];
      const notReceivedMembers = [];
      let deliveredCount = 0;
      let participatedCount = 0;

      for (const m of members) {
        const rec = byUid.get(m.uid);
        const deliveredAt = rec ? toIsoOrNull(rec.delivered_at) : null;
        const participatedAt = rec ? toIsoOrNull(rec.participated_at) : null;
        const received = Boolean(deliveredAt || participatedAt);
        if (deliveredAt) deliveredCount += 1;
        if (participatedAt) participatedCount += 1;
        if (!received) {
          notReceivedMembers.push({
            uid: m.uid,
            displayName: m.displayName,
            familyRole: m.role,
            reason: 'NO_DELIVERY_ACK',
          });
        }
        memberEntries.push({
          uid: m.uid,
          displayName: m.displayName,
          familyRole: m.role,
          deliveredAt,
          participatedAt,
          healthSnapshot: rec ? parseJson(rec.health_snapshot_json, null) : null,
          deviceLabel: rec?.device_label ?? null,
          received,
        });
      }

      const allDrills = drills ?? (await db.query(
        'SELECT created_at FROM sos_drills WHERE family_id = $1 ORDER BY created_at DESC LIMIT 50',
        [familyId],
      )).map((r) => ({ createdAt: toIsoOrNull(r.created_at) }));
      const cadence = computeDrillCadence(allDrills, now);

      return {
        drill,
        totalMembers: members.length,
        deliveredCount,
        participatedCount,
        notReceivedCount: notReceivedMembers.length,
        notReceivedMembers,
        members: memberEntries,
        cadence,
      };
    },
  };

  return repo;
}
