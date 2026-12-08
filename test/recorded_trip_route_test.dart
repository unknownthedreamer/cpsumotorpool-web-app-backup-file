import 'dart:convert';

import 'package:cpsumotorpooladmin/services/api_config.dart';
import 'package:cpsumotorpooladmin/widgets/recorded_trip_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('route geometry does not bridge unknown or missing samples', () {
    Map<String, Object> point(double lat) => {
      'latitude': lat,
      'longitude': 123.4,
    };
    final route = RouteGeometry([
      {
        'segments': [
          {
            'delivery': 'live',
            'points': [
              point(10),
              point(10.1),
              {...point(10.2), 'original_delivery': 'unknown'},
              point(10.3),
              point(10.4),
              {...point(10.5), 'gap_before': true},
              point(10.6),
            ],
          },
        ],
      },
    ]);
    expect(
      route.lines.map((line) => line.points.map((p) => p.latitude).toList()),
      [
        [10, 10.1],
        [10.3, 10.4],
        [10.5, 10.6],
      ],
    );
  });

  testWidgets('recorded route leaves GPS gaps and trip legs disconnected', (
    tester,
  ) async {
    var requestCount = 0;
    FlutterSecureStorage.setMockInitialValues({
      '${ApiConfig.storageNamespace}:auth_token': 'route-test',
    });
    Map<String, Object> point(double latitude, int minutes) => {
      'latitude': latitude,
      'longitude': 123.4,
      'recorded_at': DateTime.utc(2026, 11, 28, 1, minutes).toIso8601String(),
    };

    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: RecordedTripRoute(tripId: 42)),
          ),
        );
        await tester.pumpAndSettle();

        final layer = tester.widget<PolylineLayer>(find.byType(PolylineLayer));
        expect(layer.polylines.map((line) => line.points.length), [2, 2, 2]);
        expect(layer.polylines.map((line) => line.color), [
          liveRouteColor,
          recoveredRouteColor,
          recoveredRouteColor,
        ]);
        expect(find.text('Outbound leg'), findsOneWidget);
        expect(find.text('Return leg'), findsOneWidget);
        expect(find.textContaining('6 GPS points'), findsOneWidget);
        expect(find.textContaining('Nov 28, 2026 9:00 AM PHT'), findsOneWidget);
        expect(layer.polylines.first.points.first.latitude, 10.1);
        await tester.tap(find.text('Refresh recorded route'));
        await tester.pumpAndSettle();
        expect(find.byType(PolylineLayer), findsOneWidget);
        expect(
          find.text('Unable to refresh. Showing the last loaded route.'),
          findsOneWidget,
        );
      },
      () => MockClient((request) async {
        expect(request.url.path, '/api/trips/42/recorded-route');
        if (++requestCount > 1) return http.Response('Temporary error', 500);
        return http.Response(
          jsonEncode({
            'legs': [
              {
                'movement_no': 1,
                'segments': [
                  {
                    'delivery': 'live',
                    'points': [point(10.1, 0), point(10.2, 1)],
                  },
                  {
                    'delivery': 'deferred',
                    'points': [point(10.3, 6), point(10.4, 7)],
                  },
                ],
                'points': [
                  point(10.2, 1),
                  point(10.1, 0),
                  point(10.2, 1),
                  point(10.3, 6),
                  point(10.4, 7),
                ],
              },
              {
                'movement_no': 2,
                'segments': [
                  {
                    'delivery': 'deferred',
                    'points': [point(10.4, 8), point(10.1, 9)],
                  },
                ],
                'points': [point(10.4, 8), point(10.1, 9)],
              },
            ],
          }),
          200,
        );
      }),
    );
  });
}
