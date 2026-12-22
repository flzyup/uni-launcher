import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'circulation_icon.dart';
import 'oem_climate_icon.dart';
import 'climate_airflow.dart';
import 'choice_button.dart';
import 'glass_surface.dart';
import 'spec_panel.dart';
import 'uni_icon.dart';
import '../model/vehicle_data.dart';
import 'launcher_dialog.dart';
import 'seat_controls.dart';
import 'card_content.dart' show mapOf;
import 'native_slice_builder.dart';
import 'scroll_edge_fade.dart';
import '../l10n/uni_l10n.dart';

/// 设计稿 `#f7`（`theme-styles/eclipse/simulator.html`）：
/// 1200 宽的底部浮层，标题 21 + 副标题 12.5；三张平面卡（flex 10/11/10）承载
/// 主驾温度 / 风量 / 副驾温度，温度卡下面是一条冷热渐变条，风量卡下面是
/// 七段刻度；再往下是五颗 `.cmode` 胶囊和两张座椅卡。
Future<void> showClimatePanel(
    BuildContext context, LauncherController c) async {
  if (await c.presentGlobalPanel('climate') || !context.mounted) return;
  await showLauncherSheet<void>(context,
      title: l10n('空调与座椅'),
      closeLabel: l10n('关闭空调'),
      width: Design.dz(1200),
      showHeader: false,
      padding: EdgeInsets.fromLTRB(
          Design.dz(30), Design.dz(24), Design.dz(30), Design.dz(26)),
      builder: (context) => NativeSliceBuilder(
          valueListenable: c.native,
          select: (n) {
            final veh = n['vehicle'];
            final vehMap = veh is Map ? veh : null;
            final fields = vehMap?['fields'];
            final fMap = fields is Map ? fields : null;
            return [
              n['demo'],
              n['climate'],
              n['connected'],
              vehMap?['climate'],
              vehMap?['writable'],
              vehMap?['climateCapabilities'],
              vehMap?['seatCapabilities'],
              vehMap?['lastCommand'],
              fMap?['ac'],
              fMap?['left'],
              fMap?['right'],
              fMap?['blowing'],
              fMap?['fan'],
              fMap?['auto'],
              fMap?['recirc'],
              fMap?['power'],
              fMap?['frontDefrost'],
              fMap?['rearDefrost'],
              fMap?['driverSeatHeat'],
              fMap?['driverSeatVent'],
              fMap?['passengerSeatHeat'],
              fMap?['passengerSeatVent'],
            ];
          },
          builder: (context, n) {
            final s = SurfaceStyle.of(context),
                ink = s.text,
                demo = n['demo'] == true,
                climate = mapOf(n['climate']);
            final autoField = VehicleField.fromNative(n, 'auto');
            final fanField = VehicleField.fromNative(n, 'fan');
            final automatic = demo
                ? climate['auto'] == true
                : (autoField.valid && autoField.value == true) ||
                    (fanField.valid &&
                        '${fanField.value}'.toLowerCase() == 'auto') ||
                    climate['auto'] == true;
            String rememberedValue(String key) {
              final field = VehicleField.fromNative(n, key);
              if (field.valid) {
                return key == 'fan'
                    ? field.display(decimals: 0)
                    : field.display();
              }
              final value = climate[key];
              if (value is num) {
                return key == 'fan'
                    ? value.toStringAsFixed(0)
                    : value.toStringAsFixed(1);
              }
              return value == null ? '—' : '$value';
            }

            bool valueLive(String key) =>
                demo || VehicleField.fromNative(n, key).valid;

            /// `.cmode`：48 高、圆角 13；统一走 [ChoiceButton]，与下方「出风方向」
            /// 及设置页主按钮保持同一套三皮肤材质（暗夜渐变、液态玻璃光学层、经典实色）。
            Widget modePill(String mode, String label,
                {required bool selected,
                required double flex,
                Widget Function(Color fg)? icon}) {
              final writable = climateWritable(n, mode);
              final onTap = !writable
                  ? null
                  : () => mode == 'power'
                      ? c.command('climate-power')
                      : c.command('climate-mode', value: mode);
              final fg = !writable
                  ? s.disabled
                  : ChoiceButton.foregroundOf(s, ChoiceKind.filled, selected);
              return Expanded(
                  flex: (flex * 100).round(),
                  child: ChoiceButton(
                      key: ValueKey('climate-mode-$mode'),
                      selected: selected,
                      onPressed: onTap,
                      kind: ChoiceKind.filled,
                      height: 48,
                      radius: 13,
                      padding: EdgeInsets.symmetric(horizontal: Design.dz(10)),
                      child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (icon != null) ...[
                              icon(fg),
                              SizedBox(width: Design.dz(8))
                            ],
                            Text(l10n(label),
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                    fontSize: Design.dz(15),
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: fg))
                          ]))));
            }

            return ScrollEdgeFade(
                child: SingleChildScrollView(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                  // 头部：标题 21 / 副标题 12.5 / 右上 36 圆形关闭。
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n('空调与座椅'),
                              style: TextStyle(
                                  fontSize: Design.dz(21),
                                  fontWeight: FontWeight.w500,
                                  color: ink.withValues(alpha: .92))),
                          if (demo) ...[
                            SizedBox(height: Design.dz(4)),
                            Text(l10n('操作预览 · 不控制车辆'),
                                style: TextStyle(
                                    fontSize: Design.dz(12.5), color: s.muted))
                          ]
                        ]),
                    const Spacer(),
                    IconAction(
                        icon: Icons.close,
                        label: l10n('关闭空调'),
                        size: Design.dz(36),
                        iconSize: Design.dz(17),
                        soft: true,
                        onTap: () => Navigator.pop(context))
                  ]),
                  SizedBox(height: Design.dz(16)),
                  _caption(context, l10n('温度与风量'), top: 0),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (final zone in ['left', 'fan', 'right']) ...[
                      if (zone != 'left') SizedBox(width: Design.dz(14)),
                      Expanded(
                          flex: zone == 'fan' ? 11 : 10,
                          child: zone == 'fan'
                              ? _fanCard(n, automatic, rememberedValue,
                                  valueLive, demo, ink, s, c)
                              : _tempCard(zone, rememberedValue, valueLive, ink,
                                  s, n, c))
                    ]
                  ]),
                  _caption(context, l10n('空调模式'), top: 16),
                  Row(children: [
                    modePill('ac', l10n('A/C 制冷'),
                        selected: (demo ||
                                VehicleField.fromNative(n, 'ac').valid ||
                                climate.containsKey('ac')) &&
                            climate['ac'] == true,
                        flex: 1),
                    SizedBox(width: Design.dz(14)),
                    modePill('auto', 'AUTO', selected: automatic, flex: 1),
                    SizedBox(width: Design.dz(14)),
                    Builder(builder: (context) {
                      final field = VehicleField.fromNative(n, 'recirc');
                      final recirc = demo
                          ? climate['recirc'] as bool?
                          : (field.valid
                              ? field.value as bool?
                              : climate['recirc'] as bool?);
                      return modePill(
                          'recirc',
                          recirc == null
                              ? l10n('循环状态未知')
                              : recirc
                                  ? l10n('内循环')
                                  : l10n('外循环'),
                          selected: recirc != null,
                          flex: 1.25,
                          icon: (fg) => CirculationIcon(
                              key: const ValueKey('climate-circulation-icon'),
                              recirculating: recirc,
                              color: fg,
                              size: Design.dz(20)));
                    }),
                    SizedBox(width: Design.dz(14)),
                    modePill('sync', l10n('SYNC 双区同步'),
                        selected: climate['sync'] == true, flex: 1.1),
                    SizedBox(width: Design.dz(14)),
                    modePill('power', l10n('电源'),
                        selected: climate['power'] == true,
                        flex: .9,
                        icon: (fg) =>
                            UniIcon('power', size: Design.dz(18), color: fg))
                  ]),
                  Builder(builder: (context) {
                    final field = VehicleField.fromNative(n, 'blowing');
                    final mode = demo
                        ? climate['blowing'] as String?
                        : (field.valid ? field.value : climate['blowing'])
                            as String?;
                    final mask = airflowMask(mode);
                    final writable = climateWritable(n, 'blowing');
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: EdgeInsets.only(
                                top: Design.dz(16), bottom: Design.dz(10)),
                            child: Row(children: [
                              Text(l10n('出风方向'),
                                  style: TextStyle(
                                      fontSize: Design.dz(12.5),
                                      letterSpacing: Design.dz(1),
                                      color: s.muted)),
                              SizedBox(width: Design.dz(12)),
                              Semantics(
                                  label: l10n(airflowLabel(mode)),
                                  child: AirflowIcon(
                                      mode: mode,
                                      color: mode == null ? s.muted : s.accent,
                                      size: Design.dz(32))),
                              SizedBox(width: Design.dz(4)),
                              Text(l10n(airflowLabel(mode)),
                                  style: TextStyle(
                                      fontSize: Design.dz(12.5),
                                      color: s.muted)),
                            ]),
                          ),
                          Row(children: [
                            for (final item in [
                              (1, l10n('前挡风')),
                              (2, l10n('面部')),
                              (4, l10n('脚部')),
                              (0, l10n('自动'))
                            ]) ...[
                              if (item.$1 != 1) SizedBox(width: Design.dz(14)),
                              Expanded(
                                  child: ChoiceButton(
                                key: ValueKey('climate-airflow-${item.$1}'),
                                height: 48,
                                kind: ChoiceKind.filled,
                                selected: item.$1 == 0
                                    ? mode == 'auto'
                                    : (mask & item.$1) != 0,
                                onPressed: !writable
                                    ? null
                                    : () {
                                        final next = item.$1 == 0
                                            ? 'auto'
                                            : airflowMode(mask ^ item.$1);
                                        // 原车协议没有确认的全关状态，保留最后一个方向。
                                        if (next != null)
                                          c.command('climate-blowing',
                                              value: next);
                                      },
                                child: Text(l10n(item.$2)),
                              )),
                            ],
                          ]),
                        ]);
                  }),
                  _caption(context, l10n('座椅舒适'), top: 16),
                  SeatControls(controller: c, native: n),
                  if (!demo && vehicleCommandLabel(n).isNotEmpty)
                    Padding(
                        padding: EdgeInsets.only(top: Design.dz(16)),
                        child: Text(l10n(vehicleCommandLabel(n)),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: Design.dz(12), color: s.muted))),
                ])));
          }));
}

Widget _caption(BuildContext context, String text, {double top = 16}) =>
    Padding(
        padding: EdgeInsets.only(top: Design.dz(top), bottom: Design.dz(10)),
        child: Text(l10n(text),
            style: TextStyle(
                fontSize: Design.dz(12.5),
                letterSpacing: Design.dz(1),
                color: SurfaceStyle.of(context).muted)));

/// 主驾 / 副驾温度卡：42 加减键夹一个 40/200 的大数字，下面一根冷热渐变条。
Widget _tempCard(
    String zone,
    String Function(String) value,
    bool Function(String) live,
    Color ink,
    SurfaceStyle s,
    Map<String, dynamic> n,
    LauncherController c) {
  final title = zone == 'left' ? l10n('主驾温度') : l10n('副驾温度');
  final raw = value(zone);
  final temp = double.tryParse(raw.replaceAll('°', ''));
  // 16–32°C 映射到 0–1；读不到时停在 46%，与设计稿的旋钮位置一致。
  final pos = temp == null ? .46 : ((temp - 16) / 16).clamp(0.0, 1.0);
  return KeyedSubtree(
      key: ValueKey('climate-card-$zone'),
      child: SpecPanel(
          padding: EdgeInsets.fromLTRB(
              Design.dz(16), Design.dz(14), Design.dz(16), Design.dz(15)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l10n(title),
                style: TextStyle(fontSize: Design.dz(12.5), color: s.muted)),
            SizedBox(height: Design.dz(8)),
            // 与风量卡那 44 高的虚线圆环同高，三张卡的中线才对得齐。
            SizedBox(
                height: Design.dz(44),
                child: Row(children: [
                  SpecStepButton(
                      icon: Icons.remove,
                      label: l10n('降低$title'),
                      onTap: climateWritable(n, zone)
                          ? () => c.command('temp-down', zone: zone)
                          : null),
                  Expanded(
                      child: Center(
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('$raw°',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                      fontSize: Design.dz(40),
                                      height: 1.0,
                                      fontWeight: FontWeight.w200,
                                      letterSpacing: Design.dz(-.8),
                                      color: live(zone)
                                          ? ink.withValues(alpha: .95)
                                          : ink.withValues(alpha: .3)))))),
                  SpecStepButton(
                      icon: Icons.add,
                      label: l10n('提高$title'),
                      onTap: climateWritable(n, zone)
                          ? () => c.command('temp-up', zone: zone)
                          : null)
                ])),
            SizedBox(height: Design.dz(10)),
            Row(children: [
              Icon(Icons.ac_unit,
                  size: Design.dz(12),
                  color: s.dark
                      ? const Color(0xFF7AD2FF)
                      : const Color(0xFF085E9E)),
              SizedBox(width: Design.dz(8)),
              Expanded(child: _TempBar(position: pos)),
              SizedBox(width: Design.dz(8)),
              Icon(Icons.wb_sunny_outlined,
                  size: Design.dz(12),
                  color: s.dark
                      ? const Color(0xFFFFC278)
                      : const Color(0xFFB85200))
            ])
          ])));
}

/// 冷热渐变条：4 高，左侧冷蓝、右侧暖橙，中间过渡到墨色，旋钮 9 见方。
class _TempBar extends StatelessWidget {
  final double position;
  const _TempBar({required this.position});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context), ink = s.text;
    final cool = s.dark ? const Color(0xFF6FD3FF) : const Color(0xFF0E6DB4);
    final warm = s.dark ? const Color(0xFFFFB057) : const Color(0xFFB85200);
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      return SizedBox(
          height: Design.dz(11),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
                left: 0,
                right: 0,
                top: Design.dz(3.5),
                child: Container(
                    height: Design.dz(4),
                    decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(Design.dz(2)),
                        gradient: LinearGradient(colors: [
                          cool.withValues(alpha: s.dark ? .65 : .72),
                          ink.withValues(alpha: .10),
                          ink.withValues(alpha: .10),
                          warm.withValues(alpha: s.dark ? .70 : .75)
                        ], stops: const [
                          0,
                          .45,
                          .55,
                          1
                        ])))),
            Positioned(
                left: (w * position - Design.dz(4.5))
                    .clamp(0.0, math.max(0, w - Design.dz(9))),
                top: 0,
                child: Container(
                    width: Design.dz(9),
                    height: Design.dz(11),
                    alignment: Alignment.center,
                    child: Container(
                        width: Design.dz(9),
                        height: Design.dz(9),
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: ink,
                            boxShadow: [
                              BoxShadow(
                                  color: ink.withValues(alpha: .45),
                                  blurRadius: Design.dz(8))
                            ]))))
          ]));
    });
  }
}

/// 风量卡：虚线圆环里一枚风扇 + AUTO/档位，下面七段刻度。
Widget _fanCard(
    Map<String, dynamic> n,
    bool automatic,
    String Function(String) value,
    bool Function(String) live,
    bool demo,
    Color ink,
    SurfaceStyle s,
    LauncherController c) {
  // 稿子里七段刻度的透明度就是这一串，最后一段 100%。
  const steps = [.14, .24, .36, .50, .66, .82, 1.0];
  final writable = climateWritable(n, 'fan');
  final level = automatic ? 7 : (int.tryParse(value('fan')) ?? 0);
  return KeyedSubtree(
      key: const ValueKey('climate-card-fan'),
      child: SpecPanel(
          padding: EdgeInsets.fromLTRB(
              Design.dz(16), Design.dz(14), Design.dz(16), Design.dz(15)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l10n('风量'),
                style: TextStyle(fontSize: Design.dz(12.5), color: s.muted)),
            SizedBox(height: Design.dz(8)),
            Row(children: [
              SpecStepButton(
                  icon: Icons.remove,
                  label: l10n('降低风量'),
                  onTap: writable ? () => c.command('fan-down') : null),
              Expanded(
                  child: Center(
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                CustomPaint(
                    painter: _DashedCircle(s.accent.withValues(alpha: .40)),
                    child: SizedBox(
                        width: Design.dz(44),
                        height: Design.dz(44),
                        child: Center(
                            child: OemClimateIcon('climate_fan',
                                key: const ValueKey('climate-fan-icon'),
                                size: Design.dz(32),
                                color: s.accent)))),
                SizedBox(width: Design.dz(10)),
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(l10n(automatic ? 'AUTO' : value('fan')),
                        key: const ValueKey('climate-fan-value'),
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                            fontSize: Design.dz(28),
                            fontWeight: FontWeight.w300,
                            letterSpacing: Design.dz(1.1),
                            color: automatic || live('fan')
                                ? ink.withValues(alpha: .92)
                                : ink.withValues(alpha: .3))))
              ]))),
              SpecStepButton(
                  icon: Icons.add,
                  label: l10n('提高风量'),
                  onTap: writable ? () => c.command('fan-up') : null)
            ]),
            SizedBox(height: Design.dz(10)),
            Row(children: [
              for (int i = 0; i < 7; i++) ...[
                if (i > 0) SizedBox(width: Design.dz(5)),
                Expanded(
                    child: Container(
                        height: Design.dz(3),
                        decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(Design.dz(2)),
                            color: s.accent.withValues(
                                alpha: i < level ? steps[i] : .14)))),
              ],
              SizedBox(width: Design.dz(6)),
              Text(l10n('1-7 档'),
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                      fontSize: Design.dz(11),
                      height: 1.0,
                      letterSpacing: Design.dz(.6),
                      color: s.tintedText))
            ])
          ])));
}

/// 风量卡里的虚线圆环（设计稿 `border:1px dashed` 的等价物）。
class _DashedCircle extends CustomPainter {
  final Color color;
  const _DashedCircle(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero), radius = size.width / 2 - .5;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color;
    const segments = 26;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const sweep = math.pi / segments * .85;
    for (int i = 0; i < segments; i++) {
      final start = i * 2 * math.pi / segments;
      canvas.drawArc(rect, start, sweep, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DashedCircle old) => old.color != color;
}
