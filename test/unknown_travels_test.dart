import 'dart:convert';

import 'package:cpsumotorpooladmin/pages/Admin/pages/unknown_travels.dart';
import 'package:cpsumotorpooladmin/pages/Admin/pages/TripHistory.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cpsumotorpooladmin/services/api_config.dart';
import 'package:cpsumotorpooladmin/widgets/recorded_trip_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets(
    'Unknown Travels remains available when completed trip history is empty',
    (tester) async {
      GoogleFonts.config.allowRuntimeFetching = false;
      FlutterSecureStorage.setMockInitialValues({
        '${ApiConfig.storageNamespace}:auth_token': 'test-only',
        '${ApiConfig.storageNamespace}:account_email': 'admin@example.test',
      });
      await http.runWithClient(
        () async {
          await tester.pumpWidget(const MaterialApp(home: TripHistory()));
          await tester.pumpAndSettle();
          expect(find.text('No completed trips found.'), findsOneWidget);
          await tester.tap(find.text('Unknown Travels'));
          await tester.pumpAndSettle();
          expect(find.byType(UnknownTravels), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient((request) async {
          if (request.url.path.endsWith('/notifications')) {
            return http.Response('[]', 200);
          }
          return http.Response('{"data":[],"last_page":1}', 200);
        }),
      );
    },
  );

  testWidgets(
    'unknown travel refresh preserves selection and paints older recovered fixes silver',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      FlutterSecureStorage.setMockInitialValues({
        '${ApiConfig.storageNamespace}:auth_token': 'test-only',
      });
      var calls = 0;
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            const MaterialApp(home: Scaffold(body: UnknownTravels())),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byType(DropdownButtonFormField<int>));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Fixture vehicle (TEST-01)').last);
          await tester.pumpAndSettle();
          expect(find.text('Unauthorized travel'), findsOneWidget);
          expect(find.textContaining('unknown:1:1'), findsOneWidget);
          await tester.tap(find.text('Unauthorized travel'));
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<PolylineLayer>(find.byType(PolylineLayer))
                .polylines
                .single
                .color,
            recoveredRouteColor,
          );
          await tester.tap(find.byTooltip('Refresh travels'));
          await tester.pumpAndSettle();
          final line = tester
              .widget<PolylineLayer>(find.byType(PolylineLayer))
              .polylines
              .single;
          expect(line.points.map((point) => point.latitude), [
            10.1,
            10.2,
            10.3,
          ]);
          expect(calls, 2);
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient((request) async {
          if (request.url.path.endsWith('/vehicles')) {
            return http.Response(
              '{"data":[{"id":1,"name":"Fixture vehicle","plate_no":"TEST-01"}],"last_page":1}',
              200,
            );
          }
          if (request.url.path.endsWith('/unknown-travels')) {
            calls++;
            expect(request.url.path, '/api/gps/vehicles/1/unknown-travels');
            expect(
              request.url.queryParameters['date'],
              matches(r'^\d{4}-\d{2}-\d{2}$'),
            );
            final points = [
              for (final lat in [if (calls > 1) 10.1, 10.2, 10.3])
                {
                  'latitude': lat,
                  'longitude': 122.5,
                  'original_delivery': 'deferred',
                },
            ];
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'id': 'unknown:1:1',
                    'classification': 'unauthorized_travel',
                    'driver_name': 'Unassigned',
                    'route': {
                      'points': points,
                      'segments': [
                        {'delivery': 'deferred', 'points': points},
                      ],
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );
    },
  );
}
