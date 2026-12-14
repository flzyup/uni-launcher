import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'launcher_dialog.dart';
import 'native_slice_builder.dart';
import 'setting_block.dart';
import '../l10n/uni_l10n.dart';

/// 无线 ADB 调试卡片：放在「系统调试」左栏，提供开机自启开关、即时拉起与
/// 内置桥组件（UNI-AdbBridge）缺失提示与安装入口。
class WirelessAdbSettings extends StatelessWidget {
  final LauncherController controller;
  const WirelessAdbSettings({super.key, required this.controller});

  static Future<void> _showMissingBridgePrompt(
      BuildContext context, LauncherController c) {
    return showLauncherSheet<void>(
      context,
      title: '需要安装无线 ADB 桥组件',
      compact: true,
      width: Design.dz(520),
      builder: (sheetCtx) {
        final s = SurfaceStyle.of(sheetCtx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '无 USB 修改 adbd 网络调试端口需要 system 域权限，当前未检测到同签名的内置桥组件 UNI-AdbBridge（xyz.i4o.uni.adbbridge）。',
              style: TextStyle(
                fontSize: Design.dz(14),
                height: 1.5,
                color: s.muted,
              ),
            ),
            SizedBox(height: Design.dz(18)),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ChoiceButton(
                  key: const ValueKey('wireless-adb-dialog-cancel'),
                  height: Design.controlHeight,
                  shrink: true,
                  selected: false,
                  onPressed: () => Navigator.pop(sheetCtx),
                  child: Text('稍后再说',
                      style: TextStyle(fontSize: Design.dz(14))),
                ),
                SizedBox(width: Design.dz(10)),
                ChoiceButton(
                  key: const ValueKey('wireless-adb-dialog-install'),
                  height: Design.controlHeight,
                  shrink: true,
                  selected: true,
                  onPressed: () {
                    Navigator.pop(sheetCtx);
                    c.command('wireless-adb-install-bridge');
                  },
                  child: Text('立即安装桥组件',
                      style: TextStyle(fontSize: Design.dz(14))),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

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
            'pending': '等待中',
            'blocked': '被系统拦下',
            'failed': '执行失败',
            'idle': '待执行',
            'missing': '缺少桥组件',
            'off': '未开启',
          };
          final detail = switch (state) {
            'ready' => 'adbd 已在 $port 端口监听 · adb connect $address',
            'pending' => reason.isEmpty
                ? '已通知桥组件，等 adbd 在 $port 端口监听'
                : '已通知桥组件，等 adbd 在 $port 端口监听 · $reason',
            'blocked' || 'failed' =>
              reason.isEmpty ? '系统没有允许修改调试端口' : reason,
            'missing' => reason.isEmpty
                ? '需安装同签名桥组件 UNI-AdbBridge（uid 1000）才能切换调试端口'
                : reason,
            'off' => '打开开关后每次开机自动拉起 $port 端口；也可点下方「立即开启无线 adb」',
            _ => '开机后自动尝试，失败每 20 秒重试（最多 6 次）',
          };

          return Padding(
            padding: EdgeInsets.only(bottom: Design.dz(12)),
            child: SettingBlock(
              title: '无线 ADB 调试',
              note: l10n(detail),
              trailing: DesignSwitch(
                key: const ValueKey('wireless-adb-enabled'),
                value: enabled,
                onChanged: (v) =>
                    controller.command('wireless-adb-enabled', enabled: v),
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
                                  '未安装无线 ADB 桥组件（UNI-AdbBridge）',
                                  style: TextStyle(
                                    fontSize: Design.dz(13.5),
                                    fontWeight: FontWeight.w500,
                                    color: s.tintedText,
                                  ),
                                ),
                                SizedBox(height: Design.dz(3)),
                                Text(
                                  '安装包已内置，点击右侧按钮可直接唤起系统安装器完成安装。',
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
                            key: const ValueKey('wireless-adb-install-bridge'),
                            height: Design.controlHeight,
                            shrink: true,
                            selected: true,
                            onPressed: () => controller
                                .command('wireless-adb-install-bridge'),
                            child: Text('安装桥组件',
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
                        onPressed: () {
                          controller.command('wireless-adb-run');
                          if (!bridge || state == 'missing') {
                            _showMissingBridgePrompt(context, controller);
                          }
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
