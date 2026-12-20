import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, gzip;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../models/fogmode_models.dart';

class FogModeApiException implements Exception {
  final String message;
  const FogModeApiException(this.message);

  @override
  String toString() => message;
}

class FogModeStreamEvent {
  final String type; // snapshot, alert, heartbeat
  final Map<String, dynamic>? payload;

  const FogModeStreamEvent({required this.type, this.payload});
}

class FogModeApiClient {
  String baseUrl;

  FogModeApiClient({String? baseUrl})
      : baseUrl = baseUrl ?? _defaultBaseUrl();

  static String _defaultBaseUrl() {
    const defined = String.fromEnvironment('API_BASE');
    if (defined.isNotEmpty) return defined;
    if (!kIsWeb && Platform.isAndroid) {
      return 'http://10.0.2.2:8080';
    }
    return 'http://localhost:8080';
  }

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final headers = {'Content-Type': 'application/json'};
    late http.Response res;

    switch (method) {
      case 'GET':
        res = await http.get(_uri(path), headers: headers);
        break;
      case 'POST':
        res = await http.post(
          _uri(path),
          headers: headers,
          body: body == null ? null : jsonEncode(body),
        );
        break;
      case 'PUT':
        res = await http.put(
          _uri(path),
          headers: headers,
          body: body == null ? null : jsonEncode(body),
        );
        break;
      case 'DELETE':
        res = await http.delete(_uri(path), headers: headers);
        break;
      default:
        throw FogModeApiException('Unsupported HTTP method: $method');
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      String msg = res.body;
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic> && decoded['error'] != null) {
          msg = decoded['error'].toString();
        }
      } catch (_) {}
      throw FogModeApiException(
        msg.isNotEmpty ? msg : 'Request failed (${res.statusCode})',
      );
    }

    if (res.statusCode == 204 || res.body.isEmpty) {
      return null;
    }
    return jsonDecode(res.body);
  }

  Future<List<Station>> listStations() async {
    final data = await _request('GET', '/api/v1/stations') as Map<String, dynamic>;
    final raw = (data['stations'] as List?) ?? [];
    return raw.whereType<Map<String, dynamic>>().map(Station.fromJson).toList();
  }

  Future<List<Journey>> listJourneys() async {
    final data = await _request('GET', '/api/v1/journeys') as Map<String, dynamic>;
    final raw = (data['journeys'] as List?) ?? [];
    return raw.whereType<Map<String, dynamic>>().map(Journey.fromJson).toList();
  }

  Future<JourneySnapshot> getSnapshot(String journeyId) async {
    final data =
        await _request('GET', '/api/v1/journeys/$journeyId') as Map<String, dynamic>;
    return JourneySnapshot.fromJson(data);
  }

  Future<JourneySnapshot> createJourney(Map<String, dynamic> payload) async {
    final data = await _request('POST', '/api/v1/journeys', body: payload)
        as Map<String, dynamic>;
    return JourneySnapshot.fromJson(data);
  }

  Future<void> deleteJourney(String journeyId) async {
    await _request('DELETE', '/api/v1/journeys/$journeyId');
  }

  Future<JourneySnapshot> refreshNTES(String journeyId) async {
    final data = await _request('POST', '/api/v1/journeys/$journeyId/refresh')
        as Map<String, dynamic>;
    return JourneySnapshot.fromJson(data);
  }

  Future<JourneySnapshot> submitStatus(
    String journeyId,
    Map<String, dynamic> input,
  ) async {
    final data = await _request(
      'POST',
      '/api/v1/journeys/$journeyId/status',
      body: input,
    ) as Map<String, dynamic>;
    return JourneySnapshot.fromJson(data);
  }

  Future<JourneySnapshot> updatePreferences(
    String journeyId,
    PassengerPreferences prefs,
  ) async {
    final data = await _request(
      'PUT',
      '/api/v1/journeys/$journeyId/preferences',
      body: prefs.toJson(),
    ) as Map<String, dynamic>;
    return JourneySnapshot.fromJson(data);
  }

  Future<ConnectionLookupResult> lookupConnection({
    required String train1Number,
    required String train1Date,
    required String train2Number,
    required String train2Date,
  }) async {
    final data = await _request(
      'POST',
      '/api/v1/ntes/connection-lookup',
      body: {
        'train1_number': train1Number,
        'train1_date': train1Date,
        'train2_number': train2Number,
        'train2_date': train2Date,
      },
    ) as Map<String, dynamic>;
    return ConnectionLookupResult.fromJson(data);
  }

  Future<AlternateTrainsResponse> findAlternateTrains(String journeyId) async {
    final data = await _request('GET', '/api/v1/journeys/$journeyId/alternatives')
        as Map<String, dynamic>;
    return AlternateTrainsResponse.fromJson(data);
  }

  Future<List<StationLayout>> listStationLayouts() async {
    final data =
        await _request('GET', '/api/v1/station-layouts') as Map<String, dynamic>;
    final raw = (data['layouts'] as List?) ?? [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(StationLayout.fromJson)
        .toList();
  }

  Future<StationLayout?> getStationLayout(String code) async {
    try {
      final data = await _request(
        'GET',
        '/api/v1/stations/${Uri.encodeComponent(code)}/layout',
      ) as Map<String, dynamic>;
      return StationLayout.fromJson(data);
    } on FogModeApiException {
      return null;
    }
  }

  /// Fetches the combined map (manual `station_map` verified against `crowdsourced_map`)
  /// where matching blocks are green and mismatched/missing blocks are red (`unverified`).
  Future<StationLayout?> getCombinedStationLayout(String code) async {
    try {
      final data = await _request(
        'GET',
        '/api/v1/stations/${Uri.encodeComponent(code)}/combined-map',
      ) as Map<String, dynamic>;
      return StationLayout.fromJson(data);
    } on FogModeApiException {
      return getStationLayout(code);
    }
  }

  Future<StationLayout> saveStationLayout(StationLayout layout) async {
    final data = await _request(
      'PUT',
      '/api/v1/stations/${Uri.encodeComponent(layout.stationCode)}/layout',
      body: layout.toJson(),
    ) as Map<String, dynamic>;
    return StationLayout.fromJson(data);
  }

  Future<StationLayout> submitLayoutFeedback(
    String code, {
    required bool accurate,
    String comment = '',
  }) async {
    final data = await _request(
      'POST',
      '/api/v1/stations/${Uri.encodeComponent(code)}/layout/feedback',
      body: {'accurate': accurate, 'comment': comment},
    ) as Map<String, dynamic>;
    return StationLayout.fromJson(data);
  }

  /// Sends a compressed gzip JSON batch of 1Hz station telemetry to DynamoDB.
  Future<TelemetryBatchReceipt> uploadTelemetryBatch(
    Map<String, dynamic> payload,
  ) async {
    final rawBytes = utf8.encode(jsonEncode(payload));
    const useGzip = !kIsWeb;
    final bodyBytes = useGzip ? gzip.encode(rawBytes) : rawBytes;
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (useGzip) 'Content-Encoding': 'gzip',
    };

    final res = await http.post(
      _uri('/api/v1/telemetry/batch'),
      headers: headers,
      body: bodyBytes,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      String msg = res.body;
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic> && decoded['error'] != null) {
          msg = decoded['error'].toString();
        }
      } catch (_) {}
      throw FogModeApiException(
        msg.isNotEmpty ? msg : 'Telemetry upload failed (${res.statusCode})',
      );
    }
    return TelemetryBatchReceipt.fromJson(
      jsonDecode(res.body) as Map<String, dynamic>,
    );
  }

  /// Subscribes to the Go backend's Server-Sent Events stream for live snapshot & alert updates.
  Stream<FogModeStreamEvent> subscribeJourneyEvents(String journeyId) async* {
    final client = http.Client();
    try {
      final request = http.Request(
        'GET',
        _uri('/api/v1/journeys/$journeyId/events'),
      )..headers['Accept'] = 'text/event-stream';

      final streamed = await client.send(request);
      String currentEvent = 'message';
      final dataLines = <String>[];

      await for (final line
          in streamed.stream.transform(utf8.decoder).transform(const LineSplitter())) {
        if (line.isEmpty) {
          if (dataLines.isNotEmpty) {
            final raw = dataLines.join('\n');
            dataLines.clear();
            try {
              final decoded = jsonDecode(raw);
              if (decoded is Map<String, dynamic>) {
                yield FogModeStreamEvent(
                  type: currentEvent,
                  payload: decoded['payload'] as Map<String, dynamic>?,
                );
              }
            } catch (_) {}
          }
          currentEvent = 'message';
        } else if (line.startsWith('event:')) {
          currentEvent = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          dataLines.add(line.substring(5).trim());
        }
      }
    } finally {
      client.close();
    }
  }
}
