import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/presentation/widgets/bump_map_widgets.dart';

FamilyMemberItem _member({String? photoUrl}) => FamilyMemberItem(
  id: 'm1',
  name: 'Vũ',
  relation: 'Người thân',
  avatarColor: const Color(0xFF7C3AED),
  photoUrl: photoUrl,
);

void main() {
  testWidgets('BumpAvatar không có ảnh thì hiện chữ cái', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: BumpAvatar(member: _member()))),
    );
    expect(find.text('V'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('BumpAvatar có photoUrl thì tải ảnh thật, lỗi quay về chữ cái', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BumpAvatar(
            member: _member(photoUrl: 'https://invalid.local/avatar.png'),
          ),
        ),
      ),
    );
    expect(find.byType(Image), findsOneWidget);
    // Môi trường test không có mạng: errorBuilder đưa về chữ cái.
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('V'), findsOneWidget);
  });

  testWidgets('BumpOwnMarker không ảnh hiện chữ cái của người dùng', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: BumpOwnMarker(initial: 'T'))),
    );
    expect(find.text('T'), findsOneWidget);
    expect(find.text('Bạn'), findsOneWidget);
  });
}
