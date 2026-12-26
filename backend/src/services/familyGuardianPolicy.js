/**
 * Dịch vụ chính sách giám hộ gia đình tập trung (RBAC + ABAC theo độ tuổi — Giai đoạn 1/3).
 *
 * Nguyên tắc cốt lõi:
 * 1. Tách biệt hoàn toàn 3 khái niệm:
 *    - Quan hệ gia đình (relation: Bố, Mẹ, Con gái...): chỉ phục vụ hiển thị/xưng hô.
 *    - Vai trò gia đình (role: parent | child | elder): phục vụ RBAC quản lý gia đình.
 *    - Chính sách giám hộ theo tuổi (ageGroup & supervisionMode):
 *      • supervised: dưới 16 tuổi
 *      • flexible: từ đủ 16 đến dưới 18 tuổi
 *      • independent: từ đủ 18 tuổi
 *      • unknown: chưa có ngày sinh hợp lệ
 * 2. Tính tuổi phía server theo múi giờ chuẩn `Asia/Ho_Chi_Minh` từ cột `DATE` (`YYYY-MM-DD`).
 *    Xử lý chính xác năm nhuận `29/02` và ranh giới sinh nhật (sang ngày `01/03` ở năm không nhuận).
 * 3. Không tự cấp quyền theo dõi vị trí chỉ vì có vai trò `parent` hoặc đổi `relation`.
 * 4. Không sử dụng ngày sinh chưa xác nhận để tự động mở rộng quyền truy cập dữ liệu người khác.
 * 5. Mọi nhóm tuổi luôn có quyền phát SOS (`canSendSos: true`).
 * 6. Bảo toàn nguyên vẹn workflow hỗ trợ tự nguyện của người cao tuổi (`role === 'elder'`).
 */

export const POLICY_TIMEZONE = 'Asia/Ho_Chi_Minh';
export const MIN_BIRTH_YEAR = 1900;
export const MAX_AGE_YEARS = 130;
export const BIRTH_DATE_SELF_CHANGE_COOLDOWN_DAYS = 90;
export const MAX_SELF_BIRTH_DATE_CHANGES = 2;

export const AGE_GROUPS = Object.freeze({
  SUPERVISED: 'supervised',
  FLEXIBLE: 'flexible',
  INDEPENDENT: 'independent',
  UNKNOWN: 'unknown',
});

export const SUPERVISION_MODES = Object.freeze({
  SUPERVISED: 'supervised',
  FLEXIBLE: 'flexible',
  INDEPENDENT: 'independent',
  UNKNOWN: 'unknown',
  ELDER_SUPPORT: 'elder_support',
});

export const BIRTH_DATE_STATUSES = Object.freeze({
  UNSET: 'unset',
  SELF_DECLARED: 'self_declared',
  GUARDIAN_CONFIRMED: 'guardian_confirmed',
});

const ISO_DATE_ONLY_RE = /^(\d{4})-(\d{2})-(\d{2})$/;

export function isLeapYear(year) {
  return (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0;
}

export function daysInCalendarMonth(year, month) {
  switch (month) {
    case 1:
    case 3:
    case 5:
    case 7:
    case 8:
    case 10:
    case 12:
      return 31;
    case 4:
    case 6:
    case 9:
    case 11:
      return 30;
    case 2:
      return isLeapYear(year) ? 29 : 28;
    default:
      return 0;
  }
}

/**
 * Chuyển thời điểm `now` của server sang chuỗi ngày `YYYY-MM-DD` theo múi giờ chính sách (`Asia/Ho_Chi_Minh`).
 */
export function formatDateInPolicyTimezone(now = new Date(), timeZone = POLICY_TIMEZONE) {
  const dateObj = now instanceof Date ? now : new Date(now);
  if (Number.isNaN(dateObj.getTime())) {
    throw new TypeError('Invalid server reference timestamp for age policy');
  }
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(dateObj);
  const year = parts.find((p) => p.type === 'year')?.value;
  const month = parts.find((p) => p.type === 'month')?.value;
  const day = parts.find((p) => p.type === 'day')?.value;
  return `${year}-${month}-${day}`;
}

/**
 * Chuẩn hóa giá trị cột `DATE` đọc từ PostgreSQL driver (`Date` hoặc chuỗi `YYYY-MM-DD`)
 * về chuỗi `YYYY-MM-DD` mà không bị lệch ngày do múi giờ.
 */
export function normalizeStoredBirthDate(value) {
  if (value === null || value === undefined || value === '') return null;
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (ISO_DATE_ONLY_RE.test(trimmed)) return trimmed;
    return null;
  }
  if (value instanceof Date && !Number.isNaN(value.getTime())) {
    // node-postgres đọc cột DATE thành local Date 00:00:00 trên máy chạy Node
    const y = String(value.getFullYear()).padStart(4, '0');
    const m = String(value.getMonth() + 1).padStart(2, '0');
    const d = String(value.getDate()).padStart(2, '0');
    return `${y}-${m}-${d}`;
  }
  return null;
}

export function normalizeBirthDateStatus(rawStatus, hasValidBirthDate = false) {
  if (!hasValidBirthDate) return BIRTH_DATE_STATUSES.UNSET;
  const s = String(rawStatus ?? '').trim().toLowerCase();
  if (s === BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED) {
    return BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED;
  }
  return BIRTH_DATE_STATUSES.SELF_DECLARED;
}

function parseYmdParts(ymd) {
  const m = ISO_DATE_ONLY_RE.exec(ymd);
  if (!m) return null;
  const year = Number(m[1]);
  const month = Number(m[2]);
  const day = Number(m[3]);
  if (year < MIN_BIRTH_YEAR || month < 1 || month > 12) return null;
  const maxDay = daysInCalendarMonth(year, month);
  if (day < 1 || day > maxDay) return null;
  return { year, month, day };
}

/**
 * Tính số tuổi tròn theo dương lịch tại ngày `todayYmd`.
 * Người sinh ngày `29/02` ở năm không nhuận chỉ tròn tuổi mới từ ngày `01/03`
 * (ngày `28/02` chưa qua ngày sinh thứ 29 của tháng 2).
 */
export function calculateCompletedAgeYears(birthYmd, todayYmd) {
  const birth = parseYmdParts(birthYmd);
  const today = parseYmdParts(todayYmd);
  if (!birth || !today) return null;
  let age = today.year - birth.year;
  if (
    today.month < birth.month ||
    (today.month === birth.month && today.day < birth.day)
  ) {
    age -= 1;
  }
  return age;
}

export function classifyAgeGroup(ageYears) {
  if (!Number.isInteger(ageYears) || ageYears < 0 || ageYears > MAX_AGE_YEARS) {
    return AGE_GROUPS.UNKNOWN;
  }
  if (ageYears < 16) return AGE_GROUPS.SUPERVISED;
  if (ageYears < 18) return AGE_GROUPS.FLEXIBLE;
  return AGE_GROUPS.INDEPENDENT;
}

/**
 * Kiểm tra chặt chẽ ngày sinh đầu vào (`YYYY-MM-DD`) so với ngày hiện tại trên server.
 * Không ghi ngày sinh vào thông báo lỗi để tránh rò rỉ dữ liệu cá nhân trong log.
 */
export function parseAndValidateBirthDate(
  rawInput,
  { now = new Date(), timeZone = POLICY_TIMEZONE } = {},
) {
  if (typeof rawInput !== 'string') {
    return {
      valid: false,
      code: 'INVALID_BIRTH_DATE_FORMAT',
      message: 'Ngày sinh phải có định dạng chuẩn YYYY-MM-DD.',
    };
  }
  const trimmed = rawInput.trim();
  if (!ISO_DATE_ONLY_RE.test(trimmed)) {
    return {
      valid: false,
      code: 'INVALID_BIRTH_DATE_FORMAT',
      message: 'Ngày sinh phải có định dạng chuẩn YYYY-MM-DD.',
    };
  }
  const parts = parseYmdParts(trimmed);
  if (!parts) {
    return {
      valid: false,
      code: 'INVALID_CALENDAR_DATE',
      message: 'Ngày sinh không tồn tại trên lịch dương.',
    };
  }
  const todayYmd = formatDateInPolicyTimezone(now, timeZone);
  if (trimmed > todayYmd) {
    return {
      valid: false,
      code: 'FUTURE_BIRTH_DATE',
      message: 'Ngày sinh không được nằm trong tương lai.',
    };
  }
  const ageYears = calculateCompletedAgeYears(trimmed, todayYmd);
  if (ageYears === null || ageYears < 0 || ageYears > MAX_AGE_YEARS) {
    return {
      valid: false,
      code: 'INVALID_BIRTH_DATE_RANGE',
      message: 'Ngày sinh nằm ngoài phạm vi hợp lệ.',
    };
  }
  return {
    valid: true,
    birthDate: trimmed,
    ageYears,
    ageGroup: classifyAgeGroup(ageYears),
    evaluatedOnDate: todayYmd,
  };
}

/**
 * Kiểm soát quyền tự khai / tự sửa ngày sinh của chủ tài khoản (chống sửa liên tục vượt chính sách).
 */
export function evaluateSelfBirthDateUpdate({
  actorUid,
  targetUid,
  currentBirthDate = null,
  currentBirthDateStatus = BIRTH_DATE_STATUSES.UNSET,
  birthDateUpdatedAt = null,
  birthDateChangeCount = 0,
  hasActiveGuardianLock = false,
  rawBirthDate,
  now = new Date(),
  timeZone = POLICY_TIMEZONE,
}) {
  if (!actorUid || !targetUid || actorUid !== targetUid) {
    return {
      allowed: false,
      status: 403,
      code: 'BIRTH_DATE_OWNER_ONLY',
      message: 'Không được phép chỉnh sửa ngày sinh của tài khoản khác.',
    };
  }

  const parsed = parseAndValidateBirthDate(rawBirthDate, { now, timeZone });
  if (!parsed.valid) {
    return {
      allowed: false,
      status: 400,
      code: parsed.code,
      message: parsed.message,
    };
  }

  const normalizedCurrent = normalizeStoredBirthDate(currentBirthDate);
  const normalizedStatus = normalizeBirthDateStatus(
    currentBirthDateStatus,
    Boolean(normalizedCurrent),
  );

  if (normalizedCurrent && normalizedCurrent === parsed.birthDate) {
    return {
      allowed: true,
      unchanged: true,
      birthDate: parsed.birthDate,
      birthDateStatus: normalizedStatus,
      ageGroup: parsed.ageGroup,
      nextChangeCount: Number(birthDateChangeCount) || 1,
    };
  }

  if (normalizedCurrent && normalizedStatus === BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED) {
    return {
      allowed: false,
      status: 403,
      code: 'BIRTH_DATE_CONFIRMED_LOCKED',
      message: 'Ngày sinh đã được xác nhận trong hồ sơ gia đình, không thể tự ý thay đổi.',
    };
  }

  if (normalizedCurrent && hasActiveGuardianLock) {
    return {
      allowed: false,
      status: 403,
      code: 'BIRTH_DATE_GUARDIAN_LOCKED',
      message: 'Không thể tự ý thay đổi ngày sinh khi đang có giám hộ hiệu lực.',
    };
  }

  const prevCount = Math.max(0, Number(birthDateChangeCount) || 0);
  if (normalizedCurrent) {
    if (prevCount >= MAX_SELF_BIRTH_DATE_CHANGES) {
      return {
        allowed: false,
        status: 403,
        code: 'BIRTH_DATE_CHANGE_LIMIT_REACHED',
        message: 'Đã vượt quá số lần tự điều chỉnh ngày sinh cho phép.',
      };
    }
    const nowDate = now instanceof Date ? now : new Date(now);
    const lastUpdated = birthDateUpdatedAt ? new Date(birthDateUpdatedAt) : null;
    const cooldownMs = BIRTH_DATE_SELF_CHANGE_COOLDOWN_DAYS * 24 * 60 * 60 * 1000;
    if (!lastUpdated || Number.isNaN(lastUpdated.getTime()) || nowDate.getTime() - lastUpdated.getTime() < cooldownMs) {
      return {
        allowed: false,
        status: 403,
        code: 'BIRTH_DATE_CHANGE_COOLDOWN',
        message: 'Không thể thay đổi ngày sinh liên tục để vượt chính sách giám hộ.',
      };
    }
  }

  return {
    allowed: true,
    unchanged: false,
    birthDate: parsed.birthDate,
    birthDateStatus: BIRTH_DATE_STATUSES.SELF_DECLARED,
    ageGroup: parsed.ageGroup,
    nextChangeCount: prevCount + 1,
  };
}

/**
 * Kiểm soát việc phụ huynh xác nhận ngày sinh đã tự khai của thành viên vị thành niên (< 18).
 * Cấm phụ huynh tự đặt hoặc tự sửa ngày sinh của bất kỳ thành viên nào (đặc biệt là người >= 18 tuổi).
 */
export function evaluateGuardianBirthDateConfirmation({
  actorMember,
  targetMember,
  targetUser,
  expectedBirthDate = undefined,
  now = new Date(),
  timeZone = POLICY_TIMEZONE,
}) {
  if (!actorMember || actorMember.role !== 'parent') {
    return {
      allowed: false,
      status: 403,
      code: 'FORBIDDEN',
      message: 'Chỉ phụ huynh trong gia đình mới có quyền xác nhận thông tin giám hộ.',
    };
  }
  if (!targetMember) {
    return {
      allowed: false,
      status: 404,
      code: 'NOT_FOUND',
      message: 'Không tìm thấy thành viên trong gia đình.',
    };
  }
  if (actorMember.uid === targetMember.uid) {
    return {
      allowed: false,
      status: 400,
      code: 'CANNOT_CONFIRM_OWN_BIRTH_DATE',
      message: 'Không thể tự xác nhận ngày sinh của chính mình với tư cách người giám hộ.',
    };
  }
  if (targetMember.role !== 'child') {
    return {
      allowed: false,
      status: 403,
      code: 'BIRTH_DATE_CONFIRM_CHILD_ONLY',
      message: 'Chỉ áp dụng xác nhận ngày sinh giám hộ cho thành viên có vai trò con dưới 18 tuổi.',
    };
  }

  const storedDob = normalizeStoredBirthDate(targetUser?.birthDate ?? targetUser?.birth_date);
  if (!storedDob) {
    return {
      allowed: false,
      status: 409,
      code: 'BIRTH_DATE_NOT_DECLARED',
      message: 'Thành viên chưa tự khai báo ngày sinh; phụ huynh không thể tự đặt ngày sinh thay.',
    };
  }

  if (
    expectedBirthDate !== undefined &&
    expectedBirthDate !== null &&
    String(expectedBirthDate).trim() !== storedDob
  ) {
    return {
      allowed: false,
      status: 403,
      code: 'BIRTH_DATE_MODIFICATION_FORBIDDEN',
      message: 'Phụ huynh không được phép chỉnh sửa ngày sinh của thành viên khác.',
    };
  }

  const parsed = parseAndValidateBirthDate(storedDob, { now, timeZone });
  if (!parsed.valid) {
    return {
      allowed: false,
      status: 400,
      code: parsed.code,
      message: parsed.message,
    };
  }

  if (parsed.ageGroup === AGE_GROUPS.INDEPENDENT) {
    return {
      allowed: false,
      status: 403,
      code: 'ADULT_BIRTH_DATE_PROTECTED',
      message: 'Thành viên đã từ đủ 18 tuổi có quyền riêng tư độc lập, không áp đặt xác nhận giám hộ.',
    };
  }

  const nowIso = (now instanceof Date ? now : new Date(now)).toISOString();
  return {
    allowed: true,
    birthDate: storedDob,
    birthDateStatus: BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED,
    ageGroup: parsed.ageGroup,
    confirmedByUid: actorMember.uid,
    confirmedAt: nowIso,
  };
}

/**
 * Đánh giá tập trung chính sách giám hộ & quyền riêng tư vị trí của một thành viên gia đình.
 *
 * Tuyệt đối KHÔNG phụ thuộc vào `member.relation` (xưng hô) và KHÔNG trả về `birthDate`
 * hay số tuổi chi tiết trong kết quả chính sách trả cho thành viên khác.
 */
export function evaluateMemberGuardianPolicy({
  member,
  user = null,
  familyMembers = null,
  now = new Date(),
  timeZone = POLICY_TIMEZONE,
}) {
  const uid = member?.uid ?? member?.user_uid ?? '';
  const role = member?.role ?? 'child';
  const rawDob = normalizeStoredBirthDate(
    user?.birthDate ?? user?.birth_date ?? member?.birthDate ?? member?.birth_date,
  );
  const parsedDob = rawDob
    ? parseAndValidateBirthDate(rawDob, { now, timeZone })
    : { valid: false };
  const ageGroup = parsedDob.valid ? parsedDob.ageGroup : AGE_GROUPS.UNKNOWN;
  const birthDateStatus = normalizeBirthDateStatus(
    user?.birthDateStatus ??
      user?.birth_date_status ??
      member?.birthDateStatus ??
      member?.birth_date_status,
    parsedDob.valid,
  );
  const isBirthDateConfirmed =
    parsedDob.valid && birthDateStatus === BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED;

  const rawGuardianUid = member?.guardianUid ?? member?.guardian_uid ?? null;
  const rawGuardianStatus = String(
    member?.guardianStatus ?? member?.guardian_status ?? 'none',
  ).toLowerCase();
  const rawGuardianLocked = Boolean(member?.guardianLocked ?? member?.guardian_locked);
  const rawEmergencyOnly = Boolean(
    member?.emergencyOnlySharing ?? member?.emergency_only_sharing,
  );

  let guardianIsValidParent = Boolean(rawGuardianUid && rawGuardianUid !== uid);
  if (guardianIsValidParent && Array.isArray(familyMembers)) {
    const gMember = familyMembers.find(
      (m) => (m.uid ?? m.user_uid) === rawGuardianUid,
    );
    guardianIsValidParent = Boolean(gMember && gMember.role === 'parent');
  }

  const isAcceptedGuardianship = Boolean(
    guardianIsValidParent &&
      (rawGuardianStatus === 'accepted' || rawGuardianStatus === 'active'),
  );

  // 1. Hỗ trợ tự nguyện cho Người cao tuổi (Ông/Bà): giữ nguyên 100% chính sách hiện có.
  if (role === 'elder') {
    const effectiveLocked = Boolean(isAcceptedGuardianship && rawGuardianLocked);
    return {
      ageGroup,
      supervisionMode: SUPERVISION_MODES.ELDER_SUPPORT,
      birthDateStatus,
      isBirthDateConfirmed,
      hasConfirmedGuardian: isAcceptedGuardianship,
      guardianUid: isAcceptedGuardianship ? rawGuardianUid : null,
      effectiveGuardianLocked: effectiveLocked,
      canManageOwnLocationSharing: !effectiveLocked,
      requiresGuardianApprovalForRoutinePause: effectiveLocked,
      notifyGuardianOnRoutinePause: isAcceptedGuardianship,
      treatApprovedPauseAsSignalLoss: false,
      canPauseForPersonalSafety: true,
      canUseEmergencyOnlySharing: !effectiveLocked,
      emergencyOnlySharing: !effectiveLocked && rawEmergencyOnly,
      canSendSos: true,
    };
  }

  // 2. Phụ huynh trong gia đình: quyền riêng tư độc lập.
  if (role === 'parent') {
    return {
      ageGroup,
      supervisionMode: SUPERVISION_MODES.INDEPENDENT,
      birthDateStatus,
      isBirthDateConfirmed,
      hasConfirmedGuardian: false,
      guardianUid: null,
      effectiveGuardianLocked: false,
      canManageOwnLocationSharing: true,
      requiresGuardianApprovalForRoutinePause: false,
      notifyGuardianOnRoutinePause: false,
      treatApprovedPauseAsSignalLoss: false,
      canPauseForPersonalSafety: true,
      canUseEmergencyOnlySharing: true,
      emergencyOnlySharing: rawEmergencyOnly,
      canSendSos: true,
    };
  }

  // 3. Thành viên vai trò Con (role === 'child') — phân quyền theo nhóm tuổi server:

  // 3a. Từ đủ 18 tuổi (independent): tự động kết thúc mọi khóa giám hộ bắt buộc theo tuổi,
  // vẫn giữ nguyên tư cách thành viên, vai trò 'child' và quan hệ xưng hô trong gia đình.
  if (ageGroup === AGE_GROUPS.INDEPENDENT) {
    return {
      ageGroup: AGE_GROUPS.INDEPENDENT,
      supervisionMode: SUPERVISION_MODES.INDEPENDENT,
      birthDateStatus,
      isBirthDateConfirmed,
      hasConfirmedGuardian: false,
      guardianUid: null,
      effectiveGuardianLocked: false,
      canManageOwnLocationSharing: true,
      requiresGuardianApprovalForRoutinePause: false,
      notifyGuardianOnRoutinePause: false,
      treatApprovedPauseAsSignalLoss: false,
      canPauseForPersonalSafety: true,
      canUseEmergencyOnlySharing: true,
      emergencyOnlySharing: rawEmergencyOnly,
      canSendSos: true,
    };
  }

  // 3b. Từ đủ 16 đến dưới 18 tuổi (flexible): chủ động tạm dừng chia sẻ thường ngày không cần
  // phụ huynh duyệt từng lần; có thông báo theo thỏa thuận chia sẻ; không coi là mất tín hiệu.
  if (ageGroup === AGE_GROUPS.FLEXIBLE) {
    return {
      ageGroup: AGE_GROUPS.FLEXIBLE,
      supervisionMode: SUPERVISION_MODES.FLEXIBLE,
      birthDateStatus,
      isBirthDateConfirmed,
      hasConfirmedGuardian: isAcceptedGuardianship,
      guardianUid: isAcceptedGuardianship ? rawGuardianUid : null,
      effectiveGuardianLocked: false,
      canManageOwnLocationSharing: true,
      requiresGuardianApprovalForRoutinePause: false,
      notifyGuardianOnRoutinePause: isAcceptedGuardianship,
      treatApprovedPauseAsSignalLoss: false,
      canPauseForPersonalSafety: true,
      canUseEmergencyOnlySharing: false,
      emergencyOnlySharing: false,
      canSendSos: true,
    };
  }

  // 3c. Dưới 16 tuổi (supervised): chỉ kích hoạt chế độ giám hộ dưới 16 khi ĐỒNG THỜI có
  // quan hệ giám hộ đã xác nhận VÀ ngày sinh đã được xác nhận (không dùng ngày sinh tự khai
  // chưa xác nhận hoặc vai trò parent đơn thuần để mở rộng quyền theo dõi).
  if (ageGroup === AGE_GROUPS.SUPERVISED) {
    if (isAcceptedGuardianship && isBirthDateConfirmed) {
      const effectiveLocked = Boolean(rawGuardianLocked);
      return {
        ageGroup: AGE_GROUPS.SUPERVISED,
        supervisionMode: SUPERVISION_MODES.SUPERVISED,
        birthDateStatus,
        isBirthDateConfirmed: true,
        hasConfirmedGuardian: true,
        guardianUid: rawGuardianUid,
        effectiveGuardianLocked: effectiveLocked,
        canManageOwnLocationSharing: false,
        requiresGuardianApprovalForRoutinePause: true,
        notifyGuardianOnRoutinePause: true,
        treatApprovedPauseAsSignalLoss: false,
        canPauseForPersonalSafety: true,
        canUseEmergencyOnlySharing: false,
        emergencyOnlySharing: false,
        canSendSos: true,
      };
    }

    // Dưới 16 nhưng chưa có quan hệ giám hộ được xác nhận (hoặc ngày sinh chỉ mới tự khai):
    // Không tự tạo quyền giám hộ mới; chỉ giữ thỏa thuận khóa cũ nếu chính thành viên đã bấm chấp nhận.
    const legacyExplicitLock = Boolean(isAcceptedGuardianship && rawGuardianLocked);
    return {
      ageGroup: AGE_GROUPS.SUPERVISED,
      supervisionMode: SUPERVISION_MODES.UNKNOWN,
      birthDateStatus,
      isBirthDateConfirmed,
      hasConfirmedGuardian: isAcceptedGuardianship,
      guardianUid: isAcceptedGuardianship ? rawGuardianUid : null,
      effectiveGuardianLocked: legacyExplicitLock,
      canManageOwnLocationSharing: !legacyExplicitLock,
      requiresGuardianApprovalForRoutinePause: legacyExplicitLock,
      notifyGuardianOnRoutinePause: isAcceptedGuardianship,
      treatApprovedPauseAsSignalLoss: false,
      canPauseForPersonalSafety: true,
      canUseEmergencyOnlySharing: false,
      emergencyOnlySharing: false,
      canSendSos: true,
    };
  }

  // 3d. Chưa có ngày sinh hợp lệ (unknown): không tự coi là trẻ em, không tự tạo quyền giám hộ,
  // tương thích ngược an toàn với thỏa thuận hiện hữu của client cũ.
  const legacyConsentedLock = Boolean(isAcceptedGuardianship && rawGuardianLocked);
  return {
    ageGroup: AGE_GROUPS.UNKNOWN,
    supervisionMode: SUPERVISION_MODES.UNKNOWN,
    birthDateStatus: BIRTH_DATE_STATUSES.UNSET,
    isBirthDateConfirmed: false,
    hasConfirmedGuardian: isAcceptedGuardianship,
    guardianUid: isAcceptedGuardianship ? rawGuardianUid : null,
    effectiveGuardianLocked: legacyConsentedLock,
    canManageOwnLocationSharing: !legacyConsentedLock,
    requiresGuardianApprovalForRoutinePause: legacyConsentedLock,
    notifyGuardianOnRoutinePause: isAcceptedGuardianship,
    treatApprovedPauseAsSignalLoss: false,
    canPauseForPersonalSafety: true,
    canUseEmergencyOnlySharing: false,
    emergencyOnlySharing: false,
    canSendSos: true,
  };
}

/**
 * Kiểm tra quyền gửi hoặc chấp nhận yêu cầu giám hộ (`guardian-request` / `guardian-respond`).
 * Chặn việc áp đặt khóa giám hộ lên thành viên `child` đã từ đủ 18 tuổi (`independent`),
 * nhưng vẫn cho phép người cao tuổi (`role === 'elder'`) tham gia hỗ trợ tự nguyện.
 */
export function evaluateGuardianshipEstablishment({
  guardianMember,
  targetMember,
  targetUser = null,
  familyMembers = null,
  now = new Date(),
  timeZone = POLICY_TIMEZONE,
}) {
  if (!guardianMember || !targetMember) {
    return { allowed: false, status: 404, code: 'NOT_FOUND', message: 'Family member not found' };
  }
  const targetPolicy = evaluateMemberGuardianPolicy({
    member: targetMember,
    user: targetUser,
    familyMembers,
    now,
    timeZone,
  });

  if (guardianMember.guardianLocked && guardianMember.guardianUid === targetMember.uid) {
    return {
      allowed: false,
      status: 409,
      code: 'GUARDIAN_CONFLICT',
      message: 'Không thể gửi yêu cầu giám hộ ngược lại cho thành viên đang giám hộ bạn.',
    };
  }

  if (targetMember.role === 'parent') {
    return {
      allowed: false,
      status: 403,
      code: 'TARGET_IS_PARENT',
      message: 'Không áp dụng giám hộ vị trí đối với tài khoản phụ huynh.',
    };
  }

  if (targetMember.role === 'child' && targetPolicy.ageGroup === AGE_GROUPS.INDEPENDENT) {
    return {
      allowed: false,
      status: 403,
      code: 'INDEPENDENT_ADULT_PRIVACY',
      message: 'Thành viên từ đủ 18 tuổi tự quản lý quyền riêng tư, không áp đặt khóa giám hộ theo vai trò con.',
    };
  }

  // Khi thành viên 16-17 tuổi chấp nhận thỏa thuận chia sẻ với phụ huynh:
  // thiết lập quan hệ giám hộ hợp lệ để nhận thông báo nhưng KHÔNG khóa cứng quyền tạm dừng (shouldLock = false).
  const shouldLock = targetPolicy.ageGroup !== AGE_GROUPS.FLEXIBLE;
  return {
    allowed: true,
    targetPolicy,
    shouldLock,
  };
}

/**
 * Kiểm tra quyền thay đổi `canViewLocation` hoặc `emergencyOnlySharing` của chủ dữ liệu vị trí.
 */
export function evaluateOwnerLocationPrivacyChange({
  ownerMember,
  ownerUser = null,
  viewerUid = null,
  canViewLocation = undefined,
  emergencyOnlySharing = undefined,
  familyMembers = null,
  now = new Date(),
  timeZone = POLICY_TIMEZONE,
}) {
  const policy = evaluateMemberGuardianPolicy({
    member: ownerMember,
    user: ownerUser,
    familyMembers,
    now,
    timeZone,
  });

  if (canViewLocation === false && viewerUid) {
    if (policy.effectiveGuardianLocked && policy.guardianUid === viewerUid) {
      return {
        allowed: false,
        status: 403,
        code: 'GUARDIAN_LOCKED',
        message: 'Không thể tắt chia sẻ vị trí với Người giám hộ đang có hiệu lực.',
        policy,
      };
    }
  }

  if (emergencyOnlySharing === true && !policy.canUseEmergencyOnlySharing) {
    return {
      allowed: false,
      status: 403,
      code: 'EMERGENCY_ONLY_SHARING_NOT_ALLOWED',
      message: 'Chế độ chỉ chia sẻ vị trí khi phát SOS chỉ áp dụng cho thành viên có quyền riêng tư độc lập.',
      policy,
    };
  }

  // Nếu thành viên đã sang nhóm tuổi flexible (16-17) hoặc independent (>= 18)
  // mà bản ghi DB cũ vẫn còn cờ guardian_locked = true thì cần nhả cờ khóa cũ khi tắt chia sẻ.
  const shouldReleaseStaleLock = Boolean(
    ownerMember?.guardianLocked && !policy.effectiveGuardianLocked,
  );

  return {
    allowed: true,
    policy,
    shouldReleaseStaleLock,
  };
}

/**
 * Quyết định quyền xem tọa độ định vị thường ngày (`/api/locations`) của `viewerUid` đối với `subjectMember`.
 * Lưu ý: KHÔNG áp dụng để chặn `/api/sos-events` — tín hiệu SOS khẩn cấp luôn hoạt động độc lập.
 */
export function canViewerAccessRoutineLocation({
  viewerUid,
  subjectMember,
  subjectPolicy,
  isRoutineSharing = true,
  isGhost = false,
}) {
  const subjectUid = subjectMember?.uid ?? subjectMember?.user_uid;
  if (!viewerUid || viewerUid === subjectUid) return true;
  if (isGhost || subjectMember?.locationPaused) return false;

  if (subjectPolicy.emergencyOnlySharing && subjectPolicy.canUseEmergencyOnlySharing) {
    return false;
  }

  const viewerIsEnforcedGuardian = Boolean(
    subjectPolicy.effectiveGuardianLocked && subjectPolicy.guardianUid === viewerUid,
  );
  const canView = subjectMember?.canViewLocation !== false || viewerIsEnforcedGuardian;
  return Boolean(canView && (Boolean(isRoutineSharing) || viewerIsEnforcedGuardian));
}
