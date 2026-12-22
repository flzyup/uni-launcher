import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'diagnostics_settings.dart';
import 'liquid_material.dart';
import 'liquid_press.dart';
import 'native_slice_builder.dart';
import 'setting_block.dart';
import 'scroll_edge_fade.dart';
import 'simulation_settings.dart';
import 'wireless_adb_settings.dart';
import '../l10n/uni_l10n.dart';

/// sim f14 · 系统与调试：左边诊断日志，右边原车/安卓设置入口。
///
/// 两栏各自滚动：两边内容都可能很长（日志预览、系统入口数量），
/// 共用一个滚动条会把左边顶到看不见。
class SystemSettingsPanel extends StatelessWidget {
  final LauncherController controller;
  const SystemSettingsPanel({super.key, required this.controller});

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : {};

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
      valueListenable: controller.native,
      select: (native) => native['systemSettings'],
      builder: (context, native) {
        final s = SurfaceStyle.of(context);
        final settings = _map(native['systemSettings']);
        final entries = (settings['entries'] as List? ?? const [])
            .whereType<Map>()
            .map(_map)
            .toList();
        final groups = <String, List<Map<String, dynamic>>>{};
        for (final entry in entries) {
          groups
              .putIfAbsent(l10n('${entry['source'] ?? l10n('系统设置')}'), () => [])
              .add(entry);
        }
        final ordered = groups.entries.toList()
          ..sort((a, b) {
            int rank(String source) => source == '原车设置'
                ? 0
                : source == 'Android 设置'
                    ? 1
                    : 2;
            final order = rank(a.key).compareTo(rank(b.key));
            return order == 0 ? a.key.compareTo(b.key) : order;
          });
        final rows = <Object>[
          '__root__',
          if (groups.isEmpty) '__empty__',
          for (final group in ordered) ...[
            group.key,
            for (final entry in group.value) entry,
          ],
          '__footer__',
        ];
        // sim f14：左栏定宽 660（诊断日志一列），右栏吃掉剩余宽度。
        // 右栏用懒加载 ListView.builder，避免一次性挂载上百条 SettingRow。
        return LayoutBuilder(
            builder: (context, box) =>
                Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(
                      flex: 10,
                      child: ScrollEdgeFade(
                          child: SingleChildScrollView(
                              key: const PageStorageKey('diagnostics-scroll'),
                              child: ConstrainedBox(
                                  constraints:
                                      BoxConstraints(minHeight: box.maxHeight),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        SimulationSettings(
                                            controller: controller),
                                        WirelessAdbSettings(
                                            controller: controller),
                                        DiagnosticsSettings(
                                            controller: controller),
                                      ]))))),
                  SizedBox(width: Design.dz(11.67)),
                  Expanded(
                      flex: 10,
                      child: SettingBlock(
                          title: l10n('原车系统 / 安卓设置'),
                          expandChild: true,
                          trailing: DesignTextAction(l10n('重新检索'),
                              key: const ValueKey('refresh-system-settings'),
                              chevron: false,
                              onPressed: () => controller
                                  .command('refresh-system-settings')),
                          child: ScrollEdgeFade(
                              child: ListView.builder(
                                  key: const PageStorageKey(
                                      'system-settings-scroll'),
                                  padding: EdgeInsets.zero,
                                  itemCount: rows.length,
                                  itemBuilder: (context, index) {
                                    final item = rows[index];
                                    if (item == '__root__') {
                                      final radius = BorderRadius.circular(
                                          s.controlRadius);
                                      final fg = s.tintedText;
                                      final row = SizedBox(
                                          height: Design.dz(52),
                                          child: Padding(
                                              padding: EdgeInsets.symmetric(
                                                  horizontal: Design.dz(14)),
                                              child: Row(children: [
                                                Icon(Icons.settings_outlined,
                                                    size: Design.dz(20),
                                                    color: fg),
                                                SizedBox(width: Design.dz(11)),
                                                Text(l10n('原车系统设置'),
                                                    style: TextStyle(
                                                        fontSize:
                                                            Design.dz(15.5),
                                                        color: fg)),
                                                const Spacer(),
                                                Icon(Icons.chevron_right,
                                                    size: Design.dz(18),
                                                    color: fg.withValues(
                                                        alpha: .7))
                                              ])));
                                      final ink = Material(
                                          color: s.liquidGlass
                                              ? s.accent.withValues(
                                                  alpha:
                                                      s.selectionTintOpacity *
                                                          .6)
                                              : Colors.transparent,
                                          child: InkWell(
                                              key: const ValueKey(
                                                  'system-setting-official-root'),
                                              onTap: () => controller.command(
                                                  'open-official',
                                                  value: 'settings'),
                                              borderRadius: radius,
                                              child: row));
                                      return Padding(
                                          padding: EdgeInsets.only(
                                              bottom: Design.dz(10)),
                                          child: LiquidPress(
                                              child: s.liquidGlass
                                                  ? LiquidMaterial(
                                                      radius: radius,
                                                      shadow: false,
                                                      child: ink)
                                                  : DecoratedBox(
                                                      decoration: BoxDecoration(
                                                          color: s.accent
                                                              .withValues(
                                                                  alpha: .07),
                                                          borderRadius: radius,
                                                          border: Border.all(
                                                              color: s.accent
                                                                  .withValues(
                                                                      alpha:
                                                                          .26))),
                                                      child: ink)));
                                    }
                                    if (item == '__empty__') {
                                      return Padding(
                                          padding: EdgeInsets.symmetric(
                                              vertical: Design.dz(16)),
                                          child: Text(l10n('未找到可直接打开的系统设置入口'),
                                              style: TextStyle(
                                                  fontSize: Design.dz(12.5),
                                                  color: s.muted)));
                                    }
                                    if (item == '__footer__') {
                                      return Padding(
                                          padding: EdgeInsets.only(
                                              top: Design.dz(8)),
                                          child: Text(
                                              l10n(
                                                  '系统应用提供的入口不会随时都在，缺失时「重新检索」。'),
                                              style: TextStyle(
                                                  fontSize: Design.dz(12.5),
                                                  color: s.muted)));
                                    }
                                    if (item is String) {
                                      return Padding(
                                          padding: EdgeInsets.only(
                                              top: Design.dz(8),
                                              bottom: Design.dz(4)),
                                          child: DesignFieldLabel(item));
                                    }
                                    final entry = item as Map<String, dynamic>;
                                    return SettingRow(
                                        key: ValueKey(
                                            'system-setting-${entry['id']}'),
                                        tile: true,
                                        height: 52,
                                        label: '${entry['label']}',
                                        leading: Icon(Icons.tune_outlined,
                                            size: Design.dz(18),
                                            color: s.muted),
                                        trailing: Icon(Icons.chevron_right,
                                            size: Design.dz(16),
                                            color: s.muted),
                                        onTap: () => controller.command(
                                            'open-system-setting',
                                            value: '${entry['id']}'));
                                  })))),
                ]));
      });
}
