import 'dart:collection';

class NavigationNode {
  final String nodeId;
  final String type; // entrance | platform_access | bridge | subway | boarding_zone
  final double lat;
  final double lon;
  final String platformLabel;
  final int userCount;
  final double confidence;

  const NavigationNode({
    required this.nodeId,
    required this.type,
    required this.lat,
    required this.lon,
    required this.platformLabel,
    required this.userCount,
    required this.confidence,
  });

  factory NavigationNode.fromJson(Map<String, dynamic> json) => NavigationNode(
        nodeId: (json['node_id'] ?? '').toString(),
        type: (json['type'] ?? '').toString(),
        lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
        lon: (json['lon'] as num?)?.toDouble() ?? 0.0,
        platformLabel: (json['platform_label'] ?? '').toString(),
        userCount: (json['user_count'] as num?)?.toInt() ?? 0,
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
      );
}

class NavigationEdge {
  final String fromNode;
  final String toNode;
  final double distanceM;
  final double levelChangeM;

  const NavigationEdge({
    required this.fromNode,
    required this.toNode,
    required this.distanceM,
    required this.levelChangeM,
  });

  factory NavigationEdge.fromJson(Map<String, dynamic> json) => NavigationEdge(
        fromNode: (json['from_node'] ?? '').toString(),
        toNode: (json['to_node'] ?? '').toString(),
        distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0.0,
        levelChangeM: (json['level_change_m'] as num?)?.toDouble() ?? 0.0,
      );
}

class PlatformAnchorRef {
  final List<String> accessNodeIds;
  final List<String> boardingZoneNodeIds;

  const PlatformAnchorRef({
    required this.accessNodeIds,
    required this.boardingZoneNodeIds,
  });

  factory PlatformAnchorRef.fromJson(Map<String, dynamic> json) =>
      PlatformAnchorRef(
        accessNodeIds: (json['access_node_ids'] is List)
            ? (json['access_node_ids'] as List)
                .map((e) => e.toString())
                .toList()
            : const <String>[],
        boardingZoneNodeIds: (json['boarding_zone_node_ids'] is List)
            ? (json['boarding_zone_node_ids'] as List)
                .map((e) => e.toString())
                .toList()
            : const <String>[],
      );
}

class NavigationRouteStep {
  final String nodeId;
  final String type;
  final String instruction;
  final double distanceM;
  final double levelChangeM;
  final double confidence;
  final int userCount;

  const NavigationRouteStep({
    required this.nodeId,
    required this.type,
    required this.instruction,
    required this.distanceM,
    required this.levelChangeM,
    this.confidence = 0.0,
    this.userCount = 0,
  });

  factory NavigationRouteStep.fromJson(Map<String, dynamic> json) =>
      NavigationRouteStep(
        nodeId: (json['node_id'] ?? '').toString(),
        type: (json['type'] ?? '').toString(),
        instruction: (json['instruction'] ?? '').toString(),
        distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0.0,
        levelChangeM: (json['level_change_m'] as num?)?.toDouble() ?? 0.0,
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
        userCount: (json['user_count'] as num?)?.toInt() ?? 0,
      );
}

class StationNavigationLayout {
  final String stationId;
  final int version;
  final String updatedAt;
  final int traceCount;
  final int userCount;
  final List<NavigationNode> nodes;
  final List<NavigationEdge> edges;
  final Map<String, PlatformAnchorRef> platforms;
  final List<NavigationRouteStep> routeSteps;

  const StationNavigationLayout({
    required this.stationId,
    required this.version,
    required this.updatedAt,
    required this.traceCount,
    required this.userCount,
    required this.nodes,
    required this.edges,
    required this.platforms,
    this.routeSteps = const <NavigationRouteStep>[],
  });

  factory StationNavigationLayout.fromJson(Map<String, dynamic> json) {
    final rawPlatforms = json['platforms'];
    final platformsMap = <String, PlatformAnchorRef>{};
    if (rawPlatforms is Map) {
      for (final entry in rawPlatforms.entries) {
        if (entry.value is Map<String, dynamic>) {
          platformsMap[entry.key.toString()] =
              PlatformAnchorRef.fromJson(entry.value as Map<String, dynamic>);
        }
      }
    }

    return StationNavigationLayout(
      stationId: (json['station_id'] ?? '').toString(),
      version: (json['version'] as num?)?.toInt() ?? 1,
      updatedAt: (json['updated_at'] ?? '').toString(),
      traceCount: (json['trace_count'] as num?)?.toInt() ?? 0,
      userCount: (json['user_count'] as num?)?.toInt() ?? 0,
      nodes: (json['nodes'] is List)
          ? (json['nodes'] as List)
              .whereType<Map<String, dynamic>>()
              .map(NavigationNode.fromJson)
              .toList()
          : const <NavigationNode>[],
      edges: (json['edges'] is List)
          ? (json['edges'] as List)
              .whereType<Map<String, dynamic>>()
              .map(NavigationEdge.fromJson)
              .toList()
          : const <NavigationEdge>[],
      platforms: platformsMap,
      routeSteps: (json['route_steps'] is List)
          ? (json['route_steps'] as List)
              .whereType<Map<String, dynamic>>()
              .map(NavigationRouteStep.fromJson)
              .toList()
          : const <NavigationRouteStep>[],
    );
  }

  /// Computes route steps locally from the graph if the API didn't pre-populate `routeSteps`.
  List<NavigationRouteStep> resolveSteps(
    String targetPlatform, {
    String fromPlatform = '',
  }) {
    if (routeSteps.isNotEmpty) return routeSteps;
    final targetRef = platforms[targetPlatform.trim()];
    if (targetRef == null || targetRef.accessNodeIds.isEmpty) {
      return const <NavigationRouteStep>[];
    }

    final byId = {for (final n in nodes) n.nodeId: n};
    final targetSet = targetRef.accessNodeIds.toSet();
    final adj = <String, List<NavigationEdge>>{};
    for (final e in edges) {
      adj.putIfAbsent(e.fromNode, () => <NavigationEdge>[]).add(e);
    }

    var startIds = <String>[];
    if (fromPlatform.trim().isNotEmpty &&
        platforms[fromPlatform.trim()] != null) {
      startIds = platforms[fromPlatform.trim()]!.accessNodeIds;
    }
    if (startIds.isEmpty) {
      startIds =
          nodes.where((n) => n.type == 'entrance').map((n) => n.nodeId).toList();
    }
    if (startIds.isEmpty) {
      startIds = nodes
          .where((n) => n.type == 'platform_access' && !targetSet.contains(n.nodeId))
          .map((n) => n.nodeId)
          .toList();
    }

    final queue = Queue<List<NavigationEdge>>();
    final visited = <String>{};
    for (final sid in startIds) {
      if (targetSet.contains(sid)) continue;
      visited.add(sid);
      for (final edge in adj[sid] ?? const <NavigationEdge>[]) {
        queue.add([edge]);
      }
    }

    List<NavigationEdge> bestPath = const [];
    while (queue.isNotEmpty) {
      final path = queue.removeFirst();
      final cur = path.last.toNode;
      if (targetSet.contains(cur)) {
        bestPath = path;
        break;
      }
      if (!visited.add(cur)) continue;
      for (final nxt in adj[cur] ?? const <NavigationEdge>[]) {
        if (!visited.contains(nxt.toNode)) {
          queue.add([...path, nxt]);
        }
      }
    }

    final steps = <NavigationRouteStep>[];
    for (final edge in bestPath) {
      final n = byId[edge.toNode];
      if (n == null) continue;
      String instr;
      if (n.type == 'bridge') {
        instr = 'Climb footover bridge (~+${edge.levelChangeM.abs().toStringAsFixed(1)} m)';
      } else if (n.type == 'subway') {
        instr = 'Take subway / underpass (~-${edge.levelChangeM.abs().toStringAsFixed(1)} m)';
      } else if (n.type == 'platform_access') {
        final pf = n.platformLabel.isNotEmpty ? n.platformLabel : targetPlatform;
        instr = edge.levelChangeM < -1.0
            ? 'Descend stairs (~${edge.levelChangeM.toStringAsFixed(1)} m) to Platform $pf'
            : 'Walk ${edge.distanceM.round()} m to Platform $pf';
      } else {
        instr = 'Walk ${edge.distanceM.round()} m';
      }
      steps.add(NavigationRouteStep(
        nodeId: n.nodeId,
        type: n.type,
        instruction: instr,
        distanceM: edge.distanceM,
        levelChangeM: edge.levelChangeM,
        confidence: n.confidence,
        userCount: n.userCount,
      ));
    }
    return steps;
  }
}
