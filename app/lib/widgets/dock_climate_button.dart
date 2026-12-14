import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../model/vehicle_data.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'climate_panel.dart';
import 'liquid_press.dart';
import 'oem_climate_icon.dart';
import 'tap_feedback.dart';
import '../l10n/uni_l10n.dart';

/// 底栏风量柱：七根斜柱，柱顶偏右、柱底偏左（`/` 方向倾斜 24°）。
///
/// 与原生 `fan` 1-7 **一一对应**，不再折成「三档」。未点亮的柱子仍保留
/// `.16` 的白色可见度——原实现用 `s.edge`，暗夜下几乎与胶囊底色同值，
/// 整排只剩一两根显眼，看着像坏了。
/// 点击向下降一档（与面板 fan-down 命令一致）。
class FanBars extends StatelessWidget {
  final LauncherController controller;
  final Map<String, dynamic> native;
  final double scale;
  const FanBars({
    super.key,
    required this.controller,
    required this.native,
    this.scale = 1,
  });

  /// 档位数：原生 fan 1-7。
  static const int levels = 7;

  /// 倾斜角。负值 = 逆时针，柱顶朝右上，与参考图同向。
  static const double _tilt = -24 * 3.14159265 / 180;

  /// 柱宽 / 柱间距（1920 口径）：保持细长利落的倾斜刻度感，在 large 档下也不显臃肿。
  static const double _barWidth = 3.2;
  static const double _barGap = 4.6;

  /// 七根柱子的总布局宽度（含间距），供上层排版预留。
  static double width(double scale) =>
      Design.px(((levels - 1) * (_barWidth + _barGap) + _barWidth) * scale);

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final demo = native['demo'] == true;
    final climate =
        native['climate'] is Map ? native['climate'] as Map : const {};
    final fanField = VehicleField.fromNative(native, 'fan');
    final fanKnown = demo || fanField.valid;
    final fanRaw = demo ? climate['fan'] : fanField.value;
    final fanLevel =
        fanKnown ? (int.tryParse('$fanRaw') ?? 0).clamp(0, levels) : 0;
    final writable = climateWritable(native, 'fan');
    final bars = <Widget>[];
    for (var index = 1; index <= levels; index++) {
      final lit = fanKnown && index <= fanLevel;
      bars.add(Padding(
          padding: EdgeInsets.only(
              right: index == levels ? 0 : Design.px(_barGap * scale)),
          child: Transform.rotate(
              angle: _tilt,
              child: Container(
                  key: ValueKey('dock-fan-segment-$index'),
                  width: Design.px(_barWidth * scale),
                  height: Design.px(10.5 * scale),
                  decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(Design.px(1.5 * scale)),
                      color: lit
                          ? s.accent.withValues(alpha: .9)
                          : s.text.withValues(alpha: .16))))));
    }
    return Tooltip(
        message: l10n('风量，${fanKnown ? '$fanLevel' : l10n('未知')}档（共七档）'),
        child: Semantics(
            button: true,
            label: l10n('风量，${fanKnown ? '$fanLevel' : l10n('未知')}档（共七档）'),
            enabled: writable,
            child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: writable
                    ? () {
                        tapFeedback();
                        controller.command('fan-down');
                      }
                    : null,
                child: SizedBox(
                    key: const ValueKey('dock-fan-bars'),
                    height: Design.px(14 * scale),
                    child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: bars)))));
  }
}

/// 底栏风扇单元：**上面四瓣花、下面七根风量柱**，宽度由柱子撑开（画布 56）。
///
/// 这是实车原厂空调栏的排法（花与柱纵向叠放、共用一个命中区），
/// 与设计稿 `simulator.html` 里「花一个 cb 格 + 柱子另起一格」的并排版式
/// 不同——并排时两格加起来要 144 宽，横向吃掉了媒体胶囊的空间。
///
/// **不再占满 72 方格**：胶囊里六格由 `Row(spaceBetween)` 平分，
/// 这一格宽度跟柱子走，视觉间距才和其余五格相同（2026-11-15）。
///
/// 命中区：点花 → 打开空调面板；点柱子 → 风量降一档。
class DockFanCluster extends StatelessWidget {
  final LauncherController controller;
  final Map<String, dynamic> native;
  final double scale;
  const DockFanCluster({
    super.key,
    required this.controller,
    required this.native,
    this.scale = 1,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context), demo = native['demo'] == true;
    final climate =
        native['climate'] is Map ? native['climate'] as Map : const {};
    final autoField = VehicleField.fromNative(native, 'auto');
    final fanField = VehicleField.fromNative(native, 'fan');
    final powerField = VehicleField.fromNative(native, 'power');
    final powerFlag = demo
        ? (climate['power'] is bool ? climate['power'] as bool : null)
        : (powerField.valid && powerField.value is bool
            ? powerField.value as bool
            : null);
    final powerOff =
        powerFlag == false || (powerFlag == null && climate['power'] == false);
    final automatic = demo
        ? climate['auto'] == true
        : (autoField.valid && autoField.value == true) ||
            (fanField.valid && '${fanField.value}'.toLowerCase() == 'auto') ||
            climate['auto'] == true;
    final fanKnown = demo || fanField.valid;
    final fanLevel = fanKnown
        ? int.tryParse('${demo ? climate['fan'] : fanField.value}') ?? 0
        : 0;
    final label =
        l10n('空调与座椅，${powerOff ? l10n("已关闭") : automatic ? l10n("自动风量") : l10n("风量 ${fanKnown ? "$fanLevel" : l10n("未知")} 档")}');
    final fanRadius = BorderRadius.circular(s.controlRadius);
    return Tooltip(
        message: l10n(label),
        child: LiquidPress(
            borderRadius: fanRadius,
            child: Semantics(
                button: true,
                label: l10n(label),
                child: SizedBox(
                    key: const ValueKey('climate'),
                    height: Design.px(72),
                    child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                            borderRadius: fanRadius,
                        onTap: () => showClimatePanel(context, controller),
                        hoverColor: s.accent.withValues(alpha: .08),
                        focusColor: s.accent.withValues(alpha: .16),
                        highlightColor: s.accent.withValues(alpha: .24),
                        splashColor: s.accent.withValues(alpha: .16),
                        overlayColor: WidgetStateProperty.resolveWith(
                            (states) => s.accent.withValues(
                                alpha: states.contains(WidgetState.pressed)
                                    ? .24
                                    : .08)),
                        child: Center(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                              SizedBox(
                                  width: Design.px(25.2 * scale),
                                  height: Design.px(25.2 * scale),
                                  child: OemClimateIcon('climate_fan',
                                      key: const ValueKey('dock-fan-flower'),
                                      size: Design.px(25.2 * scale),
                                      color: !powerOff && (automatic || fanKnown)
                                          ? s.accent
                                          : s.muted)),
                              SizedBox(height: Design.px(3.6)),
                              FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: powerOff
                                      ? SizedBox(
                                          key: const ValueKey(
                                              'dock-fan-off-label'),
                                          height: Design.px(14 * scale),
                                          child: Center(
                                              child: Text('OFF',
                                                  maxLines: 1,
                                                  softWrap: false,
                                                  style: TextStyle(
                                                      fontSize:
                                                          Design.px(11 * scale),
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      letterSpacing: 1.0,
                                                      height: 1.0,
                                                      color: s.muted))))
                                      : automatic
                                          ? SizedBox(
                                              key: const ValueKey(
                                                  'dock-fan-auto-label'),
                                              height: Design.px(14 * scale),
                                              child: Center(
                                                  child: Text('AUTO',
                                                      maxLines: 1,
                                                      softWrap: false,
                                                      style: TextStyle(
                                                          fontSize: Design.px(
                                                              11 * scale),
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          letterSpacing: 1.0,
                                                          height: 1.0,
                                                          color: s.accent))))
                                          : FanBars(
                                              controller: controller,
                                              native: native,
                                              scale: scale)),
                            ]))))))));
  }
}
