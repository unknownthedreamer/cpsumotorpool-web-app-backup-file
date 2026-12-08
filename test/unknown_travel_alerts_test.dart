import 'package:cpsumotorpooladmin/widgets/unknown_travel_alerts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('unknown travel lists only verified backend movement alerts', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: UnknownTravelAlerts(
          notifications: [
            {
              'event_key': 'movement:unauthorized:9:42:7',
              'message': 'Tracker movement confirmed',
              'created_at': '2026-12-08T02:10:15Z',
            },
            {
              'event_key': 'movement:pretrip:12:9:43:7',
              'message': 'Scheduled trip not started',
            },
            {'message': 'Unverified movement text'},
          ],
        ),
      ),
    );
    expect(find.text('Tracker movement confirmed'), findsOneWidget);
    expect(find.text('Dec 8, 2026 10:10 AM PHT'), findsOneWidget);
    expect(find.text('Scheduled trip not started'), findsNothing);
    expect(find.text('Unverified movement text'), findsNothing);
  });
}
