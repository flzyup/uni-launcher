import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'glass_surface.dart';
import 'native_slice_builder.dart';
import '../l10n/uni_l10n.dart';

/// Raw candidate values are read only and intentionally do not imply door state.
class BodyDiagnostics extends StatelessWidget {
  final LauncherController controller;
  const BodyDiagnostics({super.key, required this.controller});
  static const labels = {
    'driver': '驾驶员前门',
    'driverRear': '驾驶员后门',
    'passenger': '乘客前门',
    'passengerRear': '乘客后门',
    'trunk': '尾门',
  };

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
          valueListenable: controller.native,
          select: (native) {
            final veh = native['vehicle'];
            final vMap = veh is Map ? veh : null;
            return [vMap?['connected'], vMap?['bodyProbe']];
          },
          builder: (context, native) {
            final s = SurfaceStyle.of(context);
            final vehicle =
                native['vehicle'] is Map ? native['vehicle'] as Map : const {};
            final probe = vehicle['bodyProbe'] is Map
                ? vehicle['bodyProbe'] as Map
                : const {};
            final observed = probe['observedAtMs'];
            final age = observed is num
                ? DateTime.now().millisecondsSinceEpoch - observed.toInt()
                : -1;
            final fresh =
                vehicle['connected'] == true && age >= -1000 && age <= 10000;
            final values = probe['properties'] is List
                ? probe['properties'] as List
                : const [];
            return GlassSurface(
                child: ExpansionTile(
              key: const ValueKey('body-diagnostics'),
              title: Text(l10n('车门数据诊断')),
              subtitle: Text(l10n('只读原始值，开关含义待实车核对')),
              children: [
                for (final entry in labels.entries)
                  Builder(builder: (context) {
                    final candidates = values
                        .whereType<Map>()
                        .where((v) => v['name'] == entry.key);
                    final sample =
                        candidates.isEmpty ? const {} : candidates.first;
                    final active = fresh && sample['active'] == true;
                    final raw = active ? '${sample['raw'] ?? '—'}' : '—';
                    final reason = !fresh
                        ? l10n('等待数据')
                        : l10n('${sample['reason'] ?? (active ? l10n('待核对') : l10n('不可用'))}');
                    return ListTile(
                        key: ValueKey('body-diagnostic-${entry.key}'),
                        title: Text(l10n('${entry.value}  原始值 $raw')),
                        subtitle: Text(l10n(reason),
                            style: TextStyle(
                                color: s.muted, fontSize: Design.px(16))));
                  }),
              ],
            ));
          });
}
