import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../data/active_vehicles.dart';
import '../models/tracker_availability.dart';
import '../services/gps_service.dart';
import 'app_shell.dart';
import 'heartbeat_indicator.dart';
import 'active_trip_eta.dart';
import 'recorded_trip_route.dart';
import '../services/hybrid_tracking_service.dart';

// === Vehicle with its latest GPS location ===

class VehicleTrackingData {
  const VehicleTrackingData({required this.vehicle, required this.location});

  final TrackedVehicle vehicle;
  final GpsLocation location;
}

// === Active Vehicles Map ===

class ActiveVehiclesMap extends StatefulWidget {
  const ActiveVehiclesMap({
    super.key,
    this.initialZoom = 12,
    this.interactive = true,
    this.loadVehicles = GpsService.getTrackedVehicles,
    this.loadLocation = GpsService.getLatestLocation,
  });

  final double initialZoom;
  final bool interactive;
  final Future<List<TrackedVehicle>> Function() loadVehicles;
  final Future<GpsLocation?> Function(int) loadLocation;

  @override
  State<ActiveVehiclesMap> createState() => _ActiveVehiclesMapState();
}

class _ActiveVehiclesMapState extends State<ActiveVehiclesMap>
    with WidgetsBindingObserver {
  bool _isVisible = true;
  final MapController _controller = MapController();

  Timer? _refreshTimer;

  List<VehicleTrackingData> _trackedVehicles = [];
  List<TrackedVehicle> _registeredVehicles = [];
  String? _selectedRoute;
  List<ApiRow> _routeLegs = [];
  DateTime? _routeAttempt;
  bool _routeLoading = false;
  bool _routeFailed = false;

  void _selectRoute(String? id) {
    setState(() {
      _selectedRoute = id;
      _routeLegs = [];
      _routeAttempt = null;
      _routeFailed = false;
    });
    _refreshRoute();
  }

  Future<void> _refreshRoute() async {
    final id = _selectedRoute;
    if (id == null ||
        _routeLoading ||
        (_routeAttempt != null &&
            DateTime.now().difference(_routeAttempt!) <
                const Duration(seconds: 15))) {
      return;
    }
    _routeLoading = true;
    _routeAttempt = DateTime.now();
    try {
      final result = await HybridTrackingService.get(id);
      if (mounted && _selectedRoute == id) {
        setState(() {
          _routeLegs = apiRows(result['legs']);
          _routeFailed = false;
        });
      }
    } catch (error) {
      if (mounted && _selectedRoute == id) {
        setState(() {
          _routeFailed = true;
          if (error is GpsAccessException) _routeLegs = [];
        });
      }
    } finally {
      _routeLoading = false;
      if (mounted && _selectedRoute != id && _selectedRoute != null) {
        _refreshRoute();
      }
    }
  }

  bool _isLoading = true;
  bool _isFetching = false;
  bool _mapReady = false;
  bool _hasCentered = false;

  String? _errorMessage;
  DateTime? _lastSuccessfulRefresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    WidgetsBinding.instance.addPostFrameCallback((_) => _fetchGpsLocations());

    // Refresh actual GPS locations every five seconds.
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _fetchGpsLocations(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isVisible = state == AppLifecycleState.resumed;
    if (_isVisible) _fetchGpsLocations();
  }

  // === Retrieve actual vehicle locations ===

  Future<void> _fetchGpsLocations() async {
    // Prevent overlapping API requests.
    if (_isFetching ||
        !mounted ||
        !_isVisible ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }

    _isFetching = true;

    try {
      final vehicles = await widget.loadVehicles();

      final updatedVehicles = <VehicleTrackingData>[];
      final failures = <String>[];
      final previousLocations = {
        for (final item in _trackedVehicles)
          (item.vehicle.vehicleId, item.vehicle.deviceId): item.location,
      };

      for (final vehicle in vehicles) {
        if (!mounted) return;

        try {
          final location = await widget.loadLocation(vehicle.vehicleId);
          if (location != null) {
            if (location.vehicleId != vehicle.vehicleId) {
              throw const FormatException(
                'GPS response belongs to another vehicle.',
              );
            }
            final previous =
                previousLocations[(vehicle.vehicleId, vehicle.deviceId)];
            updatedVehicles.add(
              VehicleTrackingData(
                vehicle: vehicle,
                location: previous != null && location.precedes(previous)
                    ? previous
                    : location,
              ),
            );
          } else if (vehicle.availabilityStatus ==
              TrackerAvailability.unreachable) {
            final previous =
                previousLocations[(vehicle.vehicleId, vehicle.deviceId)];
            if (previous != null) {
              updatedVehicles.add(
                VehicleTrackingData(vehicle: vehicle, location: previous),
              );
            }
            continue;
          }
        } on GpsAccessException {
          rethrow;
        } catch (error) {
          failures.add(
            '${vehicle.plate}: ${error.toString().replaceFirst('Exception: ', '')}',
          );
          // Retain this vehicle's last known position during transient failures.
          final previous =
              previousLocations[(vehicle.vehicleId, vehicle.deviceId)];
          if (previous != null) {
            updatedVehicles.add(
              VehicleTrackingData(vehicle: vehicle, location: previous),
            );
          }
        }
      }

      if (!mounted) return;

      setState(() {
        _trackedVehicles = updatedVehicles;
        _registeredVehicles = vehicles;
        _isLoading = false;
        _errorMessage = failures.isEmpty ? null : failures.join('\n');
        if (failures.isEmpty) _lastSuccessfulRefresh = DateTime.now();
      });

      _centerOnFirstVehicle();
      if (_selectedRoute != null &&
          updatedVehicles.any((item) => _routePath(item) == _selectedRoute)) {
        _refreshRoute();
      }
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _isLoading = false;
        _errorMessage = error.toString().replaceFirst('Exception: ', '');
        if (error is GpsAccessException) {
          _trackedVehicles = [];
          _selectedRoute = null;
          _routeLegs = [];
          _routeFailed = false;
          _registeredVehicles = [];
          _lastSuccessfulRefresh = null;
          _hasCentered = false;
        }
      });
    } finally {
      _isFetching = false;
    }
  }

  // === Center map on the first actual GPS location ===

  void _centerOnFirstVehicle() {
    if (!_mapReady || _hasCentered || _trackedVehicles.isEmpty) {
      return;
    }

    final firstLocation = _trackedVehicles.first.location.position;

    _controller.move(firstLocation, 15);

    _hasCentered = true;
  }

  // === Map zoom controls ===

  void _zoomBy(double delta) {
    if (!_mapReady) return;

    final camera = _controller.camera;

    final next = (camera.zoom + delta).clamp(8.0, 18.0);

    _controller.move(camera.center, next);
  }

  String? _routePath(VehicleTrackingData item) {
    final location = item.location;
    if (location.hasMovementEpisode) {
      return 'gps/vehicles/${item.vehicle.vehicleId}/movement/${location.movementEpisodeId}/route';
    }
    final trip = location.trip;
    return location.movementStatus == VehicleMovementStatus.active &&
            trip != null
        ? 'trips/${trip.id}/recorded-route'
        : null;
  }

  String _movementLabel(VehicleTrackingData item) {
    final movement = item.location.movementStatus;
    if (item.location.hasMovementEpisode &&
        (!item.location.movementFresh ||
            item.vehicle.availabilityStatus ==
                TrackerAvailability.unreachable)) {
      return 'Last known movement: ${movement.label}';
    }
    return movement.label;
  }

  // === Format GPS recording time ===

  String _tripStatus(TrackedVehicle vehicle, GpsLocation location) {
    if (!location.tripContextAvailable) return 'Trip assignment unavailable';
    final trip = location.trip;
    if (trip == null) {
      if (location.movementStatus == VehicleMovementStatus.unauthorized) {
        return 'Unknown Trip';
      }
      if (vehicle.availabilityStatus == TrackerAvailability.online &&
          vehicle.lastHeartbeatReceivedAt != null &&
          location.isRecent &&
          !location.isRecovered) {
        return 'Not yet started';
      }
      return 'No scheduled or active trip\nTravel classification unavailable';
    }
    final started =
        trip.actualDeparture != null || trip.activeMovementNo != null;
    final status = trip.status == 'active' && started
        ? 'Active'
        : !started &&
              (trip.status == 'scheduled' || trip.status == 'approved') &&
              vehicle.availabilityStatus == TrackerAvailability.online &&
              vehicle.lastHeartbeatReceivedAt != null &&
              location.isRecent &&
              !location.isRecovered
        ? 'GPS on — trip not started'
        : trip.status == 'active'
        ? 'Trip start time unavailable'
        : trip.status;
    return 'Trip #${trip.id}: $status\n'
        'Scheduled: ${_formatRecordedAt(trip.scheduledDeparture)}'
        '${trip.departureOverdue ? '\nNot started — 5-minute grace period passed' : ''}'
        '${trip.actualDeparture == null ? '' : '\nStarted: ${_formatRecordedAt(trip.actualDeparture!)}'}'
        '${trip.lateMinutes == null ? '' : '\nLate: ${trip.lateMinutes} minute(s)'}';
  }

  String _formatRecordedAt(DateTime recordedAt) {
    final local = recordedAt.toUtc().add(const Duration(hours: 8));

    String twoDigits(int value) => value.toString().padLeft(2, '0');

    return '${local.year}-${twoDigits(local.month)}-${twoDigits(local.day)} '
        '${twoDigits(local.hour)}:'
        '${twoDigits(local.minute)}:'
        '${twoDigits(local.second)} PHT';
  }

  String _trackingStatus(TrackedVehicle vehicle, GpsLocation? location) {
    final heartbeat = vehicle.lastHeartbeatReceivedAt;
    final heartbeatTime = heartbeat == null
        ? 'No heartbeat recorded'
        : _formatRecordedAt(heartbeat);
    final gpsTime = location == null
        ? 'No GPS recorded'
        : _formatRecordedAt(location.recordedAt);
    return 'Last heartbeat: $heartbeatTime · ${vehicle.availabilityStatus.label}\n'
        'Last GPS update: $gpsTime'
        '${location != null && (!location.isRecent || location.isRecovered || vehicle.availabilityStatus != TrackerAvailability.online) ? ' · Last known location' : ''}';
  }

  void _showTrackerStatus() {
    final locations = {
      for (final item in _trackedVehicles)
        (item.vehicle.vehicleId, item.vehicle.deviceId): item.location,
    };
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tracker status'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final vehicle in _registeredVehicles)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${vehicle.name} · ${vehicle.plate}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      _trackingStatus(
                        vehicle,
                        locations[(vehicle.vehicleId, vehicle.deviceId)],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recentCount = _trackedVehicles
        .where((vehicle) => vehicle.location.isRecent)
        .length;
    final onlineCount = _registeredVehicles
        .where(
          (vehicle) => vehicle.availabilityStatus == TrackerAvailability.online,
        )
        .length;
    final unstableCount = _registeredVehicles
        .where(
          (vehicle) =>
              vehicle.availabilityStatus == TrackerAvailability.unstable,
        )
        .length;
    final unreachableCount = _registeredVehicles
        .where(
          (vehicle) =>
              vehicle.availabilityStatus == TrackerAvailability.unreachable,
        )
        .length;
    DateTime? latestGps;
    VehicleTrackingData? selected;
    for (final item in _trackedVehicles) {
      if (latestGps == null || item.location.recordedAt.isAfter(latestGps)) {
        latestGps = item.location.recordedAt;
      }
      if (_selectedRoute != null && _routePath(item) == _selectedRoute) {
        selected = item;
      }
    }

    final route = RouteGeometry(selected == null ? [] : _routeLegs);
    return Stack(
      children: [
        FlutterMap(
          mapController: _controller,
          options: MapOptions(
            initialCenter: bacolodCenter,
            initialZoom: widget.initialZoom,
            minZoom: 8,
            maxZoom: 18,
            onMapReady: () {
              _mapReady = true;

              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  _centerOnFirstVehicle();
                }
              });
            },
            interactionOptions: InteractionOptions(
              flags: widget.interactive
                  ? InteractiveFlag.all
                  : InteractiveFlag.none,
            ),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.example.cpsumotorpooladmin',
            ),

            if (route.lines.isNotEmpty) PolylineLayer(polylines: route.lines),
            if (_routeLegs.isNotEmpty && selected != null)
              MarkerLayer(markers: route.markers(context)),
            // === Actual GPS vehicle markers ===
            MarkerLayer(
              markers: [
                for (final item in _trackedVehicles)
                  Marker(
                    key: ValueKey('vehicle-marker-${item.vehicle.deviceId}'),
                    point: item.location.position,
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    child: Tooltip(
                      triggerMode:
                          widget.interactive && _routePath(item) != null
                          ? TooltipTriggerMode.manual
                          : TooltipTriggerMode.tap,
                      message:
                          '${item.vehicle.name}\n'
                          'Plate: ${item.vehicle.plate}\n'
                          'Device: ${item.vehicle.deviceId}\n'
                          'Latitude: ${item.location.latitude.toStringAsFixed(6)}\n'
                          'Longitude: ${item.location.longitude.toStringAsFixed(6)}\n'
                          'Satellites: ${item.location.satellites ?? 'Unknown'}\n'
                          '${_trackingStatus(item.vehicle, item.location)}\n'
                          'GPS freshness: ${item.location.isRecent ? 'Recent GPS' : 'Outdated GPS'}\n'
                          '${_movementLabel(item)}\n${_tripStatus(item.vehicle, item.location)}',
                      child: GestureDetector(
                        onTap: widget.interactive && _routePath(item) != null
                            ? () => _selectRoute(_routePath(item))
                            : null,
                        child: TrackerVehicleMarker(
                          key: ValueKey(
                            'vehicle-marker-pin-${item.vehicle.deviceId}',
                          ),
                          movementStatus: item.location.movementStatus,
                          availabilityStatus: item.vehicle.availabilityStatus,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),

        if (selected != null && _routeFailed)
          const Positioned(
            top: 8,
            left: 8,
            child: Card(
              child: Padding(
                padding: EdgeInsets.all(8),
                child: Text('Recorded route refresh unavailable'),
              ),
            ),
          ),
        // === Existing zoom buttons ===
        Positioned(
          top: 12,
          right: 12,
          child: Column(
            children: [
              _ZoomButton(
                tooltip: 'Zoom in',
                icon: Icons.add,
                onPressed: () => _zoomBy(1),
              ),
              const SizedBox(height: 8),
              _ZoomButton(
                tooltip: 'Zoom out',
                icon: Icons.remove,
                onPressed: () => _zoomBy(-1),
              ),
              const SizedBox(height: 8),
              _ZoomButton(
                tooltip: 'Fit all vehicles',
                icon: Icons.center_focus_strong,
                onPressed: () {
                  if (_trackedVehicles.isEmpty || !_mapReady) {
                    return;
                  }

                  if (_trackedVehicles.length == 1) {
                    _controller.move(
                      _trackedVehicles.first.location.position,
                      15,
                    );
                  } else {
                    _controller.fitCamera(
                      CameraFit.bounds(
                        bounds: LatLngBounds.fromPoints(
                          _trackedVehicles
                              .map((item) => item.location.position)
                              .toList(),
                        ),
                        padding: const EdgeInsets.fromLTRB(56, 72, 72, 56),
                        maxZoom: 15,
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),

        // === Live tracking status ===
        Positioned(
          top: 12,
          left: 12,
          right: 64,
          child: Align(
            alignment: Alignment.topLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: _errorMessage != null
                          ? Colors.red
                          : recentCount > 0
                          ? Colors.green
                          : Colors.orange,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isLoading
                              ? 'Loading GPS...'
                              : _errorMessage != null
                              ? 'GPS refresh failed'
                              : '$recentCount recent GPS / '
                                    '${_registeredVehicles.length} registered',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.navy,
                          ),
                        ),
                        if (latestGps != null)
                          Text(
                            'Latest GPS: ${_formatRecordedAt(latestGps)}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.mutedDark,
                            ),
                          ),
                        Wrap(
                          spacing: 9,
                          runSpacing: 4,
                          children: [
                            _heartbeatCount(
                              TrackerAvailability.online,
                              onlineCount,
                            ),
                            _heartbeatCount(
                              TrackerAvailability.unstable,
                              unstableCount,
                            ),
                            _heartbeatCount(
                              TrackerAvailability.unreachable,
                              unreachableCount,
                            ),
                          ],
                        ),
                        if (_lastSuccessfulRefresh != null)
                          Text(
                            'Last successful refresh: ${_formatRecordedAt(_lastSuccessfulRefresh!)}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.mutedDark,
                            ),
                          ),
                        if (widget.interactive &&
                            _registeredVehicles.isNotEmpty)
                          TextButton(
                            onPressed: _showTrackerStatus,
                            child: const Text('Tracker status'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // === Initial loading indicator ===
        if (_isLoading) const Center(child: CircularProgressIndicator()),

        // === GPS error or empty state ===
        if (!_isLoading && (_errorMessage != null || _trackedVehicles.isEmpty))
          Positioned(
            bottom: 12,
            left: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                boxShadow: const [
                  BoxShadow(color: Color(0x22000000), blurRadius: 6),
                ],
              ),
              child: Row(
                children: [
                  Icon(
                    _errorMessage != null
                        ? Icons.warning_amber_rounded
                        : Icons.location_off,
                    color: Colors.orange,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorMessage ?? 'No GPS locations available yet.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.navy,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _fetchGpsLocations,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),

        if (selected != null &&
            selected.location.movementStatus == VehicleMovementStatus.active &&
            selected.location.trip != null &&
            _errorMessage == null)
          Positioned(
            bottom: 18,
            left: 12,
            right: 12,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: ActiveTripEta(
                  key: ValueKey((
                    selected.location.trip!.id,
                    selected.location.trip!.activeMovementNo,
                  )),
                  vehicleName: selected.vehicle.name,
                  location: selected.location,
                  trackingStatus: _trackingStatus(
                    selected.vehicle,
                    selected.location,
                  ),
                  onClose: () => _selectRoute(null),
                ),
              ),
            ),
          ),

        if (selected != null && selected.location.hasMovementEpisode)
          Positioned(
            bottom: 18,
            left: 12,
            child: Card(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(_movementLabel(selected)),
                  ),
                  IconButton(
                    tooltip: 'Close movement route',
                    onPressed: () => _selectRoute(null),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),

        // === OpenStreetMap attribution ===
        Positioned(
          bottom: 0,
          right: 0,
          child: Container(
            color: Colors.white70,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: const Text(
              '© OpenStreetMap contributors',
              style: TextStyle(fontSize: 9, color: Colors.black87),
            ),
          ),
        ),
      ],
    );
  }
}

Widget _heartbeatCount(TrackerAvailability status, int count) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      HeartbeatIndicator(status: status, compact: true, iconSize: 9),
      const SizedBox(width: 4),
      Text(
        '$count',
        style: const TextStyle(
          fontSize: 11,
          color: AppColors.mutedDark,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

// === Vehicle marker ===

class TrackerVehicleMarker extends StatefulWidget {
  const TrackerVehicleMarker({
    super.key,
    this.movementStatus = VehicleMovementStatus.idle,
    required this.availabilityStatus,
  });

  final VehicleMovementStatus movementStatus;
  final TrackerAvailability availabilityStatus;

  @override
  State<TrackerVehicleMarker> createState() => _TrackerVehicleMarkerState();
}

class _TrackerVehicleMarkerState extends State<TrackerVehicleMarker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Animation<double> _scale = const AlwaysStoppedAnimation(1);
  TrackerAvailability? _configuredStatus;
  bool? _configuredReduceMotion;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _configureAnimation();
  }

  @override
  void didUpdateWidget(covariant TrackerVehicleMarker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.availabilityStatus != widget.availabilityStatus) {
      _configureAnimation();
    }
  }

  void _configureAnimation() {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    if (_configuredStatus == widget.availabilityStatus &&
        _configuredReduceMotion == reduceMotion) {
      return;
    }
    _configuredStatus = widget.availabilityStatus;
    _configuredReduceMotion = reduceMotion;

    if (reduceMotion ||
        widget.availabilityStatus == TrackerAvailability.unreachable) {
      _controller
        ..stop()
        ..value = 0;
      _scale = const AlwaysStoppedAnimation(1);
      return;
    }

    final online = widget.availabilityStatus == TrackerAvailability.online;
    _controller.duration = online
        ? const Duration(milliseconds: 1500)
        : const Duration(milliseconds: 2400);
    _scale = TweenSequence<double>(
      online
          ? [
              _beat(1, 1.1, 8),
              _beat(1.1, 1, 8),
              _beat(1, 1, 4),
              _beat(1, 1.06, 8),
              _beat(1.06, 1, 8),
              _beat(1, 1, 64),
            ]
          : [_beat(1, 1.06, 20), _beat(1.06, 1, 20), _beat(1, 1, 60)],
    ).animate(_controller);
    _controller.repeat();
  }

  TweenSequenceItem<double> _beat(double begin, double end, double weight) {
    return TweenSequenceItem<double>(
      tween: Tween<double>(
        begin: begin,
        end: end,
      ).chain(CurveTween(curve: Curves.easeInOut)),
      weight: weight,
    );
  }

  Color get _availabilityColor => switch (widget.availabilityStatus) {
    TrackerAvailability.online => Colors.green.shade800,
    TrackerAvailability.unstable => Colors.amber.shade900,
    TrackerAvailability.unreachable => Colors.red.shade800,
  };

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Center(
            child: ScaleTransition(
              key: const Key('vehicle-marker-animation'),
              scale: _scale,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: switch (widget.movementStatus) {
                    VehicleMovementStatus.idle => const Color(0xFF9CA3AF),
                    VehicleMovementStatus.scheduled ||
                    VehicleMovementStatus.approvedPreTrip => const Color(
                      0xFF3B82F6,
                    ),
                    VehicleMovementStatus.active => const Color(0xFF16A34A),
                    VehicleMovementStatus.unauthorized => const Color(
                      0xFFF97316,
                    ),
                  },
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: const Center(
                  child: Icon(
                    Icons.local_shipping_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: Container(
              key: const Key('vehicle-connectivity-dot'),
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                color: _availabilityColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

// === Existing reusable zoom button ===

class _ZoomButton extends StatelessWidget {
  const _ZoomButton({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
  });
  final String tooltip;

  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 2,
      shadowColor: const Color(0x33000000),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Tooltip(
            message: tooltip,
            child: Icon(icon, size: 20, color: AppColors.navy),
          ),
        ),
      ),
    );
  }
}

// === Existing dashboard map card ===

class ActiveVehiclesMapCard extends StatelessWidget {
  const ActiveVehiclesMapCard({super.key, this.fillHeight = false});

  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Vehicle Tracking',
                    style: AppTypography.bodyStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.navy,
                    ),
                  ),
                ),
                Text(
                  'GPS Monitoring',
                  style: AppTypography.bodyStyle(
                    fontSize: 13,
                    color: AppColors.mutedDark,
                  ),
                ),
              ],
            ),
          ),
          if (fillHeight)
            const Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: ClipRRect(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                  child: SizedBox(
                    height: 280,
                    width: double.infinity,
                    child: ActiveVehiclesMap(initialZoom: 11.5),
                  ),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  height: (MediaQuery.sizeOf(context).height * 0.48).clamp(
                    280.0,
                    520.0,
                  ),
                  width: double.infinity,
                  child: const ActiveVehiclesMap(initialZoom: 11.5),
                ),
              ),
            ),
          Align(
            alignment: Alignment.center,
            child: TextButton(
              onPressed: () => Navigator.pushNamed(context, '/map'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.primaryDark,
                textStyle: AppTypography.buttonLabel(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              child: const Text('Open full map'),
            ),
          ),
        ],
      ),
    );
  }
}
