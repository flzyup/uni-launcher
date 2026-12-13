import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'card_content.dart' show mapOf;
import 'choice_button.dart';
import 'launcher_dialog.dart';
import 'native_slice_builder.dart';
import 'setting_block.dart';

/// 双击 HOME 打开最近任务配置与自测弹窗。
Future<void> showHomeDoubleTapSheet(
        BuildContext context, LauncherController controller) =>
    showLauncherSheet<void>(
      context,
      title: 'HOME 键双击最近任务',
      closeLabel: '关闭',
      width: Design.px(1100),
      glowType: 'shortcuts',
      builder: (context) => NativeSliceBuilder(
        valueListenable: controller.native,
        select: (native) => native['homeDoubleTap'],
        builder: (context, native) {
          final s = SurfaceStyle.of(context);
          final info = mapOf(native['homeDoubleTap']);
          final enabled = info['enabled'] != false;
          final suppressOem = info['suppressOem'] == true;
          final suppressStatus = '${info['suppressStatus'] ?? '未处理'}';
          final lastEvent = '${info['lastEvent'] ?? '暂无 Home 按键记录'}';
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingBlock(
                  title: '手势行为',
                  dense: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SettingRow(
                        label: '双击 HOME 打开桌面最近任务',
                        trailing: DesignSwitch(
                          key: const ValueKey('home-double-recents-switch'),
                          value: enabled,
                          onChanged: (v) => controller
                              .command('home-double-recents', enabled: v),
                        ),
                      ),
                      SettingRow(
                        label: '压制原车最近任务防双弹',
                        divider: false,
                        trailing: DesignSwitch(
                          key: const ValueKey('home-suppress-oem-switch'),
                          value: suppressOem,
                          onChanged: enabled
                              ? (v) => controller.command(
                                  'home-suppress-oem-recents',
                                  enabled: v)
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: Design.dz(12)),
                SettingBlock(
                  title: '状态诊断自测',
                  note: '原车压制状态：$suppressStatus · 最近事件：$lastEvent',
                  dense: true,
                  child: Row(children: [
                    DesignSmallAction(
                      '自测单击回首屏',
                      key: const ValueKey('home-test-single'),
                      onPressed: () {
                        Navigator.of(context).pop();
                        controller.command('home-key-test', value: 'single');
                      },
                    ),
                    SizedBox(width: Design.dz(12)),
                    DesignSmallAction(
                      '自测双击最近任务',
                      key: const ValueKey('home-test-double'),
                      onPressed: () {
                        Navigator.of(context).pop();
                        controller.command('home-key-test', value: 'double');
                      },
                    ),
                  ]),
                ),
                SizedBox(height: Design.dz(8)),
                Text(
                  '提示：连按三下按「回桌面 → 最近任务 → 回桌面」处理，不会连续触发两次双击。',
                  style: TextStyle(fontSize: Design.dz(13), color: s.muted),
                ),
              ],
            ),
          );
        },
      ),
    );
