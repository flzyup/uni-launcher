import 'dart:convert';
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

/// 打开「车窗 · 热点 · 智能自动任务」独立大面板，保持记忆配置主屏一屏完整展示。
Future<void> showAutomationCarControlSheet(
        BuildContext context, LauncherController controller) =>
    showLauncherSheet<void>(
      context,
      title: l10n('车窗 · 热点 · 智能自动任务'),
      closeLabel: l10n('关闭'),
      width: Design.px(1420),
      glowType: 'vehicle',
      builder: (context) => NativeSliceBuilder(
        valueListenable: controller.native,
        select: (native) => [
          native['windows'],
          native['hotspot'],
          native['automation'],
          native['apps'],
          native['appNames'],
        ],
        builder: (context, native) => ScrollEdgeFade(
          child: SingleChildScrollView(
            child: AutomationAndCarControlSection(
              controller: controller,
              native: native,
            ),
          ),
        ),
      ),
    );

/// 车窗一键控制 + 自动热点 + 智能自动任务规则区。
class AutomationAndCarControlSection extends StatelessWidget {
  final LauncherController controller;
  final Map<String, dynamic> native;
  const AutomationAndCarControlSection(
      {super.key, required this.controller, required this.native});

  static const conditionLabels = <String, String>{
    'boot': '开机后',
    'enter_home': '进入桌面后',
    'temp_lt': '车外温度 ≤',
    'temp_gt': '车外温度 ≥',
    'aqi_gt': '车内 AQI ≥',
    'aqi_lt': '车内 AQI ≤',
    'pm25_gt': '车内 PM2.5 ≥',
    'speed_gt': '车速 ≥',
    'night_on': '切入夜间时',
    'day_on': '切入日间时',
    'ignition_off': '车辆熄火时',
    'lock_car': '离车锁车时',
  };

  static const actionLabels = <String, String>{
    'close_windows': '一键关窗',
    'hotspot_on': '开启热点',
    'hotspot_off': '关闭热点',
    'seat_heat_driver': '主驾座椅加热',
    'seat_heat_passenger': '副驾座椅加热',
    'seat_vent_driver': '主驾座椅通风',
    'circ_inner': '切换内循环',
    'circ_outer': '切换外循环',
    'ac_on': '开启 A/C',
    'auto_ac_on': '开启 AUTO 空调',
    'ambient_on': '开启氛围灯',
    'ambient_off': '关闭氛围灯',
    'drive_mode': '切换驾驶模式',
    'launch_app': '打开应用',
  };

  static bool needsThreshold(String cond) => const {
        'temp_lt',
        'temp_gt',
        'aqi_gt',
        'aqi_lt',
        'pm25_gt',
        'speed_gt',
      }.contains(cond);

  static String thresholdUnit(String cond) => switch (cond) {
        'temp_lt' || 'temp_gt' => '°C',
        'speed_gt' => 'km/h',
        'pm25_gt' => 'µg/m³',
        _ => '',
      };

  static String formatCondition(Map<String, dynamic> rule) {
    final c = '${rule['condition'] ?? ''}';
    final base = conditionLabels[c] ?? c;
    if (!needsThreshold(c)) return base;
    final val = (rule['threshold'] as num?)?.toInt() ?? 0;
    return '$base $val${thresholdUnit(c)}';
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final windows = mapOf(native['windows']);
    final hotspot = mapOf(native['hotspot']);
    final automation = mapOf(native['automation']);
    final rules = <Map<String, dynamic>>[
      for (final raw in (automation['rules'] is List
          ? automation['rules'] as List
          : const []))
        if (raw is Map) Map<String, dynamic>.from(raw)
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: Design.dz(10)),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _windowsCard(context, s, windows)),
              SizedBox(width: Design.dz(12)),
              Expanded(child: _hotspotCard(context, s, hotspot)),
            ],
          ),
        ),
        SizedBox(height: Design.dz(10)),
        _automationCard(context, s, automation, rules),
      ],
    );
  }

  Widget _windowsCard(
      BuildContext context, SurfaceStyle s, Map<String, dynamic> w) {
    String fmt(String k) {
      final v = w[k];
      if (v is num) return '${v.toInt()}%';
      return '--';
    }

    final avail = w['available'] == true;
    final last = '${w['lastAction'] ?? ''}';
    final res = '${w['lastResult'] ?? ''}';
    final note = last.isNotEmpty
        ? '$last · $res'
        : (avail ? 'AdaptAPI 逐扇车窗读取与一键控制' : '未检测到原车车窗通道');

    return SettingBlock(
      dense: true,
      title: '车窗快控',
      note: l10n(note),
      trailing: DesignTextAction(
        '刷新',
        chevron: false,
        onPressed: () => controller.command('window-refresh'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            _winChip(s, '左前', fmt('fl')),
            SizedBox(width: Design.dz(8)),
            _winChip(s, '右前', fmt('fr')),
            SizedBox(width: Design.dz(8)),
            _winChip(s, '左后', fmt('rl')),
            SizedBox(width: Design.dz(8)),
            _winChip(s, '右后', fmt('rr')),
          ]),
          SizedBox(height: Design.dz(10)),
          Row(children: [
            Expanded(
              child: ChoiceButton(
                key: const ValueKey('window-close-all-btn'),
                height: Design.controlHeight,
                selected: false,
                onPressed: () => controller.command('window-close-all'),
                child: Text(l10n('一键关窗'),
                    style: TextStyle(fontSize: Design.dz(14))),
              ),
            ),
            SizedBox(width: Design.dz(10)),
            Expanded(
              child: ChoiceButton(
                key: const ValueKey('window-vent-all-btn'),
                height: Design.controlHeight,
                selected: false,
                onPressed: () => controller.command('window-vent-all'),
                child: Text(l10n('一键通风 (20%)'),
                    style: TextStyle(fontSize: Design.dz(14))),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _winChip(SurfaceStyle s, String label, String value) => Expanded(
        child: Container(
          padding: EdgeInsets.symmetric(vertical: Design.dz(7)),
          decoration: BoxDecoration(
            color: s.soft,
            borderRadius: BorderRadius.circular(s.controlRadius * .6),
            border: Border.all(color: s.edge),
          ),
          child: Column(
            children: [
              Text(l10n(label),
                  style: TextStyle(fontSize: Design.dz(11.5), color: s.muted)),
              SizedBox(height: Design.dz(2)),
              Text(l10n(value),
                  style: TextStyle(
                      fontSize: Design.dz(14.5),
                      fontWeight: FontWeight.w500,
                      color: s.text)),
            ],
          ),
        ),
      );

  Widget _hotspotCard(
      BuildContext context, SurfaceStyle s, Map<String, dynamic> h) {
    final enabled = h['enabled'] == true;
    final autoEnabled = h['autoEnabled'] == true;
    final label = l10n('${h['stateLabel'] ?? l10n('未知')}');
    final ssid = '${h['ssid'] ?? ''}';
    final lastResult = '${h['lastResult'] ?? ''}';
    final note = [
      l10n('当前：$label'),
      if (ssid.isNotEmpty) 'SSID：$ssid',
      if (lastResult.isNotEmpty) lastResult,
    ].join(' · ');

    return SettingBlock(
      dense: true,
      title: l10n('自动热点'),
      note: l10n(note),
      trailing: DesignSwitch(
        key: const ValueKey('hotspot-auto-switch'),
        value: autoEnabled,
        onChanged: (v) =>
            controller.command('hotspot-auto-enabled', enabled: v),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n('开机或进入桌面时自动拉起车机热点（10 分钟冷却防重）'),
              style: TextStyle(fontSize: Design.dz(12), color: s.muted)),
          SizedBox(height: Design.dz(10)),
          Row(children: [
            Expanded(
              child: ChoiceButton(
                key: const ValueKey('hotspot-toggle-btn'),
                height: Design.controlHeight,
                selected: enabled,
                onPressed: () => controller.command('hotspot-toggle'),
                child: Text(enabled ? l10n('立即关闭热点') : l10n('立即开启热点'),
                    style: TextStyle(fontSize: Design.dz(14))),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _automationCard(
    BuildContext context,
    SurfaceStyle s,
    Map<String, dynamic> auto,
    List<Map<String, dynamic>> rules,
  ) {
    final enabled = auto['enabled'] != false;
    final fired = (auto['firedCount'] as num?)?.toInt() ?? 0;
    final last = '${auto['lastTriggered'] ?? ''}';
    final note = last.isNotEmpty
        ? l10n('已触发 $fired 次 · 最近：$last')
        : l10n('边沿触发 + 延迟执行 + 冷却防抖（${rules.length} 条规则）');

    return SettingBlock(
      dense: true,
      title: l10n('智能自动任务引擎'),
      note: l10n(note),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DesignSmallAction(
            l10n('新建规则'),
            key: const ValueKey('automation-add-btn'),
            icon: Icons.add,
            onPressed: () => _showAddRuleSheet(context),
          ),
          SizedBox(width: Design.dz(12)),
          DesignSwitch(
            key: const ValueKey('automation-master-switch'),
            value: enabled,
            onChanged: (v) =>
                controller.command('automation-enabled', enabled: v),
          ),
        ],
      ),
      child: rules.isEmpty
          ? Text(l10n('暂无自动任务规则，点击右上角「新建规则」添加。'),
              style: TextStyle(fontSize: Design.dz(13), color: s.muted))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (idx, r) in rules.indexed)
                  Container(
                    margin: EdgeInsets.only(top: idx == 0 ? 0 : Design.dz(8)),
                    padding: EdgeInsets.symmetric(
                        horizontal: Design.dz(12), vertical: Design.dz(9)),
                    decoration: BoxDecoration(
                      color: s.soft,
                      borderRadius: BorderRadius.circular(s.controlRadius * .7),
                      border: Border.all(color: s.edge),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${r['name']?.toString().isNotEmpty == true ? r['name'] : r['id']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: Design.dz(14.5), color: s.text),
                              ),
                              SizedBox(height: Design.dz(2)),
                              Text(
                                l10n('当 ${formatCondition(r)} → ${actionLabels['${r['action']}'] ?? r['action']}') +
                                    ((r['delaySeconds'] as num? ?? 0) > 0
                                        ? l10n('（延迟 ${r['delaySeconds']}s）')
                                        : ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: Design.dz(12), color: s.muted),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: Design.dz(8)),
                        DesignTextAction(
                          l10n('测试'),
                          chevron: false,
                          onPressed: () => controller.command('automation-run',
                              value: '${r['id']}'),
                        ),
                        SizedBox(width: Design.dz(8)),
                        DesignSwitch(
                          key: ValueKey('automation-rule-${r['id']}'),
                          value: r['enabled'] == true,
                          onChanged: (v) => controller.command(
                              'automation-toggle',
                              value: '${r['id']}',
                              enabled: v),
                        ),
                        SizedBox(width: Design.dz(6)),
                        InkWell(
                          onTap: () => controller.command('automation-remove',
                              value: '${r['id']}'),
                          child: Padding(
                            padding: EdgeInsets.all(Design.dz(4)),
                            child: Icon(Icons.delete_outline,
                                size: Design.dz(18), color: s.muted),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Future<void> _showAddRuleSheet(BuildContext context) async {
    String cond = 'temp_lt';
    String action = 'seat_heat_driver';
    int threshold = 10;
    int delaySec = 0;

    await showLauncherSheet<void>(
      context,
      title: l10n('新建自动任务规则'),
      subtitle: l10n('选择触发条件与执行动作，保存后即刻生效'),
      closeLabel: l10n('取消'),
      width: Design.px(1160),
      glowType: 'vehicle',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final s = SurfaceStyle.of(ctx);
          final needTh = needsThreshold(cond);
          final presets = switch (cond) {
            'temp_lt' => const [5, 10, 15, 18],
            'temp_gt' => const [25, 28, 30, 35],
            'aqi_gt' => const [80, 100, 150, 200],
            'aqi_lt' => const [30, 50, 75],
            'pm25_gt' => const [35, 75, 115, 150],
            'speed_gt' => const [20, 40, 60, 80],
            _ => const <int>[],
          };
          return ScrollEdgeFade(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l10n('1. 触发条件'),
                      style:
                          TextStyle(fontSize: Design.dz(14), color: s.muted)),
                  SizedBox(height: Design.dz(8)),
                  Wrap(
                    spacing: Design.dz(8),
                    runSpacing: Design.dz(8),
                    children: [
                      for (final entry in conditionLabels.entries)
                        ChoiceButton(
                          kind: ChoiceKind.filled,
                          height: 38,
                          shrink: true,
                          selected: cond == entry.key,
                          onPressed: () => setState(() {
                            cond = entry.key;
                            if (cond == 'temp_lt') threshold = 10;
                            if (cond == 'temp_gt') threshold = 28;
                            if (cond == 'aqi_gt') threshold = 100;
                            if (cond == 'aqi_lt') threshold = 50;
                            if (cond == 'pm25_gt') threshold = 75;
                            if (cond == 'speed_gt') threshold = 40;
                          }),
                          child: Text(l10n(entry.value),
                              style: TextStyle(fontSize: Design.dz(13))),
                        ),
                    ],
                  ),
                  if (needTh && presets.isNotEmpty) ...[
                    SizedBox(height: Design.dz(12)),
                    Text(l10n('触发阈值（$threshold${thresholdUnit(cond)}）'),
                        style:
                            TextStyle(fontSize: Design.dz(14), color: s.muted)),
                    SizedBox(height: Design.dz(8)),
                    Wrap(
                      spacing: Design.dz(8),
                      children: [
                        for (final p in presets)
                          ChoiceButton(
                            kind: ChoiceKind.filled,
                            height: 36,
                            shrink: true,
                            selected: threshold == p,
                            onPressed: () => setState(() => threshold = p),
                            child: Text('$p${thresholdUnit(cond)}',
                                style: TextStyle(fontSize: Design.dz(13))),
                          ),
                      ],
                    ),
                  ],
                  SizedBox(height: Design.dz(14)),
                  Text(l10n('2. 执行动作'),
                      style:
                          TextStyle(fontSize: Design.dz(14), color: s.muted)),
                  SizedBox(height: Design.dz(8)),
                  Wrap(
                    spacing: Design.dz(8),
                    runSpacing: Design.dz(8),
                    children: [
                      for (final entry in actionLabels.entries)
                        if (entry.key != 'launch_app')
                          ChoiceButton(
                            kind: ChoiceKind.filled,
                            height: 38,
                            shrink: true,
                            selected: action == entry.key,
                            onPressed: () => setState(() => action = entry.key),
                            child: Text(l10n(entry.value),
                                style: TextStyle(fontSize: Design.dz(13))),
                          ),
                    ],
                  ),
                  SizedBox(height: Design.dz(14)),
                  Text(l10n('3. 延迟执行（$delaySec 秒）'),
                      style:
                          TextStyle(fontSize: Design.dz(14), color: s.muted)),
                  SizedBox(height: Design.dz(8)),
                  Wrap(
                    spacing: Design.dz(8),
                    children: [
                      for (final d in const [0, 2, 5, 10, 30])
                        ChoiceButton(
                          kind: ChoiceKind.filled,
                          height: 36,
                          shrink: true,
                          selected: delaySec == d,
                          onPressed: () => setState(() => delaySec = d),
                          child: Text(d == 0 ? l10n('立即') : '${d}s',
                              style: TextStyle(fontSize: Design.dz(13))),
                        ),
                    ],
                  ),
                  SizedBox(height: Design.dz(18)),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ChoiceButton(
                      key: const ValueKey('automation-save-rule-btn'),
                      height: 44,
                      shrink: true,
                      selected: true,
                      onPressed: () {
                        final id =
                            'rule-${DateTime.now().millisecondsSinceEpoch}';
                        final name =
                            '${conditionLabels[cond] ?? cond} → ${actionLabels[action] ?? action}';
                        final payload = jsonEncode({
                          'id': id,
                          'name': name,
                          'enabled': true,
                          'condition': cond,
                          'threshold': threshold,
                          'action': action,
                          'target': action.startsWith('seat_')
                              ? '2'
                              : (action == 'drive_mode' ? 'COMFORT' : ''),
                          'delaySeconds': delaySec,
                          'cooldownSeconds': 120,
                        });
                        controller.command('automation-save', value: payload);
                        Navigator.of(ctx).pop();
                      },
                      child: Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: Design.dz(16)),
                        child: Text(l10n('保存规则'),
                            style: TextStyle(fontSize: Design.dz(15))),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
