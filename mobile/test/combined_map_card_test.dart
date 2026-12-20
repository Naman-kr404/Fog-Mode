import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fog_mode/models/fogmode_models.dart';
import 'package:fog_mode/services/api_client.dart';
import 'package:fog_mode/widgets/station_platform_map_card.dart';

class _FakeCombinedMapApi extends FogModeApiClient {
  StationLayout manual;
  StationLayout combined;
  StationLayout? lastSavedManual;

  _FakeCombinedMapApi({required this.manual, required this.combined})
      : super(baseUrl: 'http://localhost:8080');

  @override
  Future<StationLayout?> getCombinedStationLayout(String code) async => combined;

  @override
  Future<StationLayout?> getStationLayout(String code) async => manual;

  @override
  Future<List<StationLayout>> listStationLayouts() async => [manual];

  @override
  Future<StationLayout> saveStationLayout(StationLayout layout) async {
    lastSavedManual = layout;
    manual = layout;
    // Mark snapped block green after update
    combined = combined.copyWith(
      verifiedCount: 2,
      unverifiedCount: 0,
      blocks: layout.blocks
          .map((b) => b.copyWith(
                verificationStatus: 'verified',
                verificationColor: 'green',
              ))
          .toList(),
    );
    return layout;
  }
}

void main() {
  testWidgets(
      'StationPlatformMapCard colors matched blocks green and unverified blocks red with update placement option',
      (tester) async {
    final manual = StationLayout(
      stationCode: 'JTJ',
      stationName: 'Jolarpettai Junction',
      canvasWidth: 720,
      canvasHeight: 380,
      notes: '',
      blocks: const [
        PlatformBlock(
          id: 'm1',
          kind: 'platform',
          platformNumber: '1',
          label: 'PF 1',
          x: 190,
          y: 50,
          width: 340,
          height: 42,
        ),
        PlatformBlock(
          id: 'mfob',
          kind: 'footbridge',
          platformNumber: 'FOB',
          label: 'Foot Overbridge',
          x: 80,
          y: 40,
          width: 44,
          height: 220,
        ),
      ],
      confirmedCount: 0,
      incorrectCount: 0,
      feedbackNotes: const [],
    );

    final combined = manual.copyWith(
      source: 'combined',
      verifiedCount: 1,
      unverifiedCount: 1,
      blocks: [
        manual.blocks[0].copyWith(
          verificationStatus: 'verified',
          verificationColor: 'green',
          verificationNote: 'Matches crowdsourced GPS (4 users)',
        ),
        manual.blocks[1].copyWith(
          verificationStatus: 'unverified',
          verificationColor: 'red',
          verificationNote:
              'Footover bridge placement differs from crowdsourced GPS traces',
          suggestedPlacement: const BlockPlacement(
            x: 500,
            y: 40,
            width: 44,
            height: 220,
          ),
        ),
      ],
    );

    final fakeApi = _FakeCombinedMapApi(manual: manual, combined: combined);
    var openedEditor = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StationPlatformMapCard(
              defaultStationCode: 'JTJ',
              defaultStationName: 'Jolarpettai Junction',
              fromPlatform: '1',
              toPlatform: '3',
              api: fakeApi,
              onCreateMapClick: (_, __) => openedEditor = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Green: 1 verified · Red: 1 unverified'),
      findsOneWidget,
    );
    expect(find.text('Verified'), findsOneWidget);

    // Tapping the unverified red FOB block (or Update placement button) opens dialog
    await tester.tap(find.text('Update placement').first);
    await tester.pumpAndSettle();

    expect(find.text('Unverified: Foot Overbridge'), findsOneWidget);
    expect(find.text('Use crowdsourced'), findsOneWidget);

    // Snap FOB to crowdsourced placement -> saves and turns Green
    await tester.tap(find.text('Use crowdsourced'));
    await tester.pumpAndSettle();

    expect(fakeApi.lastSavedManual, isNotNull);
    expect(fakeApi.lastSavedManual!.blocks[1].x, 500);
    expect(
      find.text('Green: 2 verified · Red: 0 unverified'),
      findsOneWidget,
    );
    expect(openedEditor, isFalse);
  });
}
