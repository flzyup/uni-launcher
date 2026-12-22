import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../model/vehicle_card_data.dart';
import '../model/vehicle_data.dart';
import '../platform/uni_log.dart';
import '../theme/design_tokens.dart';
import 'scroll_edge_fade.dart';
import 'tap_feedback.dart';
import '../l10n/uni_l10n.dart';

/// Read-only vehicle data over the cabin image. The background moves less than
/// the foreground so that the cabin remains recognizable while scrolling.
class VehicleReadout extends StatefulWidget {
  final LauncherController controller;
  final Map<String, dynamic> native;
  const VehicleReadout(
      {super.key, required this.controller, required this.native});

  @override
  State<VehicleReadout> createState() => _VehicleReadoutState();
}

class _VehicleReadoutState extends State<VehicleReadout> {
  final ScrollController _scroll = ScrollController();
  bool _loggedScroll = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final size = context.size;
      UniLog.event(UniLogTags.vehicle, '车辆信息页打开', fields: {
        'width': size?.width.round(),
        'height': size?.height.round(),
      });
      _logSnapshot(l10n('打开'));
    });
  }

  void _onScroll() {
    if (_loggedScroll || !_scroll.hasClients || _scroll.offset < 30) return;
    _loggedScroll = true;
    UniLog.event(UniLogTags.vehicle, '车辆信息页滚动', fields: {
      'offset': _scroll.offset.round(),
      'maxOffset': _scroll.position.maxScrollExtent.round(),
    });
    _logSnapshot(l10n('滚动'));
  }

  void _logSnapshot(String stage) {
    final native = widget.native;
    final vehicle =
        native['vehicle'] is Map ? native['vehicle'] as Map : const {};
    final fields =
        vehicle['fields'] is Map ? vehicle['fields'] as Map : const {};
    final demo = native['demo'] == true;
    UniLog.i(UniLogTags.vehicle, '车辆信息页数据快照', fields: {
      'stage': stage,
      'demo': demo,
      'connected': vehicle['connected'] == true,
      'powertrain': vehicle['powertrainType'] ?? 'unknown',
      'displayPowertrain': detectPowertrain(demo ? {} : native).name,
      'reason': vehicle['reason'],
    });
    for (final key in const [
      'pressureFrontLeft',
      'pressureFrontRight',
      'pressureRearLeft',
      'pressureRearRight',
      'batteryPercent',
      'fuelPercent',
      'range',
      'speed',
      'odometer',
      'tripDistance',
      'avgConsumption',
      'driveMode',
      'driverVent',
      'passengerVent',
      'driverHeat',
    ]) {
      final raw = fields[key];
      final field = raw is Map ? raw : const {};
      final stamp = field['updatedAtMs'];
      UniLog.i(UniLogTags.vehicle, '车辆信息页字段', fields: {
        'stage': stage,
        'field': key,
        'present': raw is Map,
        'valid': field['valid'],
        'value': field['value'],
        'unit': field['unit'],
        'unitVerified': field['unitVerified'],
        'stale': field['stale'],
        'ageMs': stamp is num && stamp.isFinite
            ? DateTime.now().millisecondsSinceEpoch - stamp.toInt()
            : null,
        'reason': field['reason'],
      });
    }
  }

  @override
  void dispose() {
    _logSnapshot(l10n('关闭'));
    UniLog.event(UniLogTags.vehicle, '车辆信息页关闭', fields: {
      'scrolled': _loggedScroll,
    });
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final native = widget.native;
    // Demo telemetry shares the live schema but is not vehicle data.
    final live = native['demo'] == true ? <String, dynamic>{} : native;
    final vehicle = live['vehicle'] is Map ? live['vehicle'] as Map : const {};
    final connected = vehicle['connected'] == true;
    final powertrain = detectPowertrain(live);
    final driveMode = vehicleStatusLabel(live, 'driveMode');

    String reading(String key, {int decimals = 0, String? unit}) {
      final field = VehicleField.fromNative(live, key);
      if (!field.valid) return '—';
      final value = field.display(decimals: decimals);
      final suffix = unit ?? field.unit;
      return suffix.isEmpty ? value : '$value $suffix';
    }

    String sensor(String key) {
      final field = VehicleCardReading.fromNative(live, key);
      return field.available ? '${field.display} ${field.unit}' : '—';
    }

    final pressureFields = [
      'pressureFrontLeft',
      'pressureFrontRight',
      'pressureRearLeft',
      'pressureRearRight',
    ].map((key) => VehicleField.fromNative(live, key)).toList();
    final pressures = pressureFields
        .where((field) => field.valid && field.value is num)
        .map((field) => (field.value as num).toDouble())
        .toList();
    // A partial set cannot establish the extrema for all four wheels.
    String extreme(bool highest) => pressures.length != 4
        ? '—'
        : '${pressures.reduce((a, b) => highest ? (a > b ? a : b) : (a < b ? a : b)).toStringAsFixed(2)} bar';

    return LayoutBuilder(builder: (context, bounds) {
      final h = bounds.maxHeight;
      final horizontal = Design.dz(42);
      return ClipRect(
        child: Stack(fit: StackFit.expand, children: [
          AnimatedBuilder(
            animation: _scroll,
            builder: (context, _) {
              final offset = _scroll.hasClients ? _scroll.offset : 0.0;
              return Transform.translate(
                offset: Offset(0, -(offset * .08).clamp(0.0, Design.dz(28))),
                child: OverflowBox(
                  maxHeight: h + Design.dz(35),
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    height: h + Design.dz(35),
                    width: bounds.maxWidth,
                    child: Image.asset(
                        'assets/art/vehicle-interior-background.webp',
                        key: const ValueKey('vehicle-interior-background'),
                        fit: BoxFit.cover),
                  ),
                ),
              );
            },
          ),
          const ColoredBox(color: Color(0x33000000)),
          ScrollEdgeFade(
            child: SingleChildScrollView(
              key: const ValueKey('vehicle-readout-scroll'),
              controller: _scroll,
              child: Column(children: [
                SizedBox(
                  height: h,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                        horizontal, Design.dz(76), horizontal, Design.dz(20)),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: _GlassBand(
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                  flex: 6,
                                  child: _Section(
                                      title: l10n('车辆信息'),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                              child: Column(children: [
                                            _DataRow(
                                                l10n('左前胎压'),
                                                reading('pressureFrontLeft',
                                                    decimals: 2, unit: 'bar')),
                                            _DataRow(
                                                l10n('左后胎压'),
                                                reading('pressureRearLeft',
                                                    decimals: 2, unit: 'bar')),
                                            _DataRow(
                                                l10n('最高胎压'), extreme(true)),
                                          ])),
                                          SizedBox(width: Design.dz(24)),
                                          Expanded(
                                              child: Column(children: [
                                            _DataRow(
                                                l10n('右前胎压'),
                                                reading('pressureFrontRight',
                                                    decimals: 2, unit: 'bar')),
                                            _DataRow(
                                                l10n('右后胎压'),
                                                reading('pressureRearRight',
                                                    decimals: 2, unit: 'bar')),
                                            _DataRow(
                                                l10n('最低胎压'), extreme(false)),
                                          ])),
                                          SizedBox(width: Design.dz(24)),
                                          Expanded(
                                              child: Column(children: [
                                            if (powertrain !=
                                                PowertrainType.ice)
                                              _DataRow(l10n('电量'),
                                                  sensor('batteryPercent')),
                                            if (powertrain != PowertrainType.ev)
                                              _DataRow(l10n('油量'),
                                                  sensor('fuelPercent')),
                                            _DataRow(
                                                l10n('剩余续航'), sensor('range')),
                                          ])),
                                        ],
                                      ))),
                              SizedBox(width: Design.dz(32)),
                              Expanded(
                                  flex: 4,
                                  child: _Section(
                                      title: l10n('行驶信息'),
                                      child: Column(children: [
                                        _DataRow(l10n('车速'), sensor('speed')),
                                        _DataRow(
                                            l10n('总里程'), sensor('odometer')),
                                        _DataRow(
                                            l10n('小计里程'),
                                            reading('tripDistance',
                                                decimals: 1)),
                                        _DataRow(
                                            l10n('平均能耗'),
                                            reading('avgConsumption',
                                                decimals: 1)),
                                        _DataRow(
                                            l10n('驾驶模式'),
                                            {
                                              l10n('未连接'),
                                              l10n('待同步'),
                                              l10n('等待更新')
                                            }.contains(driveMode)
                                                ? '—'
                                                : driveMode),
                                      ]))),
                            ]),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                      horizontal, Design.dz(76), horizontal, Design.dz(40)),
                  child: _GlassBand(
                      child: _Section(
                          title: l10n('座椅信息'),
                          child: Row(children: [
                            Expanded(
                                child: _DataRow(l10n('主驾通风强度'),
                                    reading('driverVent', unit: l10n('档')))),
                            SizedBox(width: Design.dz(32)),
                            Expanded(
                                child: _DataRow(l10n('副驾通风强度'),
                                    reading('passengerVent', unit: l10n('档')))),
                            SizedBox(width: Design.dz(32)),
                            Expanded(
                                child: _DataRow(l10n('主驾加热强度'),
                                    reading('driverHeat', unit: l10n('档')))),
                          ]))),
                ),
                SizedBox(height: h * .30),
              ]),
            ),
          ),
          Positioned(
            top: Design.dz(18),
            left: horizontal,
            right: horizontal,
            child: Row(children: [
              const Spacer(),
              Text(connected ? l10n('同步中') : l10n('未连接'),
                  style: TextStyle(
                      color: Colors.white70, fontSize: Design.dz(13))),
              SizedBox(width: Design.dz(14)),
              Tooltip(
                message: l10n('关闭车辆信息'),
                child: IconButton(
                  onPressed: () {
                    tapFeedback();
                    Navigator.pop(context);
                  },
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ),
            ]),
          ),
        ]),
      );
    });
  }
}

class _GlassBand extends StatelessWidget {
  final Widget child;
  const _GlassBand({required this.child});

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(
            horizontal: Design.dz(24), vertical: Design.dz(16)),
        decoration: BoxDecoration(
          color: const Color(0xB51A2023),
          borderRadius: BorderRadius.circular(Design.dz(8)),
          border: Border.all(color: Colors.white.withValues(alpha: .12)),
        ),
        child: child,
      );
}

class _Section extends StatelessWidget {
  final String title;
  final Widget child;
  const _Section({required this.title, required this.child});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n(title),
              style: TextStyle(
                  color: Colors.white,
                  fontSize: Design.dz(18),
                  fontWeight: FontWeight.w600)),
          SizedBox(height: Design.dz(8)),
          child,
        ],
      );
}

class _DataRow extends StatelessWidget {
  final String label;
  final String value;
  const _DataRow(this.label, this.value);

  @override
  Widget build(BuildContext context) => SizedBox(
        height: Design.dz(32),
        child: Row(children: [
          Expanded(
              child: Text(l10n(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: Colors.white70, fontSize: Design.dz(13)))),
          SizedBox(width: Design.dz(6)),
          Text(l10n(value),
              key: ValueKey('vehicle-readout-$label'),
              style: TextStyle(
                  color: Colors.white,
                  fontSize: Design.dz(14),
                  fontWeight: FontWeight.w500)),
        ]),
      );
}
