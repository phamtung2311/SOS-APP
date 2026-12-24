# Tài Liệu Nghiên Cứu Mã Nguồn & Thiết Kế Mở Rộng SOS Safe Family

**Dự án:** SOS Safe Family (`vn.atbm.sos.sos_safe_family`)  
**Nhánh làm việc:** `feat/sos-safety-suite` (tách từ commit gốc `440bd12`)  
**Phạm vi tài liệu:** Hoàn thành giai đoạn **R1** — Kiểm toán mã nguồn hiện có, xác định các nền tảng hiện diện, khóa hợp đồng không hồi quy, thiết kế kỹ thuật chi tiết cho **R2**, **R3.1–R3.4**, **R4.1–R4.7**, danh sách giả định, danh sách việc chờ người dùng và kế hoạch kiểm thử / lệnh build chuẩn.

---

## 1. Phân Tích Mã Nguồn Hiện Có & Kiến Trúc Nền Tảng

### 1.1. Các nền tảng đang hiện diện trong dự án

Qua kiểm tra trực tiếp cây thư mục `/home/tung/Màn hình nền/ATBM/05 - Mã nguồn ứng dụng SOS`, dự án hiện gồm **3 tầng công nghệ** đang hoạt động và có thể biên dịch/kiểm thử trực tiếp:

1. **Ứng dụng Di động Flutter (`lib/`, `test/`, `assets/`, `pubspec.yaml`)**
   - **SDK & Môi trường:** Dart `^3.13.7`, Flutter `3.47.9` (kênh `stable`), linter `package:flutter_lints/flutter.yaml` (`analysis_options.yaml`).
   - **Quản lý trạng thái & điều hướng:** `AppState` (`ChangeNotifier` trong `lib/core/app_state.dart`) được cung cấp qua `AppScope` (`InheritedWidget` trong `lib/main.dart`), phối hợp với lớp dịch vụ trong `lib/data/services/` và mô hình trong `lib/data/models/`.
   - **Giao diện chính (`lib/main.dart`):** 4 tab điều hướng (Trò chuyện `ChatListScreen`, Gia đình `FamilyManagementScreen`, Bản đồ `SafetyMapScreen`, Hồ sơ `ProfileScreen`) và nút kích hoạt khẩn cấp trung tâm `RadarSosFab`.
   - **Thư viện chủ chốt hiện có (`pubspec.yaml`):** `cryptography: ^2.9.0`, `cryptography_flutter: ^2.3.4`, `flutter_secure_storage: ^11.2.0`, `geolocator: ^14.1.2`, `flutter_map: ^8.3.2`, `latlong2: ^0.10.1`, `local_auth: ^3.0.2`, `flutter_foreground_task: ^11.0.3`, `flutter_local_notifications: ^18.0.1`, `shared_preferences: ^2.5.6`, `flutter_ringtone_player: ^4.0.0+4`, `flutter_webrtc: ^1.6.3`, `url_launcher: ^6.3.0`, `http: ^1.2.0`, `socket_io_client: ^3.1.2`, `firebase_core`, `firebase_auth`, `firebase_messaging`, `qr_flutter: ^4.1.0`.
   - **Lưu ý phụ thuộc:** `path_provider` **không có** trong `pubspec.yaml`; mọi lưu trữ tệp bền vững trên Android (như bộ nhớ đệm tile bản đồ ngoại tuyến) cần đi qua cầu nối `MethodChannel` tới `context.filesDir` của Android hoặc SQLite nội bộ (`EncryptedLocalDatabaseHelper.kt`).

2. **Tầng Android Native (`android/`)**
   - **Cấu hình Gradle (`android/app/build.gradle.kts`):** `compileSdk = 36`, `JavaVersion.VERSION_17`, `JvmTarget.JVM_17`, `coreLibraryDesugaringEnabled = true`, `applicationId = "vn.atbm.sos.sos_safe_family"`, bật R8/ProGuard ở bản `release`. Toolchain hiện tại dùng Gradle `9.3.1`, AGP `9.1.0`, Kotlin Gradle Plugin `2.4.0`.
   - **Activity & các kênh Native (`android/app/src/main/kotlin/vn/atbm/sos/sos_safe_family/MainActivity.kt` kế thừa `FlutterFragmentActivity`):**
     - `vn.atbm.sos/security`: `setFlagSecure`, `checkDeviceIntegrity` (RASP kiểm tra root/Magisk, Frida, debugger, giả lập, toàn vẹn APK), `getDeviceInfo`, `getBatteryLevel`, `ensureSigningKeyPair`, `signEvidenceHash`, `deleteSigningKeyPair` (ECDSA P-256 trong `AndroidKeyStore`).
     - `vn.atbm.sos/audio`: `startDialTone`, `stopDialTone`, `startSosRecording`, `stopSosRecording`, `playSosAudio`, `stopSosAudio`.
     - `vn.atbm.sos/local_db`: giao tiếp `EncryptedLocalDatabaseHelper.kt` (SQLite lưu các bản ghi đã mã hóa AES-256-GCM từ phía Dart).
   - **Dịch vụ nền (`android/app/src/main/AndroidManifest.xml`):** đã khai báo `com.pravera.flutter_foreground_task.service.ForegroundService` với `android:foregroundServiceType="location"`.

3. **Backend Node.js ESM + PostgreSQL Schema V2 (`backend/`)**
   - **Runtime & Thư viện (`backend/package.json`):** Node `v22.23.4` (`"type": "module"`), Express `^4.21.2`, Socket.IO `^4.8.1`, `pg ^8.13.1`, `firebase-admin ^13.0.2`, `helmet ^8.0.0`, `cors ^2.8.5`, `express-rate-limit ^7.5.0`.
   - **Kiến trúc Repository kép:** `postgresRepositories.js` + `familyPostgres.js` cho môi trường production/PostgreSQL và `memoryRepositories.js` + `familyMemory.js` cho kiểm thử tự động tốc độ cao (kèm unit test truy vấn tham số hóa SQL).
   - **Schema V2 (`backend/sql/schema.sql`, khởi tạo qua `backend/scripts/initDb.js`):** 26 bảng chuẩn hóa 3NF xoay quanh `families`, ràng buộc khóa ngoại kép `(family_id, user_uid)`, sổ cái bằng chứng WORM chỉ-nối-thêm `sos_evidence_ledger`, các trigger (`trg_families_bootstrap`, `trg_sos_evidence_immutable`, `trg_family_members_guardian_lock`, `trg_family_members_ghost_parent_only`, `trg_family_tasks_parent_rbac`, `trg_safe_zones_guardian_rbac`) và 4 view giám sát (`v_monitored_signal_anomalies`, `v_due_task_reminders`, `v_family_dashboard_summary`, `v_soc_sos_metadata`).

### 1.2. Chiến lược xử lý các nền tảng chưa hiện diện (`ios/`, `wear/`, desktop/web)

- Dự án **không có** thư mục `ios/`, `web/`, `macos/`, `windows/`, `linux/` và **không có** module Gradle `wear/` tách biệt.
- **Nguyên tắc xử lý:**
  1. **Không tạo dự án `ios/` hoặc APK `wear/` giả chưa kiểm chứng được:** Vì môi trường Linux không có Xcode/macOS SDK để build/test iOS và chưa cấu hình target Wear OS độc lập, việc sinh mã `ios/` chưa biên dịch sẽ vi phạm cam kết không chấp nhận stub/mã chết.
  2. **Trừu tượng hóa năng lực nền tảng tại tầng Dart:** Tạo các lớp giao diện/năng lực nền tảng rõ ràng (`PlatformSmsCapability`, `PlatformMedicalLockCapability`, `ExternalTriggerBridge`) để Android triển khai đầy đủ native, đồng thời phản ánh trung thực giới hạn hệ điều hành iOS (iOS không cho gửi `SEND_SMS` ngầm, dùng `MFMessageComposeViewController` / `sms:`; thẻ y tế màn hình khóa iOS thuộc hệ thống HealthKit Medical ID) làm hợp đồng sẵn sàng cho pha mở rộng iOS sau này.
  3. **Hỗ trợ đồng hồ thông minh & nút Bluetooth ngay trên Android + Flutter:** Nhu cầu R3.1 cho đồng hồ thông minh và nút gắn móc khóa được hiện thực hóa thực chất bằng `SosWearableBridge` (kênh hành động `/sos/trigger` + thông báo phản chiếu lên đồng hồ `NotificationCompat.WearableExtender` kèm nút kích hoạt SOS từ cổ tay) và `SosBluetoothTriggerService` (bắt phím chụp ảnh/media HID qua `MediaSession` + kết nối BLE GATT keyfob).

### 1.3. Kiểm toán các thành phần sẵn có liên quan trực tiếp tới R2, R3, R4

1. **Dead Man's Switch (`dead_man_switches`, `deadManSwitches.js`, `deadManWatchdogService.js`, `DeadManSwitchService`, `DeadManSwitchScreen`):**
   - *Đã có:* Bảng `dead_man_switches`, API `POST /api/dead-man-switches`, `PATCH /:id/heartbeat`, `POST /:id/extend`, `POST /:id/checkin`, `POST /:id/cancel`, `POST /:id/duress-fake-cancel`, `deadManWatchdogService` quét định kỳ 15s, và `DeadManSwitchService` phía Flutter lưu cache `SharedPreferences`.
   - *Lỗ hổng kỹ thuật cần vá ở R2:*
     - **Không nguyên tử (non-atomic) khi kích hoạt:** `deadManWatchdogService.triggerTimer` hiện gọi tách rời `claimAndTrigger()` (đổi `status = 'triggered'` với `triggered_sos_id = NULL`), sau đó mới gọi `sosEvents.create()` rồi `linkTriggeredSos()`. Nếu tiến trình crash ở giữa hai bước, timer mang trạng thái `'triggered'` nhưng không có SOS nào được tạo, và các lần quét sau bỏ qua vì `status <> 'armed'`.
     - **Độ trễ khi server khởi động lại:** `backend/src/server.js` gọi `startWatchdog({ intervalMs: 15000 })` chỉ dùng `setInterval`, không quét ngay lúc boot. Nếu server sập đúng lúc timer quá hạn rồi bật lại, phải chờ tối đa 15s mới phát SOS.
     - **Thiếu chỉ mục duy nhất ở tầng DB cho 1 timer `armed`/người dùng:** `dead_man_switches` chưa có partial unique index `UNIQUE (user_id) WHERE status = 'armed'`.
     - **Khoảng trống vòng đời client:** `AppState` chưa gọi `syncActiveTimer()` khi khởi động/đăng nhập lại, chưa gửi `sendEncryptedHeartbeat(lat, lng)` theo chu kỳ khi `isArmed`, và chưa cài cơ chế chống phát trùng ở `onLocalExpiryFallback` (chống đồng hồ máy chạy nhanh hơn server hoặc tạo bản ghi `sos_events` thứ hai song song với Watchdog).

2. **Nhật ký xem vị trí (`location_access_logs` trong `backend/sql/schema.sql`):**
   - *Đã có:* Bảng `location_access_logs (log_id, family_id, viewer_uid, subject_uid, access_type, created_at)` với `CHECK (access_type IN ('map_view', 'sos_view', 'journey_view', 'safe_zone_check'))`, `CHECK (viewer_uid <> subject_uid)`, khóa ngoại kép vào `family_members`, và 2 chỉ mục `idx_loc_access_subject_time`, `idx_loc_access_family_time`.
   - *Còn thiếu (làm ở R4.7):* Chưa có hàm repository ghi/truy vấn, chưa gắn ghi nhật ký khi `GET /api/locations/:uid` / `GET /api/sos-events/:sosId`, chưa có endpoint `POST /api/locations/:uid/access-log` và `GET /api/locations/me/access-logs`, chưa có UI hiển thị lịch sử minh bạch.

3. **Vai trò Ông bà (`elder`):**
   - *Đã có:* `schema.sql` đã liệt kê `'elder'` trong `family_members.family_role`, `family_invitations.assigned_role` và view `v_monitored_signal_anomalies`.
   - *Đang bị triệt tiêu ở tầng logic:* `FamilyRole.normalize` (`lib/data/models/family.dart`) đang gộp `'elder'` thành `'parent'`, còn `apiRoleFromDb` (`backend/src/repositories/familyShared.js`) lại gộp mọi role không phải `head/parent/guardian` thành `'child'`. Cần tách chuẩn `'elder'` xuyên suốt cả 4 lớp (DB → Repository → API Route → Flutter UI) ở R4.4.

---

## 2. Hợp Đồng Bảo Toàn Không Hồi Quy & Ràng Buộc An Toàn

### 2.1. Mốc nền đo được trước khi chỉnh sửa (`BASELINE.md`)
- **Backend (`cd backend && npm test`):** `75 passed, 0 failed, 0 skipped`.
- **Phân tích tĩnh Dart (`dart analyze lib test`):** `0 errors`, 17 cảnh báo/info có sẵn. *(Lưu ý: `flutter analyze` gặp lỗi upstream Dart SDK LSP JSON parsing khi đường dẫn thư mục chứa dấu tiếng Việt `05 - Mã nguồn ứng dụng SOS`, nên dùng `dart analyze lib test`).*
- **Flutter Test (`flutter test`):** `548 passed, 15 skipped` (live-Firebase `kFirebaseLive`), `4` lỗi có sẵn trước đây (`r1_fixes_test.dart:529`, `r2_fixes_test.dart:351`, `r2_fixes_test.dart:870`, `widget_test.dart` timeout).
- **Android Native Compile (`JAVA_HOME=/home/tung/.jdks/jdk-21.0.12.1+1 ./gradlew :app:compileDebugJavaWithJavac`):** `BUILD SUCCESSFUL`.
- **Cam kết hồi quy:** Không làm phát sinh bất kỳ lỗi compile, lỗi analyzer, hay ca kiểm thử thất bại mới nào trên toàn bộ suite hiện có.

### 2.2. Các hợp đồng bảo toàn chức năng & bảo mật lõi

1. **Hợp đồng SOS Core & WORM Evidence:**
   - Giữ nguyên cấu trúc E2EE Zero-Knowledge (`encryptedEvent`, `encryptedLocation`, `recipientKeys` bọc bằng X25519 + AES-256-GCM; server không bao giờ nhận tọa độ rõ).
   - Bảo toàn chống tấn công phát lại (`ReplayGuard` ở client + `idx_sos_sender_nonce_unique` trả `409 DUPLICATE_SOS_NONCE` ở DB).
   - Bảo toàn chuỗi bằng chứng bất biến `sos_evidence_ledger` (ECDSA P-256 chuẩn IEEE P1363, `seq`, `prevHash`, `entryHash`).
   - Giữ nguyên các `triggerSource` hiện có (`manual`, `duress_pin`, `dead_man_switch`, `shake`, `power_button`); mọi nguồn mới chỉ được phép bổ sung (additive).
   - Giữ nguyên ràng buộc `409 FAMILY_REQUIRED` khi người dùng chưa thuộc gia đình nào.

2. **Hợp đồng Duress PIN (Mã cưỡng bức):**
   - `BiometricService.verifyPinWithDuress` so sánh hằng thời gian (constant-time); Duress PIN bắt buộc khác Primary PIN.
   - Khi kích hoạt `duress_pin` (qua màn hình khóa hoặc `POST /api/dead-man-switches/:id/duress-fake-cancel`), UI giữ nguyên trạng thái ngụy trang (không toast/snackbar/rung/banner), API trả HTTP `200 { ok: true, status: 'cancelled' }`, đồng thời ngầm tạo `sos_events` (`triggerSource: 'duress_pin'`), ghi âm ẩn 15s và ghi telemetry `DURESS_SOS` mức `CRITICAL`. Chỉ Primary PIN mới giải phóng được chế độ cưỡng bức.

3. **Hợp đồng E2EE & Zero-Server-PHI:**
   - Bảo toàn thuật toán `nonce[12] || mac[16] || ciphertext` và bộ lọc `rejectPlaintextGuard` (`400 ZERO_KNOWLEDGE_VIOLATION`) trên các tuyến DMS, Chat, SOS, Security Events, và mở rộng sang Pickup Ping / Disaster Mode.
   - Dữ liệu sức khỏe/y tế cá nhân (R4.2) tuân thủ tuyệt đối **Zero-Server-PHI**: không lưu trên PostgreSQL hay truyền qua API backend.

4. **Hợp đồng RBAC Gia đình V2:**
   - `/api/admin/*` yêu cầu `requireRole('admin')`.
   - Mọi tuyến vị trí, vùng an toàn, chat, cuộc gọi, việc nhà, cảnh báo, hành trình, SOS phải kiểm tra thành viên gia đình đang `active`.
   - Bảo toàn bất biến bảo vệ trẻ em: `CHILD_CANNOT_LEAVE` (`403`), `GUARDIAN_LOCKED` (`403`), `GHOST_FORBIDDEN` (`403` ngoài phụ huynh).
   - Các endpoint bạn bè V1 cũ (`/api/pairing-codes`, `/api/invitations`, `/api/buzzes`, `/api/community-risks`) tiếp tục trả `410 REMOVED_FAMILY_MODEL`.

5. **Ràng buộc quy trình & an toàn kiểm thử:**
   - Phát triển liên tục trên nhánh `feat/sos-safety-suite`, mỗi tính năng một commit riêng theo thứ tự `R1 → R2 → R3.1..R3.4 → R4.1..R4.7`.
   - **Tuyệt đối không** `git push`, không deploy, không sửa/xóa dữ liệu thật.
   - **Tuyệt đối không** gửi SMS thật, gọi điện thật (`112`, `113`, `114`, `115`, số cá nhân), hoặc đẩy push notification tới thiết bị người dùng thật trong bất kỳ kiểm thử tự động nào.

---

## 3. Thiết Kế Chi Tiết Cho Các Hạng Mục R2, R3 và R4

### 3.1. R2 — Hoàn Thiện Dead Man's Switch Lưu Bền Trên Server

1. **Bổ sung Schema & Migration (`backend/sql/schema.sql` & `backend/sql/migrations/002_safety_suite.sql`):**
   - Bổ sung vào bảng `dead_man_switches`:
     - `last_heartbeat_at TIMESTAMPTZ NULL` (ghi nhận thời điểm heartbeat cuối cùng).
     - `trust_circle_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb` (phục vụ lưu trước khóa bọc cho Vòng tin cậy R4.5 khi máy bị đập).
   - Tạo 2 chỉ mục mới:
     - `CREATE UNIQUE INDEX IF NOT EXISTS idx_dms_one_armed_per_user ON dead_man_switches (user_id) WHERE status = 'armed';` (đảm bảo mỗi người dùng tối đa 1 timer `armed`).
     - `CREATE INDEX IF NOT EXISTS idx_dms_orphaned_triggered ON dead_man_switches (updated_at) WHERE status = 'triggered' AND triggered_sos_id IS NULL;` (phục vụ tự hồi phục nếu từng có bản ghi mồ côi).

2. **Giao dịch nguyên tử & Watchdog khởi động tức thì (`deadManWatchdogService.js`, `postgresRepositories.js`, `memoryRepositories.js`, `server.js`):**
   - Hợp nhất `claimAndTrigger` + `sosEvents.create` + `linkTriggeredSos` thành hàm giao dịch nguyên tử `repos.deadManSwitches.triggerAtomic({ timerId, sosInput })`:
     - Ở PostgreSQL, chạy bên trong `db.withTransaction(...)`: khóa hàng `SELECT ... FROM dead_man_switches WHERE id = $1 AND status = 'armed' FOR UPDATE`, cập nhật `status = 'triggered'`, chèn `sos_events` với `nonce = 'dms_trigger_' + timer.id` (bị chặn trùng lặp ở tầng DB bởi `idx_sos_sender_nonce_unique`), gán `triggered_sos_id`, rồi `COMMIT`. Nếu lỗi giữa chừng, toàn bộ `ROLLBACK` để giữ `status = 'armed'` cho lần quét kế tiếp thử lại.
     - Hỗ trợ cả `triggerSource = 'dead_man_switch'` lẫn `'duress_pin'` (khi `POST /api/dead-man-switches/:id/duress-fake-cancel` truyền `overrideEncryptedLocation`, `overrideEncryptedEvent`, `overrideRecipientKeys`).
   - Trong `processExpiredTimers({ now, limit })`: quét cả timer `armed` quá hạn `expires_at <= now` lẫn khôi phục idempotent mọi timer `triggered` nhưng `triggered_sos_id IS NULL`.
   - `startWatchdog({ intervalMs = 15000, runImmediately = true })`: thực thi **ngay lập tức** một lượt `processExpiredTimers()` khi server vừa boot (trả về `readyPromise` để kiểm thử tự động đồng bộ chính xác), sau đó mới duy trì `setInterval`.
   - `updateHeartbeat`: chỉ cập nhật `last_heartbeat_at` và ciphertext mới nhất (`encrypted_location`, `encrypted_note`, `recipient_keys_json`, `trust_circle_keys_json`), **không** làm mới `expires_at`.

3. **Đồng bộ Client & Chống phát trùng (`lib/core/app_state.dart`, `lib/data/services/dead_man_switch_service.dart`):**
   - `AppState` gọi `deadManSwitchService.syncActiveTimer()` khi khởi tạo phiên đăng nhập và khi Socket.IO kết nối lại.
   - Khi `isArmed`, vị trí GPS mới (tối đa mỗi 60 giây hoặc khi di chuyển ≥ 50m) tự động gọi `sendEncryptedHeartbeat(lat, lng)` để server luôn giữ tọa độ mã hóa mới nhất trước khi máy hết pin hoặc bị đập.
   - **Quy tắc bất biến cho `onLocalExpiryFallback`:**
     - **Tuyệt đối không** gọi `POST /api/sos-events` bằng `sosId`/`nonce` ngẫu nhiên hoặc đưa vào hàng đợi offline API queue, tránh tạo ra 2 sự kiện SOS khi server Watchdog cũng kích hoạt.
     - **Khi thiết bị còn mạng:** chỉ gọi `syncActiveTimer()` + làm mới danh sách SOS; nếu đồng hồ máy chạy nhanh hơn server (server vẫn trả `armed` với `expiresAt > serverNow`), tự động đặt lại lịch đồng bộ theo phần chênh lệch còn lại.
     - **Khi thiết bị mất mạng hoàn toàn:** chỉ gọi nhánh SMS ngoại tuyến opt-in của R3.2 (`offlineSmsService.sendOfflineSos(sosId: 'dms_offline_${timer.id}', ...)` nếu người dùng đã bật), tuyệt đối không phát sinh yêu cầu API trùng lặp.

---

### 3.2. R3.1 — SOS Không Cần Mở App (Widget, Quick Settings Tile, Smartwatch & Bluetooth Keyfob)

1. **Quyền & Thành phần Android (`AndroidManifest.xml`, tương thích API 34–36):**
   - Bổ sung `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT`, `USE_FULL_SCREEN_INTENT`, `WAKE_LOCK`, cùng `<uses-feature android:name="android.hardware.bluetooth_le" android:required="false" />`.
   - Đăng ký `SosTileService` (`BIND_QUICK_SETTINGS_TILE`), `SosAppWidgetProvider` (`APPWIDGET_UPDATE`), `SosQuickTriggerActivity` (`showWhenLocked="true"`, `turnScreenOn="true"`, `excludeFromRecents="true"`), và `SosBluetoothTriggerService`.

2. **Tuân thủ giới hạn Background Activity Launch (BAL) trên Android 10–16:**
   - Kích hoạt từ giao diện hệ thống (Widget PendingIntent, Quick Settings Tile dùng `startActivityAndCollapse(PendingIntent)` trên API 34+ để không ném `UnsupportedOperationException`) mở trực tiếp `SosQuickTriggerActivity` (hiển thị ngay cả trên màn hình khóa).
   - Kích hoạt từ dịch vụ nền (Bluetooth Keyfob hoặc Smartwatch broadcast) **không** gọi `startActivity()` trần từ nền (bị Android 10–16 chặn); thay vào đó: (a) rung cảnh báo 3 nhịp + đẩy thông báo ưu tiên cao kèm `setFullScreenIntent(pendingIntent, true)` (`USE_FULL_SCREEN_INTENT`), đồng thời (b) phát sự kiện tức thì qua `EventChannel("vn.atbm.sos/trigger_events")` tới `ExternalSosTriggerService` nếu engine đang chạy, hoặc ghi vào `SharedPreferences` (`sos_pending_triggers`) để xử lý ngay khi mở engine.

3. **4 Bề mặt kích hoạt cụ thể:**
   - **Home/Lock-screen Widget (`SosAppWidgetProvider.kt`):** cấu hình `android:widgetCategory="home_screen|keyguard"`. Do AOSP Android 5+ bỏ widget màn hình khóa trên launcher gốc (chỉ một số OEM còn hỗ trợ), khả năng kích hoạt từ màn hình khóa được bảo đảm 100% nhờ **Quick Settings Tile** + thông báo `fullScreenIntent`.
   - **Ô Cài đặt nhanh (`SosTileService.kt`):** nhãn `"SOS Khẩn cấp"`, chạm 1 lần gọi `startActivityAndCollapse(pendingIntent)` mở thẳng màn hình đếm ngược/kích hoạt SOS.
   - **Nút Bluetooth gắn móc khóa (`SosBluetoothTriggerService.kt`):** hỗ trợ 2 chế độ:
     - *Chế độ HID / Camera Shutter / Media Keyfob:* dùng `android.media.session.MediaSession` gốc của Android (không cần thư viện ngoài) + bắt sự kiện bấm nhanh 3 lần trong 1500ms (`KEYCODE_VOLUME_UP`, `KEYCODE_CAMERA`, `KEYCODE_MEDIA_PLAY_PAUSE`, `KEYCODE_HEADSETHOOK`) → `triggerSource = 'bluetooth_button'`.
     - *Chế độ BLE GATT Keyfob:* quét/kết nối thiết bị BLE người dùng đã ghép nối (lắng nghe characteristic notify chuẩn nút bấm hoặc UUID tùy chọn, có kiểm tra quyền `BLUETOOTH_SCAN`/`BLUETOOTH_CONNECT`).
   - **Đồng hồ thông minh (`SosWearableBridge.kt`):** đăng ký action `vn.atbm.sos.ACTION_WEARABLE_SOS` (+ hook reflection tùy chọn nếu có `WearableListenerService` đường dẫn `/sos/trigger`), đồng thời phát thông báo đồng bộ cổ tay `NotificationCompat.WearableExtender` kèm nút `"PHÁT SOS KHẨN CẤP"` để mọi đồng hồ Wear OS / smartwatch ghép đôi đều kích hoạt được SOS từ cổ tay → `triggerSource = 'wearable'`.

4. **Mở rộng Backend (`sosEvents.js`, `schema.sql`, `002_safety_suite.sql`):**
   - Mở rộng `VALID_TRIGGER_SOURCES` và ràng buộc `sos_events.trigger_source` `CHECK` để chấp nhận thêm: `'widget'`, `'quick_tile'`, `'wearable'`, `'bluetooth_button'`, `'fall_detection'`, `'crash_detection'`.

---

### 3.3. R3.2 — SOS Khi Mất Mạng Chuyển Sang SMS Dự Phòng (Mặc Định Tắt)

1. **Hợp đồng Mặc định Tắt & Đồng thuận rõ ràng (Fail-Closed):**
   - `OfflineSmsService.isEnabled` khởi tạo **đồng bộ là `false`** ngay khi tạo đối tượng, chỉ bật sau khi người dùng đọc **Công bố nổi bật (Prominent Disclosure)**, xác nhận đồng ý (`userOptInConfirmedAt`) và gạt công tắc bật trong `OfflineSmsSettingsScreen`.
   - Danh bạ SMS dự phòng (`name`, `phone`) lưu mã hóa cục bộ trong `SecureStorageService` (không tự ý điền số lạ).
   - **Bất biến:** Khi `isEnabled == false`, mọi lời gọi `sendOfflineSos(...)` lập tức trả về `SmsDispatchResult.disabled()` và **không bao giờ** đụng tới kênh native hay intent SMS.

2. **Định dạng bản tin SMS (chuẩn GSM-7 không dấu, ≤ 160 ký tự):**
   - `"[SOS KHAN CAP] <TenASCII> can giup! Vi tri: <lat>,<lng> maps.google.com/?q=<lat>,<lng> Luc:<HH:mm> Pin:<pct>%"` (nếu không có GPS: `"Vi tri: khong ro vi tri"`).

3. **Xử lý giới hạn hệ điều hành & Chính sách Google Play:**
   - **Android (`OfflineSmsHandler.kt` qua `MethodChannel("vn.atbm.sos/sms")`):**
     - Khai báo `<uses-permission android:name="android.permission.SEND_SMS" />` và `<uses-feature android:name="android.hardware.telephony" android:required="false" />`.
     - Chế độ gửi thẳng nền (`SmsManager.sendTextMessage`) chỉ hoạt động khi đã có opt-in + quyền runtime `SEND_SMS`. Nếu thiếu quyền hoặc chọn chế độ an toàn không dùng quyền nhạy cảm Play Store, tự động hạ về `Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:..."))` điền sẵn `sms_body` để người dùng bấm gửi.
   - **iOS (qua `PlatformSmsCapability`):** đánh dấu `canSendSilently: false`, `requiresUserComposer: true` vì iOS cấm ứng dụng bên thứ ba gửi SMS ngầm.
   - **Chống gửi trùng & an toàn kiểm thử:** `OfflineSmsService` theo dõi `_dispatchedSosIds` để mỗi `sosId` chỉ gửi SMS tối đa 1 lần; mọi test inject `FakeSmsTransport` (tuyệt đối không gửi SMS qua nhà mạng).

---

### 3.4. R3.3 — Kiểm Tra "Sức Khỏe Bảo Vệ" (GPS, Quyền, Chặn Chạy Nền Xiaomi/Oppo/Vivo)

1. **Bộ thu thập tín hiệu thiết bị (`ProtectionHealthService` + `ProtectionHealthHandler.kt` trên `vn.atbm.sos/health`):**
   - Kiểm tra 6 tiêu chí: `gpsEnabled`, `locationPermission`, `backgroundLocationGranted` (`always`), `notificationsEnabled` (`NotificationManagerCompat.areNotificationsEnabled()`), `batteryOptimizationExempt` (`PowerManager.isIgnoringBatteryOptimizations`), `backgroundServiceRunning`.
   - Nhận diện hãng máy (`xiaomi`, `redmi`, `poco`, `oppo`, `realme`, `vivo`, `huawei`, `honor`, `samsung`, `oneplus`) và cung cấp hướng dẫn + deep-link mở đúng màn hình hệ thống (`ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`, MIUI `AutoStartManagementActivity`, ColorOS `StartupAppListActivity`, Vivo `BgStartUpManagerActivity`, fallback về `ACTION_APPLICATION_DETAILS_SETTINGS`).
   - Phân loại trạng thái: `'critical'` (tắt GPS hoặc bị thu hồi quyền vị trí), `'degraded'` (thiếu quyền nền/thông báo, bị tối ưu hóa pin, hoặc foreground service bị kill khi đang bật chia sẻ), `'healthy'`.

2. **Schema, Cảnh báo gia đình & API (`schema.sql`, `002_safety_suite.sql`, `protectionHealth.js`, `familyShared.js`, `families.js`):**
   - Bổ sung vào `user_devices`: `protection_health_status`, `protection_health_json`, `protection_health_checked_at`.
   - Bổ sung `'protection_health_degraded'` (`HIGH`, chỉ gửi phụ huynh qua `PARENT_ONLY_ALERT_TYPES`) và `'protection_health_recovered'` (`INFO`) vào `family_alerts.alert_type` `CHECK`, `familyShared.js` và `FamilyAlert.typeLabel` (`lib/data/models/family.dart`).
   - API `PUT /api/users/me/protection-health` (cập nhật trạng thái, tự động phát `family_alerts` chống spam theo `dedupe_key` 30 phút khi suy giảm và tự giải quyết khi hồi phục) và `GET /api/families/:familyId/protection-health` (xem bảng sức khỏe bảo vệ của cả nhà trong `ProtectionHealthScreen`).

---

### 3.5. R3.4 — Phát Hiện Ngã & Va Chạm Xe Máy (Ngưỡng, Bộ Lọc Rơi Điện Thoại & Mục Tiêu Benchmark)

1. **Luồng cảm biến (`SensorStreamHandler.kt` qua `EventChannel("vn.atbm.sos/sensors")` → `FallCrashDetector` thuần Dart):**
   - Đọc `TYPE_ACCELEROMETER` và `TYPE_GYROSCOPE` ở tần số `50 Hz` (`20 ms`) bên trong Foreground Service; kết hợp vận tốc GPS (nếu có).
   - Ký hiệu chuẩn hóa: $g = 9.80665\text{ m/s}^2$, gia tốc tổng $a_{mag} = \frac{\sqrt{a_x^2 + a_y^2 + a_z^2}}{g}$, vận tốc góc tổng $\omega_{mag} = \sqrt{g_x^2 + g_y^2 + g_z^2}$.

2. **Bảng ngưỡng phát hiện công bố chính thức:**

| Tham số / Luật | Ngưỡng áp dụng | Vai trò kỹ thuật |
|---|---|---|
| Tần số lấy mẫu | `50 Hz` (`20 ms/mẫu`) | Bắt trọn xung va chạm 40–120 ms |
| Pha rơi tự do | $a_{mag} < 0.48g$ liên tục $\ge 60\text{ ms}$ trong cửa sổ $900\text{ ms}$ trước va chạm | Nhận diện trạng thái mất trọng lượng khi ngã |
| Va chạm ngã người | $a_{peak} \ge 2.6g$, $\omega_{peak} \ge 2.4\text{ rad/s}$, bề rộng xung va chạm $\ge 60\text{ ms}$ trên ngưỡng $1.8g$ | Tách va chạm cơ thể người khỏi cú nảy cứng sắc của điện thoại |
| Va chạm xe máy | $a_{peak} \ge 4.2g$ **hoặc** ($a_{peak} \ge 3.0g$ kèm $v_{pre} \ge 15\text{ km/h}$ và giảm tốc $\Delta v \ge 12\text{ km/h} \to v_{post} \le 4\text{ km/h}$) | Phát hiện tai nạn xe máy + phanh/dừng đột ngột |
| Cửa sổ đánh giá sau va chạm | $[t_{impact} + 500\text{ ms},\; t_{impact} + 4500\text{ ms}]$ (`4.0 s`) | Phân biệt người bất động với điện thoại bị rơi |
| Bất động sau va chạm | $|a_{mag} - 1.0g| \le 0.22g$ và $\omega_{mag} \le 0.60\text{ rad/s}$ liên tục $\ge 2.5\text{ s}$ | Xác nhận nạn nhân không đứng dậy |
| Bộ lọc rơi điện thoại | **(a)** Có chuyển động nhặt máy ($\sigma(a_{mag}) > 0.18g$ hoặc $\omega_{mag} > 1.2\text{ rad/s}$ trong $\ge 0.8\text{ s}$); **hoặc (b)** Rơi nền cứng nằm yên: xung cứng hẹp ($< 45\text{ ms}$ trên $2.0g$), có đỉnh nảy đàn hồi phụ $\ge 1.6g$ trong $150\text{ ms}$ và xoay trước rơi thấp $\omega_{pre} < 1.8\text{ rad/s}$ | Chặn báo nhầm cả khi nhặt máy lên lẫn khi máy rơi xuống sàn gạch rồi nằm im 5 giây |
| Bộ lọc ổ gà / gờ giảm tốc | $v_{pre} \ge 15\text{ km/h}$, $a_{peak} < 4.2g$ và $v_{post} > 8\text{ km/h}$ trong $3.0\text{ s}$ sau xóc | Loại bỏ rung xóc khi xe vẫn tiếp tục chạy |
| Ngoại lệ va chạm cực mạnh | $a_{peak} \ge 6.5g$ và $v_{pre} \ge 20\text{ km/h} \to v_{post} \le 3\text{ km/h}$ | Vẫn báo động ngay cả khi xe lăn nhiều vòng sau va chạm |
| Thời gian hồi phục (cooldown) | `30 s` giữa hai lần kích hoạt | Tránh kích hoạt đếm ngược chồng chéo |

3. **Đếm ngược & Mục tiêu Benchmark (`FallCrashService`, `FallCrashCountdownScreen`):**
   - Tùy chọn bật thủ công (`fallDetectionEnabled`), khi phát hiện sự kiện sẽ mở màn hình đếm ngược mặc định `20 s` (tùy chỉnh `10–30 s`), phát chuông + rung mạnh, có nút `"TÔI ỔN — HỦY"` và `"GỬI SOS NGAY"`; hết 0 giây tự gọi `AppState.triggerSos(triggerSource: 'fall_detection' | 'crash_detection')`.
   - Tập dữ liệu kiểm chuẩn chuẩn hóa tối thiểu **26 kịch bản có nhãn** (`test/fixtures/fall_crash_dataset.dart`) gồm đủ tình huống âm tính dễ nhầm (rơi điện thoại xuống sàn gạch nằm yên 5s, rơi rồi nhặt lên, rơi lên nệm, chạy bộ, nhảy dây, đi cầu thang, qua ổ gà xe máy, lắc tay mạnh) và dương tính (ngã chúi trước, ngã ngửa, ngã ngang, ngất gục, va chạm xe máy tốc độ trung bình/cao).
   - **Chỉ tiêu nghiệm thu bắt buộc:** Tỷ lệ báo nhầm (**FPR**) $\le 5.0\%$ và Tỷ lệ bỏ sót (**FNR**) $\le 5.0\%$ (kết quả đo thực tế sẽ được công bố trong bảng tổng kết cuối sau khi chạy test M5).

---

### 3.6. R4.1–R4.7 — Nhóm Tính Năng Mở Rộng Gia Đình

1. **R4.1 — "Đón con với" (Cuộc gọi giả kín đáo + Ping vị trí cho phụ huynh):**
   - `PickupPingService` gửi `POST /api/families/:familyId/pickup-ping` chứa `encryptedLocation`, `encryptedNote`, `recipientKeys` (bảo vệ bởi `rejectPlaintextGuard` chống lộ tọa độ rõ) để phát cảnh báo `pickup_request` + FCM **chỉ tới phụ huynh** (`PARENT_ONLY_ALERT_TYPES`, anh/chị/em không thấy).
   - `FakeCallScreen` phát nhạc chuông qua `RingtoneService`, hiển thị màn hình cuộc gọi đến từ `"Mẹ"` / `"Bố"` theo độ trễ `0s / 5s / 15s` và **luôn mở thành công kể cả khi ngoại tuyến** (lỗi mạng ở `pickup-ping` không được chặn cuộc gọi giả).

2. **R4.2 — Thẻ y tế khẩn cấp (Zero-Server-PHI, Mặc định tắt trên màn hình khóa):**
   - `MedicalCard` (`fullName`, `dateOfBirth`, `bloodType`, `allergies`, `chronicConditions`, `medications`, `emergencyContacts`, `notes`, `showOnLockScreen = false`) lưu hoàn toàn mã hóa cục bộ trong `EncryptedLocalDbService` / `SecureStorageService`, **tuyệt đối không gửi lên server**.
   - Khi người dùng chủ động bật `showOnLockScreen = true`, Flutter đẩy bản tóm tắt qua `MethodChannel("vn.atbm.sos/medical_card")` để Kotlin mã hóa bằng khóa phần cứng `AndroidKeyStore` (`AES/GCM/NoPadding`) lưu cho `MedicalCardLockActivity` (`showWhenLocked="true"`) và thông báo công khai trên màn hình khóa. Khi tắt `showOnLockScreen = false` hoặc khi `REMOTE_WIPE`, Kotlin xóa sạch dữ liệu khóa và hủy thông báo ngay.
   - Nút gọi nhanh `112`, `113`, `114`, `115` dùng `EmergencyDialer` mở `Intent.ACTION_DIAL` (chỉ mở trình quay số, không tự thực hiện cuộc gọi; kiểm thử inject `FakeEmergencyDialer`).

3. **R4.3 — Chế độ thiên tai ("Tôi ổn / Cần giúp", Điểm hẹn, Bản đồ ngoại tuyến):**
   - Bảng `family_disaster_sessions` và `family_disaster_checkins`; các loại cảnh báo `'disaster_activated'`, `'disaster_safe'`, `'disaster_need_help'`, `'disaster_resolved'`.
   - Tuyến API `backend/src/routes/disasterMode.js`: `GET /api/families/:familyId/disaster`, `POST .../activate` (`requireParent`), `POST .../resolve` (`requireParent`), `POST .../checkin` (`'safe' | 'need_help'`).
   - `OfflineMapCacheService` tải trước vùng bản đồ quanh nhà & điểm hẹn (giới hạn LRU 350 tile) lưu bền trong `context.filesDir` qua `MethodChannel("vn.atbm.sos/storage")` (vì không có `path_provider`), kèm `OfflineCachingTileProvider` cho `flutter_map` tự chuyển sang lưới vector dự phòng nếu mất mạng hoàn toàn mà tile chưa tải.

4. **R4.4 — Vai trò Ông bà (`elder`) trên đủ 4 tầng:**
   - **Tầng DB (`schema.sql`):** đã có `'elder'` trong `family_members.family_role`; bổ sung bảng `elder_daily_checkins` (`UNIQUE(family_id, elder_uid, checkin_date)`) và cảnh báo `'elder_morning_checkin'`.
   - **Tầng Repository (`familyShared.js`):** sửa `apiRoleFromDb('elder') === 'elder'` và `dbRoleFromApi('elder') === 'elder'`.
   - **Tầng API (`families.js`):** mở rộng `ROLES = new Set(['parent', 'child', 'elder'])`; cho phép `'elder'` nhận cấu hình tín hiệu, việc nhà/nhắc uống thuốc (`POST /api/families/:familyId/medication-reminders`), check-in buổi sáng (`POST/GET /api/families/:familyId/elder-checkin`), chặn các quyền quản trị phụ huynh (`403`), và cho phép tự rời gia đình trừ khi đang `guardianLocked` (`403 GUARDIAN_LOCKED`).
   - **Tầng Flutter (`family.dart`, `GrandparentHomeScreen`):** sửa `FamilyRole.normalize` tách riêng `FamilyRole.elder` (`'Ông/Bà'`), thêm `isMonitoredRole`. Khi tài khoản có vai trò `elder`, giao diện ưu tiên `GrandparentHomeScreen` cỡ chữ lớn `20sp–30sp`, vùng chạm $\ge 68\text{ dp}$, nút 1 chạm `"CHÀO BUỔI SÁNG — TÔI ỔN"`, danh sách nhắc uống thuốc, gọi nhanh con/cháu và nút SOS lớn.

5. **R4.5 — Vòng tin cậy (Hàng xóm / Họ hàng tự hết hạn theo SOS):**
   - Bảng `trust_circle_contacts` (`UNIQUE(owner_uid, trusted_uid)`, `CHECK(owner_uid <> trusted_uid)`, `default_ttl_minutes BETWEEN 5 AND 1440`) **cố ý không ràng buộc FK vào `family_members`** để mời được hàng xóm/họ hàng ngoài gia đình.
   - Bảng `trust_circle_grants` (`UNIQUE(contact_id, sos_id)`, `expires_at TIMESTAMPTZ NOT NULL`, `status IN ('active','expired','revoked')`).
   - Khi phát SOS (`POST /api/sos-events`) hoặc cài Dead Man's Switch (`POST /api/dead-man-switches`), client bọc sẵn khóa phiên SOS bằng khóa công khai X25519 của từng người tin cậy còn hiệu lực vào `trustCircleKeys` (và lưu ở `dead_man_switches.trust_circle_keys_json` phòng trường hợp Watchdog tự phát khi máy tắt).
   - `GET /api/trust-circle/sos-feed` chỉ trả bản mã khi `grant.status = 'active' AND expires_at > NOW() AND sos.status = 'active'`; khi hết hạn hoặc SOS kết thúc lập tức trả `403 TRUST_GRANT_EXPIRED`.

6. **R4.6 — Diễn tập SOS hằng tháng (Gắn nhãn rõ + Báo cáo thiết bị không nhận được):**
   - Tách biệt hoàn toàn khỏi `sos_events`, `sos_evidence_ledger` và `OfflineSmsService`. Mọi gói tin đều gắn `isDrill: true`, `type: 'sos_drill'`, tiêu đề `"[DIỄN TẬP AN TOÀN]"`.
   - Bảng `sos_drills` và `sos_drill_receipts`; tuyến `backend/src/routes/sosDrills.js`: `POST /api/families/:familyId/drills` (`requireParent`), `POST .../ack` (`delivered` tự động khi client nhận Socket/FCM, `participated` khi bấm nút trên `SosDrillScreen` kèm `healthSnapshot`), và `GET .../report` thống kê rõ danh sách `notReceivedMembers` cùng lịch nhắc chu kỳ 30 ngày (`lastDrillAt`, `nextRecommendedAt`, `isDue`).

7. **R4.7 — Nhật ký minh bạch "Ai đã xem vị trí của tôi":**
   - Kích hoạt bảng `location_access_logs` sẵn có trong `schema.sql` kèm cơ chế chống trùng lặp 60 giây theo bộ `(viewer_uid, subject_uid, access_type)`.
   - Tự động ghi log khi `GET /api/locations/:uid` trả vị trí cho người xem khác chủ sở hữu (`map_view`), khi `GET /api/sos-events/:sosId` trả SOS đang hoạt động (`sos_view`), khi xem hành trình (`journey_view`), và bổ sung `POST /api/locations/:uid/access-log` khi chạm pin thành viên trên bản đồ.
   - Bổ sung `GET /api/locations/me/access-logs?limit=50` (**đặt trước route `GET /:uid` trong `locations.js`**) chỉ trả lịch sử nơi `subject_uid = req.uid`, hiển thị tại `LocationAccessLogScreen`.

---

## 4. Danh Sách Giả Định Kỹ Thuật & Việc Chờ Người Dùng

### 4.1. Giả định kỹ thuật đã chọn
1. **Phạm vi nền tảng triển khai thực tế:** Dự án chỉ triển khai trực tiếp trên 3 nền tảng hiện có (`lib/` Flutter, `android/` Native Kotlin, `backend/` Node.js/PostgreSQL); phần iOS được chuẩn hóa ở tầng trừu tượng năng lực OS để không tạo dự án Xcode giả chưa biên dịch.
2. **Chiến lược cập nhật CSDL:** Giữ `backend/sql/schema.sql` là chuẩn nguồn duy nhất cho `npm run db:init`, đồng thời tạo file migration tăng dần `backend/sql/migrations/002_safety_suite.sql` mang tính idempotent cho các DB đang chạy sẵn.
3. **Chính sách Zero-Server-PHI:** Thẻ y tế khẩn cấp (R4.2) chỉ lưu mã hóa cục bộ trên máy người dùng, không đồng bộ lên máy chủ.
4. **Cô lập kiểm thử:** Mọi cơ chế gửi SMS, gọi điện khẩn cấp, cảm biến, BLE GATT, FCM và tải bản đồ đều thông qua interface tiêm phụ thuộc (DI) để kiểm thử tự động không bao giờ phát tín hiệu ra ngoài mạng thật.

### 4.2. Danh sách việc chờ người dùng (cần phần cứng / tài khoản thực)
- [ ] **Thiết bị Android thật của Xiaomi (MIUI/HyperOS), Oppo (ColorOS), Vivo (FuntouchOS/OriginOS):** kiểm tra thực địa các deep-link Tự khởi chạy (AutoStart), miễn trừ tối ưu hóa pin, Widget/Tile màn hình khóa và độ bền dịch vụ nền.
- [ ] **Thiết bị Bluetooth Keyfob / nút chụp ảnh BLE & đồng hồ Wear OS thật:** đo độ trễ kích hoạt thực tế và xác thực UUID GATT đặc thù của từng mẫu móc khóa phần cứng.
- [ ] **Khai báo quyền `SEND_SMS` trên Google Play Console:** nếu phát hành bản dựng bật sẵn gửi SMS nền trực tiếp (nếu không được duyệt, ứng dụng vẫn chạy hợp lệ qua fallback `ACTION_SENDTO` mở trình soạn SMS).
- [ ] **Thông tin PostgreSQL & Firebase Admin staging (`DATABASE_URL`, `FIREBASE_SERVICE_ACCOUNT_JSON`):** để chạy migration `002_safety_suite.sql` và kiểm chứng gửi FCM thật trên môi trường staging.
- [ ] **Máy Mac / Xcode & tài khoản Apple Developer:** nếu về sau nhóm quyết định chạy `flutter create --platforms=ios .` để phát hành bản iOS kèm HealthKit Medical ID.

---

## 5. Kế Hoạch Kiểm Thử & Bộ Lệnh Build / Verify Chuẩn

### 5.1. Ma trận kiểm thử tự động bắt buộc theo từng hạng mục

| Hạng mục | Trọng tâm kiểm thử tự động (Backend + Flutter) |
|---|---|
| **R2 (Dead Man's Switch)** | Giả lập khởi động lại server (`repos` + `watchdog` mới), quét tức thì lúc boot, `triggerAtomic` rollback an toàn, `duress-fake-cancel` nguyên tử, chạy quét lặp lại chỉ tạo đúng 1 SOS, client sync sau restart & nhánh offline chỉ gửi SMS opt-in không tạo `POST /api/sos-events` trùng. |
| **R3.1 (SOS không mở app)** | `ExternalSosTriggerService` nhận đủ `'widget'`, `'quick_tile'`, `'wearable'`, `'bluetooth_button'`, khởi chạy nguội từ pending queue và chấp nhận `triggerSource` mới trên backend. |
| **R3.2 (SMS mất mạng)** | Trạng thái mặc định luôn `false`; từ chối gửi khi chưa opt-in; định dạng GSM-7 ≤ 160 ký tự kèm tọa độ/giờ/% pin; tự chuyển SMS khi rớt mạng và chống gửi lặp `sosId` (dùng `FakeSmsTransport`). |
| **R3.3 (Sức khỏe bảo vệ)** | Chuyển trạng thái `healthy -> degraded/critical -> recovered` tạo & giải quyết `family_alerts` có dedupe, phân quyền `parents_only`, phát hiện OEM và mở hướng dẫn cài đặt. |
| **R3.4 (Ngã & va chạm)** | Chạy đủ bộ ≥ 26 kịch bản (`fall_crash_dataset.dart`) gồm rơi sàn cứng nằm yên 5s, nhặt máy, ổ gà xe máy, ngã & tai nạn thật; kiểm tra đếm ngược 20s tự phát SOS / hủy an toàn; đo và công bố bảng FPR / FNR $\le 5.0\%$. |
| **R4.1 (Đón con với)** | `POST /pickup-ping` chặn tọa độ rõ (`400 ZERO_KNOWLEDGE_VIOLATION`), chỉ thông báo cho phụ huynh, `FakeCallScreen` luôn mở được cả khi mất mạng. |
| **R4.2 (Thẻ y tế)** | Mặc định `showOnLockScreen == false` và xóa cache khóa khi tắt/`REMOTE_WIPE`; không có cuộc gọi mạng nào gửi PHI lên backend; quay số khẩn cấp dùng `FakeEmergencyDialer`. |
| **R4.3 (Thiên tai)** | Kích hoạt/báo cáo `"Tôi ổn / Cần giúp"`/kết thúc phiên theo đúng RBAC phụ huynh; tải và đọc lại tile bản đồ ngoại tuyến khi ngắt mạng + fallback lưới cục bộ. |
| **R4.4 (Vai trò Ông bà)** | Bảo toàn role `'elder'` xuyên DB/API/UI, check-in sáng 1 lần/ngày, nhắc uống thuốc, chặn quyền quản trị phụ huynh (`403`), bảo vệ `GUARDIAN_LOCKED`, render `GrandparentHomeScreen` chữ lớn. |
| **R4.5 (Vòng tin cậy)** | Mời người ngoài gia đình, bọc khóa chỉ giải mã được khi grant còn hạn & SOS còn `active`, tự hết hạn trả `403 TRUST_GRANT_EXPIRED`. |
| **R4.6 (Diễn tập SOS)** | Không tạo `sos_events`/`evidence_ledger`/`SMS`, gắn nhãn `[DIỄN TẬP AN TOÀN]`, auto-ack `delivered` + `participated`, báo cáo đúng danh sách máy chưa nhận được. |
| **R4.7 (Nhật ký xem vị trí)** | Tự động ghi `map_view`/`sos_view` với dedupe 60s, chủ sở hữu xem được lịch sử của mình và không xem trộm được log của thành viên khác. |

### 5.2. Các lệnh Build, Lint và Kiểm thử chuẩn trên môi trường dự án

1. **Backend Node.js (`backend/`):**
   ```bash
   cd "/home/tung/Màn hình nền/ATBM/05 - Mã nguồn ứng dụng SOS/backend" && npm test
   # Khởi tạo / cập nhật schema khi PostgreSQL hoạt động:
   cd "/home/tung/Màn hình nền/ATBM/05 - Mã nguồn ứng dụng SOS/backend" && npm run db:init
   ```

2. **Phân tích tĩnh & Kiểm thử Flutter (`05 - Mã nguồn ứng dụng SOS/`):**
   ```bash
   cd "/home/tung/Màn hình nền/ATBM/05 - Mã nguồn ứng dụng SOS" && dart analyze lib test
   cd "/home/tung/Màn hình nền/ATBM/05 - Mã nguồn ứng dụng SOS" && flutter test
   ```

3. **Biên dịch Android Native & APK Debug (bắt buộc trỏ `JAVA_HOME` tới JDK 21 vì `/usr/bin/java` mặc định chỉ là JRE):**
   ```bash
   cd "/home/tung/Màn hình nền/ATBM/05 - Mã nguồn ứng dụng SOS/android" && JAVA_HOME=/home/tung/.jdks/jdk-21.0.12.1+1 ./gradlew :app:compileDebugJavaWithJavac --console=plain
   cd "/home/tung/Màn hình nền/ATBM/05 - Mã nguồn ứng dụng SOS" && JAVA_HOME=/home/tung/.jdks/jdk-21.0.12.1+1 flutter build apk --debug
   ```
