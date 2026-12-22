import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'card_content.dart' show mapOf;
import 'choice_button.dart';
import 'launcher_dialog.dart';
import 'native_slice_builder.dart';
import 'scroll_edge_fade.dart';
import 'setting_block.dart';
import '../l10n/uni_l10n.dart';

/// 双击 HOME 打开最近任务配置与自测弹窗。
Future<void> showHomeDoubleTapSheet(
        BuildContext context, LauncherController controller) =>
    showLauncherSheet<void>(
      context,
      title: l10n('HOME 键双击最近任务'),
      closeLabel: l10n('关闭'),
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
          final suppressStatus =
              l10n('${info['suppressStatus'] ?? l10n('未处理')}');
          final lastEvent =
              l10n('${info['lastEvent'] ?? l10n('暂无 Home 按键记录')}');
          return ScrollEdgeFade(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingBlock(
                    title: l10n('手势行为'),
                    dense: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SettingRow(
                          label: l10n('双击 HOME 打开桌面最近任务'),
                          trailing: DesignSwitch(
                            key: const ValueKey('home-double-recents-switch'),
                            value: enabled,
                            onChanged: (v) => controller
                                .command('home-double-recents', enabled: v),
                          ),
                        ),
                        SettingRow(
                          label: l10n('压制原车最近任务防双弹'),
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
                    title: l10n('状态诊断自测'),
                    note: l10n('原车压制状态：$suppressStatus · 最近事件：$lastEvent'),
                    dense: true,
                    child: Row(children: [
                      DesignSmallAction(
                        l10n('自测单击回首屏'),
                        key: const ValueKey('home-test-single'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          controller.command('home-key-test', value: 'single');
                        },
                      ),
                      SizedBox(width: Design.dz(12)),
                      DesignSmallAction(
                        l10n('自测双击最近任务'),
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
                    l10n('提示：连按三下按「回桌面 → 最近任务 → 回桌面」处理，不会连续触发两次双击。'),
                    style: TextStyle(fontSize: Design.dz(13), color: s.muted),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
