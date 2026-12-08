import 'package:flutter/material.dart';

import '../../../services/hybrid_tracking_service.dart';
import '../../../services/vehicle_service.dart';
import '../../../widgets/recorded_trip_route.dart';
import '../../../utils/philippine_time.dart';

class UnknownTravels extends StatefulWidget {
  const UnknownTravels({super.key});

  @override
  State<UnknownTravels> createState() => _UnknownTravelsState();
}

class _UnknownTravelsState extends State<UnknownTravels> {
  late Future<List<ApiRow>> _vehicles = _loadVehicles();
  late DateTime _date = DateTime.now().toUtc().add(const Duration(hours: 8));
  int? _vehicle;
  ApiRow? _vehicleDetails;
  Future<ApiRow>? _results;
  String? _selected;

  Future<List<ApiRow>> _loadVehicles() async {
    final vehicles = <ApiRow>[];
    int lastPage = 1;
    for (var page = 1; page <= lastPage; page++) {
      final response = await VehicleService.getVehicles(
        page: page,
        perPage: 50,
      );
      vehicles.addAll(
        apiRows(response is List ? response : apiRow(response)['data']),
      );
      lastPage = int.tryParse('${apiRow(response)['last_page']}') ?? 1;
    }
    return vehicles
        .where((row) => int.tryParse('${row['id']}') != null)
        .toList();
  }

  String get _day => _date.toIso8601String().substring(0, 10);

  void _load({bool clear = false}) {
    final vehicle = _vehicle;
    setState(() {
      if (clear) _selected = null;
      _results = vehicle == null
          ? null
          : HybridTrackingService.get('gps/vehicles/$vehicle/unknown-travels', {
              'date': _day,
            });
    });
  }

  String _time(ApiRow row, bool start) {
    final points = apiRows(apiRow(row['route'])['points']);
    if (points.isEmpty) return 'Unavailable';
    final point = start ? points.first : points.last;
    return formatPhilippineTimestamp(
          (point['captured_at'] ?? point['recorded_at'])?.toString(),
          naiveTimestampIsUtc: true,
        ) ??
        'Unavailable';
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 880,
      height: 690,
      child: Column(
        children: [
          ListTile(
            title: const Text('Unknown Travels'),
            trailing: IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(context),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FutureBuilder<List<ApiRow>>(
                      future: _vehicles,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return TextButton(
                            onPressed: () =>
                                setState(() => _vehicles = _loadVehicles()),
                            child: const Text(
                              'Vehicle list unavailable. Retry',
                            ),
                          );
                        }
                        if (!snapshot.hasData) {
                          return const CircularProgressIndicator();
                        }
                        if (snapshot.requireData.isEmpty) {
                          return const Text('No vehicles available.');
                        }
                        return SizedBox(
                          width: 250,
                          child: DropdownButtonFormField<int>(
                            initialValue: _vehicle,
                            decoration: const InputDecoration(
                              labelText: 'Vehicle',
                            ),
                            isExpanded: true,
                            items: [
                              for (final row in snapshot.requireData)
                                DropdownMenuItem(
                                  value: int.parse('${row['id']}'),
                                  child: Text(
                                    '${row['name'] ?? 'Vehicle'} (${row['plate_no'] ?? 'No plate'})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (value) {
                              _vehicle = value;
                              _vehicleDetails = snapshot.requireData
                                  .where(
                                    (row) =>
                                        int.tryParse('${row['id']}') == value,
                                  )
                                  .firstOrNull;
                              _load(clear: true);
                            },
                          ),
                        );
                      },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_today),
                      label: Text('$_day PHT'),
                      onPressed: () async {
                        final now = DateTime.now().toUtc().add(
                          const Duration(hours: 8),
                        );
                        final date = await showDatePicker(
                          context: context,
                          initialDate: DateTime(
                            _date.year,
                            _date.month,
                            _date.day,
                          ),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(now.year, now.month, now.day),
                        );
                        if (date != null && mounted) {
                          _date = date;
                          _load(clear: true);
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'Refresh travels',
                      icon: const Icon(Icons.refresh),
                      onPressed: _vehicle == null ? null : _load,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_results == null)
                  const Text('Select a vehicle to view recorded travel.')
                else
                  FutureBuilder<ApiRow>(
                    future: _results,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      if (snapshot.hasError) {
                        return Text(snapshot.error.toString());
                      }
                      final rows = apiRows(snapshot.data?['data']);
                      final selection = rows
                          .where(
                            (row) =>
                                row['id'] == _selected ||
                                (row['aliases'] is List &&
                                    (row['aliases'] as List).contains(
                                      _selected,
                                    )),
                          )
                          .firstOrNull;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (rows.isEmpty)
                            const Text(
                              'No unknown travel recorded for this date.',
                            ),
                          for (final row in rows)
                            ListTile(
                              isThreeLine: true,
                              selected: identical(selection, row),
                              leading: const Icon(Icons.route_outlined),
                              title: Text(
                                row['classification'] == 'approved_pre_trip'
                                    ? 'Approved pre-trip movement'
                                    : row['classification'] ==
                                          'unauthorized_travel'
                                    ? 'Unauthorized travel'
                                    : 'Unknown movement',
                              ),
                              subtitle: Text(
                                '${_vehicleDetails?['name'] ?? 'Vehicle'} (${_vehicleDetails?['plate_no'] ?? 'No plate'})'
                                ' / ${row['driver_name'] ?? 'Unassigned'}\n'
                                '${row['id']}${row['pre_trip_id'] == null ? '' : ' / Trip #${row['pre_trip_id']}'}\n'
                                'First fix: ${_time(row, true)}\nLast fix: ${_time(row, false)}',
                              ),
                              onTap: () =>
                                  setState(() => _selected = '${row['id']}'),
                            ),
                          if (selection != null)
                            RecordedRouteMap(
                              key: ValueKey(selection['id']),
                              legs: [apiRow(selection['route'])],
                            ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
