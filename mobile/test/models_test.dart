import 'package:flutter_test/flutter_test.dart';
import 'package:fog_mode/models/fogmode_models.dart';

void main() {
  test('JourneySnapshot handles null lists safely', () {
    final snap = JourneySnapshot.fromJson({
      'journey': {
        'id': 'j1',
        'title': 'SBC -> JTJ -> MAS',
        'status': 'monitoring',
        'preferences': null,
        'legs': null,
      },
      'latest_update': null,
      'risk': null,
      'notifications': null,
    });

    expect(snap.journey.id, 'j1');
    expect(snap.journey.legs, isEmpty);
    expect(snap.notifications, isEmpty);
  });

  test('StationLayout round-trips blocks and feedback counts', () {
    final layout = StationLayout.fromJson({
      'station_code': 'JTJ',
      'station_name': 'Jolarpettai Junction',
      'canvas_width': 720,
      'canvas_height': 380,
      'confirmed_count': 3,
      'incorrect_count': 1,
      'feedback_notes': ['PF 4 moved'],
      'blocks': [
        {
          'id': 'b1',
          'kind': 'platform',
          'platform_number': '2',
          'x': 60,
          'y': 110,
          'width': 340,
          'height': 42,
        }
      ],
    });

    expect(layout.confirmedCount, 3);
    expect(layout.incorrectCount, 1);
    expect(layout.feedbackNotes.first, 'PF 4 moved');
    expect(layout.blocks.single.platformNumber, '2');
  });
}
