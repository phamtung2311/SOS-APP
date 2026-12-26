import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../data/models/family.dart';
import '../../data/services/backend_api_client.dart';
import 'location_access_log_screen.dart';

String ageLabel(FamilyMember member) => switch (member.ageGroup) {
  AgeGroup.supervised => 'Dưới 16 tuổi',
  AgeGroup.flexible => '16–17 tuổi',
  AgeGroup.independent => 'Từ 18 tuổi',
  AgeGroup.unknown => 'Chưa có ngày sinh',
};

class GuardianPrivacyScreen extends StatefulWidget {
  const GuardianPrivacyScreen({super.key});
  @override
  State<GuardianPrivacyScreen> createState() => _PrivacyState();
}

class _PrivacyState extends State<GuardianPrivacyScreen> {
  late AppState app;
  String? uid, dob, error;
  bool busy = false;
  Map own = const {};
  List requests = const [];
  StreamSubscription? updates;
  String get base => '/api/families/${app.myFamily?.id}';
  @override
  void initState() {
    super.initState();
    app = AppScope.read(context);
    uid = app.currentUserUid;
    updates = app.realtimeService?.events('family:privacy').listen((_) {
      if (mounted && !busy) unawaited(load());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) load();
    });
  }

  @override
  void dispose() {
    updates?.cancel();
    super.dispose();
  }

  Future<void> load([Future<void> Function()? change]) async {
    if (busy || uid == null || uid != app.currentUserUid) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (change != null) {
        await change();
      } else {
        await app.refreshFamilyData();
      }
      if (!mounted || uid != app.currentUserUid) return;
      final profile = await app.privacyRequest('/api/users/me');
      final data = app.myFamily == null
          ? <String, dynamic>{}
          : await app.privacyRequest('$base/location-break');
      if (!mounted || uid != app.currentUserUid) return;
      dob = profile['user']?['birthDate'] as String?;
      own = data['own'] as Map? ?? const {};
      app.privacyNotice = null;
      requests = data['requests'] as List? ?? const [];
      if (change != null)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Đã cập nhật trên máy chủ.')),
        );
    } catch (e) {
      error = e is BackendApiException && e.statusCode < 500
          ? e.message
          : 'Chưa xác minh được thay đổi. Kiểm tra mạng và tải lại.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> send(
    String path,
    Map<String, dynamic> body, {
    bool put = false,
  }) => load(() async {
    await app.privacyRequest(path, body: body, put: put);
  });

  Future<void> action(
    String name, {
    int? minutes,
    Map? request,
  }) => send('$base/location-break', {
    'action': name,
    'minutes': ?minutes,
    if (request != null) ...{'uid': request['uid'], 'requestId': request['id']},
  });

  Future<bool> confirm(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Quay lại'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Đồng ý'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> pickDate([FamilyMember? child]) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: now,
      initialDate: child == null ? DateTime.tryParse(dob ?? '') : null,
      initialDatePickerMode: DatePickerMode.year,
      helpText: child == null
          ? 'Ngày sinh của bạn'
          : 'Nhập ngày sinh của ${child.displayName}',
      cancelText: 'Hủy',
      confirmText: 'Tiếp tục',
    );
    if (d == null || !mounted) return;
    if (!await confirm(
      'Ngày ${d.day}/${d.month}/${d.year}',
      child == null
          ? 'Ngày sinh dùng để tính quyền chia sẻ. Bạn sẽ bị giới hạn số lần sửa. Đây là thông tin tự khai.'
          : 'Chỉ xác nhận nếu đây là ngày sinh thực của con. Bạn không thể thay đổi ngày sinh của con.',
    ))
      return;
    if (!mounted) return;
    await send(
      child == null
          ? '/api/users/me/birth-date'
          : '$base/members/${child.uid}/birth-date/confirm',
      {'birthDate': d.toIso8601String().split('T').first},
      put: child == null,
    );
  }

  Widget row(IconData icon, String title, String hint, VoidCallback? tap) =>
      ListTile(
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(title),
        subtitle: hint.isEmpty ? null : Text(hint),
        trailing: tap == null ? null : const Icon(Icons.chevron_right),
        onTap: tap,
      );
  Widget section(String label, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 20, 0, 6),
        child: Text(label, style: Theme.of(context).textTheme.titleSmall),
      ),
      Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (uid != state.currentUserUid)
      return const Scaffold(
        body: Center(child: Text('Tài khoản đã thay đổi.')),
      );
    final me = state.ownMembership;
    final family = state.myFamily;
    final policy = me?.guardianPolicy;
    final locked = policy?.requiresGuardianApprovalForRoutinePause == true;
    final guardian = family?.memberByUid(me?.guardianUid ?? '');
    final pending = own['mode'] == 'request';
    final paused = me?.locationPaused == true;
    final day = dob?.split('-').reversed.join('/');
    final end = me?.pauseUntil;
    final title = paused
        ? (own['mode'] == 'sos'
              ? 'Chỉ khi phát SOS'
              : own['mode'] == 'off'
              ? 'Đã dừng chia sẻ'
              : 'Đang tạm dừng')
        : state.routinePaused
        ? 'Đã giới hạn chia sẻ'
        : me?.isGhost == true
        ? 'Đang ẩn vị trí'
        : 'Chia sẻ trong gia đình';
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Quyền riêng tư & Giám hộ',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
            tooltip: 'Tải lại',
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: AbsorbPointer(
                absorbing: busy,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                  children: [
                    section('Hồ sơ của bạn', [
                      row(
                        Icons.cake_outlined,
                        day ?? 'Bổ sung ngày sinh',
                        me == null
                            ? 'Dùng để xác định nhóm tuổi'
                            : ageLabel(me),
                        policy?.isBirthDateConfirmed == true
                            ? null
                            : () => pickDate(),
                      ),
                      if (me != null)
                        row(
                          Icons.shield_outlined,
                          locked
                              ? 'Đang được giám hộ'
                              : policy?.hasConfirmedGuardian == true
                              ? 'Giám hộ linh hoạt'
                              : me.ageGroup == AgeGroup.independent
                              ? 'Quyền riêng tư độc lập'
                              : 'Chưa có giám hộ bắt buộc',
                          guardian == null
                              ? 'Bạn luôn có thể phát SOS.'
                              : 'Người giám hộ: ${guardian.displayName}',
                          null,
                        ),
                    ]),
                    if (me != null && family != null) ...[
                      if (me.guardianStatus == 'pending' && guardian != null)
                        section('Lời mời giám hộ', [
                          row(
                            Icons.person_outline,
                            guardian.displayName,
                            'Đồng ý cho người này xem vị trí. Nếu dưới 16 tuổi và đã xác nhận ngày sinh, tạm dừng thông thường cần được duyệt.',
                            null,
                          ),
                          Wrap(
                            children: [
                              for (final accept in [false, true])
                                TextButton(
                                  onPressed: () => send(
                                    '/api/users/circle/${guardian.uid}/guardian-respond',
                                    {'accept': accept},
                                  ),
                                  child: Text(accept ? 'Đồng ý' : 'Từ chối'),
                                ),
                            ],
                          ),
                        ]),
                      if (requests.isNotEmpty)
                        section('Chờ bạn duyệt', [
                          for (final r in requests)
                            ListTile(
                              title: Text(
                                family.memberByUid(r['uid'])?.displayName ??
                                    'Thành viên',
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Xin tạm dừng ${r['minutes']} phút'),
                                  Wrap(
                                    children: [
                                      for (final yes in [false, true])
                                        TextButton(
                                          onPressed: () => action(
                                            yes ? 'approve' : 'deny',
                                            request: r,
                                          ),
                                          child: Text(
                                            yes ? 'Đồng ý' : 'Từ chối',
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                        ]),
                      section('Vị trí thường ngày', [
                        row(
                          Icons.location_on_outlined,
                          title,
                          end != null
                              ? 'Đến ${familyDateTimeLabel(end)}'
                              : me.hideEmergencyPosition
                              ? 'SOS mới vẫn được gửi, không kèm tọa độ từ ứng dụng.'
                              : 'Khi phát SOS hoặc bật Check-in, vị trí có thể được gửi cho gia đình.',
                          null,
                        ),
                        if (paused || pending)
                          row(
                            Icons.play_arrow_rounded,
                            pending
                                ? 'Rút yêu cầu (${own['minutes']} phút)'
                                : 'Kết thúc tạm dừng',
                            '',
                            () => action('resume'),
                          )
                        else if (state.routinePaused)
                          row(
                            Icons.location_on_outlined,
                            'Bật chia sẻ thường ngày',
                            'Cho phép gia đình xem vị trí của bạn.',
                            () async {
                              if (await confirm(
                                    'Bật chia sẻ?',
                                    'Gia đình sẽ có thể xem vị trí thường ngày của bạn.',
                                  ) &&
                                  mounted) {
                                await load(app.restoreRoutineSharing);
                              }
                            },
                          )
                        else ...[
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  locked
                                      ? 'Xin phép tạm dừng'
                                      : policy?.notifyGuardianOnRoutinePause ==
                                            true
                                      ? 'Tạm dừng và báo người giám hộ'
                                      : 'Tạm dừng chia sẻ',
                                ),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    for (final n in [
                                      30,
                                      60,
                                      180,
                                      if (!locked) 0,
                                    ])
                                      ActionChip(
                                        label: Text(
                                          n == 0
                                              ? 'Đến khi bật lại'
                                              : n == 30
                                              ? '30 phút'
                                              : '${n ~/ 60} giờ',
                                        ),
                                        onPressed: () =>
                                            action('pause', minutes: n),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (policy?.canUseEmergencyOnlySharing == true)
                            row(
                              Icons.sos_rounded,
                              'Chỉ chia sẻ khi phát SOS',
                              'Áp dụng cả SOS do quá hạn Check-in.',
                              () => action('sos'),
                            ),
                        ],
                        if (!me.hideEmergencyPosition)
                          row(Icons.location_off_outlined, 'Dừng chia sẻ vì an toàn cá nhân', 'Không cần chờ duyệt. Người khác có thể nhận ra vị trí đã ngừng cập nhật.', () async {
                            if (await confirm(
                                  'Dừng chia sẻ vị trí?',
                                  'SOS vẫn hoạt động. Vị trí và dữ liệu đã gửi, kể cả phiên Check-in cũ, không thể thu hồi. Thao tác này cần kết nối mạng.',
                                ) &&
                                mounted)
                              await action('safety');
                          }),
                        row(
                          Icons.history,
                          'Ai đã xem vị trí của tôi',
                          '',
                          () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const LocationAccessLogScreen(),
                            ),
                          ),
                        ),
                      ]),
                      if (family.iAmParent)
                        for (final child in family.members.where(
                          (m) => m.isChild && m.uid != uid,
                        ))
                          section(child.displayName, [
                            if (child.ageGroup == AgeGroup.independent ||
                                child.ageGroup == AgeGroup.unknown)
                              row(
                                Icons.person_outline,
                                ageLabel(child),
                                child.ageGroup == AgeGroup.independent
                                    ? 'Thành viên tự quản lý chia sẻ.'
                                    : 'Thành viên cần tự khai ngày sinh.',
                                null,
                              )
                            else ...[
                              row(
                                Icons.event_available,
                                ageLabel(child),
                                child.guardianPolicy?.isBirthDateConfirmed ==
                                        true
                                    ? 'Đã xác nhận ngày sinh'
                                    : 'Nhập ngày sinh để đối chiếu',
                                child.guardianPolicy?.isBirthDateConfirmed ==
                                        true
                                    ? null
                                    : () => pickDate(child),
                              ),
                              if (child.guardianUid == null)
                                row(
                                  Icons.shield_outlined,
                                  'Mời thiết lập giám hộ',
                                  'Cần sự đồng ý của con',
                                  () => send(
                                    '/api/users/circle/${child.uid}/guardian-request',
                                    {},
                                  ),
                                )
                              else if (child.guardianUid == uid)
                                row(
                                  Icons.shield_outlined,
                                  child.guardianStatus == 'pending'
                                      ? 'Đang chờ con đồng ý'
                                      : 'Đã thiết lập giám hộ',
                                  '',
                                  null,
                                ),
                            ],
                          ]),
                    ] else
                      const Text(
                        'Tham gia gia đình để quản lý chia sẻ vị trí.',
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
