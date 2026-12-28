import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/presentation/screens/profile_screen.dart';
import 'package:sos_safe_family/presentation/widgets/family_widgets.dart';

// PNG đỏ 8x8 thật.
final _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEklEQVR4nGP8z4AdMOEQH6QSAM1BAQ/oQeJvAAAAAElFTkSuQmCC',
);

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: Center(child: child)));

void main() {
  test('resolvePhotoUrl: đường dẫn tương đối gắn base, URL Google giữ nguyên, URL không hợp lệ/HTTP trả về rỗng an toàn không ném lỗi', () {
    expect(
      BackendConfig.resolvePhotoUrl('/api/avatars/demo_m1?v=abc123'),
      '${BackendConfig.apiBaseUrl}/api/avatars/demo_m1?v=abc123',
    );
    expect(
      BackendConfig.resolvePhotoUrl('https://lh3.googleusercontent.com/x'),
      'https://lh3.googleusercontent.com/x',
    );
    expect(
      BackendConfig.resolvePhotoUrl(
        '/api/avatars/u1?v=9',
        isRelease: true,
        baseUrlOverride: 'https://api.sos-prod.vn/',
      ),
      'https://api.sos-prod.vn/api/avatars/u1?v=9',
    );

    // Invalid, unsafe scheme, remote HTTP, and Release HTTP must NEVER throw — return '' so UI renders placeholder!
    for (final unsafeUrl in <String?>[
      null,
      '',
      '   ',
      'not a valid url',
      '://broken',
      '//evil.example.com/a.png',
      'javascript:alert(1)',
      'file:///etc/passwd',
      'data:image/png;base64,AAAA',
      'http://evil.example.com/avatar.png',
      'http://192.168.0.102:3001/api/avatars/u1',
    ]) {
      expect(
        BackendConfig.resolvePhotoUrl(unsafeUrl, isRelease: false),
        isEmpty,
        reason: 'Expected empty fallback in Debug for unsafe avatar URL: $unsafeUrl',
      );
      expect(
        BackendConfig.resolvePhotoUrl(
          unsafeUrl,
          isRelease: true,
          baseUrlOverride: 'https://api.sos-prod.vn',
        ),
        isEmpty,
        reason: 'Expected empty fallback in Release for unsafe avatar URL: $unsafeUrl',
      );
    }

    // Release rejects even loopback HTTP avatar URLs safely without throwing
    expect(
      BackendConfig.resolvePhotoUrl(
        'http://127.0.0.1:3001/api/avatars/demo_m1',
        isRelease: true,
        baseUrlOverride: 'https://api.sos-prod.vn',
      ),
      isEmpty,
    );
    expect(
      BackendConfig.resolvePhotoUrl(
        '/api/avatars/demo_m1',
        isRelease: true,
        baseUrlOverride: 'http://127.0.0.1:3001',
      ),
      isEmpty,
    );
  });

  testWidgets('Avatar widgets render safe initial placeholder without UI error when photoUrl is invalid or HTTP', (tester) async {
    await tester.pumpWidget(
      _host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ProfileAvatarEditor(
              displayName: 'Minh',
              photoUrl: 'http://evil.example.com/cleartext.png',
              picker: () async => null,
              onUpload: (_) async => null,
              onDelete: () async => null,
            ),
            const FamilyAvatar(
              name: 'Lan',
              photoUrl: 'javascript:alert(1)',
              isChild: false,
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('M'), findsOneWidget);
    expect(find.text('L'), findsOneWidget);
  });

  testWidgets('Chạm avatar → chọn ảnh → xem trước → tải lên thành công', (tester) async {
    Uint8List? uploaded;
    await tester.pumpWidget(
      _host(
        ProfileAvatarEditor(
          displayName: 'Tùng',
          photoUrl: null,
          picker: () async => _pngBytes,
          onUpload: (bytes) async {
            uploaded = bytes;
            return null;
          },
          onDelete: () async => null,
        ),
      ),
    );
    expect(find.text('T'), findsOneWidget);
    expect(find.byIcon(Icons.camera_alt_rounded), findsOneWidget);

    await tester.tap(find.byType(ProfileAvatarEditor));
    await tester.pumpAndSettle();
    expect(find.text('Chọn ảnh từ thư viện'), findsOneWidget);
    expect(find.text('Xóa ảnh đại diện'), findsNothing);

    await tester.tap(find.text('Chọn ảnh từ thư viện'));
    await tester.pumpAndSettle();
    expect(find.text('Đổi ảnh đại diện'), findsOneWidget);
    expect(find.text('Dùng ảnh này'), findsOneWidget);

    await tester.tap(find.text('Dùng ảnh này'));
    await tester.pumpAndSettle();
    expect(uploaded, _pngBytes);
    expect(find.text('Đã đổi ảnh đại diện'), findsOneWidget);
  });

  testWidgets('Hủy xem trước thì không tải lên; lỗi tải lên hiện thông báo', (tester) async {
    var uploadCalls = 0;
    await tester.pumpWidget(
      _host(
        ProfileAvatarEditor(
          displayName: 'Tùng',
          photoUrl: '/api/avatars/demo_m1?v=abc',
          picker: () async => _pngBytes,
          onUpload: (bytes) async {
            uploadCalls++;
            return 'Ảnh quá lớn (tối đa 2MB), hãy chọn ảnh khác';
          },
          onDelete: () async => null,
        ),
      ),
    );
    await tester.tap(find.byType(ProfileAvatarEditor));
    await tester.pumpAndSettle();
    expect(find.text('Xóa ảnh đại diện'), findsOneWidget);
    await tester.tap(find.text('Chọn ảnh từ thư viện'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hủy'));
    await tester.pumpAndSettle();
    expect(uploadCalls, 0);

    await tester.tap(find.byType(ProfileAvatarEditor));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chọn ảnh từ thư viện'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dùng ảnh này'));
    await tester.pumpAndSettle();
    expect(uploadCalls, 1);
    expect(find.text('Ảnh quá lớn (tối đa 2MB), hãy chọn ảnh khác'), findsOneWidget);
  });

  testWidgets('Xóa ảnh đại diện gọi onDelete', (tester) async {
    var deleteCalls = 0;
    await tester.pumpWidget(
      _host(
        ProfileAvatarEditor(
          displayName: 'Tùng',
          photoUrl: '/api/avatars/demo_m1?v=abc',
          picker: () async => null,
          onUpload: (bytes) async => null,
          onDelete: () async {
            deleteCalls++;
            return null;
          },
        ),
      ),
    );
    await tester.tap(find.byType(ProfileAvatarEditor));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Xóa ảnh đại diện'));
    await tester.pumpAndSettle();
    expect(deleteCalls, 1);
    expect(find.text('Đã xóa ảnh đại diện'), findsOneWidget);
  });
}
