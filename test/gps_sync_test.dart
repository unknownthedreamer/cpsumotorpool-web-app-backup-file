// ignore_for_file: implementation_imports
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_fonts/src/google_fonts_base.dart' as fonts;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cpsumotorpooladmin/widgets/hybrid_sync_details.dart';
import 'package:cpsumotorpooladmin/pages/Admin/pages/SnycLogs.dart';
import 'package:cpsumotorpooladmin/services/gps_sync_service.dart';
import 'package:cpsumotorpooladmin/services/api_config.dart';

class _TestFontManifest implements AssetManifest {
  @override
  List<String> listAssets() => [
    'test/fonts/Play-Regular.ttf',
    'test/fonts/Play-Bold.ttf',
  ];
  @override
  List<AssetMetadata>? getAssetVariants(String key) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'reassigned tracker uses current assignment and retains capture vehicle',
    () async {
      await http.runWithClient(
        () async {
          final result = await GpsSyncService.getLogs(1);
          final row = (result['data'] as List).single;
          expect(row['overview_vehicle_id'], '7');
          expect(row['vehicle']['name'], 'Honda Civic');
          expect(row['campus_name'], 'San Carlos');
          expect(row['driver_name'], 'Raphael Solon');
          expect(row['vehicle_id'], 4);
          expect(row['recorded_vehicle']['name'], 'Toyota Hiace');
        },
        () => MockClient((request) async {
          final response = switch (request.url.pathSegments.last) {
            'devices' =>
              '{"data":[{"id":9,"device_id":"TRACKER","vehicle_id":7}]}',
            'vehicles' =>
              '{"data":[{"id":4,"name":"Toyota Hiace"},{"id":7,"name":"Honda Civic"}]}',
            'coordinator-assignments' =>
              '[{"vehicle_id":7,"campus_name":"San Carlos","driver":{"name":"Raphael Solon"}}]',
            _ => '{"data":[{"device_registry_id":9,"vehicle_id":4}]}',
          };
          return http.Response(response, 200);
        }),
      );
    },
  );
  test('sync supports wrapped assignments and nested vehicle IDs', () async {
    await http.runWithClient(
      () async {
        final result = await GpsSyncService.getLogs(1);
        final row = (result['data'] as List).single;
        expect(row['campus_name'], 'Kabankalan');
        expect(row['driver_name'], 'Juan Cruz');
        expect(row['coordinator_name'], 'Campus Admin');
        expect(row['vehicle']['name'], 'Assigned Van');
      },
      () => MockClient((request) async {
        if (request.url.path.endsWith('coordinator-assignments')) {
          return http.Response(
            '{"data":[{"vehicle":{"id":"7","name":"Assigned Van"},"campus":"Kabankalan","coordinator_name":"Campus Admin","driver":{"first_name":"Juan","last_name":"Cruz"}}]}',
            200,
          );
        }
        if (request.url.path.endsWith('vehicles')) {
          return http.Response('{"data":[],"last_page":1}', 200);
        }
        return http.Response('{"data":[{"vehicle_id":7}],"last_page":1}', 200);
      }),
    );
  });
  test('sync labels use registry names and current assignments', () async {
    await http.runWithClient(
      () async {
        final result = await GpsSyncService.getLogs(1);
        final row = (result['data'] as List).single;
        expect(row['vehicle']['name'], 'Campus Van');
        expect(row['driver_name'], 'Assigned Driver');
        expect(row['campus_name'], 'San Carlos');
      },
      () => MockClient((request) async {
        if (request.url.path.endsWith('coordinator-assignments')) {
          return http.Response(
            '[{"vehicle_id":7,"campus_name":"San Carlos","driver":{"name":"Assigned Driver"}}]',
            200,
          );
        }
        if (request.url.path.endsWith('vehicles')) {
          return http.Response(
            '{"data":[{"id":7,"name":"Campus Van","plate_no":"ABC123"}],"last_page":1}',
            200,
          );
        }
        return http.Response('{"data":[{"vehicle_id":7}],"last_page":1}', 200);
      }),
    );
  });
  test('sync service requests the selected page with authentication', () async {
    await http.runWithClient(
      () async {
        final result = await GpsSyncService.getLogs(2);
        expect(result['data'], isEmpty);
      },
      () => MockClient((request) async {
        expect(request.url.path, '/api/gps/sync-logs');
        expect(request.url.queryParameters['page'], '2');
        expect(request.headers['Authorization'], 'Bearer test-only');
        return http.Response('{"data":[],"last_page":2}', 200);
      }),
    );
  });
  test('gateway status includes a vehicle before its first GPS upload', () async {
    await http.runWithClient(
      () async {
        final result = await GpsSyncService.getLogs(1, summary: true);
        final row = (result['data'] as List).single;
        expect(row['vehicle']['name'], 'Campus Van');
        expect(row['driver_name'], 'Assigned Driver');
        expect(row['received_at'], isNull);
        expect(row['transfer']['state'], 'receiving');
        expect(row['transfer']['pending_count'], 3);
      },
      () => MockClient((request) async {
        final response = switch (request.url.pathSegments.last) {
          'devices' =>
            '{"data":[{"id":9,"device_id":"TRACKER","vehicle_id":7}]}',
          'vehicles' => '{"data":[{"id":7,"name":"Campus Van"}]}',
          'coordinator-assignments' =>
            '[{"vehicle_id":7,"campus_name":"San Carlos","driver":{"name":"Assigned Driver"}}]',
          _ =>
            '{"data":[],"transfers":[{"device_registry_id":9,"state":"receiving","pending_count":3}]}',
        };
        return http.Response(response, 200);
      }),
    );
  });
  test('verification only accepts explicit supported true values', () {
    for (final value in [true, 1, '1']) {
      expect(isServerVerified(value), isTrue);
    }
    for (final value in [false, 0, '0', null, 'yes', 2, 1.0]) {
      expect(isServerVerified(value), isFalse);
    }
    expect(syncDuration(const Duration(seconds: 539)), '8m 59s');
  });

  setUpAll(() async {
    final textFont = FontLoader('Play')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File('test/fonts/Play-Regular.ttf').readAsBytesSync(),
          ),
        ),
      );
    final icons = FontLoader('MaterialIcons')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File(
              'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
            ).readAsBytesSync(),
          ),
        ),
      );
    await Future.wait([textFont.load(), icons.load()]);
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      '${ApiConfig.storageNamespace}:auth_token': 'test-only',
      '${ApiConfig.storageNamespace}:name': 'Admin User',
      '${ApiConfig.storageNamespace}:account_email': 'admin@example.test',
    });
    GoogleFonts.config.allowRuntimeFetching = false;
    fonts.assetManifest = _TestFontManifest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
          final path = const StringCodec().decodeMessage(message)!;
          final file = File(
            path.startsWith('test/fonts/')
                ? path
                : 'build/unit_test_assets/$path',
          );
          if (!file.existsSync()) return null;
          return ByteData.sublistView(file.readAsBytesSync());
        });
  });

  testWidgets(
    'session filters, pagination and details keep server progress separate from hardware pending',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final queries = <Map<String, String>>[];
      const row = {
        'id': 'test-session',
        'vehicle_name': 'CPSU Test Vehicle 01',
        'plate_no': 'TEST-2026-01',
        'device_id': 'TEST-VEHICLE-01',
        'method': 'hybrid',
        'status': 'completed',
        'total': 5,
        'acknowledged': 5,
        'pending': 0,
        'progress_percent': 100,
        'reported_pending': 2,
        'reported_pending_stale': true,
        'reported_at': '2026-12-04T01:00:00Z',
        'associations': [],
      };
      await http.runWithClient(
        () async {
          await tester.pumpWidget(const MaterialApp(home: SyncLogs()));
          await tester.pumpAndSettle();
          expect(find.byType(DataTable), findsOneWidget);
          expect(
            tester.widget<DataTable>(find.byType(DataTable)).columns.length,
            5,
          );
          expect(find.text('5/5'), findsOneWidget);
          await tester.enterText(find.byType(TextField).first, 'TEST-2026');
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pumpAndSettle();
          await tester.tap(find.byType(DropdownButtonFormField<String>).first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('LTE + LoRa').last);
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Next page'));
          await tester.pumpAndSettle();
          expect(queries.last, containsPair('search', 'TEST-2026'));
          expect(queries.last, containsPair('method', 'hybrid'));
          expect(queries.last, containsPair('page', '2'));
          await tester.ensureVisible(find.text('View Details'));
          await tester.tap(find.text('View Details'));
          await tester.pumpAndSettle();
          expect(find.text('Actual pending: 0'), findsOneWidget);
          expect(find.text('Progress: 100%'), findsOneWidget);
          expect(find.text('Hardware-reported pending: 2'), findsOneWidget);
          expect(find.text('Report status: Stale'), findsOneWidget);
          await tester.tap(find.text('GPS Records'));
          await tester.pumpAndSettle();
          expect(find.text('Sequence 12'), findsOneWidget);
          expect(find.text('Pending'), findsOneWidget);
          await tester.tap(find.text('Transfer Logs'));
          await tester.pumpAndSettle();
          expect(find.text('Hardware reported'), findsOneWidget);
          expect(find.text('Server verified'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/gps/sync-sessions')) {
            queries.add(request.url.queryParameters);
            return http.Response(
              jsonEncode({
                'last_page': 2,
                'data': [row],
              }),
              200,
            );
          }
          if (path.endsWith('/test-session')) {
            return http.Response(jsonEncode(row), 200);
          }
          if (path.endsWith('/records')) {
            return http.Response(
              '{"data":[{"scope_sequence":12,"acknowledged":false}]}',
              200,
            );
          }
          if (path.endsWith('/events')) {
            return http.Response(
              '{"data":[{"id":1,"type":"acknowledged","server_verified":1},{"id":2,"type":"interrupted","server_verified":0}]}',
              200,
            );
          }
          return http.Response(
            path.endsWith('unread-count') ? '{"count":0}' : '[]',
            200,
          );
        }),
      );
    },
  );

  testWidgets(
    'conflict review confirms and reuses its UUID after a network failure',
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(body: HybridSyncDetails(session: 'scope-1')),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Transfer Logs'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('conflict'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Review conflict'));
          await tester.tap(find.text('Review conflict'));
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField), 'Check source data');
          await tester.tap(find.text('Submit review'));
          await tester.pumpAndSettle();
          expect(submissions, isEmpty);
          await tester.tap(find.text('Confirm review'));
          await tester.pumpAndSettle();
          expect(submissions, hasLength(1));
          expect(find.textContaining('Temporary disconnect'), findsOneWidget);
          await tester.tap(find.text('Submit review'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Confirm review'));
          await tester.pumpAndSettle();
          expect(submissions, hasLength(2));
          expect(submissions[0], submissions[1]);
          expect(submissions[1]['decision'], 'keep_pending');
          expect(find.text('Review GPS conflict'), findsNothing);
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient((request) async {
          if (request.method == 'POST') {
            expect(
              request.url.path,
              '/api/gps/sync-sessions/scope-1/events/7/reviews',
            );
            submissions.add(jsonDecode(request.body) as Map<String, dynamic>);
            if (submissions.length == 1) {
              throw http.ClientException('Temporary disconnect');
            }
            return http.Response('{}', 200);
          }
          if (request.url.path.endsWith('/user')) {
            return http.Response(
              '{"id":1,"email":"admin@example.test","role":"admin"}',
              200,
            );
          }
          if (request.url.path.endsWith('/events')) {
            return http.Response(
              '{"data":[{"id":7,"type":"conflict","server_verified":true}]}',
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );
    },
  );

  testWidgets('empty live response displays no sample records', (tester) async {
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: SyncLogs(loadLogs: (_) async => {'data': [], 'last_page': 1}),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('No synchronization sessions found.'), findsOneWidget);
        expect(find.byType(DataTable), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
      () => MockClient(
        (request) async => http.Response(
          request.url.path.endsWith('unread-count') ? '{"count":0}' : '[]',
          200,
        ),
      ),
    );
  });
}
