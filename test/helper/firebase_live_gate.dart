import 'dart:io';

/// Cổng bật/tắt cho các test "live Firebase" (cần Firestore thật của dự án
/// `sos-safe-family`).
///
/// Mặc định khi chạy `flutter test`, các test này được **skip** để suite
/// luôn xanh mà không cần mạng/kho Firebase. Khi muốn kiểm thử tích hợp
/// thật (cần mạng + project Firebase hợp lệ), chạy:
///
///     SOS_FIREBASE_LIVE=true flutter test
///
/// Cách dùng trong file test:
///     group('...', () { ... }, skip: kFirebaseLive ? null : kFirebaseLiveSkipReason);
///     test('...', () { ... }, skip: kFirebaseLive ? null : kFirebaseLiveSkipReason);
const String kFirebaseLiveSkipReason =
    'Live Firebase test — bật bằng SOS_FIREBASE_LIVE=true khi chạy `flutter test`.';

/// true chỉ khi môi trường có `SOS_FIREBASE_LIVE=true`.
final bool kFirebaseLive =
    Platform.environment['SOS_FIREBASE_LIVE'] == 'true';

/// Giá trị `skip:` dùng cho 1 test/group live: null (chạy) hoặc reason (skip).
Object? get kFirebaseLiveSkip => kFirebaseLive ? null : kFirebaseLiveSkipReason;
