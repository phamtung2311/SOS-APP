import 'package:flutter/material.dart';

import '../../data/models/family.dart';

class EmergencyPanel extends StatefulWidget {
  const EmergencyPanel({super.key, required this.heading, required this.child});
  final String heading;
  final Widget child;

  @override
  State<EmergencyPanel> createState() => _EmergencyPanelState();
}

class _EmergencyPanelState extends State<EmergencyPanel> {
  bool expanded = true;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      minimum: const EdgeInsets.symmetric(horizontal: 10),
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Material(
          color: const Color(0xFF870C25),
          shadowColor: const Color(0xAA590418),
          elevation: 10,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .58,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Material(
                    color: const Color(0xFFC10D2B),
                    child: InkWell(
                      onTap: () => setState(() => expanded = !expanded),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.crisis_alert_rounded,
                              color: Colors.white,
                              size: 30,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Semantics(
                                liveRegion: true,
                                header: true,
                                child: Text(
                                  widget.heading,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 17,
                                  ),
                                ),
                              ),
                            ),
                            Icon(
                              expanded ? Icons.expand_less : Icons.expand_more,
                              semanticLabel: expanded
                                  ? 'Thu gọn cảnh báo'
                                  : 'Mở cảnh báo',
                              color: Colors.white,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (expanded) widget.child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FamilyEmergencyPanel extends StatelessWidget {
  const FamilyEmergencyPanel({
    super.key,
    required this.alert,
    required this.onDetails,
  });
  final FamilyAlert alert;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final time = alert.createdAt?.toLocal();
    return EmergencyPanel(
      key: ValueKey(alert.id),
      heading: alert.type == 'dead_man_triggered'
          ? 'KHÔNG PHẢN HỒI'
          : 'SOS KHẨN CẤP',
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              alert.body.isEmpty ? alert.title : alert.body,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 20,
              ),
            ),
            if (time != null)
              Text(
                'Lúc ${TimeOfDay.fromDateTime(time).format(context)}',
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF870C25),
              ),
              onPressed: onDetails,
              icon: const Icon(Icons.notifications_active_rounded),
              label: const Text('Xem cảnh báo gia đình'),
            ),
          ],
        ),
      ),
    );
  }
}
