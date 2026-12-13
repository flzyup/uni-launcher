import '../controller/launcher_controller.dart';

/// Shared installed navigation sources from native capability discovery.
Map<String, String> navigationOptions(
    LauncherController controller, Map<String, dynamic> native) {
  final navigation = native['navigation'];
  final rawOptions = navigation is Map ? navigation['options'] : null;
  final apps = (native['apps'] is List ? native['apps'] as List : const [])
      .whereType<Map>();
  final result = <String, String>{};
  final rawLabels = <String, String>{};
  for (final raw
      in (rawOptions is List ? rawOptions : const []).whereType<Map>()) {
    final pkg = raw['package'];
    if (pkg is! String || pkg.isEmpty) continue;
    final rawLabel = raw['label'] is String ? (raw['label'] as String) : null;
    if (rawLabel != null && rawLabel.isNotEmpty) rawLabels[pkg] = rawLabel;
    final app = apps.where((a) => a['package'] == pkg).firstOrNull;
    final details = Map<String, dynamic>.from(app ?? raw)
      ..putIfAbsent('package', () => pkg);
    result.putIfAbsent(pkg, () => controller.appName(details));
  }
  final counts = <String, int>{};
  for (final name in result.values) {
    counts[name] = (counts[name] ?? 0) + 1;
  }
  for (final pkg in result.keys.toList()) {
    final current = result[pkg]!;
    if ((counts[current] ?? 0) > 1 && controller.appNames[pkg] == null) {
      final disambiguated = rawLabels[pkg];
      if (disambiguated != null && disambiguated != current) {
        result[pkg] = disambiguated;
      }
    }
  }
  return result;
}
