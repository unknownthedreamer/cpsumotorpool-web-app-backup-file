import 'package:flutter/material.dart';

import '../utils/philippine_time.dart';

class UnknownTravelAlerts extends StatelessWidget {
  const UnknownTravelAlerts({super.key, required this.notifications});

  final List<Map<String, dynamic>> notifications;

  @override
  Widget build(BuildContext context) {
    final alerts = notifications.where((item) {
      final key = item['event_key'];
      return key is String &&
          RegExp(r'^movement:unauthorized:\d+:\d+:\d+$').hasMatch(key);
    }).toList();

    return AlertDialog(
      title: const Text('Unknown Travels'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Movement alerts from the admin inbox. Route and reconciliation details are unavailable.',
            ),
            const SizedBox(height: 12),
            if (alerts.isEmpty)
              const Text('No unknown travel alerts in the current inbox.'),
            for (final alert in alerts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  alert['message']?.toString() ?? 'Unknown travel alert',
                ),
                subtitle: Text(
                  formatPhilippineTimestamp(alert['created_at']?.toString()) ??
                      'Alert time unavailable',
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
