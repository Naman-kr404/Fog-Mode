import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/fogmode_models.dart';
import '../services/api_client.dart';
import 'crowdsourcing_models.dart';

class NavigationApiService {
  final FogModeApiClient _api;
  final http.Client? _httpClient;

  NavigationApiService({
    required FogModeApiClient api,
    http.Client? httpClient,
  })  : _api = api,
        _httpClient = httpClient;

  Future<StationNavigationLayout?> getNavigationLayout(
    String stationCode, {
    String targetPlatform = '',
    String fromPlatform = '',
  }) async {
    final code = stationCode.trim().toUpperCase();
    if (code.isEmpty) return null;

    final queryParams = <String, String>{};
    if (targetPlatform.trim().isNotEmpty) {
      queryParams['platform'] = targetPlatform.trim();
    }
    if (fromPlatform.trim().isNotEmpty) {
      queryParams['from_platform'] = fromPlatform.trim();
    }

    final uri = Uri.parse(
      '${_api.baseUrl}/api/v1/stations/${Uri.encodeComponent(code)}/navigation',
    ).replace(queryParameters: queryParams.isEmpty ? null : queryParams);

    final client = _httpClient ?? http.Client();
    final ownsClient = _httpClient == null;
    try {
      final res = await client.get(uri, headers: {'Accept': 'application/json'});
      if (res.statusCode == 404) {
        return null;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw FogModeApiException(
          'Failed to load navigation layout (${res.statusCode})',
        );
      }
      return StationNavigationLayout.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    } finally {
      if (ownsClient) client.close();
    }
  }

  Future<StationLayout?> getCrowdsourcedMap(String stationCode) async {
    final code = stationCode.trim().toUpperCase();
    if (code.isEmpty) return null;

    final uri = Uri.parse(
      '${_api.baseUrl}/api/v1/stations/${Uri.encodeComponent(code)}/crowdsourced-map',
    );
    final client = _httpClient ?? http.Client();
    final ownsClient = _httpClient == null;
    try {
      final res = await client.get(uri, headers: {'Accept': 'application/json'});
      if (res.statusCode == 404) {
        return null;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw FogModeApiException(
          'Failed to load crowdsourced station map (${res.statusCode})',
        );
      }
      return StationLayout.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    } finally {
      if (ownsClient) client.close();
    }
  }

  Future<StationLayout?> getCombinedMap(String stationCode) async {
    final code = stationCode.trim().toUpperCase();
    if (code.isEmpty) return null;

    final uri = Uri.parse(
      '${_api.baseUrl}/api/v1/stations/${Uri.encodeComponent(code)}/combined-map',
    );
    final client = _httpClient ?? http.Client();
    final ownsClient = _httpClient == null;
    try {
      final res = await client.get(uri, headers: {'Accept': 'application/json'});
      if (res.statusCode == 404) {
        return null;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw FogModeApiException(
          'Failed to load combined station map (${res.statusCode})',
        );
      }
      return StationLayout.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    } finally {
      if (ownsClient) client.close();
    }
  }
}
