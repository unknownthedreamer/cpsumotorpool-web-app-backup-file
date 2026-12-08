import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../services/hybrid_tracking_service.dart';
import '../services/trip_service.dart';
import '../services/gps_service.dart';
import '../utils/philippine_time.dart';

const liveRouteColor = Color(0xFF16A34A);
const recoveredRouteColor = Color(0xFFC0C0C0);

LatLng? routePoint(Object? raw) {
  final row = apiRow(raw);
  final latitude = double.tryParse('${row['latitude']}');
  final longitude = double.tryParse('${row['longitude']}');
  if (latitude == null ||
      longitude == null ||
      !latitude.isFinite ||
      !longitude.isFinite ||
      latitude.abs() > 90 ||
      longitude.abs() > 180) {
    return null;
  }
  return LatLng(latitude, longitude);
}

class RouteGeometry {
  RouteGeometry(List<ApiRow> legs) {
    for (final leg in legs) {
      points.addAll(apiRows(leg['points']).map(routePoint).whereType<LatLng>());
      interruptions.addAll(apiRows(leg['interruptions']));
      for (final segment in apiRows(leg['segments'])) {
        final color = switch (segment['delivery']) {
          'live' => liveRouteColor,
          'deferred' => recoveredRouteColor,
          _ => null,
        };
        if (color == null) continue;
        var run = <(DateTime?, LatLng)>[];
        final seenSamples = <(DateTime?, LatLng)>{};
        void flush() {
          if (run.every((sample) => sample.$1 != null)) {
            run.sort((a, b) => a.$1!.compareTo(b.$1!));
          }
          final coordinates = run.map((sample) => sample.$2).toList();
          if (run.length > 1) {
            lines.add(
              Polyline(points: coordinates, color: color, strokeWidth: 4),
            );
          } else if (run.length == 1) {
            samples.add(
              Marker(
                point: coordinates.single,
                child: Icon(Icons.circle, color: color, size: 10),
              ),
            );
          }
          run = [];
        }

        for (final point in apiRows(segment['points'])) {
          final coordinate = routePoint(point);
          if (coordinate == null ||
              point['gap_before'] == true ||
              (point['original_delivery'] != null &&
                  point['original_delivery'] != segment['delivery'])) {
            flush();
          }
          if (coordinate != null &&
              (point['original_delivery'] == null ||
                  point['original_delivery'] == segment['delivery'])) {
            final time = parseGpsTimestamp(
              point['captured_at'] ?? point['recorded_at'],
            );
            final sample = (time, coordinate);
            if (time == null || seenSamples.add(sample)) run.add(sample);
          }
        }
        flush();
      }
    }
  }

  final points = <LatLng>[];
  final lines = <Polyline>[];
  final samples = <Marker>[];
  final interruptions = <ApiRow>[];

  List<Marker> markers(BuildContext context) => [
    ...samples,
    for (final item in interruptions)
      if (routePoint(item['first_deferred']) case final LatLng point)
        Marker(
          point: point,
          width: 38,
          height: 38,
          child: IconButton(
            tooltip: 'GPS delivery interruption',
            icon: const Icon(Icons.info_outline, color: Colors.black87),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('GPS delivery interruption'),
                content: SingleChildScrollView(
                  child: InterruptionDetails(item: item),
                ),
              ),
            ),
          ),
        ),
  ];
}

class InterruptionDetails extends StatelessWidget {
  const InterruptionDetails({super.key, required this.item});
  final ApiRow item;

  @override
  Widget build(BuildContext context) {
    String time(String key) =>
        formatPhilippineTimestamp(item[key]?.toString()) ?? 'Unknown';
    String coordinates(String key) {
      final point = routePoint(item[key]);
      return point == null
          ? 'Unknown'
          : '${point.latitude}, ${point.longitude}';
    }

    final methods = item['recovery_methods'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Estimated start: ${time('estimated_start_at')}'),
        Text('Live delivery restoration: ${time('delivery_restored_at')}'),
        Text(
          'Estimated duration: ${item['duration_seconds'] == null ? 'Unknown' : '${item['duration_seconds']} seconds'}',
        ),
        Text('First deferred point: ${coordinates('first_deferred')}'),
        Text('Last deferred point: ${coordinates('last_deferred')}'),
        Text(
          'Recovered GPS records: ${item['recovered_records'] ?? 'Unknown'}',
        ),
        if (methods is List && methods.isNotEmpty)
          Text(
            'Recovery: ${methods.map((value) => value == 'recovered_lora' ? 'LoRa' : 'LTE').join(', ')}',
          ),
        Text(
          item['reason'] == 'cellular_disconnected_observed'
              ? 'Cellular disconnection was reported in the GPS evidence.'
              : 'The cause of the delivery interruption is unknown.',
        ),
        if (item['session_id'] != null) Text('Session: ${item['session_id']}'),
        if (item['sync_status'] != null)
          Text('Synchronization: ${item['sync_status']}'),
      ],
    );
  }
}

class RecordedTripRoute extends StatefulWidget {
  const RecordedTripRoute({super.key, required this.tripId});
  final int tripId;

  @override
  State<RecordedTripRoute> createState() => _RecordedTripRouteState();
}

class _RecordedTripRouteState extends State<RecordedTripRoute> {
  Map<String, dynamic>? _route;
  bool _loading = true;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant RecordedTripRoute oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tripId != widget.tripId) {
      _route = null;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final route = await TripService.getRecordedRoute(widget.tripId);
      if (!mounted || generation != _generation) return;
      setState(() => _route = route);
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        if (error is GpsAccessException) _route = null;
        _failed = true;
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh, size: 16),
          label: Text(_failed ? 'Retry' : 'Refresh recorded route'),
        ),
        SizedBox(
          height: 2,
          child: _loading ? const LinearProgressIndicator() : null,
        ),
        if (route != null)
          KeyedSubtree(
            key: ValueKey(widget.tripId),
            child: RecordedRouteMap(legs: apiRows(route['legs'])),
          ),
        if (_failed)
          Text(
            route == null
                ? 'Unable to load the recorded route.'
                : 'Unable to refresh. Showing the last loaded route.',
          ),
      ],
    );
  }
}

class RecordedRouteMap extends StatelessWidget {
  const RecordedRouteMap({super.key, required this.legs});
  final List<ApiRow> legs;

  @override
  Widget build(BuildContext context) {
    final geometry = RouteGeometry(legs);
    final timestamps = <DateTime>[];
    final seen = <(int, DateTime, LatLng)>{};
    for (final leg in legs) {
      for (final row in apiRows(leg['points'])) {
        final point = routePoint(row);
        final time = parseGpsTimestamp(
          row['captured_at'] ?? row['recorded_at'],
        );
        if (point != null &&
            time != null &&
            seen.add((
              int.tryParse('${leg['movement_no']}') ?? 0,
              time,
              point,
            ))) {
          timestamps.add(time);
        }
      }
    }
    timestamps.sort();

    if (geometry.points.isEmpty) {
      return const Text('No GPS points have been uploaded for this route yet.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 300,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: FlutterMap(
              options: MapOptions(
                initialCenter: geometry.points.first,
                initialZoom: 15,
                initialCameraFit: geometry.points.toSet().length > 1
                    ? CameraFit.bounds(
                        bounds: LatLngBounds.fromPoints(geometry.points),
                        padding: const EdgeInsets.all(36),
                        maxZoom: 16,
                      )
                    : null,
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.example.cpsumotorpooladmin',
                ),
                PolylineLayer(polylines: geometry.lines),
                MarkerLayer(markers: geometry.markers(context)),
                const Align(
                  alignment: Alignment.bottomRight,
                  child: ColoredBox(
                    color: Colors.white,
                    child: Text('\u00A9 OpenStreetMap contributors'),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (timestamps.isNotEmpty)
          Text(
            '${timestamps.length} GPS points / ${formatPhilippineTimestamp(timestamps.first.toIso8601String())}',
          ),
        const RouteColorLegend(),
        if (legs.any((leg) => leg['movement_no'] == 1))
          const Text('Outbound leg'),
        if (legs.any((leg) => leg['movement_no'] == 2))
          const Text('Return leg'),
      ],
    );
  }
}

class RouteColorLegend extends StatelessWidget {
  const RouteColorLegend({super.key});
  @override
  Widget build(BuildContext context) => const Wrap(
    spacing: 12,
    children: [
      Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '\u2501\u2501 ',
              style: TextStyle(color: liveRouteColor),
            ),
            TextSpan(text: 'Live LTE delivery'),
          ],
        ),
      ),
      Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '\u2501\u2501 ',
              style: TextStyle(color: recoveredRouteColor),
            ),
            TextSpan(text: 'Recovered deferred GPS'),
          ],
        ),
      ),
    ],
  );
}
