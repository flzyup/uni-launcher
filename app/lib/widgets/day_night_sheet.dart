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

/// 真实日夜模式联动弹窗：车机大灯光感（AdaptAPI）、高德广播、定时昼夜与系统跟随。
Future<void> showDayNightSheet(
        BuildContext context, LauncherController controller) =>
    showLauncherSheet<void>(
      context,
      title: l10n('日夜模式联动'),
      closeLabel: l10n('关闭日夜联动'),
      width: Design.px(1220),
      glowType: 'clockWeather',
      builder: (context) => NativeSliceBuilder(
        valueListenable: controller.native,
        select: (native) => native['dayNight'],
        builder: (context, native) => _DayNightBody(
          controller: controller,
          dayNight: mapOf(native['dayNight']),
        ),
      ),
    );

class _DayNightBody extends StatelessWidget {
  final LauncherController controller;
  final Map<String, dynamic> dayNight;
  const _DayNightBody({required this.controller, required this.dayNight});

  static const _strategies = <(String, String, String)>[
    ('system', '跟随系统', '沿用 Android 系统日夜态'),
    ('sensor', '车机光感', '优先 AdaptAPI 大灯/光感，读不到回落系统'),
    ('amap', '高德日夜', '优先高德 10019 广播，回落光感与系统'),
    ('schedule', '定时切换', '按自定义日间/夜间时刻自动切换'),
  ];

  static String _fmtMin(int minutes) {
    final m = minutes.clamp(0, 1439);
    final hh = (m ~/ 60).toString().padLeft(2, '0');
    final mm = (m % 60).toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  static String _flagLabel(Object? value) {
    if (value == true) return '夜间';
    if (value == false) return '日间';
    return '未收到';
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final strategy = '${dayNight['strategy'] ?? 'system'}';
    final dayStart = (dayNight['dayStartMin'] as num?)?.toInt() ?? 390;
    final nightStart = (dayNight['nightStartMin'] as num?)?.toInt() ?? 1110;
    final syncAmap = dayNight['syncAmap'] == true;
    final currentNight = dayNight['night'] == true;
    final activeSource = '${dayNight['activeSource'] ?? 'system'}';

    return ScrollEdgeFade(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingBlock(
              title: '判定来源',
              note: '当前结果：${currentNight ? '夜间' : '日间'}（命中：$activeSource）',
              dense: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    for (final (idx, item) in _strategies.indexed) ...[
                      if (idx > 0) SizedBox(width: Design.dz(10)),
                      Expanded(
                        child: ChoiceButton(
                          key: ValueKey('daynight-strategy-${item.$1}'),
                          height: 46,
                          selected: strategy == item.$1,
                          onPressed: () => controller
                              .command('daynight-strategy', value: item.$1),
                          child: Text(l10n(item.$2),
                              style: TextStyle(fontSize: Design.dz(15))),
                        ),
                      ),
                    ],
                  ]),
                  SizedBox(height: Design.dz(10)),
                  Text(
                    l10n(_strategies
                        .firstWhere((e) => e.$1 == strategy,
                            orElse: () => _strategies.first)
                        .$3),
                    style: TextStyle(fontSize: Design.dz(13), color: s.muted),
                  ),
                ],
              ),
            ),
            SizedBox(height: Design.dz(12)),
            SettingBlock(
              title: '昼夜时段（定时切换时生效）',
              note: '日间开始 ${_fmtMin(dayStart)} · 夜间开始 ${_fmtMin(nightStart)}',
              dense: true,
              child: Row(children: [
                Expanded(
                  child: _scheduleRow(
                    s,
                    label: '日间开始',
                    value: dayStart,
                    presets: const [360, 390, 420, 450],
                    onPick: (m) => controller.command('daynight-schedule',
                        value: '$m,$nightStart'),
                  ),
                ),
                SizedBox(width: Design.dz(14)),
                Expanded(
                  child: _scheduleRow(
                    s,
                    label: '夜间开始',
                    value: nightStart,
                    presets: const [1080, 1110, 1140, 1170],
                    onPick: (m) => controller.command('daynight-schedule',
                        value: '$dayStart,$m'),
                  ),
                ),
              ]),
            ),
            SizedBox(height: Design.dz(12)),
            SettingBlock(
              title: '高德反向同步、实时信号',
              dense: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingRow(
                    label: '桌面切换日夜时同步通知高德',
                    divider: false,
                    trailing: DesignSwitch(
                      key: const ValueKey('daynight-sync-amap-switch'),
                      value: syncAmap,
                      onChanged: (v) =>
                          controller.command('daynight-sync-amap', enabled: v),
                    ),
                  ),
                  SizedBox(height: Design.dz(8)),
                  Wrap(
                    spacing: Design.dz(10),
                    runSpacing: Design.dz(8),
                    children: [
                      _chip(s, '光感通道：${_flagLabel(dayNight['sensorNight'])}'),
                      _chip(s, '高德广播：${_flagLabel(dayNight['amapNight'])}'),
                      _chip(s, '系统态：${_flagLabel(dayNight['systemNight'])}'),
                      _chip(
                        s,
                        '光感硬件：${dayNight['sensorSupported'] == true ? '已连接' : '退避待机'}',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scheduleRow(
    SurfaceStyle s, {
    required String label,
    required int value,
    required List<int> presets,
    required ValueChanged<int> onPick,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n(label),
              style: TextStyle(fontSize: Design.dz(13), color: s.muted)),
          SizedBox(height: Design.dz(8)),
          Wrap(
            spacing: Design.dz(8),
            runSpacing: Design.dz(8),
            children: [
              for (final m in presets)
                ChoiceButton(
                  kind: ChoiceKind.filled,
                  height: 38,
                  shrink: true,
                  selected: value == m,
                  onPressed: () => onPick(m),
                  child: Text(l10n(_fmtMin(m)),
                      style: TextStyle(fontSize: Design.dz(13.5))),
                ),
            ],
          ),
        ],
      );

  Widget _chip(SurfaceStyle s, String text) => Container(
        padding: EdgeInsets.symmetric(
            horizontal: Design.dz(12), vertical: Design.dz(6)),
        decoration: BoxDecoration(
          color: s.soft,
          borderRadius: BorderRadius.circular(s.controlRadius * .6),
          border: Border.all(color: s.edge),
        ),
        child: Text(l10n(text),
            style: TextStyle(fontSize: Design.dz(13), color: s.text)),
      );
}
