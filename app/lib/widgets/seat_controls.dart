import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../model/seat_control.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'liquid_material.dart';
import 'liquid_press.dart';
import 'oem_climate_icon.dart';
import 'spec_panel.dart';

enum _SeatRole { vent, heat, off }

/// 通风 / 加热在浅色与深色模式下的语义色板，所有文字与底色组合均经 WCAG >= 4.5:1 校准。
class _SeatPalette {
  final Color ink;
  final Color fill;
  final Color deep;
  final Color onFill;
  const _SeatPalette(
      {required this.ink,
      required this.fill,
      required this.deep,
      required this.onFill});

  static _SeatPalette of(SurfaceStyle s, _SeatRole role) {
    if (role == _SeatRole.vent) {
      return s.dark
          ? const _SeatPalette(
              ink: Color(0xFF7AD2FF),
              fill: Color(0xFF64C8FF),
              deep: Color(0xFF3D9BE0),
              onFill: Color(0xFF04121E))
          : const _SeatPalette(
              ink: Color(0xFF085E9E),
              fill: Color(0xFF0E6DB4),
              deep: Color(0xFF0A558F),
              onFill: Colors.white);
    }
    return s.dark
        ? const _SeatPalette(
            ink: Color(0xFFFFC278),
            fill: Color(0xFFFFB25C),
            deep: Color(0xFFE8933A),
            onFill: Color(0xFF1F1104))
        : const _SeatPalette(
            ink: Color(0xFFA64B00),
            fill: Color(0xFFB85200),
            deep: Color(0xFF964100),
            onFill: Colors.white);
  }
}

/// 设计稿 `.sg`：44 高档位键；主驾七档（通风 3/2/1、关、加热 1/2/3），副驾四档（关、加热 1/2/3）。
/// 三套主题（暗夜 / 液态玻璃 / 经典）各自沿用对应皮肤的按钮材质，通风冷蓝与加热暖橙在明暗两态均保持清晰可读。
class SeatControls extends StatelessWidget {
  final LauncherController controller;
  final Map<String, dynamic> native;
  const SeatControls(
      {super.key, required this.controller, required this.native});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final vent = _SeatPalette.of(s, _SeatRole.vent);
    final heat = _SeatPalette.of(s, _SeatRole.heat);
    final driverHeat = SeatControlState.fromNative(native, 'driverHeat');
    final driverVent = SeatControlState.fromNative(native, 'driverVent');
    final passengerHeat = SeatControlState.fromNative(native, 'passengerHeat');
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
          flex: 122,
          child: _SeatCard(
              key: const ValueKey('seat-driver-card'),
              title: '主驾',
              leadingChip: true,
              unknown: [
                if (driverVent.level == null) 'driverVent',
                if (driverHeat.level == null) 'driverHeat'
              ],
              chips: [
                _SeatChip(
                    key: const ValueKey('seat-chip-driverVent'),
                    active: (driverVent.level ?? 0) > 0,
                    icon: OemSeatIcon(
                        ventilation: true,
                        level: driverVent.level,
                        color: vent.ink,
                        size: Design.dz(22)),
                    role: _SeatRole.vent,
                    label: driverVent.level == null
                        ? '通风 · —'
                        : (driverVent.level == 0
                            ? '通风 · 关'
                            : '通风 · ${driverVent.level}')),
                _SeatChip(
                    key: const ValueKey('seat-chip-driverHeat'),
                    active: (driverHeat.level ?? 0) > 0,
                    icon: OemSeatIcon(
                        level: driverHeat.level,
                        color: heat.ink,
                        size: Design.dz(22)),
                    role: _SeatRole.heat,
                    label: driverHeat.level == null
                        ? '加热 · —'
                        : (driverHeat.level == 0
                            ? '加热 · 关'
                            : '加热 · ${driverHeat.level}')),
              ],
              writable: driverHeat.writable || driverVent.writable,
              steps: [
                for (final level in [3, 2, 1])
                  _SeatStep(
                      key: ValueKey('seat-driverVent-$level'),
                      enabled: driverVent.writable,
                      label: '$level',
                      selected: driverVent.level == level,
                      role: _SeatRole.vent,
                      onTap: () => controller.command('seat-vent',
                          zone: 'left', value: '$level')),
                _SeatStep(
                    key: const ValueKey('seat-driver-off'),
                    enabled: (driverHeat.level != null &&
                            driverHeat.level! > 0 &&
                            driverHeat.writable) ||
                        (driverVent.level != null &&
                            driverVent.level! > 0 &&
                            driverVent.writable),
                    label: '关',
                    selected: driverHeat.level == 0 && driverVent.level == 0,
                    role: _SeatRole.off,
                    onTap: () {
                      if ((driverHeat.level ?? 0) > 0) {
                        controller.command('seat-heat',
                            zone: 'left', value: '0');
                      } else if ((driverVent.level ?? 0) > 0) {
                        controller.command('seat-vent',
                            zone: 'left', value: '0');
                      }
                    }),
                for (final level in [1, 2, 3])
                  _SeatStep(
                      key: ValueKey('seat-driverHeat-$level'),
                      enabled: driverHeat.writable,
                      label: '$level',
                      selected: driverHeat.level == level,
                      role: _SeatRole.heat,
                      onTap: () => controller.command('seat-heat',
                          zone: 'left', value: '$level')),
              ],
              footer: const [
                _SeatFooter(
                    key: ValueKey('seat-footer-driverVent'),
                    label: '‹ 通风',
                    flex: 3,
                    role: _SeatRole.vent),
                Spacer(flex: 1),
                _SeatFooter(
                    key: ValueKey('seat-footer-driverHeat'),
                    label: '加热 ›',
                    flex: 3,
                    role: _SeatRole.heat),
              ])),
      SizedBox(width: Design.dz(14)),
      Expanded(
          flex: 100,
          child: _SeatCard(
              key: const ValueKey('seat-passenger-card'),
              title: '副驾',
              unknown: [if (passengerHeat.level == null) 'passengerHeat'],
              chips: [
                _SeatChip(
                    key: const ValueKey('seat-chip-passengerHeat'),
                    active: (passengerHeat.level ?? 0) > 0,
                    icon: OemSeatIcon(
                        passenger: true,
                        level: passengerHeat.level,
                        color: heat.ink,
                        size: Design.dz(22)),
                    role: _SeatRole.heat,
                    label: passengerHeat.level == null
                        ? '加热 · —'
                        : (passengerHeat.level == 0
                            ? '加热 · 关'
                            : '加热 · ${passengerHeat.level}')),
              ],
              writable: passengerHeat.writable,
              steps: [
                _SeatStep(
                    key: const ValueKey('seat-passengerHeat-0'),
                    label: '关',
                    selected: passengerHeat.level == 0,
                    role: _SeatRole.off,
                    onTap: () => controller.command('seat-heat',
                        zone: 'right', value: '0')),
                for (final level in [1, 2, 3])
                  _SeatStep(
                      key: ValueKey('seat-passengerHeat-$level'),
                      label: '$level',
                      selected: passengerHeat.level == level,
                      role: _SeatRole.heat,
                      onTap: () => controller.command('seat-heat',
                          zone: 'right', value: '$level')),
              ],
              footer: const [
                Spacer(flex: 1),
                _SeatFooter(
                    key: ValueKey('seat-footer-passengerHeat'),
                    label: '加热 ›',
                    flex: 3,
                    role: _SeatRole.heat),
              ]))
    ]);
  }
}

/// 标题行状态胶囊（「通风 · 关」「加热 · 1」），按当前皮肤与明暗保证对比度。
class _SeatChip extends StatelessWidget {
  final Widget icon;
  final String label;
  final _SeatRole role;
  final bool active;
  const _SeatChip(
      {super.key,
      required this.icon,
      required this.label,
      required this.role,
      required this.active});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final p = _SeatPalette.of(s, role);
    final radius = BorderRadius.circular(
        (s.controlRadius * .56).clamp(0.0, Design.dz(10)));
    final inner = Padding(
        padding: EdgeInsets.fromLTRB(
            Design.dz(7), Design.dz(3.5), Design.dz(10), Design.dz(3.5)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          icon,
          SizedBox(width: Design.dz(5)),
          Text(label,
              style: TextStyle(
                  fontSize: Design.dz(12.5),
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: p.ink))
        ]));
    if (s.liquidGlass) {
      return LiquidMaterial(
          radius: radius,
          shadow: false,
          child: DecoratedBox(
              decoration: BoxDecoration(
                  color: p.fill.withValues(
                      alpha: active
                          ? (s.dark ? .20 : .14)
                          : (s.dark ? .10 : .08)),
                  borderRadius: radius),
              child: inner));
    }
    return DecoratedBox(
        decoration: BoxDecoration(
            color: p.fill.withValues(
                alpha: active ? (s.dark ? .16 : .12) : (s.dark ? .08 : .07)),
            border: Border.all(
                color: p.ink.withValues(
                    alpha: active ? (s.dark ? .42 : .36) : (s.dark ? .26 : .22))),
            borderRadius: radius),
        child: inner);
  }
}

class _SeatCard extends StatelessWidget {
  final String title;
  final List<_SeatChip> chips;
  final List<String> unknown;
  final bool writable;

  /// 稿子里主驾的「通风」标签紧跟车名，其余（主驾的加热、副驾的加热）都靠右。
  final bool leadingChip;
  final List<_SeatStep> steps;
  final List<Widget> footer;
  const _SeatCard(
      {super.key,
      required this.title,
      required this.writable,
      required this.steps,
      required this.footer,
      this.chips = const [],
      this.unknown = const [],
      this.leadingChip = false});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context), ink = s.text;
    return SpecPanel(
        padding: EdgeInsets.fromLTRB(
            Design.dz(16), Design.dz(14), Design.dz(16), Design.dz(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(title,
                style: TextStyle(
                    fontSize: Design.dz(14.5),
                    fontWeight: FontWeight.w500,
                    color: ink.withValues(alpha: .88))),
            // 读不到车辆状态时在名字后面点一个破折号，与稿子的空值一致。
            for (final key in unknown)
              Padding(
                  padding: EdgeInsets.only(left: Design.dz(6)),
                  child: Text('—',
                      key: ValueKey('seat-unknown-$key'),
                      style: TextStyle(
                          fontSize: Design.dz(13), color: s.muted))),
            // 稿子里第一枚标签紧跟车名（左），其余靠右（主驾的「加热」）。
            if (leadingChip && chips.isNotEmpty) ...[
              SizedBox(width: Design.dz(12)),
              chips.first
            ],
            const Spacer(),
            for (final (i, chip) in (leadingChip ? chips.skip(1) : chips)
                .indexed) ...[if (i > 0) SizedBox(width: Design.dz(8)), chip]
          ]),
          SizedBox(height: Design.dz(12)),
          Row(children: [
            for (final (index, step) in steps.indexed)
              Expanded(
                  child: Padding(
                      padding:
                          EdgeInsets.only(left: index == 0 ? 0 : Design.dz(8)),
                      child: SizedBox(
                          height: Design.dz(44), child: _step(step, s, ink))))
          ]),
          SizedBox(height: Design.dz(7)),
          Row(children: footer)
        ]));
  }

  /// 档位按钮：三套主题统一材质，同时保留通风冷蓝、加热暖橙、关闭中性的清晰语义。
  /// 按钮本体保留 [OutlinedButton] + `step.key`，便于读屏与契约测试直接读取 `onPressed`。
  Widget _step(_SeatStep step, SurfaceStyle s, Color ink) {
    final on = step.selected;
    final enabled = writable && step.enabled;
    final radius = BorderRadius.circular(s.controlRadius);
    final isOff = step.role == _SeatRole.off;
    final palette = isOff ? null : _SeatPalette.of(s, step.role);

    final Color foreground;
    if (!enabled) {
      foreground = s.disabled;
    } else if (s.liquidGlass) {
      foreground = isOff
          ? (on ? s.selectedText : s.text)
          : palette!.ink;
    } else if (on) {
      foreground = isOff ? s.accentText : palette!.onFill;
    } else {
      foreground = isOff ? s.text : palette!.ink;
    }

    final button = OutlinedButton(
        key: step.key,
        onPressed: enabled ? step.onTap : null,
        style: OutlinedButton.styleFrom(
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            side: BorderSide.none,
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(borderRadius: radius),
            foregroundColor: foreground,
            disabledForegroundColor: foreground),
        child: Text(step.label,
            style: TextStyle(
                fontSize: Design.dz(15),
                fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                color: foreground)));

    if (s.liquidGlass) {
      final fillColor = on
          ? (isOff
              ? s.accent.withValues(alpha: s.selectionTintOpacity)
              : palette!.fill.withValues(alpha: s.dark ? .24 : .16))
          : Colors.transparent;
      return LiquidPress(
          enabled: enabled,
          child: LiquidMaterial(
              radius: radius,
              shadow: false,
              child: DecoratedBox(
                  decoration:
                      BoxDecoration(color: fillColor, borderRadius: radius),
                  child: button)));
    }

    if (s.nocturne) {
      final Gradient? gradient = !on || !enabled
          ? null
          : isOff
              ? s.accentFill
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  transform: const GradientRotation(-10 * math.pi / 180),
                  colors: [palette!.fill, palette.deep]);
      final glowColor = isOff ? s.accent : palette!.fill;
      return DecoratedBox(
          decoration: BoxDecoration(
              borderRadius: radius,
              color: gradient != null
                  ? null
                  : (!enabled
                      ? s.soft
                      : isOff
                          ? ink.withValues(alpha: .06)
                          : palette!.fill
                              .withValues(alpha: s.dark ? .08 : .07)),
              gradient: gradient,
              boxShadow: gradient == null
                  ? null
                  : [
                      BoxShadow(
                          color: glowColor.withValues(alpha: .26),
                          offset: Offset(0, Design.dz(4)),
                          blurRadius: Design.dz(12),
                          spreadRadius: -Design.dz(6))
                    ],
              border: gradient != null
                  ? null
                  : Border.all(
                      color: isOff
                          ? ink.withValues(alpha: .17)
                          : palette!.ink
                              .withValues(alpha: s.dark ? .32 : .28))),
          child: button);
    }

    // 经典主题：选中态纯色实底、无渐变无投影，未选中走 s.soft + s.edge 描边。
    final classicBg = !enabled
        ? s.soft
        : on
            ? (isOff ? s.accent : palette!.fill)
            : s.soft;
    final classicBorder = on && enabled
        ? null
        : Border.all(
            color: isOff ? s.edge : palette!.ink.withValues(alpha: .26));
    return DecoratedBox(
        decoration: BoxDecoration(
            borderRadius: radius, color: classicBg, border: classicBorder),
        child: button);
  }
}

class _SeatFooter extends StatelessWidget {
  final String label;
  final int flex;
  final _SeatRole role;
  const _SeatFooter(
      {super.key,
      required this.label,
      required this.flex,
      required this.role});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final p = _SeatPalette.of(s, role);
    return Expanded(
        flex: flex,
        child: Text(label,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: Design.dz(12),
                fontWeight: FontWeight.w500,
                letterSpacing: Design.dz(.8),
                color: p.ink)));
  }
}

class _SeatStep {
  final Key? key;
  final String label;
  final bool selected;
  final bool enabled;
  final _SeatRole role;
  final VoidCallback onTap;
  const _SeatStep(
      {this.key,
      required this.label,
      required this.selected,
      required this.onTap,
      this.enabled = true,
      required this.role});
}
