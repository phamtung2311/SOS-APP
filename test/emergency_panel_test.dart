import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/sos_service.dart';
import 'package:sos_safe_family/main.dart';
import 'package:sos_safe_family/presentation/screens/sos_countdown_screen.dart';
import 'package:sos_safe_family/presentation/widgets/emergency_panel.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_compact_banner.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_emergency_menu.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_primary_actions.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_receiver_panel.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_responder_status.dart';

Map<String, dynamic> notice(
  String id, {
  String type = 'sos_emergency',
  String childUid = 'demo_m1',
  String body = 'Nguyễn Văn Hùng (M1) vừa phát SOS khẩn cấp.',
}) => {
  'id': '$type-$id',
  'familyId': 'home',
  'childUid': childUid,
  'type': type,
  'title': 'SOS',
  'body': body,
  'metadata': {
    'sosId': id,
    'senderUid': childUid,
    'senderName': 'Nguyễn Văn Hùng (M1)',
  },
  'createdAt': DateTime(2026, 12, 26, 10, 2).toIso8601String(),
};

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

class _TestReceiverState extends AppState {
  _TestReceiverState({
    required SosEvent event,
    String? verifiedSenderUid,
    String? myUid = 'demo_m2',
    List<Map<String, dynamic>> responders = const [],
    List<FamilyMemberItem> members = const [],
    bool hasAudio = false,
    int? audioDurationSec,
    this.ackHandler,
  }) : _event = event,
       _verifiedSenderUid = verifiedSenderUid,
       _myUid = myUid,
       _responders = List<Map<String, dynamic>>.from(responders),
       _members = List<FamilyMemberItem>.from(members),
       _hasAudio = hasAudio,
       _audioDurationSec = audioDurationSec;

  SosEvent? _event;
  final String? _verifiedSenderUid;
  final String? _myUid;
  List<Map<String, dynamic>> _responders;
  final List<FamilyMemberItem> _members;
  final bool _hasAudio;
  final int? _audioDurationSec;
  bool _playingAudio = false;
  bool dismissedLocally = false;
  bool resolvedOnServer = false;
  final Future<bool> Function(_TestReceiverState state)? ackHandler;

  void updateResponders(List<Map<String, dynamic>> next) {
    _responders = List<Map<String, dynamic>>.from(next);
    notifyListeners();
  }

  void updateEvent(SosEvent? next) {
    _event = next;
    notifyListeners();
  }

  @override
  SosEvent? get activeSos => _event;

  @override
  bool get isSosActive => _event?.isActive ?? false;

  @override
  bool get isMySos => false;

  @override
  String? get currentUserUid => _myUid;

  @override
  String? get activeSosSenderUid => _verifiedSenderUid;

  @override
  List<FamilyMemberItem> get familyMembers => List.unmodifiable(_members);

  @override
  FamilyMemberItem? findVerifiedMemberByUid(String? uid) {
    final cleanUid = (uid ?? '').trim();
    if (cleanUid.isEmpty) return null;
    for (final m in _members) {
      if (m.id == cleanUid) return m;
    }
    return null;
  }

  @override
  List<Map<String, dynamic>> get sosResponders =>
      List.unmodifiable(_responders);

  @override
  bool get iAmRespondingToSos =>
      _myUid != null &&
      _responders.any((r) => r['responderUid']?.toString() == _myUid);

  @override
  bool get hasIncomingSosAudio => _hasAudio;

  @override
  int? get incomingSosAudioDurationSec => _audioDurationSec;

  @override
  bool get isPlayingSosAudio => _playingAudio;

  @override
  Future<bool> playIncomingSosAudio() async {
    _playingAudio = true;
    notifyListeners();
    return true;
  }

  @override
  Future<void> stopIncomingSosAudio() async {
    _playingAudio = false;
    notifyListeners();
  }

  @override
  Future<bool> ackActiveSos({String? sosId}) async {
    if (ackHandler != null) {
      return ackHandler!(this);
    }
    _responders = [
      ..._responders,
      {'responderUid': _myUid, 'responderName': 'Trần Thị Lan (M2)'},
    ];
    notifyListeners();
    return true;
  }

  @override
  void dismissIncomingSos({String? sosId}) {
    dismissedLocally = true;
    _event = null;
    notifyListeners();
  }

  @override
  Future<void> resolveSos() async {
    resolvedOnServer = true;
  }
}

SosEvent _sampleEvent({
  String sosId = 'sos-1',
  String senderName = 'Nguyễn Văn Hùng (M1)',
  String? senderUid = 'demo_m1',
  double lat = 21.0285,
  double lng = 105.8542,
  int? batteryLevel = 100,
  DateTime? timestamp,
  bool hasAudio = false,
  int? audioDurationSec,
}) {
  return SosEvent(
    sosId: sosId,
    senderName: senderName,
    senderUid: senderUid,
    lat: lat,
    lng: lng,
    isMocked: false,
    batteryLevel: batteryLevel,
    timestamp: timestamp ?? DateTime(2026, 12, 26, 10, 2),
    hasAudio: hasAudio,
    audioDurationSec: audioDurationSec,
  );
}

Future<void> _pumpUi(WidgetTester tester, [int steps = 6]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 1, 2, 3: Sender name formatting, no GPS coordinates, only 2 primary actions
  testWidgets(
    '1-3. Hiển thị đúng tên người gửi, không tọa độ GPS, chỉ 2 hành động chính Chỉ đường & Gọi',
    (tester) async {
      final state = _TestReceiverState(
        event: _sampleEvent(),
        verifiedSenderUid: 'demo_m1',
      );
      addTearDown(state.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SosEmergencyBanner(appState: state, isOnMapScreen: true),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('SOS KHẨN CẤP'), findsOneWidget);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
      expect(find.text('Đang cần trợ giúp'), findsOneWidget);
      expect(find.text('10:02'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);

      // Không viết hoa toàn bộ tên, không thêm "GỬI SOS", không có tọa độ GPS
      expect(find.textContaining('NGUYỄN VĂN HÙNG'), findsNothing);
      expect(find.textContaining('GỬI SOS'), findsNothing);
      expect(find.textContaining('21.0285'), findsNothing);
      expect(find.textContaining('105.8542'), findsNothing);

      // Không có icon tam giác cảnh báo thứ hai
      expect(find.byIcon(Icons.warning_rounded), findsNothing);
      expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
      expect(find.byIcon(Icons.crisis_alert_rounded), findsOneWidget);

      // Chỉ có 2 hành động chính + nút "Tôi đang đến"
      expect(find.byKey(SosPrimaryActions.directionsButtonKey), findsOneWidget);
      expect(find.byKey(SosPrimaryActions.callButtonKey), findsOneWidget);
      expect(find.byKey(SosResponderStatus.ackButtonKey), findsOneWidget);

      // Các nút phụ đã ẩn khỏi bố cục chính
      expect(find.text('Chia sẻ tọa độ'), findsNothing);
      expect(find.text('Mở bản đồ'), findsNothing);
      expect(find.text('Tôi đã hỗ trợ'), findsNothing);
    },
  );

  // 4 & 5: Ack loading, server confirmation, retry on failure, no duplicate responder status
  testWidgets(
    '4-5. Nút Tôi đang đến chống bấm đúp, thử lại khi lỗi, xóa nút sau xác nhận và không lặp trạng thái',
    (tester) async {
      var callCount = 0;
      final firstAttempt = Completer<bool>();
      final secondAttempt = Completer<bool>();

      final state = _TestReceiverState(
        event: _sampleEvent(),
        verifiedSenderUid: 'demo_m1',
        responders: const [
          {'responderUid': 'demo_m3', 'responderName': 'Minh (M3)'},
          {'responderUid': 'demo_m4', 'responderName': 'An (M4)'},
        ],
        ackHandler: (s) async {
          callCount++;
          if (callCount == 1) {
            return firstAttempt.future;
          }
          final ok = await secondAttempt.future;
          if (ok) {
            s.updateResponders([
              ...s.sosResponders,
              {'responderUid': 'demo_m2', 'responderName': 'Trần Thị Lan (M2)'},
            ]);
          }
          return ok;
        },
      );
      addTearDown(state.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: AnimatedBuilder(
              animation: state,
              builder: (_, _) => SosEmergencyBanner(appState: state),
            ),
          ),
        ),
      );
      await tester.pump();

      // Trước khi mình xác nhận: hiện nút "Tôi đang đến" và số người khác bên dưới
      expect(find.text('Tôi đang đến'), findsOneWidget);
      expect(find.text('2 người đang đến hỗ trợ'), findsOneWidget);
      expect(find.textContaining('Bạn đang đến hỗ trợ'), findsNothing);

      // Bấm liên tục 2 lần -> chống bấm đúp, chỉ gọi API 1 lần
      await tester.tap(find.byKey(SosResponderStatus.ackButtonKey));
      await tester.pump();
      await tester.tap(find.byKey(SosResponderStatus.ackButtonKey));
      await tester.pump();
      expect(callCount, 1);
      expect(find.text('Đang xác nhận...'), findsOneWidget);

      // Giả lập thất bại -> giữ nguyên nút để thử lại
      firstAttempt.complete(false);
      await _pumpUi(tester);
      expect(find.text('Tôi đang đến'), findsOneWidget);
      expect(find.textContaining('Bạn và 2 người khác'), findsNothing);

      // Thử lại lần 2 và thành công -> xóa hẳn nút "Tôi đang đến", hiện đúng 1 dòng trạng thái
      await tester.tap(find.byKey(SosResponderStatus.ackButtonKey));
      await tester.pump();
      secondAttempt.complete(true);
      await _pumpUi(tester);

      expect(callCount, 2);
      expect(find.byKey(SosResponderStatus.ackButtonKey), findsNothing);
      expect(find.text('Tôi đang đến'), findsNothing);
      expect(find.text('Bạn và 2 người khác đang đến hỗ trợ'), findsOneWidget);
      // Không hiển thị lặp kiểu cũ
      expect(find.textContaining('Đang tới hỗ trợ:'), findsNothing);
      expect(find.textContaining('Bạn đang tới'), findsNothing);

      // Trường hợp chỉ có duy nhất mình phản hồi -> chỉ hiện "Bạn đang đến hỗ trợ"
      state.updateResponders(const [
        {'responderUid': 'demo_m2', 'responderName': 'Trần Thị Lan (M2)'},
      ]);
      await _pumpUi(tester);
      expect(find.text('Bạn đang đến hỗ trợ'), findsOneWidget);
      expect(find.textContaining('Trần Thị Lan'), findsNothing);
    },
  );

  // 6: Overflow menu complete actions + confirmation dialog + non-destructive dismiss
  testWidgets(
    '6. Menu phụ hoạt động đầy đủ: bản đồ, chia sẻ, sao chép chủ động, ghi âm, người hỗ trợ, xác nhận đã hỗ trợ',
    (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map?)?['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final state = _TestReceiverState(
        event: _sampleEvent(hasAudio: true, audioDurationSec: 12),
        verifiedSenderUid: 'demo_m1',
        hasAudio: true,
        audioDurationSec: 12,
        responders: const [
          {'responderUid': 'demo_m2', 'responderName': 'Trần Thị Lan (M2)'},
        ],
      );
      addTearDown(state.dispose);

      var mapOpened = 0;

      // Khi đang ở màn hình bản đồ -> ẩn "Xem vị trí trên bản đồ"
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: AnimatedBuilder(
              animation: state,
              builder: (_, _) => SosEmergencyBanner(
                appState: state,
                isOnMapScreen: true,
                onOpenMap: () => mapOpened++,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(SosReceiverPanel.moreMenuButtonKey));
      await _pumpUi(tester);
      expect(find.byKey(sosMenuViewMapKey), findsNothing);
      expect(find.byKey(sosMenuShareCoordsKey), findsOneWidget);
      expect(find.byKey(sosMenuCopyCoordsKey), findsOneWidget);
      expect(find.byKey(sosMenuAudioKey), findsOneWidget);
      expect(find.byKey(sosMenuRespondersKey), findsOneWidget);
      expect(find.byKey(sosMenuDismissKey), findsOneWidget);

      // Sao chép tọa độ chỉ thực hiện khi người dùng chủ động bấm
      expect(copiedText, isNull);
      await tester.tap(find.byKey(sosMenuCopyCoordsKey));
      await _pumpUi(tester);
      expect(copiedText, '21.028500, 105.854200');

      // Mở lại khi KHÔNG ở màn hình bản đồ -> hiện "Xem vị trí trên bản đồ"
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: AnimatedBuilder(
              animation: state,
              builder: (_, _) => SosEmergencyBanner(
                appState: state,
                isOnMapScreen: false,
                onOpenMap: () => mapOpened++,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(SosReceiverPanel.moreMenuButtonKey));
      await _pumpUi(tester);
      expect(find.byKey(sosMenuViewMapKey), findsOneWidget);
      await tester.tap(find.byKey(sosMenuViewMapKey));
      await _pumpUi(tester);
      expect(mapOpened, 1);

      // Nghe ghi âm SOS
      await tester.tap(find.byKey(SosReceiverPanel.moreMenuButtonKey));
      await _pumpUi(tester);
      await tester.tap(find.byKey(sosMenuAudioKey));
      await _pumpUi(tester);
      expect(state.isPlayingSosAudio, isTrue);

      // Xem danh sách người đang hỗ trợ
      await tester.tap(find.byKey(SosReceiverPanel.moreMenuButtonKey));
      await _pumpUi(tester);
      await tester.tap(find.byKey(sosMenuRespondersKey));
      await _pumpUi(tester);
      expect(find.text('Người đang đến hỗ trợ'), findsOneWidget);
      expect(find.textContaining('Trần Thị Lan (M2)'), findsOneWidget);
      await tester.tap(find.text('Đóng'));
      await _pumpUi(tester);

      // "Tôi đã hỗ trợ" -> hiện hộp thoại xác nhận -> chỉ ẩn cục bộ, không resolve SOS nạn nhân
      await tester.tap(find.byKey(SosReceiverPanel.moreMenuButtonKey));
      await _pumpUi(tester);
      await tester.tap(find.byKey(sosMenuDismissKey));
      await _pumpUi(tester);
      expect(find.text('Xác nhận đã hỗ trợ?'), findsOneWidget);
      expect(state.dismissedLocally, isFalse);

      await tester.tap(find.byKey(sosDismissConfirmButtonKey));
      await _pumpUi(tester);
      expect(state.dismissedLocally, isTrue);
      expect(state.resolvedOnServer, isFalse);
      expect(state.isSosActive, isFalse);
    },
  );

  // 7 & 8: Collapse / expand & auto-expand on new SOS
  testWidgets(
    '7-8. Thu gọn giữ tên + 2 hành động chính, không xóa/xác nhận SOS; SOS mới tự mở rộng',
    (tester) async {
      final state = _TestReceiverState(
        event: _sampleEvent(
          sosId: 'sos-first',
          senderName: 'Nguyễn Văn Hùng (M1)',
        ),
        verifiedSenderUid: 'demo_m1',
      );
      addTearDown(state.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: AnimatedBuilder(
              animation: state,
              builder: (_, _) => SosEmergencyBanner(appState: state),
            ),
          ),
        ),
      );
      await tester.pump();

      // Thu gọn
      await tester.tap(find.byKey(SosReceiverPanel.collapseButtonKey));
      await _pumpUi(tester);

      expect(find.byKey(SosCompactBanner.compactBannerKey), findsOneWidget);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
      expect(find.byKey(SosCompactBanner.compactDirectionsKey), findsOneWidget);
      expect(find.byKey(SosCompactBanner.compactCallKey), findsOneWidget);
      expect(find.byKey(SosCompactBanner.expandButtonKey), findsOneWidget);
      expect(state.isSosActive, isTrue);
      expect(state.iAmRespondingToSos, isFalse);

      // Không tự đóng sau thời gian trôi qua
      await tester.pump(const Duration(minutes: 2));
      expect(find.byKey(SosCompactBanner.compactBannerKey), findsOneWidget);

      // Mở rộng lại
      await tester.tap(find.byKey(SosCompactBanner.expandButtonKey));
      await _pumpUi(tester);
      expect(find.byKey(SosCompactBanner.compactBannerKey), findsNothing);
      expect(find.text('Tôi đang đến'), findsOneWidget);

      // Thu gọn lại rồi nhận SOS mới -> tự mở rộng
      await tester.tap(find.byKey(SosReceiverPanel.collapseButtonKey));
      await _pumpUi(tester);
      expect(find.byKey(SosCompactBanner.compactBannerKey), findsOneWidget);

      state.updateEvent(
        _sampleEvent(sosId: 'sos-second', senderName: 'Bà Nguyễn Thị Hoa (M5)'),
      );
      await _pumpUi(tester);
      expect(find.byKey(SosCompactBanner.compactBannerKey), findsNothing);
      expect(find.text('Bà Nguyễn Thị Hoa (M5)'), findsOneWidget);
      expect(find.text('Tôi đang đến'), findsOneWidget);
    },
  );

  // 9: No location actions when GPS missing or invalid (0,0 / out-of-bounds)
  for (final coords in const [(0.0, 0.0), (91.0, 105.0), (21.0, 181.0)]) {
    testWidgets(
      '9. Không hiển thị hành động vị trí khi thiếu GPS (${coords.$1}, ${coords.$2})',
      (tester) async {
        final state = _TestReceiverState(
          event: _sampleEvent(
            lat: coords.$1,
            lng: coords.$2,
            batteryLevel: null,
          ),
          verifiedSenderUid: 'demo_m1',
        );
        addTearDown(state.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: SosEmergencyBanner(appState: state, isOnMapScreen: false),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(SosPrimaryActions.directionsButtonKey), findsNothing);
        expect(find.text('Chỉ đường'), findsNothing);
        expect(find.byKey(SosPrimaryActions.callButtonKey), findsOneWidget);
        expect(find.textContaining('%'), findsNothing);

        await tester.tap(find.byKey(SosReceiverPanel.moreMenuButtonKey));
        await _pumpUi(tester);
        expect(find.byKey(sosMenuViewMapKey), findsNothing);
        expect(find.byKey(sosMenuShareCoordsKey), findsNothing);
        expect(find.byKey(sosMenuCopyCoordsKey), findsNothing);
      },
    );
  }

  // 10: Never call wrong member with identical display name; refuse when UID missing
  testWidgets(
    '10. Không gọi nhầm thành viên trùng tên và không gọi khi thiếu UID đã xác thực',
    (tester) async {
      final calledUids = <String>[];
      final dupMembers = const [
        FamilyMemberItem(
          id: 'demo_m1',
          name: 'Nguyễn Văn Hùng',
          relation: 'Bố',
          avatarColor: Color(0xFF5145CB),
        ),
        FamilyMemberItem(
          id: 'demo_m9',
          name: 'Nguyễn Văn Hùng',
          relation: 'Chú',
          avatarColor: Color(0xFF087A55),
        ),
      ];

      final state = _TestReceiverState(
        event: _sampleEvent(
          sosId: 'sos-dup-name',
          senderName: 'Nguyễn Văn Hùng',
          senderUid: 'demo_m9',
        ),
        verifiedSenderUid: 'demo_m9',
        myUid: 'demo_m2',
        members: dupMembers,
      );
      addTearDown(state.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SosEmergencyBanner(
              appState: state,
              onStartVoiceCall: (uid, _, _) async => calledUids.add(uid),
            ),
          ),
        ),
      );
      await tester.pump();

      // Không tự động gọi khi vừa nhận SOS
      expect(calledUids, isEmpty);

      // Bấm Gọi -> gọi đúng demo_m9, tuyệt đối không gọi demo_m1
      await tester.tap(find.byKey(SosPrimaryActions.callButtonKey));
      await _pumpUi(tester);
      expect(calledUids, ['demo_m9']);

      // Khi chưa xác định được UID -> không gọi và hiển thị giải thích ngắn gọn
      final stateNoUid = _TestReceiverState(
        event: _sampleEvent(
          sosId: 'sos-no-uid',
          senderName: 'Nguyễn Văn Hùng',
          senderUid: null,
        ),
        verifiedSenderUid: null,
        myUid: 'demo_m2',
        members: dupMembers,
      );
      addTearDown(stateNoUid.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SosEmergencyBanner(
              appState: stateNoUid,
              onStartVoiceCall: (uid, _, _) async => calledUids.add(uid),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Chưa xác định được UID'), findsOneWidget);
      await tester.tap(find.byKey(SosPrimaryActions.callButtonKey));
      await _pumpUi(tester);
      // Không tăng cuộc gọi nào
      expect(calledUids, ['demo_m9']);
    },
  );

  // 11: Contrast check (no white-on-white in Light/Dark themes + Countdown cancel)
  for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
    testWidgets(
      '11. Độ tương phản rõ ràng, không chữ trắng trên nền trắng (${theme.brightness})',
      (tester) async {
        final state = _TestReceiverState(
          event: _sampleEvent(),
          verifiedSenderUid: 'demo_m1',
        );
        addTearDown(state.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(body: SosEmergencyBanner(appState: state)),
          ),
        );
        await tester.pump();

        final directionsBtn = tester.widget<FilledButton>(
          find.byKey(SosPrimaryActions.directionsButtonKey),
        );
        final dirBg = directionsBtn.style!.backgroundColor!.resolve({})!;
        final dirFg = directionsBtn.style!.foregroundColor!.resolve({})!;
        expect(_contrastRatio(dirBg, dirFg), greaterThan(4.5));

        final callBtn = tester.widget<FilledButton>(
          find.byKey(SosPrimaryActions.callButtonKey),
        );
        final callBg = callBtn.style!.backgroundColor!.resolve({})!;
        final callFg = callBtn.style!.foregroundColor!.resolve({})!;
        expect(_contrastRatio(callBg, callFg), greaterThan(4.5));

        // Kiểm tra thêm nút HỦY trên SosCountdownScreen
        var confirmed = 0;
        var cancelled = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: SosCountdownScreen(
              onConfirm: () => confirmed++,
              onCancel: () => cancelled++,
            ),
          ),
        );
        final cancelBtn = tester.widget<OutlinedButton>(
          find.bySubtype<OutlinedButton>(),
        );
        final cBg = cancelBtn.style!.backgroundColor!.resolve({})!;
        final cFg = cancelBtn.style!.foregroundColor!.resolve({})!;
        expect(_contrastRatio(cBg, cFg), greaterThan(4.5));
        await tester.tap(find.text('HỦY'));
        await tester.pump(const Duration(seconds: 4));
        expect(cancelled, 1);
        expect(confirmed, 0);
      },
    );
  }

  // 12: Responsive matrix — 4 screen sizes x Light/Dark x 1.0/1.3/1.5 text scale, expanded & collapsed
  final viewports = <Size>[
    const Size(320, 568),
    const Size(360, 800),
    const Size(390, 844),
    const Size(412, 915),
  ];
  for (final size in viewports) {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final scale in [1.0, 1.3, 1.5]) {
        testWidgets(
          '12. Không RenderFlex overflow tại ${size.width.toInt()}x${size.height.toInt()} ${brightness.name} scale ${scale}x',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final state = _TestReceiverState(
              event: _sampleEvent(
                senderName: 'Nguyễn Văn Hùng Gia Đình An Toàn (M1)',
              ),
              verifiedSenderUid: 'demo_m1',
            );
            addTearDown(state.dispose);

            await tester.pumpWidget(
              MaterialApp(
                theme: brightness == Brightness.dark
                    ? AppTheme.darkTheme
                    : AppTheme.lightTheme,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Scaffold(body: SosEmergencyBanner(appState: state)),
              ),
            );
            await tester.pump();
            expect(tester.takeException(), isNull);

            // Kiểm tra luôn chế độ thu gọn không overflow
            await tester.tap(find.byKey(SosReceiverPanel.collapseButtonKey));
            await _pumpUi(tester);
            expect(
              find.byKey(SosCompactBanner.compactBannerKey),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  // 13: Sender resolves -> alert disappears above nested routes & late stale packet cannot resurrect
  testWidgets(
    '13. Cảnh báo nổi trên nested route, kết thúc khi người gửi an toàn và chặn gói tin cũ đến muộn',
    (tester) async {
      final state = AppState();
      addTearDown(state.dispose);
      final nav = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            navigatorKey: nav,
            theme: AppTheme.lightTheme,
            home: const Scaffold(),
            builder: (_, child) => MessengerNotificationOverlay(child: child!),
          ),
        ),
      );
      nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Nhật ký')),
        ),
      );
      await _pumpUi(tester);

      // Trạng thái A: nhận thông báo gia đình
      state.simulateFamilyAlert(notice('1'));
      await tester.pump();
      expect(find.text('SOS KHẨN CẤP'), findsOneWidget);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);

      // Người gửi xác nhận an toàn -> biến mất
      state.simulateFamilyAlert(notice('1', type: 'sos_resolved'));
      await tester.pump();
      expect(find.text('SOS KHẨN CẤP'), findsNothing);
      expect(find.text('Nhật ký'), findsOneWidget);

      // Gói tin realtime cũ của cùng sosId đến muộn -> tuyệt đối không bật lại
      final key = Uint8List.fromList(List<int>.filled(32, 7));
      final stalePayload = await SosService().encryptEvent(
        event: _sampleEvent(sosId: '1', timestamp: DateTime.now()),
        key: key,
      );
      final resurrected = await state.receiveIncomingSos(
        encryptedEventBase64: stalePayload.encryptedEvent,
        encryptedLocationBase64: stalePayload.encryptedLocation,
        key: key,
        senderUid: 'demo_m1',
      );
      expect(resurrected, isNull);
      await tester.pump();
      expect(find.text('SOS KHẨN CẤP'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    },
  );

  // 14: Two different SOS events do not overwrite or delete each other; deduplication with FamilyAlert
  test('14. Hai SOS từ hai thành viên khác nhau không ghi đè/xóa nhầm nhau và không tạo 2 khung trùng sosId', () async {
    final state = AppState();
    addTearDown(state.dispose);
    final key = Uint8List.fromList(List<int>.filled(32, 9));
    final sosService = SosService();

    // Thông báo gia đình cho sos-a đến trước, sau đó chi tiết SOS của sos-a đến -> không trùng
    state.simulateFamilyAlert(notice('sos-a', childUid: 'demo_m1'));
    expect(state.pendingEmergency, isNotNull);

    final pA = await sosService.encryptEvent(
      event: _sampleEvent(
        sosId: 'sos-a',
        senderName: 'Nguyễn Văn Hùng (M1)',
        senderUid: 'demo_m1',
        timestamp: DateTime.now(),
      ),
      key: key,
    );
    await state.receiveIncomingSos(
      encryptedEventBase64: pA.encryptedEvent,
      encryptedLocationBase64: pA.encryptedLocation,
      key: key,
      senderUid: 'demo_m1',
    );
    expect(state.pendingEmergency, isNull);
    expect(state.activeSos?.sosId, 'sos-a');
    expect(state.activeSosSenderUid, 'demo_m1');

    // Thông báo thông thường không ghi đè SOS
    state.simulateFamilyAlert(notice('task-1', type: 'task_done'));
    expect(state.activeSos?.sosId, 'sos-a');

    // SOS thứ 2 từ thành viên khác (demo_m5) -> cả 2 được giữ trong hàng đợi
    final pB = await sosService.encryptEvent(
      event: _sampleEvent(
        sosId: 'sos-b',
        senderName: 'Bà Nguyễn Thị Hoa (M5)',
        senderUid: 'demo_m5',
        timestamp: DateTime.now(),
      ),
      key: key,
    );
    await state.receiveIncomingSos(
      encryptedEventBase64: pB.encryptedEvent,
      encryptedLocationBase64: pB.encryptedLocation,
      key: key,
      senderUid: 'demo_m5',
    );
    expect(state.activeIncomingSosEvents.length, 2);
    expect(state.activeSos?.sosId, 'sos-b');
    expect(state.activeSosSenderUid, 'demo_m5');

    // Giải quyết sos-b -> sos-a vẫn còn hoạt động, không bị xóa nhầm
    state.clearIncomingSos('sos-b');
    expect(state.activeIncomingSosEvents.length, 1);
    expect(state.activeSos?.sosId, 'sos-a');
    expect(state.activeSosSenderUid, 'demo_m1');

    // Gói tin cũ của sos-b không được quay lại
    final lateB = await state.receiveIncomingSos(
      encryptedEventBase64: pB.encryptedEvent,
      encryptedLocationBase64: pB.encryptedLocation,
      key: key,
      senderUid: 'demo_m5',
    );
    expect(lateB, isNull);
    expect(state.activeSos?.sosId, 'sos-a');

    // Xác nhận đã hỗ trợ sos-a cục bộ -> hết cảnh báo
    state.dismissIncomingSos(sosId: 'sos-a');
    expect(state.isSosActive, isFalse);
    expect(state.activeIncomingSosEvents, isEmpty);
  });

  // FamilyAlert drill stays separate from emergency
  test('Diễn tập SOS tách biệt hoàn toàn khỏi cảnh báo khẩn cấp thật', () {
    final state = AppState();
    addTearDown(state.dispose);
    state.simulateFamilyAlert(notice('drill-1', type: 'sos_drill'));
    expect(state.pendingEmergency, isNull);
  });

  // FamilyEmergencyPanel collapse + new alert auto-expand + menu details
  testWidgets(
    'FamilyEmergencyPanel thu gọn, tự mở khi có cảnh báo mới và giữ hành động Xem cảnh báo gia đình',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var opened = 0;
      Widget panel(String id) => MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: FamilyEmergencyPanel(
            alert: FamilyAlert.fromJson(notice(id)),
            onDetails: () => opened++,
          ),
        ),
      );

      await tester.pumpWidget(panel('fam-1'));
      await tester.tap(find.byKey(SosReceiverPanel.collapseButtonKey));
      await _pumpUi(tester);
      expect(find.byKey(SosCompactBanner.compactBannerKey), findsOneWidget);

      await tester.pumpWidget(panel('fam-2'));
      await _pumpUi(tester);
      expect(find.byKey(SosCompactBanner.compactBannerKey), findsNothing);

      await tester.tap(find.byKey(SosReceiverPanel.moreMenuButtonKey));
      await _pumpUi(tester);
      await tester.tap(find.byKey(sosMenuFamilyAlertsKey));
      await _pumpUi(tester);
      expect(opened, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
