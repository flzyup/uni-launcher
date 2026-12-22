import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../l10n/uni_l10n.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'setting_block.dart';

/// sim f10 · 底栏图标大小与底栏高度（标准 96px / 加高 112px）。
class DockSizeSettings extends StatelessWidget {
  final LauncherController controller;
  const DockSizeSettings({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = SurfaceStyle.of(context);
    return SettingBlock(
      title: l10n('底栏图标大小'),
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            for (final (index, item) in [
              ('small', l10n('小')),
              ('medium', l10n('中')),
              ('large', l10n('大')),
              ('extraLarge', l10n('超大')),
            ].indexed) ...[
              if (index > 0) SizedBox(width: Design.dz(11.67)),
              Expanded(
                child: ChoiceButton(
                  key: ValueKey('dock-size-${item.$1}'),
                  height: Design.controlHeight,
                  selected: c.appearance.dockSize == item.$1,
                  onPressed: () =>
                      c.setAppearance(c.appearance.copyWith(dockSize: item.$1)),
                  child: Text(l10n(item.$2),
                      style: TextStyle(fontSize: Design.dz(16))),
                ),
              ),
            ],
          ]),
          SizedBox(height: Design.dz(10)),
          const SettingsDivider(),
          SizedBox(height: Design.dz(8)),
          Row(
            children: [
              Text(
                l10n('底栏高度'),
                style: TextStyle(fontSize: Design.dz(13.5), color: s.muted),
              ),
              SizedBox(width: Design.dz(12)),
              for (final (index, item) in [
                ('standard', l10n('标准 (96px)')),
                ('tall', l10n('加高 (112px)')),
                ('oem', l10n('原车 (136px)')),
              ].indexed) ...[
                if (index > 0) SizedBox(width: Design.dz(8)),
                Expanded(
                  child: ChoiceButton(
                    key: ValueKey('dock-height-${item.$1}'),
                    kind: ChoiceKind.filled,
                    height: Design.compactControlHeight,
                    selected: c.appearance.dockHeight == item.$1,
                    onPressed: () => c.setAppearance(
                        c.appearance.copyWith(dockHeight: item.$1)),
                    child: Text(
                      item.$2,
                      style: TextStyle(fontSize: Design.dz(12.5)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
