import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../services/trip_service.dart';
import '../services/gps_service.dart';
import '../utils/philippine_time.dart';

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
          KeyedSubtree(key: ValueKey(widget.tripId), child: _buildRoute(route)),
        if (_failed)
          Text(
            route == null
                ? 'Unable to load the recorded route.'
                : 'Unable to refresh. Showing the last loaded route.',
          ),
      ],
    );
  }

  Widget _buildRoute(Map<String, dynamic> route) {
    final rawLegs = route['legs'];
    final legs = rawLegs is List ? rawLegs.whereType<Map>() : const <Map>[];
    final lines = <Polyline>[];
    final markers = <Marker>[];
    final points = <LatLng>[];
    var hasOutbound = false;
    var hasReturn = false;
    DateTime? earliest, latest;
    for (final leg in legs) {
      final samples = _samples(leg['points']);
      if (samples.isEmpty) continue;
      final outbound = leg['movement_no'] == 1;
      if (outbound) {
        hasOutbound = true;
      } else {
        hasReturn = true;
      }
      final label = outbound ? 'Outbound' : 'Return';
      final color = outbound ? Colors.blueGrey.shade700 : Colors.grey.shade600;
      var segment = <LatLng>[];
      DateTime? previousTime;
      for (final sample in samples) {
        final point = sample.point;
        final time = sample.time;
        if (earliest == null || time.isBefore(earliest)) earliest = time;
        if (latest == null || time.isAfter(latest)) latest = time;
        if (previousTime != null &&
            time.difference(previousTime) > const Duration(minutes: 2)) {
          _addSegment(segment, color, lines, markers);
          segment = [];
        }
        points.add(point);
        segment.add(point);
        previousTime = time;
      }
      _addSegment(segment, color, lines, markers);
      final first = samples.first;
      markers.add(
        _marker(
          first.point,
          color,
          Icons.trip_origin,
          '$label first GPS point · ${_capture(first.time)}',
        ),
      );
      if (samples.length > 1) {
        markers.add(
          _marker(
            points.last,
            color,
            Icons.flag,
            '$label last GPS point · ${_capture(samples.last.time)}',
          ),
        );
      }
    }

    if (points.isEmpty) {
      return Text(switch (route['reason']) {
        'vehicle_missing' => 'This trip has no recorded vehicle.',
        'actual_times_missing' =>
          'Actual departure and arrival times are unavailable for this trip.',
        _ => 'No GPS points have been uploaded for this trip yet.',
      });
    }

    final distinct = points.toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 300,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: FlutterMap(
              options: MapOptions(
                initialCenter: points.first,
                initialZoom: 15,
                initialCameraFit: distinct.length > 1
                    ? CameraFit.bounds(
                        bounds: LatLngBounds.fromPoints(points),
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
                PolylineLayer(polylines: lines),
                MarkerLayer(markers: markers),
                const Align(
                  alignment: Alignment.bottomRight,
                  child: ColoredBox(
                    color: Colors.white,
                    child: Text('© OpenStreetMap contributors'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          children: [
            if (hasOutbound)
              const Text(
                'Outbound',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            if (hasReturn)
              const Text(
                'Return',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
          ],
        ),
        Text(
          '${points.length} GPS points · Captured ${_capture(earliest!)} to ${_capture(latest!)}',
        ),
        const Text(
          'Upload source and receipt time are available in Sync Logs when recorded.',
        ),
        Text(
          lines.isEmpty
              ? 'Only isolated GPS points were recorded.'
              : 'The line breaks where more than two minutes passed between GPS readings.',
        ),
      ],
    );
  }

  String _capture(DateTime value) =>
      formatPhilippineTimestamp(value.toIso8601String())!;

  List<({LatLng point, DateTime time, int order})> _samples(dynamic raw) {
    final samples = <({LatLng point, DateTime time, int order})>[];
    final seen = <(DateTime, LatLng)>{};
    if (raw is! List) return samples;
    for (final (index, row) in raw.indexed) {
      if (row is! Map) continue;
      final lat = double.tryParse('${row['latitude']}');
      final lon = double.tryParse('${row['longitude']}');
      final time = parseGpsTimestamp(row['recorded_at']);
      if (lat == null ||
          lon == null ||
          !lat.isFinite ||
          !lon.isFinite ||
          lat.abs() > 90 ||
          lon.abs() > 180 ||
          time == null) {
        continue;
      }
      final point = LatLng(lat, lon);
      if (seen.add((time, point))) {
        samples.add((point: point, time: time, order: index));
      }
    }
    return samples..sort((a, b) {
      final byTime = a.time.compareTo(b.time);
      return byTime == 0 ? a.order.compareTo(b.order) : byTime;
    });
  }

  void _addSegment(
    List<LatLng> points,
    Color color,
    List<Polyline> lines,
    List<Marker> markers,
  ) {
    if (points.length == 1) {
      markers.add(
        _marker(points.single, color, Icons.circle, 'Recorded GPS point'),
      );
    } else {
      lines.add(Polyline(points: points, color: color, strokeWidth: 4));
    }
  }

  Marker _marker(LatLng point, Color color, IconData icon, String label) =>
      Marker(
        point: point,
        child: Tooltip(
          message: label,
          child: Icon(icon, color: color, semanticLabel: label),
        ),
      );
}
