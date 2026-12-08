// ignore_for_file: file_names

import 'unknown_travels.dart';
import 'package:cpsumotorpooladmin/widgets/app_notification.dart';
import 'package:flutter/material.dart';
import 'package:cpsumotorpooladmin/widgets/admin_layout.dart';
import 'package:cpsumotorpooladmin/data/trip_return_details.dart';
import 'package:cpsumotorpooladmin/services/pdf_opener.dart';
import 'package:cpsumotorpooladmin/services/trip_service.dart';
import 'package:cpsumotorpooladmin/widgets/app_shell.dart';
import 'package:cpsumotorpooladmin/widgets/interaction_loading_overlay.dart';
import 'package:cpsumotorpooladmin/widgets/skeleton_widgets_web.dart';
import 'package:cpsumotorpooladmin/widgets/recorded_trip_route.dart';
import 'package:cpsumotorpooladmin/widgets/trip_activity_timeline.dart';
import 'package:cpsumotorpooladmin/widgets/unknown_travel_alerts.dart';
import 'package:cpsumotorpooladmin/utils/philippine_time.dart';

class TripHistory extends StatelessWidget {
  const TripHistory({super.key});

  @override
  Widget build(BuildContext context) {
    return AppShell(
      currentRoute: '/trip-history',
      child: const _TripHistoryContent(),
    );
  }
}

class _TripHistoryData {
  const _TripHistoryData({
    required this.id,
    required this.source,
    required this.driverName,
    required this.vehicle,
    required this.origin,
    required this.destination,
    required this.purpose,
    required this.departure,
    required this.returnSchedule,
    required this.returnDeparture,
    required this.returnArrival,
    required this.outboundDeparture,
    required this.outboundArrival,
    required this.passengers,
  });

  final int id;
  final String source;
  final String driverName;
  final String vehicle;
  final String origin;
  final String destination;
  final String purpose;
  final String departure;
  final String returnSchedule;
  final String returnDeparture;
  final String returnArrival;
  final String outboundDeparture;
  final String outboundArrival;
  final List<Map<String, dynamic>> passengers;

  factory _TripHistoryData.fromJson(Map<String, dynamic> json) {
    final driver = _map(json['driver']);
    final vehicle = _map(json['vehicle']);
    final returning = TripReturnDetails.fromJson(json);
    final movements = json['movements'];
    final outbound = movements is List
        ? movements.whereType<Map>().where(
            (item) => '${item['movement_no']}' == '1',
          )
        : const Iterable<Map>.empty();
    final firstMovement = outbound.isEmpty
        ? const <dynamic, dynamic>{}
        : outbound.first;
    String recorded(dynamic value) => DateTime.tryParse(_text(value)) == null
        ? 'Not recorded'
        : _dateTime(value);
    final passengers = json['passengers'] is List
        ? (json['passengers'] as List)
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList()
        : <Map<String, dynamic>>[];

    return _TripHistoryData(
      id: int.tryParse('${json['id'] ?? 0}') ?? 0,
      source: _text(json['source']).trim().toLowerCase(),
      driverName: _text(driver['name']),
      vehicle: [
        _text(vehicle['name']),
        _text(vehicle['plate_no']),
      ].where((value) => value.isNotEmpty).join(' - '),
      origin: _text(json['origin']),
      destination: _text(json['destination']),
      purpose: _text(json['purpose']),
      departure: _text(json['scheduled_departure']),
      returnSchedule: returning.scheduled == null
          ? 'Not scheduled'
          : _dateTime(returning.scheduled),
      returnDeparture: returning.departed == null
          ? 'Not recorded'
          : _dateTime(returning.departed),
      returnArrival: returning.arrived == null
          ? 'Not recorded'
          : _dateTime(returning.arrived),
      passengers: passengers,
      outboundDeparture: recorded(firstMovement['actual_departure_at']),
      outboundArrival: recorded(firstMovement['actual_arrival_at']),
    );
  }
}

Map<String, dynamic> _map(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

String _text(dynamic value) => value?.toString() ?? '';

String _dateTime(dynamic value) =>
    formatPhilippineTimestamp(_text(value)) ?? '-';

class _TripHistoryContent extends StatefulWidget {
  const _TripHistoryContent();

  @override
  State<_TripHistoryContent> createState() => _TripHistoryContentState();
}

class _TripHistoryContentState extends State<_TripHistoryContent> {
  List<_TripHistoryData> _trips = [];
  List<_TripHistoryData> _filteredTrips = [];
  bool _loading = true;
  bool _downloading = false;
  final TextEditingController _searchController = TextEditingController();

  // Pagination state
  int _currentPage = 1;
  int _lastPage = 1;
  int _totalRecords = 0;
  final int _perPage = 20;

  @override
  void initState() {
    super.initState();
    AdminNotificationsController.instance.refresh();
    _searchController.addListener(_filterTrips);
    _loadTrips();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _filterTrips() {
    final query = _searchController.text.toLowerCase().trim();
    if (query.isEmpty) {
      setState(() => _filteredTrips = _trips);
      return;
    }

    setState(() {
      _filteredTrips = _trips.where((trip) {
        return trip.driverName.toLowerCase().contains(query) ||
            trip.vehicle.toLowerCase().contains(query) ||
            trip.destination.toLowerCase().contains(query) ||
            trip.origin.toLowerCase().contains(query) ||
            trip.departure.toLowerCase().contains(query);
      }).toList();
    });
  }

  Future<void> _loadTrips() async {
    if (mounted) setState(() => _loading = true);
    try {
      final result = await TripService.getAllTrips(
        status: 'completed',
        page: _currentPage,
        perPage: _perPage,
      );

      final rawTrips = result is Map && result['data'] is List
          ? result['data'] as List
          : result is List
          ? result
          : const [];

      final trips = rawTrips
          .whereType<Map>()
          .where(
            (trip) =>
                _text(
                  trip['status'] ?? trip['effective_status'],
                ).trim().toLowerCase() ==
                'completed',
          )
          .map(
            (trip) =>
                _TripHistoryData.fromJson(Map<String, dynamic>.from(trip)),
          )
          .toList();

      if (!mounted) return;
      setState(() {
        _trips = trips;
        _filteredTrips = trips;
        _loading = false;
        if (result is Map) {
          _currentPage = result['current_page'] ?? _currentPage;
          _lastPage = result['last_page'] ?? 1;
          _totalRecords = result['total'] ?? trips.length;
        } else {
          _lastPage = 1;
          _totalRecords = trips.length;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      _message('Unable to load trip history: $error', error: true);
    }
  }

  void _goToPage(int page) {
    if (page < 1 || page > _lastPage) return;
    _currentPage = page;
    _searchController.clear(); // Clear search when changing pages
    _loadTrips();
  }

  void _nextPage() {
    if (_currentPage < _lastPage) {
      _goToPage(_currentPage + 1);
    }
  }

  void _previousPage() {
    if (_currentPage > 1) {
      _goToPage(_currentPage - 1);
    }
  }

  Future<void> _downloadPdf(_TripHistoryData trip) async {
    if (_downloading) return;
    setState(() => _downloading = true);
    InteractionLoadingOverlay.show('Downloading trip ticket...');
    try {
      final response = await TripService.getTripTicket(trip.id);
      await downloadPdf(response.bodyBytes, trip.id);
      if (mounted) _message('Trip ticket PDF is ready.');
    } catch (error) {
      if (mounted) {
        _message('Unable to download trip ticket: $error', error: true);
      }
    } finally {
      InteractionLoadingOverlay.hide();
      if (mounted) {
        setState(() => _downloading = false);
      }
    }
  }

  void _showDetails(_TripHistoryData trip) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Trip Details'),
        content: SizedBox(
          width: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailSection(
                'Driver & Vehicle',
                Icons.local_shipping_outlined,
                [
                  _detail('Driver', trip.driverName),
                  _detail(
                    'Created by',
                    trip.source == 'admin'
                        ? 'Admin'
                        : trip.source == 'driver'
                        ? 'Driver'
                        : 'Not recorded',
                  ),
                  _detail('Vehicle', trip.vehicle),
                  _detail('Route', '${trip.origin} to ${trip.destination}'),
                  _detail('Purpose', trip.purpose),
                  _detail(
                    'Passengers',
                    trip.passengers.isEmpty
                        ? 'None'
                        : trip.passengers
                              .map((passenger) {
                                final name = _text(passenger['name']);
                                final designation = _text(
                                  passenger['designation'],
                                );
                                return designation.isEmpty
                                    ? name
                                    : '$name ($designation)';
                              })
                              .join(', '),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _detailSection('Planned Schedule', Icons.event_outlined, [
                _detail(
                  'Scheduled departure',
                  trip.departure.trim().isEmpty
                      ? 'Not scheduled'
                      : _dateTime(trip.departure),
                ),
                _detail('Scheduled return departure', trip.returnSchedule),
              ]),
              const SizedBox(height: 14),
              _detailSection('Actual Travel', Icons.route_outlined, [
                _detail('Outbound departure', trip.outboundDeparture),
                _detail('Arrival at destination', trip.outboundArrival),
                _detail('Return departure', trip.returnDeparture),
                _detail('Return arrival', trip.returnArrival),
              ]),
              const SizedBox(height: 14),
              _detailSection('Trip Activity Timeline', Icons.history, [
                TripActivityTimeline(tripId: trip.id),
                const SizedBox(height: 14),
              ]),
              const SizedBox(height: 14),
              _detailSection('Actual Route', Icons.map_outlined, [
                RecordedTripRoute(tripId: trip.id),
                const SizedBox(height: 14),
              ]),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: _downloading
                ? null
                : () {
                    Navigator.pop(dialogContext);
                    _downloadPdf(trip);
                  },
            icon: _downloading
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.download_outlined, size: 17),
            label: Text(_downloading ? 'Downloading...' : 'Download PDF'),
          ),
        ],
      ),
    );
  }

  Widget _detail(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(color: AppColors.navy, fontSize: 14),
          children: [
            TextSpan(
              text: '$label\n',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            TextSpan(text: value.isEmpty ? '-' : value),
          ],
        ),
      ),
    );
  }

  Widget _detailSection(String title, IconData icon, List<Widget> details) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 2),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAF9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: AppColors.primaryDark),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryDark,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          ...details,
        ],
      ),
    );
  }

  void _message(String value, {bool error = false}) {
    AppNotification.show(
      context,
      SnackBar(
        content: Text(value),
        backgroundColor: error ? Colors.red : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: () => _loadTrips(),
          child: AdminPageScaffold(
            title: 'Trip History',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const UnknownTravels(),
                    ),
                    icon: const Icon(Icons.route_outlined),
                    label: const Text('Unknown Travels'),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Completed Trips',
                              style: AppTypography.bodyStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: AppColors.navy,
                              ),
                            ),
                            Text(
                              _searchController.text.isEmpty
                                  ? '$_totalRecords records'
                                  : '${_filteredTrips.length} of $_totalRecords records',
                              style: AppTypography.bodyStyle(
                                fontSize: 13,
                                color: AppColors.mutedDark,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          onPressed: () {
                            final inbox = AdminNotificationsController.instance;
                            inbox.refresh();
                            showDialog<void>(
                              context: context,
                              builder: (_) => ValueListenableBuilder(
                                valueListenable: inbox.notifications,
                                builder: (_, alerts, _) =>
                                    UnknownTravelAlerts(notifications: alerts),
                              ),
                            );
                          },
                          icon: const Icon(Icons.alt_route),
                          label: const Text('Unknown travel alerts'),
                        ),
                        const SizedBox(height: 12),
                        _buildSearchBar(),
                        const SizedBox(height: 16),
                        _table(),
                        if (_lastPage > 1) ...[
                          const SizedBox(height: 16),
                          _buildPaginationControls(),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPaginationControls() {
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      borderRadius: 12,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'Page $_currentPage of $_lastPage',
            style: const TextStyle(fontSize: 13, color: AppColors.mutedDark),
          ),
          Row(
            children: [
              IconButton(
                onPressed: _currentPage > 1 ? _previousPage : null,
                icon: const Icon(Icons.chevron_left),
                tooltip: 'Previous page',
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: _currentPage < _lastPage ? _nextPage : null,
                icon: const Icon(Icons.chevron_right),
                tooltip: 'Next page',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return GlassCard(
      padding: const EdgeInsets.all(16),
      borderRadius: 12,
      child: Row(
        children: [
          const Icon(Icons.search, color: AppColors.mutedDark, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _searchController,
              decoration: const InputDecoration(
                hintText:
                    'Search current page by driver, vehicle, origin, destination, or date...',
                border: InputBorder.none,
                isDense: true,
                hintStyle: TextStyle(color: AppColors.muted, fontSize: 14),
              ),
              style: const TextStyle(fontSize: 14, color: AppColors.navy),
            ),
          ),
          if (_searchController.text.isNotEmpty)
            IconButton(
              onPressed: () {
                _searchController.clear();
              },
              icon: const Icon(
                Icons.clear,
                size: 18,
                color: AppColors.mutedDark,
              ),
              tooltip: 'Clear search',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
        ],
      ),
    );
  }

  Widget _table() {
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: SkeletonWidgetsWeb.tripTable(rowCount: 7),
      );
    }
    return GlassCard(
      padding: EdgeInsets.zero,
      borderRadius: 18,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth < 850
              ? 850.0
              : constraints.maxWidth;
          return AdminTableScroll(
            child: SizedBox(
              width: width,
              child: Column(
                children: [
                  _header(),
                  const Divider(height: 1, color: AppColors.border),
                  if (_filteredTrips.isEmpty)
                    Padding(
                      padding: AdminSpacing.page(context),
                      child: Text(
                        _searchController.text.isNotEmpty
                            ? 'No trips found matching "${_searchController.text}"'
                            : 'No completed trips found.',
                      ),
                    )
                  else
                    ..._filteredTrips.asMap().entries.map(
                      (entry) => Column(
                        children: [
                          _row(entry.value),
                          if (entry.key < _filteredTrips.length - 1)
                            const Divider(height: 1, color: AppColors.border),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _header() {
    const style = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: AppColors.mutedDark,
      letterSpacing: 0.8,
    );
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          SizedBox(width: 36),
          SizedBox(width: 12),
          Expanded(flex: 5, child: Text('DRIVER NAME', style: style)),
          Expanded(flex: 3, child: Text('VEHICLE', style: style)),
          Expanded(flex: 5, child: Text('DESTINATION', style: style)),
          Expanded(flex: 3, child: Text('DATE', style: style)),
          SizedBox(width: 260),
        ],
      ),
    );
  }

  Widget _row(_TripHistoryData trip) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: AppColors.primary.withValues(alpha: 0.15),
            child: const Icon(
              Icons.person_outline,
              size: 20,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  trip.driverName.isEmpty ? 'Unknown Driver' : trip.driverName,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.navy,
                  ),
                ),
                if (trip.source == 'admin') ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'Created by Admin',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              trip.vehicle.isEmpty ? 'N/A' : trip.vehicle,
              style: const TextStyle(fontSize: 13, color: AppColors.navy),
            ),
          ),
          Expanded(
            flex: 5,
            child: Text(
              trip.destination.isEmpty ? 'N/A' : trip.destination,
              style: const TextStyle(fontSize: 13, color: AppColors.navy),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              trip.departure,
              style: const TextStyle(fontSize: 13, color: AppColors.navy),
            ),
          ),
          SizedBox(
            width: 260,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _showDetails(trip),
                  icon: const Icon(Icons.visibility_outlined, size: 15),
                  label: const Text('View Details'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
