import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../model/vehicle_card_data.dart';
import '../model/vehicle_data.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'glass_surface.dart';
import 'native_slice_builder.dart';
import 'scroll_edge_fade.dart';
import 'setting_block.dart';
import '../l10n/uni_l10n.dart';

class ShowroomVehicleInfo extends StatelessWidget {
  final LauncherController controller;
  final VoidCallback onClose;
  final bool showTires;
  const ShowroomVehicleInfo(
      {super.key,
      required this.controller,
      required this.onClose,
      required this.showTires});

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
        valueListenable: controller.native,
        select: (state) => [state['demo'], state['vehicle']],
        builder: (context, state) {
          final live = state;
          final powertrain = detectPowertrain(live);
          String reading(String key, {int decimals = 0, String? unit}) {
            final field = VehicleField.fromNative(live, key);
            if (!field.valid) return '—';
            final suffix = unit ?? field.unit;
            return '${field.display(decimals: decimals)}${suffix.isEmpty ? '' : ' $suffix'}';
          }

          ({String value, String unit}) splitSensor(String key) {
            final field = VehicleCardReading.fromNative(live, key);
            if (!field.available) return (value: '—', unit: '');
            return (value: field.display, unit: field.unit);
          }

          String sensor(String key) {
            final field = VehicleCardReading.fromNative(live, key);
            return field.available
                ? '${field.display} ${field.unit}'.trim()
                : '—';
          }

          double? percentage(String key) {
            final field = VehicleCardReading.fromNative(live, key);
            return field.available
                ? field.value?.clamp(0, 100).toDouble()
                : null;
          }

          final driveMode = vehicleStatusLabel(live, 'driveMode');
          final mode =
              {l10n('未连接'), l10n('待同步'), l10n('等待更新')}.contains(driveMode)
                  ? '—'
                  : driveMode;
          final rangeSplit = splitSensor('range');
          final odoSplit = splitSensor('odometer');
          final evRange = VehicleCardReading.fromNative(live, 'electricRange');
          final totalRange = VehicleCardReading.fromNative(live, 'range');
          final evSub = evRange.available
              ? '${evRange.display} ${evRange.unit}'.trim()
              : null;
          final fuelSub = (powertrain == PowertrainType.phev &&
                  totalRange.available &&
                  evRange.available &&
                  (totalRange.value ?? 0) >= (evRange.value ?? 0))
              ? '${((totalRange.value! - evRange.value!).round())} ${totalRange.unit}'
                  .trim()
              : null;

          final s = SurfaceStyle.of(context);
          final mintColor =
              s.dark ? const Color(0xFF3BE2C0) : const Color(0xFF0D9488);
          final amberColor =
              s.dark ? const Color(0xFFFFB057) : const Color(0xFFD97706);

          return LayoutBuilder(builder: (context, bounds) {
            Widget tyre(String title, String field, double x, double y) {
              final pressure = VehicleField.fromNative(live, field);
              return Positioned(
                left: bounds.maxWidth * x,
                top: bounds.maxHeight * y,
                width: bounds.maxWidth * .085,
                child: AnimatedOpacity(
                  opacity: showTires ? 1 : 0,
                  duration: const Duration(milliseconds: 300),
                  child: _TyreLabel(
                      key: ValueKey('showroom-overview-tyre-$title'),
                      title: l10n(title),
                      value:
                          pressure.valid ? pressure.display(decimals: 2) : '—'),
                ),
              );
            }

            return Stack(
                key: const ValueKey('showroom-vehicle-overview'),
                children: [
                  tyre(l10n('左前'), 'pressureFrontLeft', .235, .18),
                  tyre(l10n('右前'), 'pressureFrontRight', .50, .18),
                  tyre(l10n('左后'), 'pressureRearLeft', .235, .72),
                  tyre(l10n('右后'), 'pressureRearRight', .50, .72),
                  Positioned(
                    top: Design.px(24),
                    right: Design.px(28),
                    bottom: Design.px(24),
                    width: bounds.maxWidth * .32,
                    child: Align(
                      alignment: Alignment.center,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight:
                              math.max(0, bounds.maxHeight - Design.px(48)),
                        ),
                        child: GlassSurface(
                          sheet: true,
                          radius: s.radius,
                          padding: EdgeInsets.fromLTRB(Design.px(22),
                              Design.px(18), Design.px(20), Design.px(20)),
                          child: ScrollEdgeFade(
                            child: SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(children: [
                                    Text(l10n('车辆信息'),
                                        style: TextStyle(
                                            color: s.text,
                                            fontSize: Design.px(22),
                                            fontWeight: FontWeight.w600)),
                                    SizedBox(width: Design.px(10)),
                                    Container(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: Design.px(10),
                                        vertical: Design.px(3),
                                      ),
                                      decoration: BoxDecoration(
                                        color: s.accent.withValues(
                                            alpha: s.dark ? 0.16 : 0.12),
                                        borderRadius: BorderRadius.circular(
                                            Design.px(999)),
                                        border: Border.all(
                                          color: s.accent.withValues(
                                              alpha: s.dark ? 0.36 : 0.30),
                                        ),
                                      ),
                                      child: Text(
                                        l10n(mode),
                                        key: const ValueKey(
                                            'showroom-overview-驾驶模式'),
                                        style: TextStyle(
                                          color: s.tintedText,
                                          fontSize: Design.px(13),
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const Spacer(),
                                    if (state['demo'] == true) ...[
                                      Text(l10n('演示数据'),
                                          style: TextStyle(
                                              color: s.muted,
                                              fontSize: Design.px(13))),
                                      SizedBox(width: Design.px(10)),
                                    ],
                                    IconAction(
                                      key: const ValueKey(
                                          'showroom-overview-close'),
                                      icon: Icons.close,
                                      label: l10n('关闭车辆信息'),
                                      soft: true,
                                      size: Design.px(36),
                                      iconSize: Design.px(19),
                                      onTap: onClose,
                                    ),
                                  ]),
                                  SizedBox(height: Design.px(18)),
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: _PrimaryMetric(
                                          label: l10n('综合续航'),
                                          value: rangeSplit.value,
                                          unit: rangeSplit.unit,
                                          valueKey: const ValueKey(
                                              'showroom-overview-剩余续航'),
                                        ),
                                      ),
                                      SizedBox(width: Design.px(16)),
                                      Expanded(
                                        child: _PrimaryMetric(
                                          label: l10n('总里程'),
                                          value: odoSplit.value,
                                          unit: odoSplit.unit,
                                          valueKey: const ValueKey(
                                              'showroom-overview-总里程'),
                                        ),
                                      ),
                                    ],
                                  ),
                                  SizedBox(height: Design.px(16)),
                                  Row(children: [
                                    if (powertrain != PowertrainType.ice)
                                      Expanded(
                                        child: _EnergyCapsule(
                                          label: l10n(evSub == null
                                              ? l10n('纯电')
                                              : l10n('纯电 · $evSub')),
                                          value: sensor('batteryPercent'),
                                          valueKey: const ValueKey(
                                              'showroom-overview-电量'),
                                          percent: percentage('batteryPercent'),
                                          color: mintColor,
                                        ),
                                      ),
                                    if (powertrain == PowertrainType.phev)
                                      SizedBox(width: Design.px(12)),
                                    if (powertrain != PowertrainType.ev)
                                      Expanded(
                                        child: _EnergyCapsule(
                                          label: l10n(fuelSub == null
                                              ? l10n('燃油')
                                              : l10n('燃油 · $fuelSub')),
                                          value: sensor('fuelPercent'),
                                          valueKey: const ValueKey(
                                              'showroom-overview-油量'),
                                          percent: percentage('fuelPercent'),
                                          color: amberColor,
                                        ),
                                      ),
                                  ]),
                                  SettingsDivider(
                                      margin: EdgeInsets.symmetric(
                                          vertical: Design.px(18))),
                                  Row(children: [
                                    Expanded(
                                        child: _SpecCell(
                                            l10n('车速'), sensor('speed'))),
                                    SizedBox(width: Design.px(10)),
                                    Expanded(
                                        child: _SpecCell(
                                            l10n('小计里程'),
                                            reading('tripDistance',
                                                decimals: 1))),
                                    SizedBox(width: Design.px(10)),
                                    Expanded(
                                        child: _SpecCell(
                                            l10n('平均能耗'),
                                            reading('avgConsumption',
                                                decimals: 1))),
                                  ]),
                                  SettingsDivider(
                                      margin: EdgeInsets.symmetric(
                                          vertical: Design.px(18))),
                                  Row(children: [
                                    Expanded(
                                        child: _SpecCell(
                                            l10n('主驾通风'),
                                            reading('driverVent',
                                                unit: l10n('档')))),
                                    SizedBox(width: Design.px(10)),
                                    Expanded(
                                        child: _SpecCell(
                                            l10n('主驾加热'),
                                            reading('driverHeat',
                                                unit: l10n('档')))),
                                    SizedBox(width: Design.px(10)),
                                    Expanded(
                                        child: _SpecCell(
                                            l10n('副驾通风'),
                                            reading('passengerVent',
                                                unit: l10n('档')))),
                                  ]),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ]);
          });
        },
      );
}

class _TyreLabel extends StatelessWidget {
  final String title, value;
  const _TyreLabel({super.key, required this.title, required this.value});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return GlassSurface(
      radius: s.controlRadius,
      padding: EdgeInsets.symmetric(
          horizontal: Design.px(10), vertical: Design.px(8)),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n(title),
                style: TextStyle(color: s.muted, fontSize: Design.px(16))),
            Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                      child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(l10n(value),
                              style: TextStyle(
                                color: s.text,
                                fontSize: Design.px(36),
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              )))),
                  if (value != '—')
                    Padding(
                        padding: EdgeInsets.only(left: Design.px(4)),
                        child: Text('bar',
                            style: TextStyle(
                                color: s.muted, fontSize: Design.px(13)))),
                ]),
          ]),
    );
  }
}

class _PrimaryMetric extends StatelessWidget {
  final String label, value, unit;
  final Key valueKey;
  const _PrimaryMetric({
    required this.label,
    required this.value,
    required this.unit,
    required this.valueKey,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final displayText = unit.isEmpty ? value : '$value $unit';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n(label),
            maxLines: 1,
            style: TextStyle(
              color: s.muted,
              fontSize: Design.px(14),
              fontWeight: FontWeight.w500,
            )),
        SizedBox(height: Design.px(4)),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                l10n(displayText),
                key: valueKey,
                style: TextStyle(
                  color: s.text,
                  fontSize: Design.px(32),
                  height: 1.05,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EnergyCapsule extends StatelessWidget {
  final String label, value;
  final Key valueKey;
  final double? percent;
  final Color color;
  const _EnergyCapsule({
    required this.label,
    required this.value,
    required this.valueKey,
    required this.percent,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final bg = s.nocturne
        ? s.text.withValues(alpha: 0.05)
        : (s.dark
            ? s.text.withValues(alpha: 0.06)
            : s.text.withValues(alpha: 0.04));
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: Design.px(12),
        vertical: Design.px(10),
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Design.px(12)),
        border: Border.all(
          color: s.nocturne
              ? s.text.withValues(alpha: 0.07)
              : s.edge.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: s.muted,
                    fontSize: Design.px(13),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              SizedBox(width: Design.px(6)),
              Text(
                l10n(value),
                key: valueKey,
                style: TextStyle(
                  color: color,
                  fontSize: Design.px(15),
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          SizedBox(height: Design.px(8)),
          ClipRRect(
            borderRadius: BorderRadius.circular(Design.px(3)),
            child: LinearProgressIndicator(
              minHeight: Design.px(6),
              value: percent == null ? 0 : percent! / 100,
              backgroundColor: s.text.withValues(alpha: 0.12),
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpecCell extends StatelessWidget {
  final String label, value;
  const _SpecCell(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final isEmpty = value == '—';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n(label),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: s.muted,
            fontSize: Design.px(14),
            fontWeight: FontWeight.w500,
          ),
        ),
        SizedBox(height: Design.px(4)),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            l10n(value),
            key: ValueKey('showroom-overview-$label'),
            style: TextStyle(
              color: isEmpty ? s.muted.withValues(alpha: 0.65) : s.text,
              fontSize: Design.px(21),
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
