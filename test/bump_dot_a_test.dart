import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/presentation/widgets/bump_map_widgets.dart';

FamilyMemberItem _member({bool isGhost = false}) => FamilyMemberItem(
  id: 'm1',
  name: 'Vũ',
  relation: 'Bạn thân',
  avatarColor: const Color(0xFF7C3AED),
  isGhost: isGhost,
  isSharing: !isGhost,
);

void main() {
  testWidgets('Thẻ thành viên có nút Buzz và bấm được', (tester) async {
    var buzzed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BumpMemberCard(
            member: _member(),
            onClose: () {},
            onDirection: () {},
            onChat: () {},
            onDetail: () {},
            onBuzz: () => buzzed = true,
          ),
        ),
      ),
    );
    expect(find.text('Buzz'), findsOneWidget);
    await tester.tap(find.text('Buzz'));
    expect(buzzed, isTrue);
  });

  testWidgets('Thành viên ghost hiện nhãn Đang ẩn trên thẻ và marker', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              BumpMemberMarker(member: _member(isGhost: true), selected: false),
              BumpMemberCard(
                member: _member(isGhost: true),
                onClose: () {},
                onDirection: () {},
                onChat: () {},
                onDetail: () {},
                onBuzz: () {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Vũ · Đang ẩn'), findsOneWidget);
    expect(find.text('Đang ẩn vị trí'), findsOneWidget);
  });

  testWidgets('Ghim của mình khi ghost hiện Bạn · Đang ẩn', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: BumpOwnMarker(initial: 'T', isGhost: true)),
      ),
    );
    expect(find.text('Bạn · Đang ẩn'), findsOneWidget);
  });
}
