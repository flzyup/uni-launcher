import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../model/vehicle_card_data.dart';
import '../model/vehicle_data.dart';
import '../theme/design_tokens.dart';
import 'native_slice_builder.dart';

class ShowroomVehicleInfo extends StatelessWidget {
  final LauncherController controller;
  final VoidCallback onClose;
  final bool showTires;
  const ShowroomVehicleInfo({super.key, required this.controller,
    required this.onClose, required this.showTires});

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
      String sensor(String key) {
        final field = VehicleCardReading.fromNative(live, key);
        return field.available ? '${field.display} ${field.unit}'.trim() : '—';
      }
      double? percentage(String key) {
        final field = VehicleCardReading.fromNative(live, key);
        return field.available ? field.value?.clamp(0, 100).toDouble() : null;
      }
      final driveMode = vehicleStatusLabel(live, 'driveMode');
      final mode = const {'未连接', '待同步', '等待更新'}.contains(driveMode) ? '—' : driveMode;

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
              child: _TyreLabel(key: ValueKey('showroom-overview-tyre-$title'),
                title: title, value: pressure.valid ? pressure.display(decimals: 2) : '—'),
            ),
          );
        }
        return Stack(key: const ValueKey('showroom-vehicle-overview'), children: [
          tyre('左前', 'pressureFrontLeft', .235, .18),
          tyre('右前', 'pressureFrontRight', .50, .18),
          tyre('左后', 'pressureRearLeft', .235, .72),
          tyre('右后', 'pressureRearRight', .50, .72),
          Positioned(
            top: Design.px(24), right: Design.px(28), bottom: Design.px(24),
            width: bounds.maxWidth * .32,
            child: Container(
              padding: EdgeInsets.fromLTRB(Design.px(24), Design.px(18),
                  Design.px(24), Design.px(16)),
              decoration: BoxDecoration(
                color: const Color(0xD91A2023),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white24),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text('车辆信息', style: TextStyle(
                    color: Colors.white, fontSize: Design.px(24), fontWeight: FontWeight.w600))),
                  if (state['demo'] == true)
                    Text('演示数据', style: TextStyle(
                      color: Colors.white70, fontSize: Design.px(15))),
                  IconButton(key: const ValueKey('showroom-overview-close'),
                    tooltip: '关闭车辆信息', onPressed: onClose,
                    icon: const Icon(Icons.close, color: Colors.white)),
                ]),
                Expanded(child: SingleChildScrollView(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const _Heading('行驶', Icons.route_rounded),
                    Row(children: [
                      Expanded(child: _Metric('车速', sensor('speed'), Icons.speed_rounded)),
                      Expanded(child: _Metric('总里程', sensor('odometer'), Icons.route_rounded)),
                    ]),
                    Row(children: [
                      Expanded(child: _Metric('小计里程', reading('tripDistance', decimals: 1), Icons.trip_origin_rounded)),
                      Expanded(child: _Metric('平均能耗', reading('avgConsumption', decimals: 1), Icons.insights_rounded)),
                    ]),
                    _Metric('驾驶模式', mode, Icons.tune_rounded, compact: true),
                    const _Heading('能量', Icons.bolt_rounded),
                    if (powertrain != PowertrainType.ice)
                      _Energy('电量', sensor('batteryPercent'), percentage('batteryPercent'), Icons.battery_charging_full_rounded, const Color(0xFF31D4B2)),
                    if (powertrain != PowertrainType.ev)
                      _Energy('油量', sensor('fuelPercent'), percentage('fuelPercent'), Icons.local_gas_station_rounded, const Color(0xFFFFBB65)),
                    _Metric('剩余续航', sensor('range'), Icons.explore_outlined, compact: true),
                    const _Heading('座椅', Icons.airline_seat_recline_normal_rounded),
                    Row(children: [
                      Expanded(child: _Metric('主驾通风', reading('driverVent', unit: '档'), Icons.air_rounded)),
                      Expanded(child: _Metric('副驾通风', reading('passengerVent', unit: '档'), Icons.air_rounded)),
                    ]),
                    _Metric('主驾加热', reading('driverHeat', unit: '档'), Icons.whatshot_rounded, compact: true),
                  ],
                ))),
              ]),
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
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: Design.px(10), vertical: Design.px(8)),
    decoration: BoxDecoration(color: const Color(0xD91A2023), borderRadius: BorderRadius.circular(4)),
    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: TextStyle(color: Colors.white70, fontSize: Design.px(18))),
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
          child: Text(value, style: TextStyle(color: Colors.white, fontSize: Design.px(42), fontWeight: FontWeight.w600)))),
        if (value != '—') Padding(padding: EdgeInsets.only(left: Design.px(4)),
          child: Text('bar', style: TextStyle(color: Colors.white70, fontSize: Design.px(13)))),
      ]),
    ]),
  );
}

class _Heading extends StatelessWidget {
  final String title;
  final IconData icon;
  const _Heading(this.title, this.icon);
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: Design.px(14), bottom: Design.px(8)),
    child: Row(children: [
      Icon(icon, size: Design.px(18), color: const Color(0xFF31D4B2)),
      SizedBox(width: Design.px(8)),
      Text(title, style: TextStyle(color: Colors.white70, fontSize: Design.px(18), fontWeight: FontWeight.w600)),
      SizedBox(width: Design.px(12)),
      const Expanded(child: Divider(color: Colors.white24)),
    ]),
  );
}

class _Metric extends StatelessWidget {
  final String label, value;
  final IconData icon;
  final bool compact;
  const _Metric(this.label, this.value, this.icon, {this.compact = false});
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(right: Design.px(8), bottom: Design.px(10)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Icon(icon, color: Colors.white70, size: Design.px(26)),
      SizedBox(width: Design.px(10)),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, maxLines: 1, style: TextStyle(color: Colors.white70, fontSize: Design.px(18))),
        SizedBox(height: Design.px(3)),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
          child: Text(value, key: ValueKey('showroom-overview-$label'),
            style: TextStyle(color: Colors.white, fontSize: Design.px(compact ? 25 : 29), fontWeight: FontWeight.w600))),
      ])),
    ]),
  );
}

class _Energy extends StatelessWidget {
  final String label, value;
  final double? percent;
  final IconData icon;
  final Color color;
  const _Energy(this.label, this.value, this.percent, this.icon, this.color);
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: Design.px(12)),
    child: Row(children: [
      Icon(icon, color: color, size: Design.px(24)),
      SizedBox(width: Design.px(10)),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label, style: TextStyle(color: Colors.white70, fontSize: Design.px(18)))),
          Text(value, key: ValueKey('showroom-overview-$label'), style: TextStyle(
            color: Colors.white, fontSize: Design.px(28), fontWeight: FontWeight.w600)),
        ]),
        SizedBox(height: Design.px(6)),
        ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(
          minHeight: Design.px(4), value: percent == null ? 0 : percent! / 100,
          backgroundColor: Colors.white12, valueColor: AlwaysStoppedAnimation(color))),
      ])),
    ]),
  );
}
