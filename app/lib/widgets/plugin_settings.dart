import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'native_slice_builder.dart';
import 'scroll_edge_fade.dart';
import 'setting_block.dart';
import '../l10n/uni_l10n.dart';

/// 桌面插件：目前纳入无线 ADB 开启能力。插件可安装、可卸载。
class PluginSettings extends StatelessWidget {
  final LauncherController controller;
  const PluginSettings({super.key, required this.controller});

  static List<Map<String, dynamic>> pluginsOf(Map native) {
    final adb = native['wirelessAdb'];
    final raw = adb is Map ? adb['plugins'] : native['plugins'];
    if (raw is! List) {
      final bridge = adb is Map ? adb['bridge'] != false : false;
      return [
        {
          'id': 'wireless-adb',
          'name': '无线 ADB',
          'package': 'xyz.i4o.uni.adbbridge',
          'installed': bridge,
          'summary': '开启车机无线 ADB 调试端口，供电脑 adb connect 使用',
        }
      ];
    }
    return [
      for (final item in raw)
        if (item is Map) Map<String, dynamic>.from(item)
    ];
  }

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
        valueListenable: controller.native,
        select: (native) {
          final plugins = pluginsOf(native);
          return [
            controller.focusedPlugin,
            for (final plugin in plugins) ...[
              plugin['id'],
              plugin['installed'],
              plugin['name'],
            ],
          ];
        },
        builder: (context, native) {
          final s = SurfaceStyle.of(context);
          final plugins = pluginsOf(native);
          return ScrollEdgeFade(
              child: ListView(
            key: const PageStorageKey('plugin-settings-scroll'),
            children: [
              SettingBlock(
                title: l10n('桌面插件'),
                note: l10n('插件提供桌面本身做不到的系统能力。安装后可在对应设置里启用，也可随时卸载。'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, plugin) in plugins.indexed) ...[
                      if (index > 0) SizedBox(height: Design.dz(10)),
                      _PluginTile(
                        plugin: plugin,
                        focused: controller.focusedPlugin == plugin['id'],
                        onInstall: () => controller.command('plugin-install',
                            value: '${plugin['id']}'),
                        onUninstall: () => controller.command(
                            'plugin-uninstall',
                            value: '${plugin['id']}'),
                      ),
                    ],
                    if (plugins.isEmpty)
                      Text(l10n('暂无可用插件'),
                          style: TextStyle(
                              fontSize: Design.dz(14), color: s.muted)),
                  ],
                ),
              ),
            ],
          ));
        },
      );
}

class _PluginTile extends StatelessWidget {
  final Map<String, dynamic> plugin;
  final bool focused;
  final VoidCallback onInstall;
  final VoidCallback onUninstall;
  const _PluginTile({
    required this.plugin,
    required this.focused,
    required this.onInstall,
    required this.onUninstall,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final installed = plugin['installed'] == true;
    final id = '${plugin['id'] ?? ''}';
    return Container(
      key: ValueKey('plugin-$id'),
      padding: EdgeInsets.fromLTRB(
          Design.dz(14), Design.dz(12), Design.dz(14), Design.dz(12)),
      decoration: BoxDecoration(
        color: focused
            ? s.accent.withValues(alpha: .10)
            : (s.nocturne ? s.text.withValues(alpha: .025) : s.controlSurface),
        borderRadius: BorderRadius.circular(Design.dz(14)),
        border: Border.all(
            color: focused
                ? s.accent.withValues(alpha: .55)
                : s.text.withValues(alpha: s.nocturne ? .07 : .09),
            width: focused ? 1.5 : 1),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n('${plugin['name'] ?? id}'),
                    style: TextStyle(
                        fontSize: Design.dz(16),
                        fontWeight: FontWeight.w500,
                        color: s.tintedText)),
                SizedBox(height: Design.dz(4)),
                Text(l10n('${plugin['summary'] ?? ''}'),
                    style: TextStyle(
                        fontSize: Design.dz(12.5),
                        height: 1.4,
                        color: s.muted)),
                SizedBox(height: Design.dz(4)),
                Text(
                  installed ? l10n('已安装') : l10n('未安装'),
                  style: TextStyle(
                      fontSize: Design.dz(12),
                      color: installed ? s.accent : s.muted),
                ),
              ],
            ),
          ),
          SizedBox(width: Design.dz(12)),
          if (installed)
            ChoiceButton(
              key: ValueKey('plugin-uninstall-$id'),
              height: Design.controlHeight,
              shrink: true,
              selected: false,
              onPressed: onUninstall,
              child:
                  Text(l10n('卸载'), style: TextStyle(fontSize: Design.dz(13.5))),
            )
          else
            ChoiceButton(
              key: ValueKey('plugin-install-$id'),
              height: Design.controlHeight,
              shrink: true,
              selected: true,
              onPressed: onInstall,
              child:
                  Text(l10n('安装'), style: TextStyle(fontSize: Design.dz(13.5))),
            ),
        ],
      ),
    );
  }
}
