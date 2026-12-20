DateTime? _parseOptionalDate(dynamic value) {
  if (value == null || value is! String || value.isEmpty) return null;
  return DateTime.tryParse(value)?.toLocal();
}

DateTime _parseDate(dynamic value) {
  return _parseOptionalDate(value) ?? DateTime.now();
}

List<T> _parseList<T>(dynamic raw, T Function(Map<String, dynamic>) fromJson) {
  if (raw is! List) return <T>[];
  return raw.whereType<Map<String, dynamic>>().map(fromJson).toList();
}

class Station {
  final String id;
  final String code;
  final String name;
  final double latitude;
  final double longitude;
  final int platformCount;
  final bool hasFootbridge;
  final bool hasUnderpass;

  const Station({
    required this.id,
    required this.code,
    required this.name,
    this.latitude = 0.0,
    this.longitude = 0.0,
    required this.platformCount,
    required this.hasFootbridge,
    required this.hasUnderpass,
  });

  factory Station.fromJson(Map<String, dynamic> json) => Station(
        id: (json['id'] ?? '').toString(),
        code: (json['code'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        latitude: (json['latitude'] as num?)?.toDouble() ?? 0.0,
        longitude: (json['longitude'] as num?)?.toDouble() ?? 0.0,
        platformCount: (json['platform_count'] as num?)?.toInt() ?? 4,
        hasFootbridge: json['has_footbridge'] == true,
        hasUnderpass: json['has_underpass'] == true,
      );
}

class PassengerPreferences {
  final String walkingSpeed; // fast, normal, luggage, assisted
  final bool hasHeavyLuggage;
  final bool needsAccessibility;
  final int safetyBufferMinutes;

  const PassengerPreferences({
    required this.walkingSpeed,
    required this.hasHeavyLuggage,
    required this.needsAccessibility,
    required this.safetyBufferMinutes,
  });

  factory PassengerPreferences.fromJson(Map<String, dynamic> json) =>
      PassengerPreferences(
        walkingSpeed: (json['walking_speed'] ?? 'normal').toString(),
        hasHeavyLuggage: json['has_heavy_luggage'] == true,
        needsAccessibility: json['needs_accessibility'] == true,
        safetyBufferMinutes:
            (json['safety_buffer_minutes'] as num?)?.toInt() ?? 5,
      );

  Map<String, dynamic> toJson() => {
        'walking_speed': walkingSpeed,
        'has_heavy_luggage': hasHeavyLuggage,
        'needs_accessibility': needsAccessibility,
        'safety_buffer_minutes': safetyBufferMinutes,
      };
}

class JourneyLeg {
  final String id;
  final int legOrder;
  final String trainNumber;
  final String trainName;
  final String journeyDate;
  final String sourceCode;
  final String sourceName;
  final String destinationCode;
  final String destinationName;
  final DateTime scheduledDeparture;
  final DateTime scheduledArrival;
  final String platform;

  const JourneyLeg({
    required this.id,
    required this.legOrder,
    required this.trainNumber,
    required this.trainName,
    required this.journeyDate,
    required this.sourceCode,
    required this.sourceName,
    required this.destinationCode,
    required this.destinationName,
    required this.scheduledDeparture,
    required this.scheduledArrival,
    required this.platform,
  });

  factory JourneyLeg.fromJson(Map<String, dynamic> json) => JourneyLeg(
        id: (json['id'] ?? '').toString(),
        legOrder: (json['leg_order'] as num?)?.toInt() ?? 1,
        trainNumber: (json['train_number'] ?? '').toString(),
        trainName: (json['train_name'] ?? '').toString(),
        journeyDate: (json['journey_date'] ?? '').toString(),
        sourceCode: (json['source_code'] ?? '').toString(),
        sourceName: (json['source_name'] ?? '').toString(),
        destinationCode: (json['destination_code'] ?? '').toString(),
        destinationName: (json['destination_name'] ?? '').toString(),
        scheduledDeparture: _parseDate(json['scheduled_departure']),
        scheduledArrival: _parseDate(json['scheduled_arrival']),
        platform: (json['platform'] ?? '').toString(),
      );
}

class Journey {
  final String id;
  final String title;
  final String status;
  final PassengerPreferences preferences;
  final List<JourneyLeg> legs;
  final String activeAlertLevel;

  const Journey({
    required this.id,
    required this.title,
    required this.status,
    required this.preferences,
    required this.legs,
    required this.activeAlertLevel,
  });

  factory Journey.fromJson(Map<String, dynamic> json) => Journey(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        status: (json['status'] ?? 'monitoring').toString(),
        preferences: PassengerPreferences.fromJson(
          (json['preferences'] as Map<String, dynamic>?) ?? {},
        ),
        legs: _parseList(json['legs'], JourneyLeg.fromJson),
        activeAlertLevel: (json['active_alert_level'] ?? 'low').toString(),
      );
}

class TrainStatusUpdate {
  final String trainNumber;
  final String stationCode;
  final String currentLocation;
  final int delayMinutes;
  final double delayTrendMinPerHr;
  final DateTime expectedArrival;
  final String observedPlatform;
  final bool updateAvailable;
  final DateTime updatedAt;
  final String source;

  const TrainStatusUpdate({
    required this.trainNumber,
    required this.stationCode,
    required this.currentLocation,
    required this.delayMinutes,
    required this.delayTrendMinPerHr,
    required this.expectedArrival,
    required this.observedPlatform,
    required this.updateAvailable,
    required this.updatedAt,
    required this.source,
  });

  factory TrainStatusUpdate.fromJson(Map<String, dynamic> json) =>
      TrainStatusUpdate(
        trainNumber: (json['train_number'] ?? '').toString(),
        stationCode: (json['station_code'] ?? '').toString(),
        currentLocation: (json['current_location'] ?? '').toString(),
        delayMinutes: (json['delay_minutes'] as num?)?.toInt() ?? 0,
        delayTrendMinPerHr:
            (json['delay_trend_min_per_hr'] as num?)?.toDouble() ?? 0.0,
        expectedArrival: _parseDate(json['expected_arrival']),
        observedPlatform: (json['observed_platform'] ?? '').toString(),
        updateAvailable: json['update_available'] != false,
        updatedAt: _parseDate(json['updated_at']),
        source: (json['source'] ?? '').toString(),
      );
}

class TransferBreakdown {
  final String stationCode;
  final String fromPlatform;
  final String toPlatform;
  final String pathType;
  final double adjustedTransferMinutes;
  final double safetyBufferMinutes;
  final double totalRequiredMinutes;
  final bool platformKnown;
  final String transferExplanation;

  const TransferBreakdown({
    required this.stationCode,
    required this.fromPlatform,
    required this.toPlatform,
    required this.pathType,
    required this.adjustedTransferMinutes,
    required this.safetyBufferMinutes,
    required this.totalRequiredMinutes,
    required this.platformKnown,
    required this.transferExplanation,
  });

  factory TransferBreakdown.fromJson(Map<String, dynamic> json) =>
      TransferBreakdown(
        stationCode: (json['station_code'] ?? '').toString(),
        fromPlatform: (json['from_platform'] ?? 'TBD').toString(),
        toPlatform: (json['to_platform'] ?? 'TBD').toString(),
        pathType: (json['path_type'] ?? '').toString(),
        adjustedTransferMinutes:
            (json['adjusted_transfer_minutes'] as num?)?.toDouble() ?? 0,
        safetyBufferMinutes:
            (json['safety_buffer_minutes'] as num?)?.toDouble() ?? 5,
        totalRequiredMinutes:
            (json['total_required_minutes'] as num?)?.toDouble() ?? 0,
        platformKnown: json['platform_known'] == true,
        transferExplanation: (json['transfer_explanation'] ?? '').toString(),
      );
}

class RiskAssessment {
  final double scheduledConnectionMinutes;
  final double actualAvailableMinutes;
  final double connectionMarginMinutes;
  final double missProbability;
  final double uncertaintySigmaMinutes;
  final double stalenessMinutes;
  final String riskLevel;
  final String riskLabel;
  final String recommendation;
  final String reliability;
  final String reliabilityNote;
  final TransferBreakdown transfer;
  final DateTime firstTrainExpectedArrival;
  final DateTime secondTrainDeparture;
  final String hysteresisDecision;

  const RiskAssessment({
    required this.scheduledConnectionMinutes,
    required this.actualAvailableMinutes,
    required this.connectionMarginMinutes,
    required this.missProbability,
    required this.uncertaintySigmaMinutes,
    required this.stalenessMinutes,
    required this.riskLevel,
    required this.riskLabel,
    required this.recommendation,
    required this.reliability,
    required this.reliabilityNote,
    required this.transfer,
    required this.firstTrainExpectedArrival,
    required this.secondTrainDeparture,
    required this.hysteresisDecision,
  });

  factory RiskAssessment.fromJson(Map<String, dynamic> json) => RiskAssessment(
        scheduledConnectionMinutes:
            (json['scheduled_connection_minutes'] as num?)?.toDouble() ?? 0,
        actualAvailableMinutes:
            (json['actual_available_minutes'] as num?)?.toDouble() ?? 0,
        connectionMarginMinutes:
            (json['connection_margin_minutes'] as num?)?.toDouble() ?? 0,
        missProbability: (json['miss_probability'] as num?)?.toDouble() ?? 0,
        uncertaintySigmaMinutes:
            (json['uncertainty_sigma_minutes'] as num?)?.toDouble() ?? 0,
        stalenessMinutes:
            (json['staleness_minutes'] as num?)?.toDouble() ?? 0,
        riskLevel: (json['risk_level'] ?? 'low').toString(),
        riskLabel: (json['risk_label'] ?? '').toString(),
        recommendation: (json['recommendation'] ?? '').toString(),
        reliability: (json['reliability'] ?? 'high').toString(),
        reliabilityNote: (json['reliability_note'] ?? '').toString(),
        transfer: TransferBreakdown.fromJson(
          (json['transfer'] as Map<String, dynamic>?) ?? {},
        ),
        firstTrainExpectedArrival:
            _parseDate(json['first_train_expected_arrival']),
        secondTrainDeparture: _parseDate(json['second_train_departure']),
        hysteresisDecision: (json['hysteresis_decision'] ?? '').toString(),
      );
}

class AlertNotification {
  final String id;
  final String riskLevel;
  final String title;
  final String message;
  final String hysteresisNote;
  final DateTime sentAt;

  const AlertNotification({
    required this.id,
    required this.riskLevel,
    required this.title,
    required this.message,
    required this.hysteresisNote,
    required this.sentAt,
  });

  factory AlertNotification.fromJson(Map<String, dynamic> json) =>
      AlertNotification(
        id: (json['id'] ?? '').toString(),
        riskLevel: (json['risk_level'] ?? 'low').toString(),
        title: (json['title'] ?? '').toString(),
        message: (json['message'] ?? '').toString(),
        hysteresisNote: (json['hysteresis_note'] ?? '').toString(),
        sentAt: _parseDate(json['sent_at']),
      );
}

class JourneySnapshot {
  final Journey journey;
  final TrainStatusUpdate? latestUpdate;
  final RiskAssessment? risk;
  final List<AlertNotification> notifications;

  const JourneySnapshot({
    required this.journey,
    required this.latestUpdate,
    required this.risk,
    required this.notifications,
  });

  factory JourneySnapshot.fromJson(Map<String, dynamic> json) =>
      JourneySnapshot(
        journey: Journey.fromJson(
          (json['journey'] as Map<String, dynamic>?) ?? {},
        ),
        latestUpdate: json['latest_update'] is Map<String, dynamic>
            ? TrainStatusUpdate.fromJson(
                json['latest_update'] as Map<String, dynamic>)
            : null,
        risk: json['risk'] is Map<String, dynamic>
            ? RiskAssessment.fromJson(json['risk'] as Map<String, dynamic>)
            : null,
        notifications:
            _parseList(json['notifications'], AlertNotification.fromJson),
      );
}

class NTESStopInfo {
  final String stationName;
  final String stationCode;
  final String platform;
  final String? scheduledArrivalIso;
  final String? scheduledDepartureIso;
  final int arrivalDelayMinutes;

  const NTESStopInfo({
    required this.stationName,
    required this.stationCode,
    required this.platform,
    required this.scheduledArrivalIso,
    required this.scheduledDepartureIso,
    required this.arrivalDelayMinutes,
  });

  factory NTESStopInfo.fromJson(Map<String, dynamic> json) => NTESStopInfo(
        stationName: (json['station_name'] ?? '').toString(),
        stationCode: (json['station_code'] ?? '').toString(),
        platform: (json['platform'] ?? '').toString(),
        scheduledArrivalIso: json['scheduled_arrival']?.toString(),
        scheduledDepartureIso: json['scheduled_departure']?.toString(),
        arrivalDelayMinutes:
            (json['arrival_delay_minutes'] as num?)?.toInt() ?? 0,
      );
}

class NTESTrainDetails {
  final String trainNumber;
  final String trainName;
  final String startDate;
  final String liveStatusBanner;
  final List<NTESStopInfo> stops;

  const NTESTrainDetails({
    required this.trainNumber,
    required this.trainName,
    required this.startDate,
    required this.liveStatusBanner,
    required this.stops,
  });

  factory NTESTrainDetails.fromJson(Map<String, dynamic> json) =>
      NTESTrainDetails(
        trainNumber: (json['train_number'] ?? '').toString(),
        trainName: (json['train_name'] ?? '').toString(),
        startDate: (json['start_date'] ?? '').toString(),
        liveStatusBanner: (json['live_status_banner'] ?? '').toString(),
        stops: _parseList(json['stops'], NTESStopInfo.fromJson),
      );
}

class CommonInterchange {
  final String stationCode;
  final String stationName;
  final String? train1ArrivalIso;
  final String? train2DepartureIso;
  final int? connectionGapMinutes;

  const CommonInterchange({
    required this.stationCode,
    required this.stationName,
    required this.train1ArrivalIso,
    required this.train2DepartureIso,
    required this.connectionGapMinutes,
  });

  factory CommonInterchange.fromJson(Map<String, dynamic> json) =>
      CommonInterchange(
        stationCode: (json['station_code'] ?? '').toString(),
        stationName: (json['station_name'] ?? '').toString(),
        train1ArrivalIso: json['train1_arrival']?.toString(),
        train2DepartureIso: json['train2_departure']?.toString(),
        connectionGapMinutes:
            (json['connection_gap_minutes'] as num?)?.toInt(),
      );
}

class ConnectionLookupResult {
  final NTESTrainDetails train1;
  final NTESTrainDetails train2;
  final List<CommonInterchange> commonStations;
  final String suggestedInterchange;

  const ConnectionLookupResult({
    required this.train1,
    required this.train2,
    required this.commonStations,
    required this.suggestedInterchange,
  });

  factory ConnectionLookupResult.fromJson(Map<String, dynamic> json) =>
      ConnectionLookupResult(
        train1: NTESTrainDetails.fromJson(
          (json['train1'] as Map<String, dynamic>?) ?? {},
        ),
        train2: NTESTrainDetails.fromJson(
          (json['train2'] as Map<String, dynamic>?) ?? {},
        ),
        commonStations:
            _parseList(json['common_stations'], CommonInterchange.fromJson),
        suggestedInterchange: (json['suggested_interchange'] ?? '').toString(),
      );
}

class AlternateTrainOption {
  final String trainNumber;
  final String trainName;
  final String scheduleInfo;
  final String departureTimeText;
  final String arrivalTimeText;
  final String duration;
  final String classes;
  final int minutesAfterArrival;
  final bool canMakeTransfer;
  final bool isNextDay;

  const AlternateTrainOption({
    required this.trainNumber,
    required this.trainName,
    required this.scheduleInfo,
    required this.departureTimeText,
    required this.arrivalTimeText,
    required this.duration,
    required this.classes,
    required this.minutesAfterArrival,
    required this.canMakeTransfer,
    required this.isNextDay,
  });

  factory AlternateTrainOption.fromJson(Map<String, dynamic> json) =>
      AlternateTrainOption(
        trainNumber: (json['train_number'] ?? '').toString(),
        trainName: (json['train_name'] ?? '').toString(),
        scheduleInfo: (json['schedule_info'] ?? '').toString(),
        departureTimeText: (json['departure_time_text'] ?? '').toString(),
        arrivalTimeText: (json['arrival_time_text'] ?? '').toString(),
        duration: (json['duration'] ?? '').toString(),
        classes: (json['classes'] ?? '').toString(),
        minutesAfterArrival:
            (json['minutes_after_arrival'] as num?)?.toInt() ?? 0,
        canMakeTransfer: json['can_make_transfer'] == true,
        isNextDay: json['is_next_day'] == true,
      );
}

class AlternateTrainsResponse {
  final String originCode;
  final String destinationCode;
  final DateTime firstTrainExpectedArrival;
  final double requiredTransferMinutes;
  final List<AlternateTrainOption> trains;

  const AlternateTrainsResponse({
    required this.originCode,
    required this.destinationCode,
    required this.firstTrainExpectedArrival,
    required this.requiredTransferMinutes,
    required this.trains,
  });

  factory AlternateTrainsResponse.fromJson(Map<String, dynamic> json) =>
      AlternateTrainsResponse(
        originCode: (json['origin_code'] ?? '').toString(),
        destinationCode: (json['destination_code'] ?? '').toString(),
        firstTrainExpectedArrival:
            _parseDate(json['first_train_expected_arrival']),
        requiredTransferMinutes:
            (json['required_transfer_minutes'] as num?)?.toDouble() ?? 0,
        trains: _parseList(json['trains'], AlternateTrainOption.fromJson),
      );
}

class BridgeWaypoint {
  final String platformNumber;
  final double lat;
  final double lon;
  final int x;
  final int y;

  const BridgeWaypoint({
    required this.platformNumber,
    required this.lat,
    required this.lon,
    required this.x,
    required this.y,
  });

  factory BridgeWaypoint.fromJson(Map<String, dynamic> json) => BridgeWaypoint(
        platformNumber: (json['platform_number'] ?? '').toString(),
        lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
        lon: (json['lon'] as num?)?.toDouble() ?? 0.0,
        x: (json['x'] as num?)?.toInt() ?? 0,
        y: (json['y'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'platform_number': platformNumber,
        'lat': lat,
        'lon': lon,
        'x': x,
        'y': y,
      };
}

class BlockPlacement {
  final int x;
  final int y;
  final int width;
  final int height;

  const BlockPlacement({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  factory BlockPlacement.fromJson(Map<String, dynamic> json) => BlockPlacement(
        x: (json['x'] as num?)?.toInt() ?? 0,
        y: (json['y'] as num?)?.toInt() ?? 0,
        width: (json['width'] as num?)?.toInt() ?? 200,
        height: (json['height'] as num?)?.toInt() ?? 42,
      );
}

class PlatformBlock {
  final String id;
  final String kind; // platform, footbridge, underpass, entrance
  final String platformNumber;
  final String label;
  final int x;
  final int y;
  final int width;
  final int height;
  final double? lat;
  final double? lon;
  final int userCount;
  final double confidence;
  final List<BridgeWaypoint> coordinates;
  final String verificationStatus; // verified | unverified | ''
  final String verificationColor; // green | red | ''
  final String verificationNote;
  final BlockPlacement? suggestedPlacement;

  const PlatformBlock({
    required this.id,
    required this.kind,
    required this.platformNumber,
    required this.label,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.lat,
    this.lon,
    this.userCount = 0,
    this.confidence = 0.0,
    this.coordinates = const <BridgeWaypoint>[],
    this.verificationStatus = '',
    this.verificationColor = '',
    this.verificationNote = '',
    this.suggestedPlacement,
  });

  bool get isVerifiedMatch =>
      verificationStatus == 'verified' || verificationColor == 'green';
  bool get isUnverified =>
      verificationStatus == 'unverified' || verificationColor == 'red';

  PlatformBlock copyWith({
    String? id,
    String? kind,
    String? platformNumber,
    String? label,
    int? x,
    int? y,
    int? width,
    int? height,
    double? lat,
    double? lon,
    int? userCount,
    double? confidence,
    List<BridgeWaypoint>? coordinates,
    String? verificationStatus,
    String? verificationColor,
    String? verificationNote,
    BlockPlacement? suggestedPlacement,
  }) =>
      PlatformBlock(
        id: id ?? this.id,
        kind: kind ?? this.kind,
        platformNumber: platformNumber ?? this.platformNumber,
        label: label ?? this.label,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        lat: lat ?? this.lat,
        lon: lon ?? this.lon,
        userCount: userCount ?? this.userCount,
        confidence: confidence ?? this.confidence,
        coordinates: coordinates ?? this.coordinates,
        verificationStatus: verificationStatus ?? this.verificationStatus,
        verificationColor: verificationColor ?? this.verificationColor,
        verificationNote: verificationNote ?? this.verificationNote,
        suggestedPlacement: suggestedPlacement ?? this.suggestedPlacement,
      );

  factory PlatformBlock.fromJson(Map<String, dynamic> json) => PlatformBlock(
        id: (json['id'] ?? '').toString(),
        kind: (json['kind'] ?? 'platform').toString(),
        platformNumber: (json['platform_number'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        x: (json['x'] as num?)?.toInt() ?? 0,
        y: (json['y'] as num?)?.toInt() ?? 0,
        width: (json['width'] as num?)?.toInt() ?? 200,
        height: (json['height'] as num?)?.toInt() ?? 42,
        lat: (json['lat'] as num?)?.toDouble(),
        lon: (json['lon'] as num?)?.toDouble(),
        userCount: (json['user_count'] as num?)?.toInt() ?? 0,
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
        coordinates: _parseList(json['coordinates'], BridgeWaypoint.fromJson),
        verificationStatus: (json['verification_status'] ?? '').toString(),
        verificationColor: (json['verification_color'] ?? '').toString(),
        verificationNote: (json['verification_note'] ?? '').toString(),
        suggestedPlacement: json['suggested_placement'] is Map<String, dynamic>
            ? BlockPlacement.fromJson(
                json['suggested_placement'] as Map<String, dynamic>,
              )
            : null,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'platform_number': platformNumber,
        if (label.isNotEmpty) 'label': label,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        if (lat != null) 'lat': lat,
        if (lon != null) 'lon': lon,
        if (userCount > 0) 'user_count': userCount,
        if (confidence > 0) 'confidence': confidence,
        if (coordinates.isNotEmpty)
          'coordinates': coordinates.map((c) => c.toJson()).toList(),
      };
}

class StationLayout {
  final String stationCode;
  final String stationName;
  final int canvasWidth;
  final int canvasHeight;
  final String notes;
  final String source;
  final int sourceVersion;
  final int userCount;
  final int verifiedCount;
  final int unverifiedCount;
  final List<PlatformBlock> blocks;
  final int confirmedCount;
  final int incorrectCount;
  final List<String> feedbackNotes;

  const StationLayout({
    required this.stationCode,
    required this.stationName,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.notes,
    this.source = '',
    this.sourceVersion = 0,
    this.userCount = 0,
    this.verifiedCount = 0,
    this.unverifiedCount = 0,
    required this.blocks,
    required this.confirmedCount,
    required this.incorrectCount,
    required this.feedbackNotes,
  });

  StationLayout copyWith({
    String? stationCode,
    String? stationName,
    int? canvasWidth,
    int? canvasHeight,
    String? notes,
    String? source,
    int? sourceVersion,
    int? userCount,
    int? verifiedCount,
    int? unverifiedCount,
    List<PlatformBlock>? blocks,
    int? confirmedCount,
    int? incorrectCount,
    List<String>? feedbackNotes,
  }) =>
      StationLayout(
        stationCode: stationCode ?? this.stationCode,
        stationName: stationName ?? this.stationName,
        canvasWidth: canvasWidth ?? this.canvasWidth,
        canvasHeight: canvasHeight ?? this.canvasHeight,
        notes: notes ?? this.notes,
        source: source ?? this.source,
        sourceVersion: sourceVersion ?? this.sourceVersion,
        userCount: userCount ?? this.userCount,
        verifiedCount: verifiedCount ?? this.verifiedCount,
        unverifiedCount: unverifiedCount ?? this.unverifiedCount,
        blocks: blocks ?? this.blocks,
        confirmedCount: confirmedCount ?? this.confirmedCount,
        incorrectCount: incorrectCount ?? this.incorrectCount,
        feedbackNotes: feedbackNotes ?? this.feedbackNotes,
      );

  factory StationLayout.fromJson(Map<String, dynamic> json) => StationLayout(
        stationCode: (json['station_code'] ?? '').toString(),
        stationName: (json['station_name'] ?? '').toString(),
        canvasWidth: (json['canvas_width'] as num?)?.toInt() ?? 720,
        canvasHeight: (json['canvas_height'] as num?)?.toInt() ?? 380,
        notes: (json['notes'] ?? '').toString(),
        source: (json['source'] ?? '').toString(),
        sourceVersion: (json['source_version'] as num?)?.toInt() ?? 0,
        userCount: (json['user_count'] as num?)?.toInt() ?? 0,
        verifiedCount: (json['verified_count'] as num?)?.toInt() ?? 0,
        unverifiedCount: (json['unverified_count'] as num?)?.toInt() ?? 0,
        blocks: _parseList(json['blocks'], PlatformBlock.fromJson),
        confirmedCount: (json['confirmed_count'] as num?)?.toInt() ?? 0,
        incorrectCount: (json['incorrect_count'] as num?)?.toInt() ?? 0,
        feedbackNotes: (json['feedback_notes'] is List)
            ? (json['feedback_notes'] as List).map((e) => e.toString()).toList()
            : <String>[],
      );

  Map<String, dynamic> toJson() => {
        'station_code': stationCode,
        'station_name': stationName,
        'canvas_width': canvasWidth,
        'canvas_height': canvasHeight,
        if (notes.isNotEmpty) 'notes': notes,
        'blocks': blocks.map((b) => b.toJson()).toList(),
      };
}

class TelemetryBatchReceipt {
  final bool stored;
  final String table;
  final String stationCode;
  final String chunkId;
  final int sampleCount;
  final int expiresAt;

  const TelemetryBatchReceipt({
    required this.stored,
    required this.table,
    required this.stationCode,
    required this.chunkId,
    required this.sampleCount,
    required this.expiresAt,
  });

  factory TelemetryBatchReceipt.fromJson(Map<String, dynamic> json) =>
      TelemetryBatchReceipt(
        stored: json['stored'] == true,
        table: (json['table'] ?? '').toString(),
        stationCode: (json['station_code'] ?? '').toString(),
        chunkId: (json['chunk_id'] ?? '').toString(),
        sampleCount: (json['sample_count'] as num?)?.toInt() ?? 0,
        expiresAt: (json['expires_at'] as num?)?.toInt() ?? 0,
      );
}
