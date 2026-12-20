import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fog_mode/crowdsourcing/crowdsourcing_models.dart';
import 'package:fog_mode/crowdsourcing/navigation_api_service.dart';
import 'package:fog_mode/crowdsourcing/platform_route_screen.dart';
import 'package:fog_mode/models/fogmode_models.dart';
import 'package:fog_mode/services/api_client.dart';
import 'package:fog_mode/services/sensor_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _IdleSensorBridge implements SensorPlatformBridge {
  @override
  Future<SensorCapabilities> getCapabilities() async => SensorCapabilities.unknown;
  @override
  Future<SensorPermissionStatus> requestLocationPermission() async =>
      SensorPermissionStatus.denied;
  @override
  Future<SensorPermissionStatus> requestBarometerPermission() async =>
      SensorPermissionStatus.unavailable;
  @override
  Future<GpsReading> readGpsAndAltitude() async => throw UnimplementedError();
  @override
  Future<BarometerReading> readBarometer() async => throw UnimplementedError();
  @override
  Future<void> startTrackingSession() async {}
  @override
  Future<void> stopTrackingSession() async {}
  @override
  Future<({GpsReading? gps, BarometerReading? barometer})>
      readLatestSample() async => (gps: null, barometer: null);
  @override
  Future<String?> getOrCreateAnonymousUserId() async => 'anon-route-test';
  @override
  Future<void> openAppSettings() async {}
  @override
  Future<void> openLocationSettings() async {}
}

void main() {
  test('StationNavigationLayout resolves local steps across bridge to target platform',
      () {
    final layout = StationNavigationLayout.fromJson({
      'station_id': 'JTJ',
      'version': 2,
      'updated_at': '2026-12-20T00:00:00Z',
      'trace_count': 6,
      'user_count': 4,
      'nodes': [
        {
          'node_id': 'ent_1',
          'type': 'entrance',
          'lat': 12.569,
          'lon': 78.573,
          'platform_label': '',
          'user_count': 4,
          'confidence': 0.9,
        },
        {
          'node_id': 'bridge_1',
          'type': 'bridge',
          'lat': 12.5691,
          'lon': 78.5733,
          'platform_label': '',
          'user_count': 4,
          'confidence': 0.95,
        },
        {
          'node_id': 'pf_3_acc_1',
          'type': 'platform_access',
          'lat': 12.5692,
          'lon': 78.5735,
          'platform_label': '3',
          'user_count': 4,
          'confidence': 0.9,
        },
      ],
      'edges': [
        {
          'from_node': 'ent_1',
          'to_node': 'bridge_1',
          'distance_m': 35,
          'level_change_m': 7.8,
        },
        {
          'from_node': 'bridge_1',
          'to_node': 'pf_3_acc_1',
          'distance_m': 28,
          'level_change_m': -7.8,
        },
      ],
      'platforms': {
        '3': {
          'access_node_ids': ['pf_3_acc_1'],
          'boarding_zone_node_ids': [],
        }
      },
    });

    final steps = layout.resolveSteps('3');
    expect(steps.length, 2);
    expect(steps[0].instruction, contains('footover bridge'));
    expect(steps[1].instruction, contains('Platform 3'));
  });

  testWidgets('PlatformRouteScreen displays step-by-step route and crowdsourced_map coordinates',
      (tester) async {
    final mockHttp = MockClient((request) async {
      if (request.url.path == '/api/v1/stations/JTJ/combined-map') {
        return http.Response('{"error":"not found"}', 404);
      }
      if (request.url.path == '/api/v1/stations/JTJ/crowdsourced-map') {
        return http.Response(
          jsonEncode({
            'station_code': 'JTJ',
            'station_name': 'Jolarpettai Junction',
            'canvas_width': 720,
            'canvas_height': 380,
            'source': 'crowdsourced_station_layouts',
            'source_version': 1,
            'user_count': 3,
            'blocks': [
              {
                'id': 'cs-pf-1',
                'kind': 'platform',
                'platform_number': '1',
                'label': 'PF 1',
                'x': 190,
                'y': 50,
                'width': 340,
                'height': 42,
                'lat': 7.89,
                'lon': 9.07,
              },
              {
                'id': 'cs-pf-3',
                'kind': 'platform',
                'platform_number': '3',
                'label': 'PF 3',
                'x': 190,
                'y': 160,
                'width': 340,
                'height': 42,
                'lat': 7.8904,
                'lon': 9.0702,
              },
              {
                'id': 'cs-bridge-1',
                'kind': 'footbridge',
                'platform_number': 'FOB',
                'label': 'Foot Overbridge',
                'x': 338,
                'y': 38,
                'width': 44,
                'height': 176,
                'lat': 7.8902,
                'lon': 9.0701,
                'coordinates': [
                  {
                    'platform_number': '1',
                    'lat': 7.89,
                    'lon': 9.07,
                    'x': 360,
                    'y': 71,
                  },
                  {
                    'platform_number': '3',
                    'lat': 7.8904,
                    'lon': 9.0702,
                    'x': 360,
                    'y': 181,
                  },
                ],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      expect(request.url.path, '/api/v1/stations/JTJ/navigation');
      expect(request.url.queryParameters['platform'], '3');
      return http.Response(
        jsonEncode({
          'station_id': 'JTJ',
          'version': 1,
          'updated_at': '2026-12-20T00:00:00Z',
          'trace_count': 5,
          'user_count': 3,
          'nodes': [],
          'edges': [],
          'platforms': {
            '3': {
              'access_node_ids': ['pf_3_acc_1'],
              'boarding_zone_node_ids': ['pf_3_board_1'],
            }
          },
          'route_steps': [
            {
              'node_id': 'ent_1',
              'type': 'entrance',
              'instruction': 'Start at station entrance',
              'distance_m': 0,
              'level_change_m': 0,
              'confidence': 0.9,
              'user_count': 3,
            },
            {
              'node_id': 'bridge_1',
              'type': 'bridge',
              'instruction': 'Climb footover bridge (~+7.8 m)',
              'distance_m': 35,
              'level_change_m': 7.8,
              'confidence': 0.95,
              'user_count': 3,
            },
            {
              'node_id': 'pf_3_acc_1',
              'type': 'platform_access',
              'instruction': 'Descend stairs (~-7.8 m) to Platform 3',
              'distance_m': 28,
              'level_change_m': -7.8,
              'confidence': 0.9,
              'user_count': 3,
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final api = FogModeApiClient(baseUrl: 'http://localhost:8080');
    final navService = NavigationApiService(api: api, httpClient: mockHttp);

    await tester.pumpWidget(
      MaterialApp(
        home: PlatformRouteScreen(
          api: api,
          sensorService: SensorService(bridge: _IdleSensorBridge()),
          navigationService: navService,
          initialStations: const [
            Station(
              id: 's1',
              code: 'JTJ',
              name: 'Jolarpettai Junction',
              latitude: 12.5698,
              longitude: 78.5736,
              platformCount: 5,
              hasFootbridge: true,
              hasUnderpass: false,
            ),
          ],
          initialStationCode: 'JTJ',
          initialTargetPlatform: '3',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('JTJ → Platform 3'), findsOneWidget);
    expect(find.text('1. Start at station entrance'), findsOneWidget);
    expect(find.text('2. Climb footover bridge (~+7.8 m)'), findsOneWidget);
    expect(
      find.text('3. Descend stairs (~-7.8 m) to Platform 3'),
      findsOneWidget,
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('Crowdsourced GPS map'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.textContaining('PF 1 center: (7.89000, 9.07000)'), findsOneWidget);
    expect(
      find.textContaining('Foot Overbridge joining coordinates (2 platforms)'),
      findsOneWidget,
    );
  });
}
