import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'native_slice_builder.dart';
import 'setting_block.dart';
import '../l10n/uni_l10n.dart';

class SimulationSettings extends StatelessWidget {
  final LauncherController controller;
  const SimulationSettings({super.key, required this.controller});
  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
      valueListenable: controller.native,
      select: (n) => [n['simulation'], n['simulationMode'], n['demo']],
      builder: (context, native) {
        final info = native['simulation'] is Map
            ? native['simulation'] as Map
            : const {};
        if (info['supported'] != true) return const SizedBox.shrink();
        final mode = native['simulationMode'] ??
            (native['demo'] == true ? 'demo' : 'live');
        final s = SurfaceStyle.of(context);
        return Padding(
            padding: EdgeInsets.only(bottom: Design.dz(12)),
            child: SettingBlock(
                title: l10n('模拟器运行模式'),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        for (final item in [
                          ('live', l10n('真实模式')),
                          ('demo', l10n('演示模式')),
                          ('highFidelity', l10n('高保真模式'))
                        ]) ...[
                          if (item.$1 != 'live') SizedBox(width: Design.dz(8)),
                          Expanded(
                              child: ChoiceButton(
                                  key: ValueKey('simulation-${item.$1}'),
                                  height: Design.controlHeight,
                                  selected: mode == item.$1,
                                  onPressed: () => controller.command(
                                      'simulation-mode',
                                      value: item.$1),
                                  child: Text(l10n(item.$2),
                                      style: TextStyle(
                                          fontSize: Design.dz(14)))))
                        ]
                      ]),
                      if (mode == 'highFidelity') ...[
                        SizedBox(height: Design.dz(12)),
                        Text(l10n(info['locationActive'] == true
                                ? l10n('${info['locationLabel']} · 静止定位')
                                : l10n('${info['reason'] ?? l10n('正在启用模拟定位')}')),
                            style: TextStyle(
                                color: s.muted, fontSize: Design.dz(14))),
                        SizedBox(height: Design.dz(10)),
                        Row(children: [
                          for (final item in [
                            ('left', l10n('左转测试')),
                            ('straight', l10n('直行测试')),
                            ('right', l10n('右转测试'))
                          ]) ...[
                            if (item.$1 != 'left')
                              SizedBox(width: Design.dz(8)),
                            Expanded(
                                child: ChoiceButton(
                                    key: ValueKey('simulation-navi-${item.$1}'),
                                    height: Design.controlHeight,
                                    selected: info['naviTarget'] == item.$1,
                                    onPressed: () {
                                      controller.command('simulation-navi-test',
                                          value: item.$1);
                                      controller.home();
                                    },
                                    child: Text(l10n(item.$2),
                                        style: TextStyle(
                                            fontSize: Design.dz(14)))))
                          ]
                        ]),
                        SizedBox(height: Design.dz(6)),
                        Text(
                            l10n('点击发起测试导航；人民大道 × 西藏中路不支持直行，直行测试会切至西藏南路 × 金陵东路。'),
                            style: TextStyle(
                                color: s.muted, fontSize: Design.dz(12.5)))
                      ]
                    ])));
      });
}
