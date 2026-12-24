import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/trust_circle.dart';
import 'package:sos_safe_family/data/services/trust_circle_service.dart';

/// Màn hình Vòng tin cậy (R4.5):
/// - Cho phép thêm Hàng xóm / Họ hàng ngoài gia đình
/// - Chỉ cấp quyền xem vị trí E2EE khi có SOS khẩn cấp & tự hết hạn (TTL)
/// - Hiển thị SOS Feed từ những người tin cậy bạn, lời mời đến, và quản lý thu hồi
class TrustCircleScreen extends StatefulWidget {
  const TrustCircleScreen({super.key});

  @override
  State<TrustCircleScreen> createState() => _TrustCircleScreenState();
}

class _TrustCircleScreenState extends State<TrustCircleScreen> {
  final _emailCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  String _relationship = 'Hàng xóm';
  int _ttlMinutes = 120;
  bool _submitting = false;

  final Map<String, DecryptedTrustedSosLocation> _decryptedBySosId =
      <String, DecryptedTrustedSosLocation>{};
  final Map<String, String> _decryptErrorBySosId = <String, String>{};

  static const List<String> _relationships = <String>[
    'Hàng xóm',
    'Họ hàng',
    'Bạn thân',
    'Bảo vệ',
  ];

  static const List<int> _ttlOptions = <int>[60, 120, 240];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).refreshTrustCircle();
    });
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.danger : AppColors.safeGreen,
      ),
    );
  }

  Future<void> _submitInvite(AppState state) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final err = await state.inviteTrustContact(
        trustedEmail: _emailCtrl.text.trim(),
        contactName: _nameCtrl.text.trim(),
        relationshipLabel: _relationship,
        defaultTtlMinutes: _ttlMinutes,
      );
      if (!mounted) return;
      if (err != null) {
        _showMsg(err, isError: true);
      } else {
        _emailCtrl.clear();
        _nameCtrl.clear();
        _showMsg('Đã gửi lời mời tham gia Vòng tin cậy');
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _decryptGrant(
    AppState state,
    TrustCircleSosGrant grant,
  ) async {
    try {
      final loc = await state.trustCircleService.decryptTrustedSosLocation(
        grant,
      );
      if (!mounted) return;
      setState(() {
        _decryptErrorBySosId.remove(grant.sosId);
        if (loc != null) {
          _decryptedBySosId[grant.sosId] = loc;
        } else {
          _decryptErrorBySosId[grant.sosId] =
              'Tín hiệu SOS chưa có tọa độ mã hóa.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _decryptedBySosId.remove(grant.sosId);
        _decryptErrorBySosId[grant.sosId] = '$e';
      });
    }
  }

  String _formatRemaining(Duration d) {
    if (d <= Duration.zero) return 'Đã hết hạn';
    final mins = d.inMinutes;
    final secs = d.inSeconds % 60;
    if (mins >= 60) {
      final h = mins ~/ 60;
      final m = mins % 60;
      return 'Còn ${h}g ${m}p';
    }
    return 'Còn ${mins}p ${secs}s';
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final grants = state.activeTrustSosGrants;
    final incoming = state.incomingTrustContacts;
    final owned = state.ownedTrustContacts;

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text('Vòng tin cậy (SOS khẩn cấp)'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Làm mới',
            onPressed: state.trustCircleService.isLoading
                ? null
                : () => state.refreshTrustCircle(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => state.refreshTrustCircle(),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            // Nguyên tắc Zero-Knowledge & Chỉ cấp quyền khi SOS
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.verified_user_rounded,
                    color: AppColors.accentBlue,
                    size: 22,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Người trong Vòng tin cậy KHÔNG xem được vị trí hằng ngày của bạn. Khóa E2EE chỉ được mở tạm thời khi bạn phát SOS khẩn cấp và tự động hết hạn theo TTL.',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // PHẦN 1: SOS Feed từ Vòng tin cậy
            _SectionHeader(
              key: const Key('trust_circle_feed_section'),
              icon: Icons.sos_rounded,
              color: AppColors.danger,
              title: 'SOS KHẨN CẤP ĐANG HOẠT ĐỘNG (${grants.length})',
            ),
            const SizedBox(height: 8),
            if (grants.isEmpty)
              const _EmptyInfoCard(
                message:
                    'Hiện chưa có tín hiệu SOS nào từ những người tin cậy bạn.',
              )
            else
              for (final g in grants) ...[
                _GrantCard(
                  grant: g,
                  remainingLabel: _formatRemaining(
                    g.remainingAt(DateTime.now()),
                  ),
                  decrypted: _decryptedBySosId[g.sosId],
                  decryptError: _decryptErrorBySosId[g.sosId],
                  onDecrypt: () => _decryptGrant(state, g),
                ),
                const SizedBox(height: 10),
              ],
            const SizedBox(height: 18),

            // PHẦN 2: Lời mời Vòng tin cậy đến
            _SectionHeader(
              key: const Key('trust_circle_incoming_section'),
              icon: Icons.mark_email_unread_rounded,
              color: AppColors.accentBlue,
              title: 'LỜI MỜI TIN CẬY BẠN (${incoming.length})',
            ),
            const SizedBox(height: 8),
            if (incoming.isEmpty)
              const _EmptyInfoCard(
                message: 'Chưa có lời mời Vòng tin cậy nào gửi tới bạn.',
              )
            else
              for (final c in incoming) ...[
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: AppColors.borderLight),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${c.ownerName ?? c.ownerUid} (${c.relationshipLabel})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            _StatusChip(
                              label: c.statusLabel,
                              isActive: c.isActive,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Chỉ nhận vị trí khi người này bật SOS • Tự hết hạn sau ${c.defaultTtlMinutes} phút',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        if (c.isPending) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton(
                                  key: Key('trust_accept_${c.contactId}'),
                                  onPressed: () async {
                                    final err = await state.respondTrustContact(
                                      c.contactId,
                                      'accept',
                                    );
                                    if (err != null) {
                                      _showMsg(err, isError: true);
                                    } else {
                                      _showMsg('Đã tham gia Vòng tin cậy');
                                    }
                                  },
                                  style: FilledButton.styleFrom(
                                    backgroundColor: AppColors.safeGreen,
                                  ),
                                  child: const Text('Đồng ý'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton(
                                  key: Key('trust_decline_${c.contactId}'),
                                  onPressed: () async {
                                    final err = await state.respondTrustContact(
                                      c.contactId,
                                      'decline',
                                    );
                                    if (err != null) {
                                      _showMsg(err, isError: true);
                                    } else {
                                      _showMsg('Đã từ chối lời mời');
                                    }
                                  },
                                  child: const Text('Từ chối'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            const SizedBox(height: 18),

            // PHẦN 3: Thêm & Quản lý Vòng tin cậy của tôi
            _SectionHeader(
              key: const Key('trust_circle_owned_section'),
              icon: Icons.handshake_rounded,
              color: const Color(0xFF059669),
              title: 'VÒNG TIN CẬY CỦA TÔI (${owned.length})',
            ),
            const SizedBox(height: 8),
            Card(
              key: const Key('trust_invite_card'),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: AppColors.borderLight),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Mời người tin cậy ngoài gia đình',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('trust_invite_email_field'),
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email tài khoản SOS',
                        hintText: 'hangxom@example.com',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('trust_invite_name_field'),
                      controller: _nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tên gợi nhớ',
                        hintText: 'Chú Tư Hàng Xóm',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Mối quan hệ:',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final rel in _relationships)
                          ChoiceChip(
                            label: Text(rel),
                            selected: _relationship == rel,
                            onSelected: (_) =>
                                setState(() => _relationship = rel),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Tự động hết hạn quyền xem SOS sau:',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final ttl in _ttlOptions)
                          ChoiceChip(
                            label: Text('$ttl phút'),
                            selected: _ttlMinutes == ttl,
                            onSelected: (_) =>
                                setState(() => _ttlMinutes = ttl),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      key: const Key('trust_invite_submit_btn'),
                      onPressed: _submitting
                          ? null
                          : () => _submitInvite(state),
                      icon: const Icon(Icons.person_add_alt_1_rounded),
                      label: Text(
                        _submitting
                            ? 'Đang gửi...'
                            : 'Thêm vào Vòng tin cậy',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            for (final c in owned) ...[
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: AppColors.borderLight),
                ),
                child: ListTile(
                  title: Text(
                    '${c.contactName} • ${c.relationshipLabel}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    '${c.statusLabel} • Tự hết hạn sau ${c.defaultTtlMinutes} phút',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: TextButton(
                    key: Key('trust_revoke_${c.contactId}'),
                    onPressed: () async {
                      final err = await state.revokeTrustContact(c.contactId);
                      if (err != null) {
                        _showMsg(err, isError: true);
                      } else {
                        _showMsg('Đã thu hồi quyền của ${c.contactName}');
                      }
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.danger,
                    ),
                    child: const Text('Thu hồi'),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
  });

  final IconData icon;
  final Color color;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: AppColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyInfoCard extends StatelessWidget {
  const _EmptyInfoCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Text(
        message,
        style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.isActive});

  final String label;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isActive ? AppColors.safeBg : AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: isActive ? AppColors.safeGreen : AppColors.textSecondary,
        ),
      ),
    );
  }
}

class _GrantCard extends StatelessWidget {
  const _GrantCard({
    required this.grant,
    required this.remainingLabel,
    required this.decrypted,
    required this.decryptError,
    required this.onDecrypt,
  });

  final TrustCircleSosGrant grant;
  final String remainingLabel;
  final DecryptedTrustedSosLocation? decrypted;
  final String? decryptError;
  final VoidCallback onDecrypt;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.dangerBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.danger, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: AppColors.danger),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'SOS từ ${grant.ownerName}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.danger,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  remainingLabel,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.danger,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (decrypted != null) ...[
            Text(
              'Tọa độ SOS (E2EE): ${decrypted!.lat.toStringAsFixed(5)}, ${decrypted!.lng.toStringAsFixed(5)}',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ] else if (decryptError != null) ...[
            Text(
              decryptError!,
              style: const TextStyle(fontSize: 12.5, color: AppColors.danger),
            ),
          ] else ...[
            FilledButton.icon(
              key: Key('trust_decrypt_grant_${grant.sosId}'),
              onPressed: onDecrypt,
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Giải mã & Xem vị trí SOS'),
            ),
          ],
        ],
      ),
    );
  }
}
