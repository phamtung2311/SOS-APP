import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/directions_service.dart';
import 'package:url_launcher/url_launcher.dart';

const Key sosShareSheetKey = Key('sos_coordinate_share_sheet');
const Key sosCopyCoordsButtonKey = Key('sos_copy_coords_button');
const Key sosCopyPoliceMessageButtonKey = Key('sos_copy_police_message_button');

/// Mở bảng chia sẻ tọa độ khẩn cấp từ sự kiện SOS.
///
/// Cho phép sao chép nhanh tọa độ GPS hoặc mẫu tin nhắn báo Công an / lực lượng
/// cứu hộ (kèm link Google Maps), mở Google Maps hoặc gọi khẩn cấp 113.
Future<void> showSosCoordinateShareSheet({
  required BuildContext context,
  required SosEvent event,
  LatLng? myLocation,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetContext) => _SosCoordinateShareSheet(
      event: event,
      myLocation: myLocation,
    ),
  );
}

class _SosCoordinateShareSheet extends StatefulWidget {
  const _SosCoordinateShareSheet({
    required this.event,
    this.myLocation,
  });

  final SosEvent event;
  final LatLng? myLocation;

  @override
  State<_SosCoordinateShareSheet> createState() =>
      _SosCoordinateShareSheetState();
}

class _SosCoordinateShareSheetState extends State<_SosCoordinateShareSheet> {
  bool _copiedCoords = false;
  bool _copiedFullMessage = false;
  OverlayEntry? _toastEntry;
  Timer? _toastTimer;
  String? _inlineToastMessage;
  Color _inlineToastColor = const Color(0xFF1F2937);

  @override
  void dispose() {
    _removeToast();
    super.dispose();
  }

  void _removeToast() {
    _toastTimer?.cancel();
    _toastTimer = null;
    final entry = _toastEntry;
    _toastEntry = null;
    if (entry != null && entry.mounted) {
      entry.remove();
    }
  }

  void _showSheetToast(
    String message, {
    Color backgroundColor = const Color(0xFF1F2937),
  }) {
    _removeToast();
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay != null) {
      final entry = OverlayEntry(
        builder: (overlayContext) => Positioned(
          top: MediaQuery.of(overlayContext).padding.top + 16,
          left: 16,
          right: 16,
          child: IgnorePointer(
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: backgroundColor,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 14,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_outline_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        message,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      _toastEntry = entry;
      overlay.insert(entry);
      _toastTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) {
          _removeToast();
        } else if (entry.mounted) {
          entry.remove();
        }
      });
      return;
    }

    setState(() {
      _inlineToastMessage = message;
      _inlineToastColor = backgroundColor;
    });
    _toastTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      setState(() => _inlineToastMessage = null);
    });
  }

  String get _coordsText =>
      '${widget.event.lat.toStringAsFixed(6)}, ${widget.event.lng.toStringAsFixed(6)}';

  String get _googleMapsUrl =>
      'https://www.google.com/maps/search/?api=1&query=${widget.event.lat.toStringAsFixed(6)},${widget.event.lng.toStringAsFixed(6)}';

  String _formatTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  String get _policeReportMessage {
    final battery = widget.event.batteryLevel != null
        ? '\nMức pin thiết bị: ${widget.event.batteryLevel}%'
        : '';
    return '🚨 CẢNH BÁO KHẨN CẤP SOS\n'
        'Người cần hỗ trợ: ${widget.event.senderName}\n'
        'Thời gian phát tín hiệu: ${_formatTime(widget.event.timestamp)}$battery\n'
        'Tọa độ GPS: $_coordsText\n'
        'Xem trên Google Maps: $_googleMapsUrl';
  }

  Future<void> _copyCoords() async {
    await Clipboard.setData(ClipboardData(text: _coordsText));
    if (!mounted) return;
    setState(() {
      _copiedCoords = true;
      _copiedFullMessage = false;
    });
    _showSheetToast(
      'Đã sao chép tọa độ: $_coordsText',
      backgroundColor: const Color(0xFF2E7D32),
    );
  }

  Future<void> _copyFullReport() async {
    await Clipboard.setData(ClipboardData(text: _policeReportMessage));
    if (!mounted) return;
    setState(() {
      _copiedFullMessage = true;
      _copiedCoords = false;
    });
    _showSheetToast(
      'Đã sao chép tin báo khẩn cấp (kèm tọa độ & link bản đồ)',
      backgroundColor: const Color(0xFF1565C0),
    );
  }

  Future<void> _openInGoogleMaps() async {
    final service = DirectionsService();
    await service.openGoogleMaps(
      destination: LatLng(widget.event.lat, widget.event.lng),
      origin: widget.myLocation,
      label: 'SOS: ${widget.event.senderName}',
    );
  }

  Future<void> _callPolice113() async {
    final uri = Uri(scheme: 'tel', path: '113');
    try {
      await launchUrl(uri);
    } catch (_) {
      if (!mounted) return;
      _showSheetToast(
        'Không thể mở trình quay số. Vui lòng gọi trực tiếp 113.',
        backgroundColor: const Color(0xFFB91C1C),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    return Container(
      key: sosShareSheetKey,
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: AppColors.borderLight, width: 1.0),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Thanh kéo
                  Center(
                    child: Container(
                      width: 38,
                      height: 4.5,
                      decoration: BoxDecoration(
                        color: const Color(0xFFD1D5DB),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Tiêu đề
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(
                          Icons.share_location_rounded,
                          color: Color(0xFFC62828),
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Chia sẻ tọa độ khẩn cấp',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF111827),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Gửi nhanh cho Công an (113) hoặc người hỗ trợ',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded, size: 22),
                        color: const Color(0xFF6B7280),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  if (_inlineToastMessage != null) ...[
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: _inlineToastColor,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _inlineToastMessage!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Thẻ hiển thị tọa độ rõ ràng, dễ đọc
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: const Color(0xFFFECACA),
                        width: 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.person_pin_circle_rounded,
                              size: 16,
                              color: Color(0xFFB91C1C),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${event.senderName} • lúc ${_formatTime(event.timestamp)}${event.batteryLevel != null ? " • Pin ${event.batteryLevel}%" : ""}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF7F1D1D),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE5E7EB)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: SelectableText(
                                  _coordsText,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    fontFamily: 'monospace',
                                    color: Color(0xFF111827),
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ),
                              Icon(
                                _copiedCoords
                                    ? Icons.check_circle_rounded
                                    : Icons.gps_fixed_rounded,
                                size: 20,
                                color: _copiedCoords
                                    ? const Color(0xFF2E7D32)
                                    : const Color(0xFFC62828),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Nút 1: Sao chép tọa độ (chính — to, rõ, 1 chạm)
                  FilledButton.icon(
                    key: sosCopyCoordsButtonKey,
                    onPressed: _copyCoords,
                    icon: Icon(
                      _copiedCoords
                          ? Icons.check_rounded
                          : Icons.copy_rounded,
                      size: 19,
                    ),
                    label: Text(
                      _copiedCoords
                          ? 'Đã sao chép tọa độ!'
                          : 'Sao chép tọa độ',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: _copiedCoords
                          ? const Color(0xFF2E7D32)
                          : const Color(0xFFC62828),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      elevation: 0,
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Nút 2: Sao chép tin báo đầy đủ (tên + tọa độ + link Google Maps)
                  OutlinedButton.icon(
                    key: sosCopyPoliceMessageButtonKey,
                    onPressed: _copyFullReport,
                    icon: Icon(
                      _copiedFullMessage
                          ? Icons.check_circle_outline_rounded
                          : Icons.description_outlined,
                      size: 19,
                    ),
                    label: Text(
                      _copiedFullMessage
                          ? 'Đã sao chép tin báo khẩn cấp!'
                          : 'Sao chép tin báo kèm link Google Maps',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _copiedFullMessage
                          ? const Color(0xFF2E7D32)
                          : const Color(0xFF1D4ED8),
                      backgroundColor: _copiedFullMessage
                          ? const Color(0xFFECFDF5)
                          : const Color(0xFFEFF6FF),
                      side: BorderSide(
                        color: _copiedFullMessage
                            ? const Color(0xFF86EFAC)
                            : const Color(0xFFBFDBFE),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Hàng tiện ích nhanh: Mở Google Maps | Gọi 113
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _openInGoogleMaps,
                          icon: const Icon(Icons.map_outlined, size: 17),
                          label: const Text(
                            'Google Maps',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF374151),
                            side: const BorderSide(color: Color(0xFFD1D5DB)),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _callPolice113,
                          icon: const Icon(
                            Icons.local_police_outlined,
                            size: 17,
                          ),
                          label: const Text(
                            'Gọi 113',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFB91C1C),
                            backgroundColor: const Color(0xFFFEF2F2),
                            side: const BorderSide(color: Color(0xFFFCA5A5)),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
  }
}
