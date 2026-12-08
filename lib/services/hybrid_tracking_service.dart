import 'dart:convert';

import 'package:http/http.dart' as http;

import '../pages/services/auth_service.dart';
import 'api_config.dart';
import 'api_reads.dart';
import 'gps_service.dart';

typedef ApiRow = Map<String, dynamic>;

List<ApiRow> apiRows(Object? value) =>
    value is List ? value.whereType<Map>().map(ApiRow.from).toList() : [];

ApiRow apiRow(Object? value) => value is Map ? ApiRow.from(value) : {};

class HybridApiException implements Exception {
  const HybridApiException(this.message, this.status);
  final String message;
  final int status;

  @override
  String toString() => message;
}

class HybridTrackingService {
  static Future<ApiRow> get(String path, [Map<String, String>? query]) =>
      _request(path, query: query);

  static Future<ApiRow> sessions({
    required int page,
    String search = '',
    String? method,
    String? status,
  }) => get('gps/sync-sessions', {
    'page': '$page',
    if (search.isNotEmpty) 'search': search,
    'method': ?method,
    'status': ?status,
  });

  static Future<ApiRow> review(String session, int event, ApiRow review) =>
      _request(
        'gps/sync-sessions/$session/events/$event/reviews',
        data: review,
      );

  static Future<ApiRow> _request(
    String path, {
    Map<String, String>? query,
    ApiRow? data,
  }) async {
    final token = await AuthService.getToken();
    if (token == null || token.isEmpty) {
      throw const GpsAccessException('Please log in again.');
    }
    final uri = ApiConfig.apiUri(path, queryParameters: query);
    final headers = {
      'Accept': 'application/json',
      'Authorization': 'Bearer $token',
      if (data != null) 'Content-Type': 'application/json',
    };
    final response = data == null
        ? await ApiReads.get(uri, headers: headers)
        : await http
              .post(uri, headers: headers, body: jsonEncode(data))
              .timeout(const Duration(seconds: 20));
    if (await AuthService.getToken() != token ||
        response.statusCode == 401 ||
        response.statusCode == 403) {
      throw const GpsAccessException('Access denied. Please log in again.');
    }
    ApiRow body = {};
    try {
      body = apiRow(jsonDecode(response.body));
    } on FormatException {
      if (response.statusCode >= 200 && response.statusCode < 300) rethrow;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final errors = apiRow(body['errors']);
      final first = errors.values
          .whereType<List>()
          .expand((items) => items)
          .firstOrNull;
      throw HybridApiException(
        (first ?? body['message'] ?? 'Request failed (${response.statusCode}).')
            .toString(),
        response.statusCode,
      );
    }
    return body;
  }
}
