import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_type.dart';
import '../theme/launcher_theme.dart';
import 'launcher_dialog.dart';
import 'liquid_material.dart';
import 'liquid_press.dart';
import 'native_slice_builder.dart';
import 'setting_block.dart';
import 'choice_button.dart';
import 'automation_settings.dart';
import '../l10n/uni_l10n.dart';

/// 记忆配置：启动桌面时把驾驶模式与自动启停恢复到固定位置。
///
/// 两项各自独立开关，关掉的那一项完全不发送任何车辆写入，也不会因为另一项
/// 生效而被牵连。取值来自原车只读通道（DID 0x21403018 / PA 0x2170f200），
/// 写入走 DM_FUNC_DRIVE_MODE_SELECT 与 SETTING_FUNC_ENGINE_STOP_START。
class VehicleMemorySettings extends StatelessWidget {
  final LauncherController controller;
  const VehicleMemorySettings({super.key, required this.controller});

  static const _modeLabels = {
    'ECO': '经济',
    'COMFORT': '舒适',
    'DYNAMIC': '运动',
    'INDIVIDUAL': '自定义',
    'XC': '越野',
    'HDC': '陡坡缓降',
    'PURE': '纯电',
    'HYBRID': '混动',
    'POWER': '动力',
    'RACE': '赛道',
    'ECO_HEV_PHEV': '插混经济',
    'COMFORT_HEV': '插混舒适',
  };

  /// 开机记忆只该出现「用得上的主模式」，顺序固定。
  ///
  /// `memory.driveModes` 是 `CommandPolicy.DRIVE_MODES`——协议允许写入的**全集**
  /// （12 个）。直接铺出来会冒出 INDIVIDUAL（自定义参数集）、HDC（陡坡缓降，
  /// 是个功能开关）和 XC（地形模式）这类不该开机自动切进去的项。这里只收主模式，
  /// 并限三个，和原码的三颗按钮对齐。
  static const _memoryModes = [
    'ECO',
    'COMFORT',
    'DYNAMIC',
    'PURE',
    'HYBRID',
    'POWER'
  ];
  static const _memoryModeLimit = 3;

  static String _label(String mode) => _modeLabels[mode] ?? mode;

  static String _stateLabel(Object? raw) {
    switch ('$raw') {
      case 'queued':
        return '等待发送';
      case 'sent':
        return '已发送，等待读回';
      case 'confirmed':
        return '已应用';
      case 'unchanged':
        return '已是记忆值';
      case 'failed':
        return '未生效';
      case 'timeout':
        return '读回超时';
      case 'skipped':
        return '已跳过';
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
          valueListenable: controller.native,
          select: (native) {
            final veh = native['vehicle'];
            final vehMap = veh is Map ? veh : null;
            final mem = native['vehicleMemory'];
            final memMap = mem is Map ? mem : null;
            final settings = vehMap?['settings'];
            final setMap = settings is Map ? settings : null;
            final drive = setMap?['driveMode'];
            final driveMap = drive is Map ? drive : null;
            final stop = setMap?['startStop'];
            final stopMap = stop is Map ? stop : null;
            final outcomes = vehMap?['memory'];
            final outMap = outcomes is Map ? outcomes : null;
            final prefs = native['integrationPreferences'];
            final prefMap = prefs is Map ? prefs : null;
            final boot = native['bootLaunch'];
            final bootMap = boot is Map ? boot : null;
            return [
              native['demo'],
              memMap?['driveModeEnabled'],
              memMap?['driveMode'],
              memMap?['startStopEnabled'],
              memMap?['startStop'],
              memMap?['driveModes'],
              prefMap?['autoPlayOnBoot'],
              vehMap?['connected'],
              driveMap?['readable'],
              driveMap?['current'],
              driveMap?['supported'],
              stopMap?['readable'],
              stopMap?['current'],
              outMap?['driveMode'],
              outMap?['startStop'],
              bootMap?['enabled'],
              bootMap?['plans'],
              bootMap?['status'],
              native['apps'],
              native['appNames'],
            ];
          },
          builder: (context, native) {
            final c = controller, s = SurfaceStyle.of(context);
            Map<String, dynamic> map(Object? value) =>
                value is Map ? Map<String, dynamic>.from(value) : {};

            final memory = map(native['vehicleMemory']),
                vehicle = map(native['vehicle']),
                settings = map(vehicle['settings']),
                drive = map(settings['driveMode']),
                stop = map(settings['startStop']),
                outcomes = map(vehicle['memory']),
                driveOutcome = map(outcomes['driveMode']),
                stopOutcome = map(outcomes['startStop']);

            final boot = map(native['bootLaunch']),
                bootEnabled = boot['enabled'] == true,
                plans = <Map<String, dynamic>>[
                  for (final raw in (boot['plans'] is List
                      ? boot['plans'] as List
                      : const []))
                    if (raw is Map) Map<String, dynamic>.from(raw)
                ],
                appsById = <String, Map<String, dynamic>>{
                  for (final raw in (native['apps'] is List
                      ? native['apps'] as List
                      : const []))
                    if (raw is Map && raw['id'] is String)
                      raw['id'] as String: Map<String, dynamic>.from(raw)
                };

            final live = drive['supported'] is List &&
                    (drive['supported'] as List).isNotEmpty
                ? drive['supported'] as List
                : memory['driveModes'] is List
                    ? memory['driveModes'] as List
                    : const [];
            final available = <String>{
              for (final raw in live)
                if (raw is String && raw.isNotEmpty) raw
            };
            final target = '${memory['driveMode'] ?? ''}';
            final modes = <String>[
              for (final mode in _memoryModes)
                if (available.contains(mode)) mode,
            ];
            if (modes.isEmpty) {
              // 少见的车型一个主模式都没报：退回原车列表，同样只留三个。
              modes.addAll(available.take(_memoryModeLimit));
            } else if (modes.length > _memoryModeLimit) {
              modes.removeRange(_memoryModeLimit, modes.length);
            }
            if (target.isNotEmpty && !modes.contains(target)) {
              // 记忆值不在前三颗里也要露出来，否则选中态整个消失、看着像没设置成功。
              if (modes.length >= _memoryModeLimit) modes.removeLast();
              modes.add(target);
            }

            final driveEnabled = memory['driveModeEnabled'] == true,
                stopEnabled = memory['startStopEnabled'] == true,
                stopTarget = memory['startStop'] != false,
                demo = native['demo'] == true,
                connected = vehicle['connected'] == true;

            final currentMode =
                drive['readable'] == true ? '${drive['current']}' : null;
            final currentStop =
                stop['readable'] == true ? stop['current'] == true : null;

            // sim f37：两列网格。驾驶模式 / 自动启停 一行，开机自动播放 / 开机无线 adb
            // 一行，开机自启动横跨两列。原来那句"记忆配置"总说明块在设计稿里不存在，
            // 说明下放到各块副标题，省掉一整块高度。
            return SingleChildScrollView(
                key: const PageStorageKey('vehicle-memory-scroll'),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                                child: _driveCard(context, c, s,
                                    enabled: driveEnabled,
                                    modes: modes,
                                    target: target,
                                    supported: drive['supported'],
                                    outcome: driveOutcome,
                                    connected: connected,
                                    current: currentMode)),
                            SizedBox(width: Design.dz(12)),
                            Expanded(
                                child: _stopCard(context, c, s,
                                    enabled: stopEnabled,
                                    stopTarget: stopTarget,
                                    outcome: stopOutcome,
                                    current: currentStop)),
                          ]),
                      SizedBox(height: Design.dz(8)),
                      _autoPlayCard(context, c, s,
                          native['integrationPreferences']),
                      SizedBox(height: Design.dz(8)),
                      _bootBlock(context, c, s, bootEnabled, plans, appsById,
                          demo: demo, boot: boot),
                    ]));
          });

  /// 驾驶模式卡片（与自动启停并排，左）。
  Widget _driveCard(BuildContext context, LauncherController c, SurfaceStyle s,
      {required bool enabled,
      required List<String> modes,
      required String target,
      required Object? supported,
      required Map<String, dynamic> outcome,
      required bool connected,
      required String? current}) {
    final supportedModes =
        supported is List && supported.isNotEmpty ? supported : null;
    return SettingBlock(
        dense: true,
        title: l10n('驾驶模式'),
        // sim f37：开关在标题行右端，说明在标题下方。
        note: l10n(_note(outcome, current == null ? null : _label(current), l10n('当前：'))),
        trailing: DesignSwitch(
            key: const ValueKey('memory-drive-mode-enabled'),
            value: enabled,
            onChanged: (v) =>
                c.command('memory-drive-mode-enabled', enabled: v)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (modes.isEmpty)
            Text(l10n('原车尚未报告可用的驾驶模式'),
                style: TextStyle(color: s.muted, fontSize: Design.px(18)))
          else
            Wrap(spacing: Design.px(12), runSpacing: Design.px(12), children: [
              for (final mode in modes)
                SizedBox(
                    width: Design.dz(86),
                    child: ChoiceButton(
                        key: ValueKey('memory-mode-$mode'),
                        height: Design.controlHeight,
                        selected: mode == target,
                        onPressed: () =>
                            c.command('memory-drive-mode-target', value: mode),
                        child: Text(l10n(_label(mode)),
                            style: TextStyle(fontSize: Design.dz(14)))))
            ]),
          if (supportedModes == null)
            Padding(
                padding: EdgeInsets.only(top: Design.dz(9)),
                child: Text(l10n('原车暂未报告可用的驾驶模式，先列出全部；写入前仍会按原车支持列表校验。'),
                    style: TextStyle(
                        color: s.muted,
                        fontSize: Design.dz(11.5),
                        height: LauncherType.lineLoose))),
          SizedBox(height: Design.dz(6)),
          // 设计稿把「立即应用」放在本块底部（原来是两根独立全宽按钮），
          // 链路地址跟在右边，一眼能对上这条写入走的是哪个 DID。
          Row(children: [
            // 设计稿 `.tbtn`：accent 15 号纯文字。之前用 `TextButton`，被主题的
            // `minimumSize: 60` 撑成一枚 60 高的胶囊，字还是 `muted` 灰——
            // 既占了整页三分之一的多余高度，在暗夜上也几乎看不清。
            DesignTextAction(l10n('立即应用驾驶模式'),
                key: const ValueKey('memory-apply-drive-mode'),
                onPressed: enabled && target.isNotEmpty
                    ? () => c.command('memory-apply-now', value: 'driveMode')
                    : null),
            const Spacer(),
            Text('0x22010100 → 0x21403018',
                style: TextStyle(fontSize: Design.dz(10.5), color: s.muted))
          ]),
        ]));
  }

  /// 自动启停卡片（与驾驶模式并排，右）。
  Widget _stopCard(BuildContext context, LauncherController c, SurfaceStyle s,
      {required bool enabled,
      required bool stopTarget,
      required Map<String, dynamic> outcome,
      required bool? current}) {
    return SettingBlock(
        dense: true,
        title: l10n('自动启停'),
        note: l10n(_note(
            outcome,
            current == null
                ? null
                : current
                    ? l10n('开启')
                    : l10n('关闭'),
            l10n('当前：'))),
        trailing: DesignSwitch(
            key: const ValueKey('memory-start-stop-enabled'),
            value: enabled,
            onChanged: (v) =>
                c.command('memory-start-stop-enabled', enabled: v)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            for (final (index, option) in [(true, l10n('开启')), (false, l10n('关闭'))].indexed)
              Expanded(
                  child: Padding(
                      padding:
                          EdgeInsets.only(right: index == 0 ? Design.dz(9) : 0),
                      child: ChoiceButton(
                          key: ValueKey('memory-start-stop-${option.$1}'),
                          height: Design.controlHeight,
                          selected: option.$1 == stopTarget,
                          onPressed: () => c.command('memory-start-stop-target',
                              value: option.$1 ? 'on' : 'off'),
                          child: Text(l10n(option.$2),
                              style: TextStyle(fontSize: Design.dz(14))))))
          ]),
          // 文字链接自带 4 的上下内边距；这里再留 8，不然会贴着上面按钮的下沿。
          SizedBox(height: Design.dz(8)),
          Align(
              alignment: Alignment.centerLeft,
              child: DesignTextAction(l10n('立即应用启停设置'),
                  key: const ValueKey('memory-apply-start-stop'),
                  onPressed: enabled
                      ? () => c.command('memory-apply-now', value: 'startStop')
                      : null)),
          Text(l10n('写入 0x20020100，读回 0x2170f200 校验；原车未报告可用值时只记不改。'),
              style: TextStyle(
                  fontSize: Design.dz(11.5),
                  color: s.muted,
                  height: LauncherType.lineLoose)),
        ]));
  }

  /// 开机自动播放音乐：原本在「导航与媒体」里，挪进记忆配置，和自启动计划放一起。
  Widget _autoPlayCard(BuildContext context, LauncherController c,
      SurfaceStyle s, Object? preferences) {
    final prefs = preferences is Map
        ? Map<String, dynamic>.from(preferences)
        : <String, dynamic>{};
    final enabled = prefs['autoPlayMusic'] == true;
    return SettingBlock(
        dense: true,
        title: l10n('开机自动播放音乐'),
        trailing: DesignSwitch(
            key: const ValueKey('auto-play-music'),
            value: enabled,
            onChanged: (v) => c.command('auto-play-music', enabled: v)),
        child: const SizedBox.shrink());
  }

  String _note(Map<String, dynamic> field, String? current, String present) {
    final state = _stateLabel(field['state']);
    final reason = '${field['reason'] ?? ''}';
    final parts = <String>[
      current == null ? l10n('当前值尚未读到') : '$present$current',
      if (state.isNotEmpty) l10n('启动应用：$state'),
      if (reason.isNotEmpty) reason,
    ];
    return parts.join(' · ');
  }

  /// 开机自启动：标题行 + 计划小卡（`.plan`）+ 启动执行顺序时间轴。
  ///
  /// sim f37 把「一行一个计划」压成四张并排的 64 高小卡，开关挪到标题行右端；
  /// 时间轴的节点直接用计划里的「开机后第几秒」，不编造设计稿上那两个
  /// +0.8s / +1.2s —— 那两条是「驾驶模式」「自动启停」的实际耗时，本项目没测。
  Widget _bootBlock(
      BuildContext context,
      LauncherController c,
      SurfaceStyle s,
      bool enabled,
      List<Map<String, dynamic>> plans,
      Map<String, Map<String, dynamic>> appsById,
      {required bool demo,
      required Map<String, dynamic> boot}) {
    String label(Map<String, dynamic> plan) {
      final app = appsById[plan['id']];
      return app == null ? '${plan['package'] ?? plan['id']}' : c.appName(app);
    }

    final maxDelay = boot['maxDelay'] is int ? boot['maxDelay'] as int : 600;
    final sorted = [...plans]..sort((a, b) {
        final left = a['delay'] is int ? a['delay'] as int : 0;
        final right = b['delay'] is int ? b['delay'] as int : 0;
        return left.compareTo(right);
      });
    return SettingBlock(
        dense: true,
        title: l10n('开机自启动'),
        note: enabled ? null : l10n('当前未启用'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          InkWell(
              key: const ValueKey('automation-sheet-entry'),
              borderRadius: BorderRadius.circular(Design.dz(6)),
              onTap: () => showAutomationCarControlSheet(context, c),
              child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: Design.dz(4)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(l10n('车窗 · 热点 · 自动任务'),
                        style: TextStyle(
                            fontSize: Design.dz(12.5), color: s.accent)),
                    Icon(Icons.chevron_right,
                        size: Design.dz(14), color: s.accent),
                  ]))),
          SizedBox(width: Design.dz(12)),
          DesignSwitch(
              key: const ValueKey('boot-launch-enabled'),
              value: enabled,
              onChanged: (v) => c.command('boot-launch-enabled', enabled: v)),
        ]),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: Design.dz(2)),
          SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final plan in sorted) ...[
                  _planTile(c, s, plan, name: label(plan), demo: demo),
                  SizedBox(width: Design.dz(10)),
                ],
                _addPlanTile(context, c, appsById, maxDelay, s),
              ])),
          SizedBox(height: Design.dz(22)),
          _bootTimeline(s, sorted, label),
        ]));
  }

  /// 一张计划卡：`.plan`（168×64、14 圆角、白 2.2% 底）。
  Widget _planTile(
      LauncherController c, SurfaceStyle s, Map<String, dynamic> plan,
      {required String name, required bool demo}) {
    final state = '${plan['state'] ?? ''}';
    final reason = '${plan['reason'] ?? ''}'.trim();
    final radius = BorderRadius.circular(s.controlRadius);
    final planBody = SizedBox(
        key: ValueKey('boot-plan-${plan['key']}'),
        width: Design.dz(168),
        height: Design.dz(64),
        child: Padding(
            padding: EdgeInsets.fromLTRB(
                Design.dz(14), Design.dz(9), Design.dz(8), Design.dz(9)),
            child: Row(children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                    Text(l10n(timing(plan['delay'])),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: Design.dz(11),
                            letterSpacing: Design.dz(1.4),
                            color: s.muted)),
                    SizedBox(height: Design.dz(5)),
                    Text(l10n(name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: Design.dz(15),
                            color: s.text.withValues(
                                alpha: state == 'failed' ? .5 : .82)))
                  ])),
              Column(mainAxisSize: MainAxisSize.min, children: [
                _tileIcon(
                    key: ValueKey('boot-plan-run-${plan['key']}'),
                    icon: Icons.play_arrow_rounded,
                    tooltip: l10n('立刻启动一次'),
                    color: demo ? s.disabled : s.accent,
                    onTap: demo
                        ? null
                        : () => c.command('boot-launch-run',
                            value: '${plan['key']}')),
                SizedBox(height: Design.dz(4)),
                _tileIcon(
                    key: ValueKey('boot-plan-remove-${plan['key']}'),
                    icon: Icons.close_rounded,
                    tooltip: l10n('删除计划'),
                    color: s.muted,
                    onTap: () => c.command('boot-launch-remove',
                        value: '${plan['key']}'))
              ])
            ])));
    return Tooltip(
        message: l10n([
          timing(plan['delay']),
          _bootState(state),
          if (reason.isNotEmpty) reason
        ].where((part) => part.isNotEmpty).join(' · ')),
        child: s.liquidGlass
            ? LiquidMaterial(radius: radius, shadow: false, child: planBody)
            : DecoratedBox(
                decoration: BoxDecoration(
                    color: s.nocturne ? s.text.withValues(alpha: .022) : s.soft,
                    border: Border.all(
                        color: s.nocturne
                            ? s.text.withValues(alpha: .08)
                            : s.edge),
                    borderRadius: radius),
                child: planBody));
  }

  Widget _tileIcon(
          {required Key key,
          required IconData icon,
          required String tooltip,
          required Color color,
          VoidCallback? onTap}) =>
      Tooltip(
          message: l10n(tooltip),
          child: InkWell(
              key: key,
              borderRadius: BorderRadius.circular(Design.dz(8)),
              onTap: onTap,
              child: SizedBox(
                  width: Design.dz(22),
                  height: Design.dz(20),
                  child: Icon(icon, size: Design.dz(16), color: color))));

  /// 「＋ 添加计划」小卡（`.plan.add`），按当前主题渲染。
  Widget _addPlanTile(
      BuildContext context,
      LauncherController c,
      Map<String, Map<String, dynamic>> appsById,
      int maxDelay,
      SurfaceStyle s) {
    final radius = BorderRadius.circular(s.controlRadius);
    final inner = Material(
        color: Colors.transparent,
        child: InkWell(
            key: const ValueKey('boot-launch-add'),
            borderRadius: radius,
            onTap: () => _addPlan(context, c, appsById, maxDelay),
            child: SizedBox(
                width: Design.dz(104),
                height: Design.dz(64),
                child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('＋',
                          style: TextStyle(
                              fontSize: Design.dz(16), color: s.muted)),
                      SizedBox(height: Design.dz(3)),
                      Text(l10n('添加计划'),
                          style: TextStyle(
                              fontSize: Design.dz(12.5), color: s.muted))
                    ]))));
    return LiquidPress(
        child: s.liquidGlass
            ? LiquidMaterial(radius: radius, shadow: false, child: inner)
            : DecoratedBox(
                decoration: BoxDecoration(
                    color: s.nocturne ? Colors.transparent : s.soft,
                    border: Border.all(
                        color: s.nocturne
                            ? s.text.withValues(alpha: .16)
                            : s.edge),
                    borderRadius: radius),
                child: inner));
  }

  /// 启动执行顺序：一条渐隐细线 + 等距节点。
  Widget _bootTimeline(SurfaceStyle s, List<Map<String, dynamic>> plans,
      String Function(Map<String, dynamic>) label) {
    final nodes = <(String, String, bool)>[
      ('0 s', l10n('桌面启动'), false),
      for (final plan in plans)
        (
          '+${plan['delay'] is int ? plan['delay'] : 0} s',
          label(plan),
          '${plan['state'] ?? ''}' == 'failed'
        ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(l10n('启动执行顺序'),
                style: TextStyle(
                    fontSize: Design.dz(19), fontWeight: FontWeight.w500)),
            const Spacer(),
            Text(l10n('以开机时刻为基准 · 桌面进程晚起会按序补齐'),
                style: TextStyle(fontSize: Design.dz(11.5), color: s.muted))
          ]),
      SizedBox(height: Design.dz(22)),
      // 一个节点（还没加计划）时不能按「等分居中」摆：那会把唯一的圆点吊在
      // 正中间、线长度为零，看着像画坏了。这种情况左对齐，线从节点往右渐隐。
      if (nodes.length == 1)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Stack(children: [
            Positioned(
                left: Design.dz(4),
                right: 0,
                top: Design.dz(4),
                child: Container(
                    height: Design.dz(1),
                    decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [
                      s.text.withValues(alpha: .22),
                      s.text.withValues(alpha: .04)
                    ])))),
            _bootDot(s, first: true, failed: false)
          ]),
          SizedBox(height: Design.dz(11)),
          Text(l10n(nodes.first.$1),
              style: TextStyle(
                  fontSize: Design.dz(10.5),
                  letterSpacing: Design.dz(.2),
                  color: s.muted)),
          SizedBox(height: Design.dz(4)),
          Text(l10n(nodes.first.$2),
              style: TextStyle(
                  fontSize: Design.dz(13),
                  color: s.text.withValues(alpha: .72)))
        ])
      else
        LayoutBuilder(builder: (context, constraints) {
          final inset = constraints.maxWidth / (2 * nodes.length);
          return Stack(children: [
            Positioned(
                left: inset,
                right: inset,
                top: Design.dz(4),
                child: Container(
                    height: Design.dz(1),
                    decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [
                      s.accent.withValues(alpha: .5),
                      s.accent.withValues(alpha: .18),
                      s.text.withValues(alpha: .08)
                    ])))),
            Row(children: [
              for (final (index, node) in nodes.indexed)
                Expanded(
                    child: Column(children: [
                  _bootDot(s, first: index == 0, failed: node.$3),
                  SizedBox(height: Design.dz(11)),
                  Text(l10n(node.$1),
                      style: TextStyle(
                          fontSize: Design.dz(10.5),
                          letterSpacing: Design.dz(.2),
                          color: s.muted)),
                  SizedBox(height: Design.dz(4)),
                  Text(l10n(node.$2),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: Design.dz(13),
                          color: s.text.withValues(
                              alpha: index == 0 ? .72 : (node.$3 ? .5 : .72))))
                ]))
            ])
          ]);
        }),
    ]);
  }

  /// 时间轴上的圆点：首个节点是实白，失败是暗灰，其余是带光晕的主题色。
  Widget _bootDot(SurfaceStyle s,
          {required bool first, required bool failed}) =>
      Container(
          width: Design.dz(9),
          height: Design.dz(9),
          decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: first
                  ? s.text
                  : (failed ? s.text.withValues(alpha: .22) : s.accent),
              boxShadow: first || failed
                  ? null
                  : [
                      BoxShadow(
                          color: s.accent.withValues(alpha: .55),
                          blurRadius: Design.dz(10))
                    ]));

  /// 先选应用，再选时机；两步都可以取消。
  Future<void> _addPlan(BuildContext context, LauncherController c,
      Map<String, Map<String, dynamic>> appsById, int maxDelay) async {
    final picked = await showLauncherSheet<String>(context,
        title: l10n('选择要自动启动的应用'),
        subtitle: l10n('按名称筛选，选中后设置开机后第几秒启动'),
        width: Design.px(780),
        height: Design.px(700),
        glowType: 'apps',
        builder: (_) => _BootLaunchAppPicker(controller: c));
    if (picked == null || !context.mounted) return;
    final delay = await showLauncherSheet<int>(context,
        title: l10n('启动时机'),
        subtitle: l10n('从开机那一刻开始计时，最大 $maxDelay 秒'),
        width: Design.px(660),
        height: Design.px(560),
        glowType: 'apps',
        builder: (_) => _BootLaunchDelayPicker(maxDelay: maxDelay));
    if (delay == null) return;
    await c.command('boot-launch-add', value: picked, zone: '$delay');
  }

  static String timing(Object? delay) {
    final seconds = delay is int ? delay : int.tryParse('$delay') ?? 0;
    return seconds <= 0 ? '开机立刻' : '开机后 $seconds 秒';
  }

  static String _bootState(String state) {
    switch (state) {
      case 'launched':
        return '已启动';
      case 'failed':
        return '上次未启动';
      case 'skipped':
        return '上次已跳过';
      default:
        return '';
    }
  }

  /// 记忆里已经存了一个可用的驾驶模式值。
  static String mode(Map<String, dynamic> memory) =>
      '${memory['driveMode'] ?? ''}';
}

/// 开机自启动：挑应用。列表来自原生应用目录（含图标与启用状态）。
class _BootLaunchAppPicker extends StatefulWidget {
  final LauncherController controller;
  const _BootLaunchAppPicker({required this.controller});
  @override
  State<_BootLaunchAppPicker> createState() => _BootLaunchAppPickerState();
}

class _BootLaunchAppPickerState extends State<_BootLaunchAppPicker> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, s = SurfaceStyle.of(context);
    return NativeSliceBuilder(
        valueListenable: c.native,
        select: (native) => [native['apps'], native['appNames']],
        builder: (context, native) {
          final keyword = _query.text.trim().toLowerCase();
          final apps = [
            for (final raw
                in (native['apps'] is List ? native['apps'] as List : const []))
              if (raw is Map && raw['id'] is String && raw['enabled'] != false)
                raw is Map<String, dynamic>
                    ? raw
                    : Map<String, dynamic>.from(raw)
          ].where((app) {
            if (keyword.isEmpty) return true;
            final label = c.appName(app).toLowerCase(),
                pkg = '${app['package'] ?? ''}'.toLowerCase();
            return label.contains(keyword) || pkg.contains(keyword);
          }).toList();
          return Column(children: [
            Padding(
                padding: EdgeInsets.only(bottom: Design.px(12)),
                child: TextField(
                    key: const ValueKey('boot-app-search'),
                    controller: _query,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(fontSize: Design.px(20), color: s.text),
                    decoration: InputDecoration(
                        isDense: true,
                        hintText: l10n('搜索应用名或包名'),
                        hintStyle:
                            TextStyle(color: s.muted, fontSize: Design.px(19)),
                        prefixIcon: Icon(Icons.search_rounded,
                            size: Design.px(26), color: s.muted)))),
            Expanded(
                child: apps.isEmpty
                    ? Padding(
                        padding: EdgeInsets.all(Design.px(18)),
                        child: Text(l10n('没有匹配的可启动应用'),
                            style: TextStyle(
                                color: s.muted, fontSize: Design.px(19))))
                    : ListView.builder(
                        itemCount: apps.length,
                        itemBuilder: (context, i) {
                          final app = apps[i];
                          return ListTile(
                              key: ValueKey('boot-app-${app['id']}'),
                              contentPadding: EdgeInsets.symmetric(
                                  horizontal: Design.px(10),
                                  vertical: Design.px(2)),
                              leading: SizedBox(
                                  width: Design.px(40),
                                  height: Design.px(40),
                                  child: app['iconBytes'] is Uint8List
                                      ? Image.memory(
                                          app['iconBytes'] as Uint8List,
                                          cacheWidth: 80,
                                          gaplessPlayback: true,
                                          errorBuilder: (_, __, ___) => Icon(
                                              Icons.apps_rounded,
                                              size: Design.px(30),
                                              color: s.muted))
                                      : Icon(Icons.apps_rounded,
                                          size: Design.px(30),
                                          color: s.muted)),
                              title: Text(l10n(c.appName(app)),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: Design.px(21), color: s.text)),
                              subtitle: Text('${app['package'] ?? ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: Design.px(16), color: s.muted)),
                              onTap: () => Navigator.pop(context, app['id']));
                        })),
          ]);
        });
  }
}

/// 开机自启动：选时机。预设几档常用秒数，也可自己填。
class _BootLaunchDelayPicker extends StatefulWidget {
  final int maxDelay;
  const _BootLaunchDelayPicker({required this.maxDelay});
  @override
  State<_BootLaunchDelayPicker> createState() => _BootLaunchDelayPickerState();
}

class _BootLaunchDelayPickerState extends State<_BootLaunchDelayPicker> {
  static const _presets = [0, 3, 5, 8, 10, 15, 30];
  final _seconds = TextEditingController(text: '5');

  @override
  void dispose() {
    _seconds.dispose();
    super.dispose();
  }

  int get _value => int.tryParse(_seconds.text.trim()) ?? 0;

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final valid = _value >= 0 && _value <= widget.maxDelay;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(l10n('以开机时刻为基准，桌面进程晚起来也能补上。'),
          style: TextStyle(
              color: s.muted,
              fontSize: Design.px(18),
              height: LauncherType.lineLoose)),
      SizedBox(height: Design.px(14)),
      Wrap(spacing: Design.px(10), runSpacing: Design.px(10), children: [
        for (final preset in _presets)
          SizedBox(
              height: Design.px(54),
              // 弹层里的字号走 Design.px（不跟画布缩放），ChoiceButton 的 height
              // 走 dz，所以高度由外面的 SizedBox 定，这里传 null。
              child: ChoiceButton(
                  key: ValueKey('boot-delay-$preset'),
                  kind: ChoiceKind.filled,
                  height: null,
                  radius: 11,
                  shrink: true,
                  padding: EdgeInsets.symmetric(horizontal: Design.px(24)),
                  selected: _value == preset,
                  onPressed: () => setState(() => _seconds.text = '$preset'),
                  child: Text(preset == 0 ? l10n('立刻') : l10n('$preset 秒'),
                      style: TextStyle(fontSize: Design.px(19)))))
      ]),
      SizedBox(height: Design.px(18)),
      Row(children: [
        Expanded(
            child: TextField(
                key: const ValueKey('boot-delay-input'),
                controller: _seconds,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                style: TextStyle(fontSize: Design.px(22), color: s.text),
                decoration: InputDecoration(
                    isDense: true,
                    hintText: l10n('秒'),
                    hintStyle:
                        TextStyle(color: s.muted, fontSize: Design.px(19)),
                    suffixText: l10n('秒后启动')))),
      ]),
      SizedBox(height: Design.px(8)),
      Text(l10n(valid
              ? (VehicleMemorySettings.timing(_value))
              : l10n('请输入 0 到 ${widget.maxDelay} 之间的秒数')),
          style: TextStyle(
              color: valid ? s.muted : s.accent, fontSize: Design.px(18))),
      const Spacer(),
      Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
              key: const ValueKey('boot-delay-confirm'),
              onPressed: valid ? () => Navigator.pop(context, _value) : null,
              child: Text(l10n('加入计划')))),
    ]);
  }
}
