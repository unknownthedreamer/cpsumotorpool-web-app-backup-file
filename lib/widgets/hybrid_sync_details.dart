import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../pages/services/auth_service.dart';
import '../services/api_config.dart';

import '../services/hybrid_tracking_service.dart';
import '../utils/philippine_time.dart';
import 'recorded_trip_route.dart';

const syncMethods = {'lte': 'LTE', 'lora': 'LoRa', 'hybrid': 'LTE + LoRa'};
const syncStatuses = {
  'pending': 'Pending',
  'synchronizing': 'Synchronizing',
  'partially_synchronized': 'Partially synchronized',
  'completed': 'Completed',
  'failed': 'Failed',
  'needs_review': 'Needs review',
};

bool isServerVerified(Object? value) =>
    value == true || (value is int && value == 1) || value == '1';

String syncDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60);
  return [
    if (hours > 0) '${hours}h',
    if (hours > 0 || minutes > 0) '${minutes}m',
    '${seconds}s',
  ].join(' ');
}

String syncSource(Object? value) => switch (value) {
  'live_lte' => 'Live LTE',
  'recovered_lte' => 'LTE recovery',
  'recovered_lora' => 'LoRa recovery',
  _ => syncValue(value),
};

String syncValue(Object? value, [String fallback = 'Unavailable']) =>
    value == null || '$value'.trim().isEmpty ? fallback : '$value';
String syncMethod(Object? value) => syncMethods[value] ?? 'Not yet determined';
String syncStatus(Object? value) => syncStatuses[value] ?? 'Unknown';
String syncTime(Object? value) =>
    formatPhilippineTimestamp(value?.toString(), naiveTimestampIsUtc: true) ??
    'Unavailable';
String syncDrivers(ApiRow row) {
  final names = apiRows(row['associations'])
      .map((a) => a['driver_name'])
      .whereType<String>()
      .where((name) => name.trim().isNotEmpty)
      .toSet();
  return names.isEmpty ? 'Unassigned' : names.join(', ');
}

class SyncPagination extends StatelessWidget {
  const SyncPagination({
    super.key,
    required this.page,
    required this.lastPage,
    this.onChange,
  });
  final int page;
  final int lastPage;
  final ValueChanged<int>? onChange;

  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      IconButton(
        tooltip: 'Previous page',
        onPressed: page > 1 && onChange != null
            ? () => onChange!(page - 1)
            : null,
        icon: const Icon(Icons.chevron_left),
      ),
      Text('Page $page of $lastPage'),
      IconButton(
        tooltip: 'Next page',
        onPressed: page < lastPage && onChange != null
            ? () => onChange!(page + 1)
            : null,
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );
}

class HybridSyncDetails extends StatelessWidget {
  const HybridSyncDetails({super.key, required this.session});
  final String session;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Dialog(
      child: SizedBox(
        width: 820,
        height: 670,
        child: Column(
          children: [
            ListTile(
              title: const Text('Synchronization details'),
              trailing: IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
            const TabBar(
              tabs: [
                Tab(text: 'Overview'),
                Tab(text: 'GPS Records'),
                Tab(text: 'Transfer Logs'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _DetailsPane(session: session, section: ''),
                  _DetailsPane(session: session, section: 'records'),
                  _DetailsPane(session: session, section: 'events'),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DetailsPane extends StatefulWidget {
  const _DetailsPane({required this.session, required this.section});
  final String session;
  final String section;

  @override
  State<_DetailsPane> createState() => _DetailsPaneState();
}

class _DetailsPaneState extends State<_DetailsPane>
    with AutomaticKeepAliveClientMixin {
  int _page = 1;
  late Future<ApiRow> _request = _get();
  @override
  bool get wantKeepAlive => true;
  Future<ApiRow> _get() => HybridTrackingService.get(
    'gps/sync-sessions/${widget.session}${widget.section.isEmpty ? '' : '/${widget.section}'}',
    {'page': '$_page'},
  );
  void _reload([int? page]) => setState(() {
    _page = page ?? _page;
    _request = _get();
  });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<ApiRow>(
      future: _request,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(snapshot.error.toString()),
                TextButton(onPressed: _reload, child: const Text('Retry')),
              ],
            ),
          );
        }
        final row = snapshot.data ?? {};
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _reload,
                child: const Text('Refresh'),
              ),
            ),
            if (widget.section.isEmpty)
              ..._overview(row)
            else ...[
              if (apiRows(row['data']).isEmpty) const Text('No entries found.'),
              for (final entry in apiRows(row['data']))
                if (widget.section == 'records')
                  _record(entry)
                else
                  _event(entry),
              SyncPagination(
                page: _page,
                lastPage: int.tryParse('${row['last_page']}') ?? 1,
                onChange: _reload,
              ),
            ],
          ],
        );
      },
    );
  }

  List<Widget> _fields(ApiRow fields) => [
    for (final entry in fields.entries)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: SelectableText('${entry.key}: ${syncValue(entry.value)}'),
      ),
  ];

  List<Widget> _overview(ApiRow r) {
    final start = DateTime.tryParse('${r['started_at']}');
    final end = DateTime.tryParse('${r['completed_at']}');
    final duration = start != null && end != null && !end.isBefore(start)
        ? end.difference(start)
        : null;
    final percent = double.tryParse('${r['progress_percent']}');
    return [
      ..._fields({
        'Vehicle': r['vehicle_name'],
        'Plate': r['plate_no'],
        'Device': r['device_id'],
        'Drivers': syncDrivers(r),
        'Method': syncMethod(r['method']),
        'Status': syncStatus(r['status']),
        'Acknowledged': r['acknowledged'],
        'Total': r['total'],
        'Actual pending': r['pending'],
        'Progress': percent == null ? null : '${r['progress_percent']}%',
        'Duplicates': r['duplicates'],
        'Failures': r['failures'],
        'Conflicts': r['conflicts'],
        'Started': syncTime(r['started_at']),
        'Completed': syncTime(r['completed_at']),
        'Synchronization duration': duration == null
            ? null
            : syncDuration(duration),
        'Hardware-reported pending': r['reported_pending'],
        'Report time': syncTime(r['reported_at']),
        'Report status': r['reported_at'] == null
            ? 'No report'
            : (r['reported_pending_stale'] == true ? 'Stale' : 'Recent'),
      }),
      if (percent != null && percent.isFinite)
        LinearProgressIndicator(value: (percent / 100).clamp(0.0, 1.0)),
      for (final a in apiRows(r['associations']))
        Text(
          'Trip #${a['trip_id']}, leg ${a['movement_no']} ? ${syncValue(a['driver_name'], 'Unassigned')}',
        ),
      for (final i in apiRows(r['interruptions']))
        ExpansionTile(
          title: const Text('GPS delivery interruption'),
          children: [InterruptionDetails(item: i)],
        ),
    ];
  }

  Widget _record(ApiRow r) => ExpansionTile(
    title: Text(syncValue(r['record_id'], 'Sequence ${r['scope_sequence']}')),
    subtitle: Text(
      [
        r['acknowledged'] == true ? 'Server acknowledged' : 'Pending',
        if (r['upload_source'] != null) syncSource(r['upload_source']),
      ].join(' / '),
    ),
    childrenPadding: const EdgeInsets.all(12),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: _fields({
      'Sequence': r['device_sequence'] ?? r['scope_sequence'],
      'Latitude': r['latitude'],
      'Longitude': r['longitude'],
      'Satellites': r['satellites'],
      'Captured': syncTime(r['captured_at']),
      'Received': syncTime(r['received_at']),
      'Upload source': syncSource(r['upload_source']),
      'Original cellular connectivity': r['original_cellular_connectivity'],
      'Original delivery': r['original_delivery'],
      if (apiRows(r['associations']).isNotEmpty)
        'Trips': apiRows(
          r['associations'],
        ).map((t) => '#${t['trip_id']} (leg ${t['movement_no']})').join(', '),
      if (r['unknown_travel'] is Map)
        'Unknown travel': apiRow(r['unknown_travel'])['id'],
    }),
  );

  Widget _event(ApiRow r) {
    final details = apiRow(r['details']);
    final packet = apiRow(details['gps_packet']);
    const packetFields = {
      'device_id',
      'record_id',
      'device_sequence',
      'captured_at',
      'latitude',
      'longitude',
      'satellites',
      'upload_source',
      'original_cellular_connectivity',
      'original_delivery',
    };
    return ExpansionTile(
      title: Text(switch (r['type']) {
        'lte_to_lora' => 'Switched from LTE to LoRa',
        'lora_to_lte' => 'Switched from LoRa to LTE',
        'acknowledged' => 'GPS acknowledged',
        _ => syncValue(r['type']).replaceAll('_', ' '),
      }),
      subtitle: Text(
        isServerVerified(r['server_verified'])
            ? 'Server verified'
            : 'Hardware reported',
      ),
      childrenPadding: const EdgeInsets.all(12),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ..._fields({
          'Method': syncMethod(r['method']),
          'Occurred': syncTime(r['occurred_at']),
          'Received': syncTime(r['received_at']),
          for (final key in [
            'record_id',
            'sequence',
            'http_status',
            'retry_attempt',
            'error_code',
            'rssi',
            'snr',
          ])
            if (details[key] != null) key: details[key],
        }),
        if (packet.isNotEmpty &&
            details['packet_representation'] == 'canonical_from_validated_gps')
          ExpansionTile(
            title: const Text('Reconstructed validated GPS packet'),
            children: [
              SelectableText(
                const JsonEncoder.withIndent('  ').convert({
                  for (final entry in packet.entries)
                    if (packetFields.contains(entry.key) &&
                        (entry.value is String || entry.value is num))
                      entry.key: entry.value,
                }),
              ),
            ],
          ),
        for (final review in apiRows(r['reviews']))
          ..._fields({
            'Review decision': review['decision'],
            'Notes': review['notes'],
            'Reviewed': syncTime(review['reviewed_at']),
          }),
        if (isServerVerified(r['server_verified']) &&
            r['type'] == 'conflict' &&
            r['id'] is int)
          TextButton(
            onPressed: () async {
              await showDialog<void>(
                context: context,
                builder: (_) => _ReviewDialog(
                  session: widget.session,
                  event: r['id'] as int,
                ),
              );
              if (mounted) _reload();
            },
            child: const Text('Review conflict'),
          ),
      ],
    );
  }
}

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog({required this.session, required this.event});
  final String session;
  final int event;
  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  String _decision = 'keep_pending';
  final _notes = TextEditingController();
  ApiRow? _previous;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  String _uuid() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return [
      hex.substring(0, 8),
      hex.substring(8, 12),
      hex.substring(12, 16),
      hex.substring(16, 20),
      hex.substring(20),
    ].join('-');
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final decision = _decision;
    final notes = _notes.text.trim();
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Submit review?'),
          content: const Text(
            'This records an audit decision. GPS acknowledgement and stored coordinates stay as recorded.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirm review'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      const storage = FlutterSecureStorage();
      final account = await AuthService.getNotificationAccountScope();
      final draftKey = account == null
          ? null
          : '${ApiConfig.storageNamespace}:sync-review:$account:${widget.session}:${widget.event}';
      if (draftKey != null && _previous == null) {
        final saved = await storage.read(key: draftKey);
        if (saved != null) {
          try {
            _previous = apiRow(jsonDecode(saved));
          } on FormatException {
            _previous = null;
          }
        }
      }
      if (_previous?['decision'] != decision || _previous?['notes'] != notes) {
        _previous = {
          'review_id': _uuid(),
          'decision': decision,
          'notes': notes,
        };
      }
      if (draftKey != null) {
        await storage.write(key: draftKey, value: jsonEncode(_previous));
      }
      await HybridTrackingService.review(
        widget.session,
        widget.event,
        _previous!,
      );
      if (draftKey != null) await storage.delete(key: draftKey);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Review GPS conflict'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _decision,
            items: const [
              DropdownMenuItem(
                value: 'keep_pending',
                child: Text('Keep pending'),
              ),
              DropdownMenuItem(
                value: 'retry_original',
                child: Text('Retry original'),
              ),
              DropdownMenuItem(value: 'escalate', child: Text('Escalate')),
            ],
            onChanged: _saving
                ? null
                : (value) => setState(() => _decision = value!),
          ),
          TextField(
            controller: _notes,
            enabled: !_saving,
            maxLength: 500,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Notes'),
          ),
          if (_error != null) Text(_error!),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      FilledButton(
        onPressed: _saving ? null : _submit,
        child: Text(_saving ? 'Submitting...' : 'Submit review'),
      ),
    ],
  );
}
