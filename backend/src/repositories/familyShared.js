// Helpers dùng chung cho repository gia đình (memory + PostgreSQL) — Schema V2.
// API giữ 2 vai trò 'parent'/'child'; CSDL lưu family_role chi tiết hơn
// (head/parent/guardian/child/elder/member) và family_relation dạng mã,
// kèm relation_label tiếng Việt để hiển thị.
export const FAMILY_ROLES = new Set(['parent', 'child', 'elder']);
export const PARENT_DB_ROLES = new Set(['head', 'parent', 'guardian']);

export function apiRoleFromDb(dbRole) {
  if (PARENT_DB_ROLES.has(dbRole)) return 'parent';
  if (dbRole === 'elder') return 'elder';
  return 'child';
}

export function dbRoleFromApi(role, { isCreator = false } = {}) {
  if (role === 'parent') return isCreator ? 'head' : 'parent';
  if (role === 'elder') return 'elder';
  return 'child';
}

const RELATION_LABEL_TO_CODE = new Map([
  ['Bố', 'bo'], ['Mẹ', 'me'], ['Bố/Mẹ', 'nguoi_giam_ho'],
  ['Con', 'con'], ['Con trai', 'con_trai'], ['Con gái', 'con_gai'],
  ['Ông', 'ong'], ['Bà', 'ba'], ['Ông/Bà', 'nguoi_than'], ['Cháu', 'chau'],
  ['Vợ', 'vo'], ['Chồng', 'chong'],
  ['Anh', 'anh_chi_em'], ['Chị', 'anh_chi_em'], ['Anh/Chị', 'anh_chi_em'], ['Em', 'anh_chi_em'],
  ['Anh trai', 'anh_chi_em'], ['Chị gái', 'anh_chi_em'], ['Em trai', 'anh_chi_em'], ['Em gái', 'anh_chi_em'],
  ['Người giám hộ', 'nguoi_giam_ho'], ['Người thân', 'nguoi_than'], ['Khác', 'nguoi_than'],
]);
const RELATION_CODE_TO_LABEL = new Map([
  ['bo', 'Bố'], ['me', 'Mẹ'], ['con', 'Con'], ['con_trai', 'Con trai'], ['con_gai', 'Con gái'],
  ['ong', 'Ông'], ['ba', 'Bà'], ['chau', 'Cháu'], ['vo', 'Vợ'], ['chong', 'Chồng'],
  ['anh_chi_em', 'Anh/Chị'], ['nguoi_giam_ho', 'Bố/Mẹ'], ['nguoi_than', 'Người thân'],
]);

export function relationCodeForLabel(label, role = null) {
  const text = typeof label === 'string' ? label.trim() : '';
  if (RELATION_LABEL_TO_CODE.has(text)) return RELATION_LABEL_TO_CODE.get(text);
  if (RELATION_CODE_TO_LABEL.has(text)) return text;
  if (role === 'parent') return 'nguoi_giam_ho';
  if (role === 'elder') return 'nguoi_than';
  if (role === 'child') return 'con';
  return 'nguoi_than';
}

export function relationLabelFor(code, label = null) {
  const text = typeof label === 'string' ? label.trim() : '';
  if (text) return text;
  return RELATION_CODE_TO_LABEL.get(code) ?? 'Người thân';
}

export function defaultRelationForRole(role) {
  if (role === 'parent') return 'Bố/Mẹ';
  if (role === 'elder') return 'Ông/Bà';
  return 'Con';
}

// Nhãn quan hệ của `other` nhìn từ phía `viewer` (danh sách thành viên gia
// đình dùng chung). Ưu tiên relation tự khai của other khi hợp vai trò.
export function circleRelationFor(viewer, other) {
  const declared = typeof other?.relation === 'string' ? other.relation.trim() : '';
  if (viewer.role === 'parent' && other.role === 'child') {
    return declared && declared !== 'Bố/Mẹ' ? declared : 'Con';
  }
  if (other.role === 'elder') {
    return declared && declared !== 'Con' ? declared : 'Ông/Bà';
  }
  if (viewer.role === 'child' && other.role === 'parent') {
    return declared && declared !== 'Con' ? declared : 'Bố/Mẹ';
  }
  return declared || 'Người thân';
}

export function reciprocalRelation(relation) {
  switch ((relation ?? '').trim()) {
    case 'Mẹ': case 'Bố': case 'Bố/Mẹ': return 'Con';
    case 'Con': case 'Con trai': case 'Con gái': return 'Bố/Mẹ';
    case 'Ông': case 'Bà': case 'Ông/Bà': return 'Cháu';
    case 'Cháu': return 'Ông/Bà';
    case 'Vợ': return 'Chồng';
    case 'Chồng': return 'Vợ';
    case 'Anh': case 'Chị': case 'Anh/Chị': return 'Em';
    case 'Em': return 'Anh/Chị';
    default: return 'Người thân';
  }
}

// Loại cảnh báo API <-> family_alerts.alert_type (Schema V2).
const ALERT_API_TO_DB = new Map([
  ['safe_zone_exit', 'geofence_exit'],
  ['safe_zone_enter', 'geofence_enter'],
  ['signal_lost', 'location_signal_lost'],
  ['signal_recovered', 'signal_recovered'],
  ['task_reminder', 'task_reminder'],
  ['task_overdue', 'task_overdue'],
  ['task_done', 'task_done'],
  ['task_assigned', 'task_assigned'],
  ['task_confirmed', 'task_confirmed'],
  ['sos_emergency', 'sos_emergency'],
  ['sos_resolved', 'sos_resolved'],
  ['dead_man_triggered', 'dead_man_triggered'],
  ['member_joined', 'member_joined'],
  ['member_removed', 'member_removed'],
  ['member_role_changed', 'member_role_changed'],
  ['protection_health_degraded', 'protection_health_degraded'],
  ['protection_health_recovered', 'protection_health_recovered'],
  ['pickup_request', 'pickup_request'],
  ['disaster_activated', 'disaster_activated'],
  ['disaster_safe', 'disaster_safe'],
  ['disaster_need_help', 'disaster_need_help'],
  ['disaster_resolved', 'disaster_resolved'],
  ['elder_morning_checkin', 'elder_morning_checkin'],
  ['sos_drill', 'sos_drill'],
]);
const ALERT_DB_TO_API = new Map([...ALERT_API_TO_DB.entries()].map(([a, b]) => [b, a]));
export const alertTypeToDb = (type) => ALERT_API_TO_DB.get(type) ?? type;
export const alertTypeFromDb = (type) => ALERT_DB_TO_API.get(type) ?? type;

export function alertSeverityForDbType(dbType) {
  if (
    dbType === 'sos_emergency' ||
    dbType === 'dead_man_triggered' ||
    dbType === 'disaster_need_help'
  ) {
    return 'CRITICAL';
  }
  if (
    [
      'geofence_enter',
      'signal_recovered',
      'task_done',
      'task_assigned',
      'task_confirmed',
      'sos_resolved',
      'member_joined',
      'member_removed',
      'member_role_changed',
      'protection_health_recovered',
      'disaster_safe',
      'disaster_resolved',
      'elder_morning_checkin',
      'sos_drill',
    ].includes(dbType)
  ) {
    return 'INFO';
  }
  if (dbType === 'task_reminder') return 'WARNING';
  return 'HIGH';
}

// Trạng thái việc nhà API <-> task_occurrences.status (Schema V2).
const TASK_API_TO_DB = new Map([
  ['pending', 'pending'], ['overdue', 'overdue'],
  ['done', 'completed'], ['confirmed', 'verified'],
]);
const TASK_DB_TO_API = new Map([...TASK_API_TO_DB.entries()].map(([a, b]) => [b, a]));
export const taskStatusToDb = (status) => TASK_API_TO_DB.get(status) ?? status;
export const taskStatusFromDb = (status) => TASK_DB_TO_API.get(status) ?? status;

export function toIsoOrNull(value) {
  if (!value) return null;
  const d = value instanceof Date ? value : new Date(value);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

export function isGhostUntilActive(ghostUntil) {
  return Boolean(ghostUntil && new Date(ghostUntil).getTime() > Date.now());
}

const DRILL_CADENCE_MS = 30 * 24 * 60 * 60 * 1000;

export function computeDrillCadence(drills, now = new Date()) {
  const list = Array.isArray(drills) ? drills : [];
  if (!list.length) {
    return { lastDrillAt: null, nextRecommendedAt: null, isDue: true };
  }
  const sorted = [...list].sort(
    (a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime(),
  );
  const lastDrillAt = toIsoOrNull(sorted[0].createdAt);
  if (!lastDrillAt) {
    return { lastDrillAt: null, nextRecommendedAt: null, isDue: true };
  }
  const lastMs = new Date(lastDrillAt).getTime();
  const nextRecommendedAt = new Date(lastMs + DRILL_CADENCE_MS).toISOString();
  const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
  const isDue = nowMs - lastMs >= DRILL_CADENCE_MS;
  return { lastDrillAt, nextRecommendedAt, isDue };
}
