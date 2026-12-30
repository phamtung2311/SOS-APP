import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/trip_share_service.dart';
import 'package:sos_safe_family/presentation/screens/safety_map_screen.dart';

Widget wrap(TripShareDialog dialog) {
  return MaterialApp(home: Scaffold(body: dialog));
}

void main() {
  testWidgets('publish definite failure shows retry, no code as effective',
      (tester) async {
    await tester.pumpWidget(wrap(TripShareDialog(
      publishOverride: (_) async =>
          throw const BackendApiException(400, 'bad', code: 'SHARE_EXPIRY_INVALID'),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mã chưa có hiệu lực'), findsOneWidget);
    expect(find.text('Thử lại'), findsOneWidget);
    expect(find.text('Kiểm tra lại kết quả'), findsNothing);
  });

  testWidgets('published but link failed still shows effective code',
      (tester) async {
    await tester.pumpWidget(wrap(TripShareDialog(
      publishOverride: (share) async => share,
      linkOverride: (_) async => throw Exception('link boom'),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mã đã có hiệu lực trên máy chủ'), findsOneWidget);
    expect(find.text('Thu hồi mã khách'), findsOneWidget);
  });

  testWidgets('unknown outcome offers verify/revoke, verify recovers share',
      (tester) async {
    var verifyCalls = 0;
    await tester.pumpWidget(wrap(TripShareDialog(
      publishOverride: (_) async => throw TimeoutException('lost response'),
      verifyOverride: (share) async {
        verifyCalls += 1;
        return TripShareVerifyResult.verified(TripShare(
          codeHash: share.codeHash,
          createdAt: share.createdAt,
          expiresAt: share.expiresAt,
          tripId: 'journey-1',
        ));
      },
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa xác định được kết quả'), findsOneWidget);
    expect(find.text('Thử lại'), findsNothing);
    await tester.tap(find.text('Kiểm tra lại kết quả'));
    await tester.pumpAndSettle();
    expect(verifyCalls, 1);
    expect(find.text('Thu hồi mã khách'), findsOneWidget);
  });

  testWidgets('HTTP 500 after write is unknown, not definite failure',
      (tester) async {
    await tester.pumpWidget(wrap(TripShareDialog(
      publishOverride: (_) async =>
          throw const BackendApiException(500, 'boom'),
      verifyOverride: (share) async =>
          TripShareVerifyResult.verified(TripShare(
        codeHash: share.codeHash,
        createdAt: share.createdAt,
        expiresAt: share.expiresAt,
        tripId: 'journey-500',
      )),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa xác định được kết quả'), findsOneWidget);
    expect(find.text('Thử lại'), findsNothing);
    await tester.tap(find.text('Kiểm tra lại kết quả'));
    await tester.pumpAndSettle();
    expect(find.text('Thu hồi mã khách'), findsOneWidget);
  });

  testWidgets('verify offline keeps unknown state', (tester) async {
    await tester.pumpWidget(wrap(TripShareDialog(
      publishOverride: (_) async => throw TimeoutException('lost'),
      verifyOverride: (_) async => const TripShareVerifyResult.unknown(),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kiểm tra lại kết quả'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa xác định được kết quả'), findsOneWidget);
    expect(find.text('Thử lại'), findsNothing);
  });

  testWidgets('unknown outcome revoke targets exact displayed session',
      (tester) async {
    String? createdHash;
    String? revokedJourneyId;
    String? revokedHash;
    await tester.pumpWidget(wrap(TripShareDialog(
      publishOverride: (share) async {
        createdHash = share.codeHash;
        throw TimeoutException('lost response');
      },
      verifyOverride: (share) async =>
          TripShareVerifyResult.verified(TripShare(
        codeHash: share.codeHash,
        createdAt: share.createdAt,
        expiresAt: share.expiresAt,
        tripId: 'journey-exact-42',
      )),
      revokeOverride: (journeyId, codeHash) async {
        revokedJourneyId = journeyId;
        revokedHash = codeHash;
      },
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Thu hồi phiên này'));
    await tester.pumpAndSettle();
    expect(revokedJourneyId, 'journey-exact-42');
    expect(revokedHash, createdHash);
    expect(createdHash, isNotNull);
  });

  testWidgets('HTTP 408 publish is unknown, verify unknown keeps unknown',
      (tester) async {
    await tester.pumpWidget(wrap(TripShareDialog(
      publishOverride: (_) async =>
          throw const BackendApiException(408, 'timeout'),
      verifyOverride: (_) async => const TripShareVerifyResult.unknown(),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa xác định được kết quả'), findsOneWidget);
    expect(find.text('Thử lại'), findsNothing);
    await tester.tap(find.text('Kiểm tra lại kết quả'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa xác định được kết quả'), findsOneWidget);
    expect(find.textContaining('Mã chưa có hiệu lực'), findsNothing);
  });

  testWidgets('422 and unknown-code 409 publish stay unknown', (tester) async {
    for (final error in [
      const BackendApiException(422, 'unprocessable'),
      const BackendApiException(409, 'conflict', code: 'SOMETHING_ELSE'),
      const BackendApiException(400, 'bad'),
    ]) {
      await tester.pumpWidget(wrap(TripShareDialog(
        publishOverride: (_) async => throw error,
      )));
      await tester.pumpAndSettle();
      expect(find.textContaining('Chưa xác định được kết quả'), findsOneWidget);
      expect(find.text('Thử lại'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('409 SHARE_CODE_IN_USE publish is definite', (tester) async {
    await tester.pumpWidget(wrap(TripShareDialog(
      publishOverride: (_) async => throw const BackendApiException(
          409, 'in use', code: 'SHARE_CODE_IN_USE'),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mã chưa có hiệu lực'), findsOneWidget);
    expect(find.text('Thử lại'), findsOneWidget);
  });

  testWidgets('verify notFound is definite failure', (tester) async {
    await tester.pumpWidget(wrap(TripShareDialog(
      publishOverride: (_) async => throw TimeoutException('lost'),
      verifyOverride: (_) async => const TripShareVerifyResult.notFound(),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kiểm tra lại kết quả'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mã chưa có hiệu lực'), findsOneWidget);
    expect(find.text('Thử lại'), findsOneWidget);
  });
}
