import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'native_slice_builder.dart';
import 'setting_block.dart';
import '../l10n/uni_l10n.dart';

/// 无线 ADB 调试卡片：打开开关后立刻让已安装插件开启无线 ADB。
/// 插件未安装时跳到桌面插件列表，不在这里直接装桥。
class WirelessAdbSettings extends StatelessWidget {
  final LauncherController controller;
  const WirelessAdbSettings({super.key, required this.controller});

  Future<void> _requirePlugin() =>
      controller.openPlugins(plugin: 'wireless-adb');

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
        valueListenable: controller.native,
        select: (native) {
          final adb = native['wirelessAdb'];
          final map = adb is Map ? adb : null;
          return [
            map?['enabled'],
            map?['state'],
            map?['address'],
            map?['reason'],
            map?['port'],
            map?['bridge'],
            map?['attempt'],
          ];
        },
        builder: (context, native) {
          final s = SurfaceStyle.of(context);
          final raw = native['wirelessAdb'];
          final adb =
              raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
          final enabled = adb['enabled'] == true,
              state = '${adb['state'] ?? (enabled ? 'idle' : 'off')}',
              address = '${adb['address'] ?? ':5555'}',
              reason = '${adb['reason'] ?? ''}',
              port = adb['port'] ?? 5555,
              bridge = adb['bridge'] != false,
              attempts = adb['attempt'] is int ? adb['attempt'] as int : 0;

          const labels = {
            'ready': '已就绪',
            'pending': '正在开启',
            'blocked': '被系统拦下',
            'failed': '执行失败',
            'idle': '待执行',
            'missing': '缺少插件',
            'off': '未开启',
          };
          final detail = switch (state) {
            'ready' => '无线 ADB 已开启 · $port 端口监听 · adb connect $address',
            'pending' => reason.isEmpty
                ? '正在通过插件开启无线 ADB'
                : '正在通过插件开启无线 ADB · $reason',
            'blocked' || 'failed' =>
              reason.isEmpty ? '系统没有允许修改调试端口' : reason,
            'missing' => reason.isEmpty
                ? '需先在桌面插件中安装无线 ADB 插件'
                : reason,
            'off' => '打开开关后由插件自动开启无线 ADB，无需等待车机端口事先就绪',
            _ => '打开后由插件写入调试端口并重启 adbd',
          };

          return Padding(
            padding: EdgeInsets.only(bottom: Design.dz(12)),
            child: SettingBlock(
              title: '无线 ADB 调试',
              note: l10n(detail),
              trailing: DesignSwitch(
                key: const ValueKey('wireless-adb-enabled'),
                value: enabled,
                onChanged: (v) async {
                  await controller.command('wireless-adb-enabled', enabled: v);
                  if (!v) return;
                  final latest = controller.native.value['wirelessAdb'];
                  final missing = latest is Map
                      ? latest['bridge'] == false
                      : !bridge;
                  if (missing || !bridge) await _requirePlugin();
                },
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      height: Design.dz(26),
                      padding: EdgeInsets.symmetric(horizontal: Design.dz(10)),
                      decoration: BoxDecoration(
                        color: s.accent.withValues(alpha: .07),
                        borderRadius: BorderRadius.circular(Design.dz(8)),
                        border:
                            Border.all(color: s.accent.withValues(alpha: .26)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: Design.dz(5),
                            height: Design.dz(5),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: s.tintedText,
                            ),
                          ),
                          SizedBox(width: Design.dz(6)),
                          Text(
                            'adb ${labels[state] ?? state} · $port 监听',
                            style: TextStyle(
                              fontSize: Design.dz(12.5),
                              color: s.tintedText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!bridge || state == 'missing') ...[
                    SizedBox(height: Design.dz(10)),
                    Container(
                      padding: EdgeInsets.fromLTRB(
                          Design.dz(12), Design.dz(10), Design.dz(12), Design.dz(10)),
                      decoration: BoxDecoration(
                        color: s.nocturne
                            ? s.text.withValues(alpha: .025)
                            : s.controlSurface,
                        borderRadius: BorderRadius.circular(Design.dz(12)),
                        border: Border.all(
                            color: s.text.withValues(
                                alpha: s.nocturne ? .07 : .09)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  l10n('未安装无线 ADB 插件'),
                                  style: TextStyle(
                                    fontSize: Design.dz(13.5),
                                    fontWeight: FontWeight.w500,
                                    color: s.tintedText,
                                  ),
                                ),
                                SizedBox(height: Design.dz(3)),
                                Text(
                                  l10n('请到桌面插件中安装。安装后即可开启无线 ADB。'),
                                  style: TextStyle(
                                    fontSize: Design.dz(12),
                                    height: 1.4,
                                    color: s.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(width: Design.dz(12)),
                          ChoiceButton(
                            key: const ValueKey('wireless-adb-open-plugins'),
                            height: Design.controlHeight,
                            shrink: true,
                            selected: true,
                            onPressed: _requirePlugin,
                            child: Text(l10n('打开插件列表'),
                                style: TextStyle(fontSize: Design.dz(13.5))),
                          ),
                        ],
                      ),
                    ),
                  ],
                  SizedBox(height: Design.dz(10)),
                  Row(
                    children: [
                      if (attempts > 0)
                        Text(
                          '已尝试 $attempts 次',
                          style: TextStyle(
                              color: s.muted, fontSize: Design.dz(12.5)),
                        ),
                      const Spacer(),
                      DesignTextAction(
                        '立即开启无线 adb',
                        key: const ValueKey('wireless-adb-run'),
                        chevron: false,
                        onPressed: () async {
                          if (!bridge || state == 'missing') {
                            await _requirePlugin();
                            return;
                          }
                          await controller.command('wireless-adb-run');
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
}
