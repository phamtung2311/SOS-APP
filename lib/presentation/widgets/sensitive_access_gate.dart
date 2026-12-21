import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/duress_pin_service.dart';
import 'package:sos_safe_family/presentation/screens/emergency_medical_card_screen.dart';

const Key sensitiveAccessGateLockKey = Key('sensitive_access_gate_lock');
const Key sensitivePinInputKey = Key('sensitive_pin_input');
const Key sensitivePinUnlockButtonKey = Key('sensitive_pin_unlock_button');

/// Lớp bảo vệ sinh trắc học / mã PIN 6 số cho các vùng dữ liệu nhạy cảm
/// (Danh bạ, Tin nhắn, Nhật ký).
///
/// Chỉ kích hoạt khi `appState.sensitiveDataLockEnabled == true` và phiên 7 ngày
/// chưa được mở khóa. Bản đồ & nút SOS luôn miễn nhiễm (Emergency Bypass).
class SensitiveAccessGate extends StatefulWidget {
  const SensitiveAccessGate({
    super.key,
    required this.title,
    required this.child,
  });

  final String title;
  final Widget child;

  @override
  State<SensitiveAccessGate> createState() => _SensitiveAccessGateState();
}

class _SensitiveAccessGateState extends State<SensitiveAccessGate> {
  final TextEditingController _pinController = TextEditingController();
  bool _isBusy = false;
  String? _errorMessage;

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _unlockWithBiometric(AppState appState) async {
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      final result = await appState.biometricService
          .authenticateSensitiveAccess(
            localizedReason:
                'Xác thực để truy cập ${widget.title} (hiệu lực 7 ngày)',
          );
      if (!mounted) return;
      if (result == BiometricResult.unavailableNeedsPin) {
        setState(() {
          _errorMessage =
              'Thiết bị chưa có sinh trắc học — vui lòng nhập mã PIN 6 số.';
        });
      } else if (result == BiometricResult.cancelled) {
        setState(() {
          _errorMessage = 'Đã hủy xác thực sinh trắc học.';
        });
      } else if (result != BiometricResult.success) {
        setState(() {
          _errorMessage =
              'Xác thực sinh trắc học không thành công. Hãy dùng mã PIN 6 số.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _unlockWithPin(AppState appState) async {
    final pin = _pinController.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
      setState(() => _errorMessage = 'Mã PIN phải gồm đúng 6 chữ số.');
      return;
    }

    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      final hasPin = await appState.biometricService.hasRegisteredPin();
      if (!hasPin) {
        if (!mounted) return;
        setState(() {
          _errorMessage =
              'Chưa đăng ký mã PIN trên thiết bị. Vui lòng thiết lập trong Cá nhân > Bảo mật.';
        });
        return;
      }
      final loc = appState.currentLocation;
      final outcome = await appState.duressPinService.evaluatePinInput(
        inputPin: pin,
        entryPoint: DuressEntryPoint.appLock,
        activeSosId: appState.activeSos?.sosId,
        lat: loc?.latitude,
        lng: loc?.longitude,
      );
      if (!mounted) return;
      if (outcome == PinVerificationOutcome.normal ||
          outcome == PinVerificationOutcome.duress) {
        _pinController.clear();
      } else {
        setState(() {
          _errorMessage = 'Mã PIN không đúng. Vui lòng thử lại.';
        });
      }
    } on PinLockoutException catch (e) {
      if (!mounted) return;
      final mins = (e.remainingSeconds / 60).ceil();
      setState(() {
        _errorMessage =
            'Nhập sai quá nhiều lần. Vui lòng thử lại sau khoảng $mins phút.';
      });
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.maybeOf(context);
    if (appState == null) {
      return widget.child;
    }

    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        if (!appState.sensitiveDataLockEnabled ||
            appState.isSensitiveSessionUnlocked) {
          return widget.child;
        }

        return Scaffold(
          key: sensitiveAccessGateLockKey,
          backgroundColor: const Color(0xFFF8FAFC),
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x0F0F172A),
                          blurRadius: 16,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A)
                                .withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.lock_outline_rounded,
                            size: 32,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '${widget.title} đã được bảo vệ',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Xác thực sinh trắc học hoặc mã PIN 6 số để mở khóa phiên 7 ngày. Bản đồ & SOS luôn hoạt động không bị chặn.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF64748B),
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _isBusy
                                ? null
                                : () => _unlockWithBiometric(appState),
                            icon: const Icon(Icons.fingerprint_rounded),
                            label: const Text('Mở khóa bằng sinh trắc học'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF0F172A),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          key: sensitivePinInputKey,
                          controller: _pinController,
                          keyboardType: TextInputType.number,
                          obscureText: true,
                          maxLength: 6,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: InputDecoration(
                            labelText: 'Hoặc nhập mã PIN (6 chữ số)',
                            counterText: '',
                            prefixIcon: const Icon(Icons.pin_outlined),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onSubmitted: (_) => _unlockWithPin(appState),
                        ),
                        if (_errorMessage != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _errorMessage!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFFDC2626),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton(
                            key: sensitivePinUnlockButtonKey,
                            onPressed: _isBusy
                                ? null
                                : () => _unlockWithPin(appState),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text('Mở khóa bằng PIN'),
                          ),
                        ),
                        if (appState
                            .emergencyMedicalService.allowLockScreenBypass) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => EmergencyMedicalCardScreen(
                                      appState: appState,
                                      readOnlyEmergencyMode: true,
                                    ),
                                  ),
                                );
                              },
                              icon: const Icon(
                                Icons.medical_services_rounded,
                                color: Color(0xFFB91C1C),
                                size: 18,
                              ),
                              label: const Text(
                                'Thẻ Y tế Khẩn cấp (Chỉ đọc)',
                                style: TextStyle(
                                  color: Color(0xFFB91C1C),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(
                                  color: Color(0xFFFCA5A5),
                                ),
                                backgroundColor: const Color(0xFFFEF2F2),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 11),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
