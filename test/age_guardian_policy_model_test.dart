import 'package:flutter/material.dart';
import 'package:sos_safe_family/presentation/screens/guardian_privacy_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';

class _PolicyMockApi implements BackendApiClient {
  _PolicyMockApi(this.familyPayload);

  final Map<String, dynamic> familyPayload;

  @override
  Future<Map<String, dynamic>> get(String path) async {
    return switch (path) {
      '/api/families/me' => {
        'families': [familyPayload],
      },
      '/api/families/fam_p1/alerts' => {'alerts': const []},
      '/api/families/fam_p1/tasks' => {'tasks': const []},
      '/api/families/fam_p1/protection-health' => {'members': const []},
      '/api/families/fam_p1/elder-checkin/today' => {'checkins': const []},
      '/api/families/invitations/incoming' => {'invitations': const []},
      '/api/families/fam_p1/invitations' => {'invitations': const []},
      _ => {'ok': true},
    };
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async => {'ok': true};

  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async => {'ok': true};

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) async => {'ok': true};

  @override
  Future<void> delete(String path) async {}
}

class _ScreenState extends AppState {
  _ScreenState(BackendApiClient api) : super(apiClient: api);
  @override
  String get currentUserUid => 'kid';
  @override
  FamilyMember? get ownMembership => myFamily?.memberByUid('kid');
}

void main() {
  for (final group in ['supervised', 'flexible', 'independent']) {
    testWidgets('Quyền chia sẻ trên màn hình $group', (tester) async {
      final state = _ScreenState(
        _PolicyMockApi({
          'id': 'fam_p1',
          'myRole': 'child',
          'name': 'Nhà',
          'members': [
            {
              'uid': 'kid',
              'displayName': 'Lan',
              'role': 'child',
              'ageGroup': group,
              'guardianPolicy': {
                'ageGroup': group,
                'supervisionMode': group,
                'requiresGuardianApprovalForRoutinePause':
                    group == 'supervised',
                'notifyGuardianOnRoutinePause': group == 'flexible',
                'canUseEmergencyOnlySharing': group == 'independent',
              },
            },
          ],
        }),
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: const MaterialApp(home: GuardianPrivacyScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('30 phút'), findsOneWidget);
      expect(
        find.text('Xin phép tạm dừng'),
        group == 'supervised' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Tạm dừng và báo người giám hộ'),
        group == 'flexible' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Chỉ chia sẻ khi phát SOS'),
        group == 'independent' ? findsOneWidget : findsNothing,
      );
      expect(find.text('Dừng chia sẻ vì an toàn cá nhân'), findsOneWidget);
    });
  }

  group('Flutter AgeGroup & MemberGuardianPolicy Models (Giai đoạn 1/3)', () {
    test('parse đầy đủ 4 trạng thái supervised, flexible, independent, unknown và elder_support từ server', () {
      final supervised = FamilyMember.fromJson({
        'uid': 'kid_15',
        'displayName': 'Bé Minh',
        'role': 'child',
        'relation': 'Con trai',
        'ageGroup': 'supervised',
        'guardianUid': 'dad_1',
        'guardianStatus': 'accepted',
        'guardianLocked': true,
        'guardianPolicy': {
          'ageGroup': 'supervised',
          'supervisionMode': 'supervised',
          'birthDateStatus': 'guardian_confirmed',
          'isBirthDateConfirmed': true,
          'hasConfirmedGuardian': true,
          'guardianUid': 'dad_1',
          'effectiveGuardianLocked': true,
          'canManageOwnLocationSharing': false,
          'requiresGuardianApprovalForRoutinePause': true,
          'notifyGuardianOnRoutinePause': true,
          'treatApprovedPauseAsSignalLoss': false,
          'canPauseForPersonalSafety': true,
          'canUseEmergencyOnlySharing': false,
          'emergencyOnlySharing': false,
          'canSendSos': true,
        },
      });
      expect(supervised.ageGroup, AgeGroup.supervised);
      expect(
        supervised.effectiveGuardianPolicy.supervisionMode,
        SupervisionMode.supervised,
      );
      expect(
        supervised.effectiveGuardianPolicy.birthDateStatus,
        BirthDateVerificationStatus.guardianConfirmed,
      );
      expect(supervised.guardianLocked, isTrue);
      expect(
        supervised.effectiveGuardianPolicy.canManageOwnLocationSharing,
        isFalse,
      );
      expect(
        supervised
            .effectiveGuardianPolicy
            .requiresGuardianApprovalForRoutinePause,
        isTrue,
      );
      expect(supervised.effectiveGuardianPolicy.canSendSos, isTrue);

      final flexible = FamilyMember.fromJson({
        'uid': 'teen_16',
        'displayName': 'Lan 16',
        'role': 'child',
        'relation': 'Con gái',
        'ageGroup': 'flexible',
        'guardianPolicy': {
          'ageGroup': 'flexible',
          'supervisionMode': 'flexible',
          'birthDateStatus': 'guardian_confirmed',
          'isBirthDateConfirmed': true,
          'hasConfirmedGuardian': true,
          'guardianUid': 'dad_1',
          'effectiveGuardianLocked': false,
          'canManageOwnLocationSharing': true,
          'requiresGuardianApprovalForRoutinePause': false,
          'notifyGuardianOnRoutinePause': true,
          'canUseEmergencyOnlySharing': false,
          'canSendSos': true,
        },
      });
      expect(flexible.ageGroup, AgeGroup.flexible);
      expect(
        flexible.effectiveGuardianPolicy.supervisionMode,
        SupervisionMode.flexible,
      );
      expect(flexible.guardianLocked, isFalse);
      expect(
        flexible.effectiveGuardianPolicy.canManageOwnLocationSharing,
        isTrue,
      );
      expect(
        flexible
            .effectiveGuardianPolicy
            .requiresGuardianApprovalForRoutinePause,
        isFalse,
      );
      expect(
        flexible.effectiveGuardianPolicy.notifyGuardianOnRoutinePause,
        isTrue,
      );

      final independentChild = FamilyMember.fromJson({
        'uid': 'adult_25',
        'displayName': 'Anh Tuấn',
        'role': 'child',
        'relation': 'Con trai',
        'ageGroup': 'independent',
        // Dù bản ghi cũ từng có guardianLocked=true, chính sách server trả effectiveGuardianLocked=false
        'guardianLocked': true,
        'guardianPolicy': {
          'ageGroup': 'independent',
          'supervisionMode': 'independent',
          'birthDateStatus': 'self_declared',
          'effectiveGuardianLocked': false,
          'canManageOwnLocationSharing': true,
          'requiresGuardianApprovalForRoutinePause': false,
          'canUseEmergencyOnlySharing': true,
          'emergencyOnlySharing': true,
          'canSendSos': true,
        },
      });
      expect(independentChild.isChild, isTrue);
      expect(independentChild.ageGroup, AgeGroup.independent);
      expect(independentChild.guardianLocked, isFalse);
      expect(independentChild.emergencyOnlySharing, isTrue);
      expect(
        independentChild.effectiveGuardianPolicy.canUseEmergencyOnlySharing,
        isTrue,
      );
      expect(independentChild.effectiveGuardianPolicy.canSendSos, isTrue);

      final elder = FamilyMember.fromJson({
        'uid': 'elder_72',
        'displayName': 'Bà Nội',
        'role': 'elder',
        'relation': 'Bà',
        'ageGroup': 'independent',
        'guardianPolicy': {
          'ageGroup': 'independent',
          'supervisionMode': 'elder_support',
          'hasConfirmedGuardian': true,
          'guardianUid': 'dad_1',
          'effectiveGuardianLocked': true,
          'canManageOwnLocationSharing': false,
          'canSendSos': true,
        },
      });
      expect(elder.isElder, isTrue);
      expect(
        elder.effectiveGuardianPolicy.supervisionMode,
        SupervisionMode.elderSupport,
      );
      expect(elder.guardianLocked, isTrue);
    });

    test('TEST 15 (Flutter): phản hồi cũ thiếu ageGroup và guardianPolicy vẫn parse an toàn về unknown, không tự suy đoán tuổi trẻ em', () {
      final legacyChild = FamilyMember.fromJson({
        'uid': 'legacy_child',
        'displayName': 'Con Cũ',
        'role': 'child',
        'relation': 'Con',
      });
      expect(legacyChild.ageGroup, AgeGroup.unknown);
      expect(legacyChild.guardianPolicy, isNull);
      expect(
        legacyChild.effectiveGuardianPolicy.supervisionMode,
        SupervisionMode.unknown,
      );
      expect(legacyChild.guardianLocked, isFalse);
      expect(
        legacyChild.effectiveGuardianPolicy.canManageOwnLocationSharing,
        isTrue,
      );
      expect(
        legacyChild.effectiveGuardianPolicy.canUseEmergencyOnlySharing,
        isFalse,
      );
      expect(legacyChild.effectiveGuardianPolicy.canSendSos, isTrue);
    });

    test('AppState tôn trọng quyền riêng tư độc lập từ server cho thành viên 25 tuổi giữ vai trò child', () async {
      const adultChildUid = 'AdultChildUid1234567890123';
      const parentUid = 'ParentUid12345678901234567';
      final api = _PolicyMockApi({
        'id': 'fam_p1',
        'name': 'Gia đình Chính Sách',
        'myRole': 'child',
        'members': [
          {
            'uid': parentUid,
            'displayName': 'Bố Hùng',
            'role': 'parent',
            'relation': 'Bố',
            'ageGroup': 'independent',
          },
          {
            'uid': adultChildUid,
            'displayName': 'Con 25 Tuổi',
            'role': 'child',
            'relation': 'Con trai',
            'ageGroup': 'independent',
            'guardianPolicy': {
              'ageGroup': 'independent',
              'supervisionMode': 'independent',
              'effectiveGuardianLocked': false,
              'canManageOwnLocationSharing': true,
              'requiresGuardianApprovalForRoutinePause': false,
              'canUseEmergencyOnlySharing': true,
              'emergencyOnlySharing': true,
              'canSendSos': true,
            },
          },
        ],
      });

      final state = AppState(apiClient: api);
      addTearDown(state.dispose);
      await state.refreshFamilyData();

      final member = state.myFamily!.memberByUid(adultChildUid)!;
      expect(member.isChild, isTrue);
      expect(member.ageGroup, AgeGroup.independent);
      expect(member.guardianLocked, isFalse);
      expect(state.isLocationLockedByGuardian, isFalse);
    });
  });
}
