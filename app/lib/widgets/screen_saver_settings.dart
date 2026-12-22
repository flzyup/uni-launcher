import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../l10n/uni_l10n.dart';
import '../model/screen_saver.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'setting_block.dart';

/// Settings panel block for automatic idle screensaver configuration.
class ScreenSaverSettingsBlock extends StatelessWidget {
  final LauncherController controller;
  const ScreenSaverSettingsBlock({super.key, required this.controller});

  void _update(ScreenSaverConfig next) {
    controller.setAppearance(controller.appearance.copyWith(screenSaver: next));
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final cfg = controller.appearance.screenSaver;

    return SettingBlock(
      title: l10n('屏保模式'),
      trailing: DesignSmallAction(
        l10n('立即预览'),
        key: const ValueKey('screensaver-preview'),
        onPressed: () => controller.requestScreenSaverPreview(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingRow(
            label: l10n('自动屏保'),
            trailing: DesignSwitch(
              key: const ValueKey('screensaver-enabled'),
              value: cfg.enabled,
              onChanged: (v) => _update(cfg.copyWith(enabled: v)),
            ),
          ),
          SettingRow(
            label: l10n('屏保样式'),
            divider: false,
            trailing: Text(
              l10n(ScreenSaverConfig.modeLabel(cfg.mode)),
              style: TextStyle(fontSize: Design.dz(13), color: s.muted),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: Design.dz(4), bottom: Design.dz(12)),
            child: Wrap(
              spacing: Design.dz(8),
              runSpacing: Design.dz(8),
              children: [
                for (final mode in ScreenSaverConfig.modes)
                  ChoiceButton(
                    key: ValueKey('screensaver-mode-chip-$mode'),
                    kind: ChoiceKind.filled,
                    height: 36,
                    radius: 10,
                    shrink: true,
                    selected: cfg.mode == mode,
                    onPressed: () => _update(cfg.copyWith(
                      mode: mode,
                      dimPercent: ScreenSaverConfig.defaultDimForMode(mode),
                    )),
                    child: Text(
                      l10n(ScreenSaverConfig.modeLabel(mode)),
                      style: TextStyle(fontSize: Design.dz(13)),
                    ),
                  ),
              ],
            ),
          ),
          const SettingsDivider(),
          if (cfg.mode == ScreenSaverConfig.modeSpectrumText) ...[
            SettingRow(
              label: l10n('频谱上的文字'),
              trailing: Wrap(
                spacing: Design.dz(6),
                children: [
                  ChoiceButton(
                    key: const ValueKey('screensaver-spectrum-source-lyrics'),
                    kind: ChoiceKind.filled,
                    height: 32,
                    radius: 9,
                    shrink: true,
                    selected: !cfg.spectrumUsesCustomText,
                    onPressed: () => _update(cfg.copyWith(
                      spectrumTextSource:
                          ScreenSaverConfig.spectrumTextSourceLyrics,
                    )),
                    child: Text(
                      l10n('歌词'),
                      style: TextStyle(fontSize: Design.dz(12.5)),
                    ),
                  ),
                  ChoiceButton(
                    key: const ValueKey('screensaver-spectrum-source-custom'),
                    kind: ChoiceKind.filled,
                    height: 32,
                    radius: 9,
                    shrink: true,
                    selected: cfg.spectrumUsesCustomText,
                    onPressed: () => _update(cfg.copyWith(
                      spectrumTextSource:
                          ScreenSaverConfig.spectrumTextSourceCustom,
                    )),
                    child: Text(
                      l10n('自定义文字'),
                      style: TextStyle(fontSize: Design.dz(12.5)),
                    ),
                  ),
                ],
              ),
            ),
            if (cfg.spectrumUsesCustomText)
              _SpectrumTextField(
                value: cfg.spectrumText,
                onChanged: (v) => _update(cfg.copyWith(spectrumText: v)),
              ),
          ],
          if (cfg.mode == ScreenSaverConfig.modeWallpaperClock) ...[
            SettingRow(
              label: l10n('壁纸时钟样式'),
              divider: false,
              trailing: Text(
                l10n(ScreenSaverConfig.clockStyleLabel(cfg.clockStyle)),
                style: TextStyle(fontSize: Design.dz(13), color: s.muted),
              ),
            ),
            Padding(
              padding: EdgeInsets.only(top: Design.dz(4), bottom: Design.dz(12)),
              child: Wrap(
                spacing: Design.dz(8),
                runSpacing: Design.dz(8),
                children: [
                  for (final style in ScreenSaverConfig.clockStyles)
                    ChoiceButton(
                      key: ValueKey('screensaver-clock-style-$style'),
                      kind: ChoiceKind.filled,
                      height: 36,
                      radius: 10,
                      shrink: true,
                      selected: cfg.clockStyle == style,
                      onPressed: () => _update(cfg.copyWith(clockStyle: style)),
                      child: Text(
                        l10n(ScreenSaverConfig.clockStyleLabel(style)),
                        style: TextStyle(fontSize: Design.dz(13)),
                      ),
                    ),
                ],
              ),
            ),
            const SettingsDivider(),
            if (ScreenSaverConfig.isNeonClockStyle(cfg.clockStyle))
              SettingRow(
                label: l10n('时钟配色'),
                trailing: Wrap(
                  spacing: Design.dz(6),
                  children: [
                    for (final pal in ScreenSaverConfig.clockPalettes)
                      ChoiceButton(
                        key: ValueKey('screensaver-clock-palette-$pal'),
                        kind: ChoiceKind.filled,
                        height: 32,
                        radius: 9,
                        shrink: true,
                        selected: cfg.clockPalette == pal,
                        onPressed: () =>
                            _update(cfg.copyWith(clockPalette: pal)),
                        child: Text(
                          l10n(ScreenSaverConfig.clockPaletteLabel(pal)),
                          style: TextStyle(fontSize: Design.dz(12.5)),
                        ),
                      ),
                  ],
                ),
              ),
          ],
          SettingRow(
            label: l10n('等待时间'),
            trailing: Wrap(
              spacing: Design.dz(6),
              runSpacing: Design.dz(6),
              children: [
                for (final sec in ScreenSaverConfig.timeoutSecondsOptions)
                  ChoiceButton(
                    key: ValueKey(
                        'screensaver-timeout-${sec < 60 ? '${sec}s' : '${sec ~/ 60}'}'),
                    kind: ChoiceKind.filled,
                    height: 32,
                    radius: 9,
                    shrink: true,
                    selected: cfg.effectiveTimeoutSeconds == sec,
                    onPressed: () =>
                        _update(cfg.copyWith(timeoutSeconds: sec)),
                    child: Text(
                      l10n(ScreenSaverConfig.timeoutLabel(sec)),
                      style: TextStyle(fontSize: Design.dz(12.5)),
                    ),
                  ),
              ],
            ),
          ),
          SettingRow(
            label: l10n('导航引导时不进入屏保'),
            trailing: DesignSwitch(
              key: const ValueKey('screensaver-pause-nav'),
              value: cfg.pauseDuringNavigation,
              onChanged: (v) => _update(cfg.copyWith(pauseDuringNavigation: v)),
            ),
          ),
          SettingRow(
            label: l10n('进入前 3-2-1 动效倒计时'),
            trailing: DesignSwitch(
              key: const ValueKey('screensaver-countdown'),
              value: cfg.countdownEnabled,
              onChanged: (v) => _update(cfg.copyWith(countdownEnabled: v)),
            ),
          ),
          SettingRow(
            label: l10n('遮罩压暗'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: Design.dz(150),
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: Design.dz(6),
                      activeTrackColor: s.accent,
                      inactiveTrackColor: designSliderInactiveTrack(s),
                      thumbColor: Colors.white,
                      overlayShape: SliderComponentShape.noOverlay,
                      thumbShape: DesignSliderThumb(s),
                      trackShape: const RoundedRectSliderTrackShape(),
                    ),
                    child: Slider(
                      key: const ValueKey('screensaver-dim-slider'),
                      value: cfg.dimPercent.toDouble(),
                      min: 0,
                      max: 80,
                      divisions: 16,
                      onChanged: (v) =>
                          _update(cfg.copyWith(dimPercent: v.round())),
                    ),
                  ),
                ),
                SizedBox(
                  width: Design.dz(42),
                  child: Text(
                    '${cfg.dimPercent}%',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: Design.dz(12.5),
                      color: s.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SettingRow(
            label: l10n('防烧屏微移'),
            trailing: DesignSwitch(
              key: const ValueKey('screensaver-burnin-shift'),
              value: cfg.burnInShift,
              onChanged: (v) => _update(cfg.copyWith(burnInShift: v)),
            ),
          ),
          SettingRow(
            label: l10n('时钟显示当前音乐'),
            divider: false,
            trailing: DesignSwitch(
              key: const ValueKey('screensaver-show-media'),
              value: cfg.showMediaOnClock,
              onChanged: (v) => _update(cfg.copyWith(showMediaOnClock: v)),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpectrumTextField extends StatefulWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const _SpectrumTextField({required this.value, required this.onChanged});

  @override
  State<_SpectrumTextField> createState() => _SpectrumTextFieldState();
}

class _SpectrumTextFieldState extends State<_SpectrumTextField> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(covariant _SpectrumTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _controller.text) {
      final sel = _controller.selection;
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: sel.isValid && sel.end <= widget.value.length
            ? sel
            : TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: Design.dz(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('screensaver-spectrum-text-field'),
            controller: _controller,
            maxLength: 48,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            enableSuggestions: true,
            autocorrect: false,
            onChanged: widget.onChanged,
            style: TextStyle(fontSize: Design.dz(14), color: s.text),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              hintText: ScreenSaverConfig.defaultSpectrumText,
              hintStyle: TextStyle(color: s.muted, fontSize: Design.dz(13)),
            ),
          ),
        ],
      ),
    );
  }
}
