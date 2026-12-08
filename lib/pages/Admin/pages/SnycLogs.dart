// ignore_for_file: file_names
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/gps_service.dart';
import '../../../services/hybrid_tracking_service.dart';
import '../../../widgets/app_shell.dart';
import '../../../widgets/hybrid_sync_details.dart';
import 'gps_receipt_log.dart';

class SyncLogs extends StatefulWidget {
  const SyncLogs({super.key, this.loadLogs});
  final Future<ApiRow> Function(int page)? loadLogs;

  @override
  State<SyncLogs> createState() => _SyncLogsState();
}

class _SyncLogsState extends State<SyncLogs> with WidgetsBindingObserver {
  final _search = TextEditingController();
  Timer? _timer;
  Timer? _debounce;
  bool _visible = true;
  bool _loading = true;
  bool _inFlight = false;
  bool _reload = false;
  String? _error;
  String? _method;
  String? _status;
  int _page = 1;
  int _lastPage = 1;
  int _version = 0;
  List<ApiRow> _rows = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && _visible && ModalRoute.of(context)?.isCurrent != false) {
        _load();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (_visible && mounted && ModalRoute.of(context)?.isCurrent != false) {
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _change({int page = 1}) {
    _version++;
    setState(() {
      _page = page;
      _loading = true;
      _rows = [];
      _error = null;
    });
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    if (_inFlight) {
      _reload = _reload || _loading;
      return;
    }
    _inFlight = true;
    final version = _version;
    try {
      final result =
          await (widget.loadLogs?.call(_page) ??
              HybridTrackingService.sessions(
                page: _page,
                search: _search.text.trim(),
                method: _method,
                status: _status,
              ));
      if (!mounted || version != _version) return;
      setState(() {
        _rows = apiRows(result['data']);
        _lastPage = int.tryParse('${result['last_page']}') ?? 1;
        _error = null;
      });
    } catch (error) {
      if (!mounted || version != _version) return;
      setState(() {
        if (error is GpsAccessException) _rows = [];
        _error = error.toString();
      });
    } finally {
      _inFlight = false;
      if (mounted && version == _version) setState(() => _loading = false);
      if (_reload) {
        _reload = false;
        _load();
      }
    }
  }

  Widget _filter(
    String label,
    String? value,
    Map<String, String> options,
    ValueChanged<String?> change,
  ) => SizedBox(
    width: 180,
    child: DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: value ?? '',
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem(value: '', child: Text('All $label')),
        for (final item in options.entries)
          if (item.key.isNotEmpty)
            DropdownMenuItem(
              value: item.key,
              child: Text(item.value, overflow: TextOverflow.ellipsis),
            ),
      ],
      onChanged: (value) {
        change(value == '' ? null : value);
        _change();
      },
    ),
  );

  @override
  Widget build(BuildContext context) => AppShell(
    currentRoute: '/sync-logs',
    child: AdminPageScaffold(
      title: 'Sync Logs',
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 270,
                  child: TextField(
                    controller: _search,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: 'Search vehicle, plate or driver',
                      counterText: '',
                    ),
                    onChanged: (_) {
                      _debounce?.cancel();
                      _debounce = Timer(
                        const Duration(milliseconds: 350),
                        _change,
                      );
                    },
                  ),
                ),
                _filter(
                  'methods',
                  _method,
                  syncMethods,
                  (value) => _method = value,
                ),
                _filter(
                  'statuses',
                  _status,
                  syncStatuses,
                  (value) => _status = value,
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const GpsReceiptLog()),
                  ),
                  child: const Text('GPS receipts'),
                ),
                IconButton(
                  tooltip: 'Refresh sync logs',
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) Text(_error!),
            if (!_loading && _error == null && _rows.isEmpty)
              const Text('No synchronization sessions found.'),
            if (_rows.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  dataRowMinHeight: 56,
                  dataRowMaxHeight: 100,
                  columns: const [
                    DataColumn(label: Text('Vehicle / Driver')),
                    DataColumn(label: Text('Method')),
                    DataColumn(label: Text('Records')),
                    DataColumn(label: Text('Status')),
                    DataColumn(label: Text('Action')),
                  ],
                  rows: [
                    for (final row in _rows)
                      DataRow(
                        cells: [
                          DataCell(
                            Text(
                              '${syncValue(row['vehicle_name'], 'Unknown vehicle')} / ${syncValue(row['plate_no'])}\n${syncDrivers(row)}',
                            ),
                          ),
                          DataCell(Text(syncMethod(row['method']))),
                          DataCell(
                            Text(
                              '${syncValue(row['acknowledged'])}/${syncValue(row['total'])}',
                            ),
                          ),
                          DataCell(Text(syncStatus(row['status']))),
                          DataCell(
                            TextButton(
                              onPressed: row['id'] == null
                                  ? null
                                  : () => showDialog<void>(
                                      context: context,
                                      builder: (_) => HybridSyncDetails(
                                        session: '${row['id']}',
                                      ),
                                    ),
                              child: const Text('View Details'),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            SyncPagination(
              page: _page,
              lastPage: _lastPage,
              onChange: _loading ? null : (page) => _change(page: page),
            ),
          ],
        ),
      ),
    ),
  );
}
