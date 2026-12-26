# BÁO CÁO KẾT QUẢ GIAI ĐOẠN 1/3 — XÂY DỰNG NỀN TẢNG PHÂN QUYỀN GIÁM HỘ THEO ĐỘ TUỔI (RBAC + ABAC)

- **Dự án:** `SOS-APP` (`sos_safe_family`)
- **Nhánh làm việc:** `design/family-pulse`
- **Phạm vi thực hiện:** Nền tảng dữ liệu ngày sinh (`DATE`), xác định nhóm tuổi phía server, Policy Service tập trung phía backend, tích hợp đồng bộ PostgreSQL & Memory repository, API quản lý ngày sinh/chính sách có kiểm soát, Flutter Model tương thích ngược và bộ kiểm thử 15 kịch bản bắt buộc.
- **Tuân thủ ràng buộc:** Không redesign UI, chưa bật cưỡng chế workflow UI yêu cầu tạm dừng của giai đoạn 2, không thay đổi E2EE / thuật toán SOS / thuật toán Watchdog, không đụng dữ liệu Thẻ y tế (`MedicalCard` Zero-Server-PHI), không sinh ngày sinh giả cho tài khoản hiện hữu (`demo_m1`, `demo_m2` giữ nguyên `NULL / unset`), không tự commit / push / reset Git.

---

## 1. Hiện trạng luồng phân quyền trước khi sửa

Qua rà soát mã nguồn thực tế, hệ thống đang vận hành 4 nghiệp vụ độc lập nhưng phần khóa giám hộ trước đó gắn cứng vào vai trò `child`:

1. **Chia sẻ vị trí cá nhân (`AppState.setMyLocationSharing` / `PUT /api/locations/me`):**
   - Điều khiển trạng thái phát vị trí thường ngày (`locations.is_sharing`) của thiết bị hiện tại.
   - Khi `isLocationLockedByGuardian == true`, client vẫn gửi gói tin có `keepPosForGuardian: true` để người giám hộ đang khóa vẫn đọc được vị trí cuối, trong khi các thành viên khác thấy `isSharing: false, encryptedPos: null`.
2. **Quyền xem vị trí theo từng thành viên (`AppState.toggleMemberSharing` / `PATCH /api/users/circle/:memberUid/privacy`):**
   - Điều khiển cờ `family_members.can_view_location`.
   - Bị chặn `403 GUARDIAN_LOCKED` khi `guardian_locked == true && guardian_uid == viewerUid`.
3. **Chế độ ẩn vị trí tạm thời (`AppState.setGhostMode` / `PUT /api/users/me/ghost`):**
   - Ghi `family_members.ghost_until` (kèm trigger PostgreSQL `fn_enforce_ghost_parent_only`), chỉ cho phép vai trò `head` / `parent` / `guardian` và cấm khi `guardian_locked = true`.
4. **Công tắc vùng an toàn (`family_safe_zones.is_active` / `/api/geofences/zones`):**
   - Chỉ điều khiển việc theo dõi và phát cảnh báo ra/vào vùng an toàn E2EE, không phải là công tắc cấp quyền đọc vị trí thường ngày.

**Các điểm hạn chế trước khi sửa:**
- Chưa có trường ngày sinh trên bảng `users`; chưa tách biệt **Vai trò gia đình** (`role`), **Quan hệ xưng hô** (`relation`) và **Chính sách giám hộ theo độ tuổi** (`supervised` / `flexible` / `independent` / `unknown`).
- `updateCoMemberSettings` (`PATCH /api/users/circle/:memberUid/relation`) từng cho phép ghi `guardian_uid = viewerUid` khi truyền `isGuardian: true`.
- Thành viên đã từ đủ 18 tuổi trở lên giữ vai trò `child` chưa có cơ chế kết thúc ràng buộc khóa giám hộ trẻ em hoặc bật chế độ chỉ chia sẻ vị trí khi phát SOS (`emergency_only_sharing`).
- Phía Flutter (`AppState._mergeFamilyRolesIntoMembers`) từng suy diễn `isGuardedByMember` cho mọi thành viên có `fm.isParent` khi `me.isChild && me.guardianLocked`.

---

## 2. Danh sách file thay đổi và tạo mới

### File tạo mới (4 file)
1. `backend/sql/migrations/003_age_guardian_policy.sql` — Migration SQL idempotent bổ sung cột ngày sinh, trạng thái xác nhận, `emergency_only_sharing`, `CHECK` constraints và trigger kiểm tra ngày sinh theo múi giờ Việt Nam.
2. `backend/src/services/familyGuardianPolicy.js` — Policy Service tập trung (RBAC + ABAC theo độ tuổi), xử lý toàn bộ tính tuổi, năm nhuận `29/02`, kiểm soát cập nhật/xác nhận ngày sinh và quyết định quyền giám hộ/chia sẻ vị trí.
3. `backend/test/age_guardian_policy.test.js` — Bộ 15 bài kiểm thử bắt buộc (`TEST 01` → `TEST 15`), bao gồm kiểm thử đối xứng trên cả PostgreSQL thật và Memory repository.
4. `test/age_guardian_policy_model_test.dart` — Unit test phía Flutter cho `AgeGroup`, `SupervisionMode`, `BirthDateVerificationStatus`, `MemberGuardianPolicy`, tương thích ngược payload cũ và `AppState`.

### File cập nhật trong phạm vi Giai đoạn 1 (11 file)
1. `backend/sql/schema.sql`
2. `backend/src/app.js`
3. `backend/src/routes/users.js`
4. `backend/src/routes/families.js`
5. `backend/src/repositories/familyPostgres.js`
6. `backend/src/repositories/postgresRepositories.js`
7. `backend/src/repositories/familyMemory.js`
8. `backend/src/repositories/memoryRepositories.js`
9. `lib/data/models/family.dart`
10. `lib/data/services/backend_api_client.dart`
11. `lib/core/app_state.dart`

---

## 3. Thiết kế dữ liệu, Migration và Bảo vệ ngày sinh

### Schema & Migration (`003_age_guardian_policy.sql` & `schema.sql`)
- **Bảng `users`:**
  - `birth_date DATE NULL` (chỉ lưu kiểu `DATE`, tuyệt đối không lưu tuổi cố định).
  - `birth_date_status VARCHAR(24) NOT NULL DEFAULT 'unset'` với `CHECK (birth_date_status IN ('unset', 'self_declared', 'guardian_confirmed'))`.
  - `birth_date_confirmed_by_uid VARCHAR(128) NULL REFERENCES users(uid) ON DELETE SET NULL`.
  - `birth_date_confirmed_at TIMESTAMPTZ NULL`.
  - `birth_date_updated_at TIMESTAMPTZ NULL`.
  - `birth_date_change_count INTEGER NOT NULL DEFAULT 0 CHECK (birth_date_change_count >= 0)`.
  - Constraint `users_birth_date_consistency_check`: đảm bảo `birth_date IS NULL <=> birth_date_status = 'unset'`, và khi có `birth_date` thì `birth_date >= DATE '1900-01-01'`.
  - Trigger `fn_validate_user_birth_date`: kiểm tra `NEW.birth_date <= (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')::date` để chặn ngày tương lai nhất quán theo giờ Việt Nam.
- **Bảng `family_members`:**
  - `emergency_only_sharing BOOLEAN NOT NULL DEFAULT FALSE` kèm constraint `CHECK (NOT guardian_locked OR emergency_only_sharing = FALSE)`.
  - Giữ nguyên toàn bộ constraint và trigger bảo mật hiện hữu (`NOT guardian_locked OR can_view_location = TRUE`, `ghost_until IS NULL OR guardian_locked = FALSE`, `fn_enforce_guardian_lock`, `fn_enforce_ghost_parent_only`).

### Cơ chế quản lý ngày sinh có kiểm soát & Tối thiểu hóa dữ liệu
- **Không dùng Thẻ y tế (`MedicalCard.dateOfBirth`):** Hoàn toàn tách biệt, không đọc/sao chép dữ liệu y tế cục bộ lên hồ sơ tài khoản.
- **Chống tự ý sửa ngày sinh liên tục để vượt chính sách (`PUT /api/users/me/birth-date`):**
  - Chỉ chính chủ tài khoản (`actorUid === targetUid`) mới được khai báo ngày sinh của mình (`self_declared`).
  - Khi ngày sinh đã ở trạng thái `guardian_confirmed` hoặc tài khoản đang có khóa giám hộ hiệu lực (`effectiveGuardianLocked = true`), chủ tài khoản bị chặn tự ý đổi ngày sinh (`403 BIRTH_DATE_CONFIRMED_LOCKED` / `403 BIRTH_DATE_GUARDIAN_LOCKED`).
  - Khi mới ở trạng thái `self_declared`, áp dụng thời gian chờ tối thiểu **90 ngày** giữa hai lần điều chỉnh và giới hạn tổng số lần tự điều chỉnh (`403 BIRTH_DATE_CHANGE_COOLDOWN` / `403 BIRTH_DATE_CHANGE_LIMIT_REACHED`).
- **Chống phụ huynh sửa ngày sinh của thành viên khác / người trưởng thành:**
  - Mọi lệnh `PUT/PATCH` ngày sinh lên tài khoản khác (`/api/users/:uid/birth-date`, `/api/families/:familyId/members/:uid/birth-date`) đều bị từ chối `403` (`ADULT_BIRTH_DATE_PROTECTED` nếu mục tiêu `>= 18` tuổi, `BIRTH_DATE_OWNER_ONLY` với các trường hợp còn lại).
  - Phụ huynh trong cùng gia đình chỉ có thể **xác nhận** đúng ngày sinh do thành viên `child` (`< 18` tuổi) đã tự khai qua `POST /api/families/:familyId/members/:uid/birth-date/confirm` (truyền lệch ngày bị chặn `403 BIRTH_DATE_MODIFICATION_FORBIDDEN`; mục tiêu `>= 18` tuổi bị chặn `403 ADULT_BIRTH_DATE_PROTECTED`).
- **Tối thiểu hóa dữ liệu (Data Minimization):**
  - Chỉ `GET /api/users/me` (chính chủ) mới trả `birthDate`.
  - Tất cả API thành viên gia đình (`/api/families/me`, `/api/families/:id`, `/api/families/:id/members/:uid/guardian-policy`, `/api/users/me/members`, `/api/users/:uid`, `/api/users/by-email`) **không trả `birthDate` hay số tuổi chính xác** của thành viên khác — chỉ trả `ageGroup` và `guardianPolicy`. Không ghi ngày sinh vào log hoặc thông báo lỗi.

---

## 4. Bảng quyền của 4 trạng thái chính sách tuổi (áp dụng cho `role = 'child'`)

| Quyền / Thuộc tính (`guardianPolicy`) | `supervised` (< 16 tuổi, đã xác nhận giám hộ & ngày sinh) | `flexible` (16 đến dưới 18 tuổi) | `independent` (từ đủ 18 tuổi) | `unknown` (chưa có ngày sinh hoặc chưa xác nhận giám hộ) |
| :--- | :---: | :---: | :---: | :---: |
| `ageGroup` | `supervised` | `flexible` | `independent` | `unknown` *(hoặc `supervised` nhưng `supervisionMode = unknown` khi chưa xác nhận giám hộ)* |
| `supervisionMode` | `supervised` | `flexible` | `independent` | `unknown` |
| `effectiveGuardianLocked` | `true` *(chỉ với đúng `guardianUid` đã xác nhận)* | `false` | `false` *(tự nhả mọi khóa cũ)* | Không tự tạo khóa mới *(chỉ giữ thỏa thuận cũ nếu đã bấm chấp nhận)* |
| `canManageOwnLocationSharing` | `false` | `true` | `true` | `true` *(trừ khi đang giữ thỏa thuận khóa cũ)* |
| `requiresGuardianApprovalForRoutinePause` | `true` | `false` | `false` | `false` *(trừ khi đang giữ thỏa thuận khóa cũ)* |
| `notifyGuardianOnRoutinePause` | `true` | `true` *(nếu có thỏa thuận)* | `false` | Theo thỏa thuận hiện hữu |
| `treatApprovedPauseAsSignalLoss` | `false` | `false` | `false` | `false` |
| `canPauseForPersonalSafety` | `true` | `true` | `true` | `true` |
| `canUseEmergencyOnlySharing` | `false` | `false` | `true` | `false` |
| `canSendSos` | **`true`** | **`true`** | **`true`** | **`true`** |

- **Tách biệt với `role = 'elder'` và `role = 'parent'`:**
  - `role = 'elder'` luôn giữ `supervisionMode = 'elder_support'`: bảo toàn nguyên vẹn workflow hỗ trợ tự nguyện và check-in buổi sáng của Ông/Bà ngay cả khi tuổi `>= 18`.
  - `role = 'parent'` luôn giữ `supervisionMode = 'independent'`.
  - Đổi `relation` (xưng hô) hoặc đổi `role` không bao giờ tự cấp `guardian_uid`, `guardian_locked` hay bật lại `can_view_location`.

---

## 5. Cách tính tuổi và chuyển nhóm tuổi

- **Múi giờ chuẩn phía server:** `Asia/Ho_Chi_Minh` (`UTC+7`), trích xuất chuỗi ngày dương lịch `YYYY-MM-DD` qua `Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Ho_Chi_Minh', ... })`.
- **Công thức tuổi tròn:**
  `age = todayYear - birthYear - ((todayMonth < birthMonth || (todayMonth === birthMonth && todayDay < birthDay)) ? 1 : 0)`.
- **Xử lý ngày nhuận `29/02`:**
  - Kiểm tra năm nhuận Gregorian chuẩn (`(y % 4 === 0 && y % 100 !== 0) || y % 400 === 0`), từ chối ngày không tồn tại như `2025-02-29`.
  - Vào năm không nhuận: ngày `28/02` (`todayDay = 28 < 29`) chưa qua sinh nhật; sang ngày `01/03` (`todayMonth = 3 > 2`) mới chính thức tăng thêm 1 tuổi tròn.
  - Vào năm nhuận: tăng tuổi đúng vào ngày `29/02`.
- **Chuyển đổi nhóm tuổi tự động từ server:**
  - Không lưu tuổi tĩnh hay trạng thái nhóm tuổi cứng trong DB; mọi truy vấn đều tính động từ `birth_date` và thời gian server.
  - Đúng `00:00` giờ Việt Nam ngày sinh nhật 16 tuổi: tự động chuyển `supervised` → `flexible`.
  - Đúng `00:00` giờ Việt Nam ngày sinh nhật 18 tuổi: tự động chuyển sang `independent`, chấm dứt hiệu lực `guardianLocked` bắt buộc, chặn phụ huynh gửi lại `guardian-request` (`403 INDEPENDENT_ADULT_PRIVACY`), giữ nguyên tư cách thành viên trong gia đình, giữ nguyên quan hệ xưng hô và không tự bật quyền chia sẻ vị trí mới ngoài ý muốn.

---

## 6. Phần đã áp dụng thật vs Phần chờ Giai đoạn 2/3

### Đã áp dụng thật ở Giai đoạn 1
- Migration `003_age_guardian_policy.sql` và cập nhật `schema.sql` trên PostgreSQL thật (đã chạy `npm run db:init` thành công, giữ nguyên toàn bộ dữ liệu hiện có).
- `familyGuardianPolicy.js` tập trung toàn bộ logic tuổi, kiểm soát ngày sinh và phân quyền vị trí thường ngày.
- Áp dụng nhất quán trên cả `PostgresRepositories` và `MemoryRepositories`.
- Các endpoint kiểm soát ngày sinh & đọc/cập nhật chính sách:
  - `PUT /api/users/me/birth-date`
  - `POST /api/families/:familyId/members/:uid/birth-date/confirm`
  - `GET /api/families/:familyId/members/:uid/guardian-policy`
  - `PATCH /api/families/:familyId/members/me/sharing-policy`
  - Bảo vệ chặn sửa chéo tại `PUT /api/users/:uid/birth-date` và `PUT|PATCH /api/families/:familyId/members/:uid/birth-date`.
- Bảo toàn tuyệt đối luồng SOS khẩn cấp cho mọi nhóm tuổi và không tự bật lại chia sẻ thường ngày sau khi kết thúc SOS.
- Bổ sung Flutter model (`AgeGroup`, `SupervisionMode`, `BirthDateVerificationStatus`, `MemberGuardianPolicy`) trong `lib/data/models/family.dart`, API client extensions và cập nhật `AppState.isLocationLockedByGuardian` đọc quyền do server quyết định (tương thích ngược khi thiếu field mới).

### Đang chờ Giai đoạn 2 & 3
- Giao diện người dùng (UI) khai báo ngày sinh lần đầu và màn hình phụ huynh xác nhận ngày sinh trong hồ sơ gia đình.
- Workflow UI yêu cầu & phê duyệt tạm dừng chia sẻ thông thường có thời hạn cho nhóm `< 16` (`supervised`).
- Luồng thông báo UI minh bạch tới phụ huynh khi nhóm `16–17` (`flexible`) chủ động tạm dừng và giao diện dừng chia sẻ vì lý do an toàn cá nhân.

---

## 7. Kết quả kiểm thử

### 7.1. Kết quả 15 bài kiểm thử bắt buộc (`backend/test/age_guardian_policy.test.js`)

| Mã test | Nội dung kiểm thử | Kết quả |
| :--- | :--- | :---: |
| **TEST 01** | Người dùng 15 tuổi, có giám hộ & ngày sinh đã xác nhận (`supervised`, khóa tắt chia sẻ với đúng người giám hộ, không cấp tràn cho phụ huynh khác, không lộ `birthDate`) | **PASS** |
| **TEST 02** | Người dùng vừa đủ 16 tuổi (`flexible`, tự tạm dừng chia sẻ không cần duyệt, Watchdog không báo mất tín hiệu bất thường) | **PASS** |
| **TEST 03** | Người dùng 17 tuổi (`flexible`, tự quản lý tạm dừng thường ngày, chặn `emergencyOnlySharing` chỉ dành cho `>= 18`) | **PASS** |
| **TEST 04** | Người dùng vừa đủ 18 tuổi (`independent`, kết thúc khóa giám hộ bắt buộc, chặn phụ huynh gửi lại `guardian-request` với `403 INDEPENDENT_ADULT_PRIVACY`) | **PASS** |
| **TEST 05** | Người dùng 25 tuổi vẫn giữ vai trò `child` nhưng có quyền riêng tư độc lập & bật `emergencyOnlySharing` ẩn tọa độ thường ngày | **PASS** |
| **TEST 06** | Tài khoản chưa có ngày sinh (`unknown`, không tự coi là trẻ em, không tự tạo quyền giám hộ) | **PASS** |
| **TEST 07** | Từ chối ngày sinh tương lai / không hợp lệ (`2025-02-29`, `2024-02-30`, ...) với `400` không lộ ngày sinh trong lỗi; tính đúng năm nhuận `29/02` ở cả `28/02`, `29/02` và `01/03` | **PASS** |
| **TEST 08** | Người dùng dưới 16 tuổi nhưng chưa có quan hệ giám hộ được xác nhận (`parent` không tự động đọc được vị trí khi con tắt chia sẻ) | **PASS** |
| **TEST 09** | Phụ huynh đổi `role` hoặc đổi `relation` (`isGuardian: true`) không tự cấp quyền theo dõi vị trí | **PASS** |
| **TEST 10** | Chặn sửa ngày sinh của thành viên khác (`403`), chặn phụ huynh sửa tuổi người trưởng thành (`403 ADULT_BIRTH_DATE_PROTECTED`), chặn tự sửa liên tục (`403 BIRTH_DATE_CHANGE_COOLDOWN`) và chặn sửa sau khi đã xác nhận (`403 BIRTH_DATE_CONFIRMED_LOCKED`) | **PASS** |
| **TEST 11** | Server tự động chuyển nhóm tuổi đúng tại ranh giới sinh nhật (`15 -> 16 -> 18`) không cần sửa hồ sơ, không xóa khỏi gia đình, không đổi xưng hô | **PASS** |
| **TEST 12** | Mọi nhóm tuổi đều phát được SOS kể cả khi tắt chia sẻ thường ngày; kết thúc SOS không tự bật lại chia sẻ thường ngày | **PASS** |
| **TEST 13** | Giữ nguyên chính sách hỗ trợ tự nguyện và check-in buổi sáng của người cao tuổi (`role = 'elder'`, 72 tuổi) | **PASS** |
| **TEST 14** | PostgreSQL thật và Memory repository cho kết quả chính sách, phân quyền và ẩn ngày sinh hoàn toàn nhất quán (`deepEqual` 1-1, tự dọn dữ liệu test cô lập) | **PASS** |
| **TEST 15** | Client cũ và dữ liệu cũ không có thông tin tuổi vẫn hoạt động an toàn, tương thích ngược | **PASS** |

### 7.2. Backend Regression Tests liên quan
Chạy lệnh:
```bash
node --test test/age_guardian_policy.test.js test/family.test.js test/family_guardian.test.js test/grandparent_role.test.js test/sos_security.test.js test/duress_dead_man.test.js test/api.test.js
```
- Kết quả: **`62/62` tests PASS (`0` fail)**.
- Kiểm tra DB thực tế sau khi chạy test: `demo_m1` và `demo_m2` giữ nguyên `birth_date = NULL`, `birth_date_status = 'unset'`.

### 7.3. Flutter Analyze & Model Tests liên quan
- `dart analyze lib/data/models/family.dart lib/data/services/backend_api_client.dart test/age_guardian_policy_model_test.dart`:
  - Kết quả: **`No issues found!` (`0` lỗi, `0` cảnh báo)**.
- `flutter test test/age_guardian_policy_model_test.dart test/family_test.dart`:
  - Kết quả: **`20/20` tests PASS (`0` fail)**.

---

## 8. Trạng thái Git (`git diff --check`, `git diff --stat`, `git status`)

### `git diff --check`
```text
(clean - 0 whitespace / conflict errors)
```

### `git diff --stat` *(bao gồm cả các thay đổi chưa commit có sẵn trên nhánh `design/family-pulse` được bảo toàn nguyên vẹn)*
```text
 backend/sql/schema.sql                             |   71 +-
 backend/src/app.js                                 |   41 +-
 backend/src/config/env.js                          |   23 +
 backend/src/repositories/familyMemory.js           |  375 +++-
 backend/src/repositories/familyPostgres.js         |  524 ++++-
 backend/src/repositories/memoryRepositories.js     |  130 +-
 backend/src/repositories/postgresRepositories.js   |  132 +-
 backend/src/routes/deadManSwitches.js              |   73 +-
 backend/src/routes/families.js                     |  199 +-
 backend/src/routes/sosEvents.js                    |   32 +-
 backend/src/routes/users.js                        |  122 +-
 backend/src/server.js                              |    2 +-
 backend/src/services/deadManWatchdogService.js     |   33 +-
 backend/src/services/familyWatchdogService.js      |    6 +-
 backend/test/duress_dead_man.test.js               |  110 +
 backend/test/family.test.js                        |   96 +
 backend/test/sos_drill.test.js                     |   52 +
 backend/test/trust_circle.test.js                  |  150 +-
 lib/core/app_state.dart                            | 1424 +++++++++---
 lib/data/models/disaster_session.dart              |  196 --
 lib/data/models/family.dart                        |  391 +++-
 lib/data/models/sos_event.dart                     |   70 +-
 lib/data/services/backend_api_client.dart          |   29 +
 lib/data/services/dead_man_switch_service.dart     | 1472 +++++++++++--
 lib/data/services/disaster_mode_service.dart       |  334 ---
 lib/data/services/protection_health_service.dart   |   21 +-
 lib/data/services/realtime_socket_service.dart     |   27 +
 lib/data/services/sos_service.dart                 |   90 +-
 lib/main.dart                                      |   36 +-
 .../screens/dead_man_switch_screen.dart            |  184 +-
 lib/presentation/screens/disaster_mode_screen.dart |  568 -----
 .../screens/family_management_screen.dart          | 2079 +++++++++++++-----
 lib/presentation/screens/family_tasks_screen.dart  | 2299 ++++++++++----------
 lib/presentation/screens/safety_map_screen.dart    |  112 +-
 lib/presentation/widgets/emergency_panel.dart      |   97 +-
 lib/presentation/widgets/safety_hub_sheet.dart     |   56 +-
 .../widgets/sos/sos_compact_banner.dart            |    4 +-
 .../widgets/sos/sos_design_tokens.dart             |   14 +-
 .../widgets/sos/sos_emergency_banner.dart          |  115 +-
 .../widgets/sos/sos_emergency_menu.dart            |   16 +-
 .../widgets/sos/sos_primary_actions.dart           |    5 +-
 .../widgets/sos/sos_receiver_panel.dart            |   32 +-
 .../widgets/sos/sos_responder_status.dart          |    8 +-
 .../widgets/sos/sos_sender_identity.dart           |   40 +-
 pubspec.lock                                       |    4 +-
 test/disaster_mode_test.dart                       |  282 ---
 test/emergency_panel_test.dart                     |  193 +-
 test/family_test.dart                              | 1084 +++++++--
 test/helper/fake_backend_client.dart               |  201 +-
 test/sos_drill_test.dart                           |  269 ++-
 test/trust_circle_test.dart                        |  303 ++-
 51 files changed, 9670 insertions(+), 4556 deletions(-)
```

### `git status -s`
```text
 M backend/sql/schema.sql
 M backend/src/app.js
 M backend/src/config/env.js
 M backend/src/repositories/familyMemory.js
 M backend/src/repositories/familyPostgres.js
 M backend/src/repositories/memoryRepositories.js
 M backend/src/repositories/postgresRepositories.js
 M backend/src/routes/deadManSwitches.js
 M backend/src/routes/families.js
 M backend/src/routes/sosEvents.js
 M backend/src/routes/users.js
 M backend/src/server.js
 M backend/src/services/deadManWatchdogService.js
 M backend/src/services/familyWatchdogService.js
 M backend/test/duress_dead_man.test.js
 M backend/test/family.test.js
 M backend/test/sos_drill.test.js
 M backend/test/trust_circle.test.js
 M lib/core/app_state.dart
 D lib/data/models/disaster_session.dart
 M lib/data/models/family.dart
 M lib/data/models/sos_event.dart
 M lib/data/services/backend_api_client.dart
 M lib/data/services/dead_man_switch_service.dart
 D lib/data/services/disaster_mode_service.dart
 M lib/data/services/protection_health_service.dart
 M lib/data/services/realtime_socket_service.dart
 M lib/data/services/sos_service.dart
 M lib/main.dart
 M lib/presentation/screens/dead_man_switch_screen.dart
 D lib/presentation/screens/disaster_mode_screen.dart
 M lib/presentation/screens/family_management_screen.dart
 M lib/presentation/screens/family_tasks_screen.dart
 M lib/presentation/screens/safety_map_screen.dart
 M lib/presentation/widgets/emergency_panel.dart
 M lib/presentation/widgets/safety_hub_sheet.dart
 M lib/presentation/widgets/sos/sos_compact_banner.dart
 M lib/presentation/widgets/sos/sos_design_tokens.dart
 M lib/presentation/widgets/sos/sos_emergency_banner.dart
 M lib/presentation/widgets/sos/sos_emergency_menu.dart
 M lib/presentation/widgets/sos/sos_primary_actions.dart
 M lib/presentation/widgets/sos/sos_receiver_panel.dart
 M lib/presentation/widgets/sos/sos_responder_status.dart
 M lib/presentation/widgets/sos/sos_sender_identity.dart
 M pubspec.lock
 D test/disaster_mode_test.dart
 M test/emergency_panel_test.dart
 M test/family_test.dart
 M test/helper/fake_backend_client.dart
 M test/sos_drill_test.dart
 M test/trust_circle_test.dart
?? backend/sql/migrations/003_age_guardian_policy.sql
?? backend/src/services/familyGuardianPolicy.js
?? backend/test/age_guardian_policy.test.js
?? docs/Bao_cao_Giai_doan_1_Phan_quyen_Giam_ho_Theo_Tuoi.md
?? lib/presentation/widgets/sos/sos_identity_resolver.dart
?? test/age_guardian_policy_model_test.dart
?? test/offline_map_cache_service_test.dart
?? test/safety_hub_disaster_removal_test.dart
?? test/sos_identity_and_checkin_test.dart
```

---

## 9. Những giới hạn chưa giải quyết (dành cho Giai đoạn 2 và 3)

1. **Mức độ xác thực tuổi:** Hệ thống phân biệt rõ `unset`, `self_declared` và `guardian_confirmed` kèm cơ chế khóa/cooldown chống lách luật, không tuyên bố xác minh giấy tờ pháp lý (CCCD/KYC) theo đúng giới hạn đề bài.
2. **Giao diện hoàn thiện hồ sơ ngày sinh:** Các tài khoản hiện hữu chưa khai ngày sinh đang được giữ an toàn ở nhóm `unknown` (không tự mở rộng quyền theo dõi mới) chờ UI khai báo & xác nhận ngày sinh ở Giai đoạn 2.
3. **Workflow yêu cầu tạm dừng có thời hạn & dừng chia sẻ vì an toàn cá nhân:** Cờ chính sách (`requiresGuardianApprovalForRoutinePause`, `notifyGuardianOnRoutinePause`, `canPauseForPersonalSafety`) đã sẵn sàng từ server và Flutter model, chờ triển khai bảng/luồng phê duyệt tạm dừng và giao diện thông báo ở Giai đoạn 2.
