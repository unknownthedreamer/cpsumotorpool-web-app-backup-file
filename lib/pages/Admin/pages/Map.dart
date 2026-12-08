import '../../../widgets/recorded_trip_route.dart';
// ignore_for_file: file_names
import 'package:flutter/material.dart';
import 'package:cpsumotorpooladmin/widgets/active_vehicles_map.dart';
import 'package:cpsumotorpooladmin/widgets/app_shell.dart';

import 'package:cpsumotorpooladmin/widgets/saved_destinations_dialog.dart';

class MapPage extends StatelessWidget {
  const MapPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppShell(
      currentRoute: '/map',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pad = constraints.maxWidth < 700 ? 12.0 : 20.0;
          return SingleChildScrollView(
            child: SizedBox(
              height: constraints.maxHeight < 520 ? 520 : constraints.maxHeight,
              child: Padding(
                padding: EdgeInsets.all(pad),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const PageHeader(
                      title: 'Map',
                      subtitle:
                          'Vehicle locations, GPS freshness, and tracker heartbeat status',
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => const SavedDestinationsDialog(),
                        ),
                        icon: const Icon(Icons.add_location_alt_outlined),
                        label: const Text('Saved destinations'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const RouteColorLegend(),
                    Expanded(
                      child: GlassCard(
                        padding: const EdgeInsets.all(8),
                        borderRadius: 16,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: const ActiveVehiclesMap(initialZoom: 12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Wrap(
                      spacing: 16,
                      runSpacing: 6,
                      children: [
                        _MapLegend(
                          color: Color(0xFF9CA3AF),
                          label: 'Idle vehicle',
                        ),
                        _MapLegend(
                          color: Color(0xFF3B82F6),
                          label: 'Scheduled / pre-trip',
                        ),
                        _MapLegend(
                          color: Color(0xFF16A34A),
                          label: 'Active authorized trip',
                        ),
                        _MapLegend(
                          color: Color(0xFFF97316),
                          label: 'Unauthorized movement',
                        ),
                        _MapLegend(
                          color: Colors.green,
                          label: 'Tracker online',
                        ),
                        _MapLegend(
                          color: Colors.amber,
                          label: 'Tracker unstable',
                        ),
                        _MapLegend(
                          color: Colors.red,
                          label: 'Tracker unreachable',
                        ),
                        Text(
                          'Refresh every 5 seconds',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.mutedDark,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MapLegend extends StatelessWidget {
  const _MapLegend({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, size: 10, color: color),
      const SizedBox(width: 6),
      Text(
        label,
        style: const TextStyle(fontSize: 12, color: AppColors.mutedDark),
      ),
    ],
  );
}
