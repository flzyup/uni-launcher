import 'package:flutter/material.dart';

import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'liquid_press.dart';
import 'liquid_material.dart';

/// 设计稿里设置页的四种「可选控件」形态。选中态是四套不同的画法，不是
/// 同一个样式换透明度——之前把这些混成一套，所以每页的选中态都跟稿子对不上。
///
/// | 形态 | 设计稿 | 未选中 | 选中 |
/// |---|---|---|---|
/// | [filled] | `.opt` `.chip` `.seg` | 白 6% 底 + 白 17% 描边 | **渐变实心**（acc-hi→acc-lo）+ 深色字 + 600 |
/// | [tinted] | `.tcar` `.pcol` `.fxcard` `.spcard` | 透明或白 5% 底 + 白 10~16% 描边 | accent 5% 底 + accent 85% 描边 + 一圈光 |
/// | [nav] | `.ss-nav .tb` | 透明 | accent 12% 底、无描边、accent 字 |
/// | [tile] | `.tile` `.cl-row` | 白 2% 底、无描边 | 同未选中（由内容自己表达选中） |
enum ChoiceKind { filled, tinted, nav, tile }

/// 设置页唯一的选择控件。三皮肤共用一套尺寸，配色按皮肤分派：
/// blueGlass 的选中态是四角短弧（[SurfaceStyle.selectionStyle]），
/// 走 OutlinedButton；暗夜是渐变实心/描边淡底，自绘 Container 才画得出来。
class ChoiceButton extends StatelessWidget {
  final bool selected;
  final VoidCallback? onPressed;
  final Widget child;
  final ChoiceKind kind;

  /// 高度 / 圆角 / 内边距都是设计稿画布单位（1600 宽），直接写 [Design.dz]。
  /// 传 null 表示由内容撑高（`.fxcard` / `.spcard` 这类卡片用）。
  final double? height;
  final double? radius;
  final EdgeInsetsGeometry? padding;
  final Alignment alignment;

  /// true = 按内容宽（`.chip` / `.opt` 这类塞进 Wrap 的小控件），
  /// false = 撑满给到的宽度（导航项、等分卡片）。
  final bool shrink;

  /// 未选中态覆盖：个别控件（`.pcol` 无底、`.tcar` 5% 底）不合默认值。
  final Color? fill;
  final Color? border;

  /// 选中态覆盖：`.pcol.on` 要 90% 描边，`.tcar.on` 只要 70%。
  final Color? selectedBorder;
  final Color? selectedFill;

  const ChoiceButton({
    super.key,
    required this.selected,
    required this.onPressed,
    required this.child,
    this.kind = ChoiceKind.filled,
    this.height = Design.controlHeight,
    this.radius,
    this.padding,
    this.alignment = Alignment.center,
    this.shrink = false,
    this.fill,
    this.border,
    this.selectedBorder,
    this.selectedFill,
  });

  /// 选中/未选中的文字色：实心渐变必须压深色（`.opt.on` 用的是 `--acc-d`），
  /// 描边淡底保持正文色，导航项用 accent。
  ///
  /// 静态是为了让调用方在自建子组件（导航项的图标 + 文字、卡片的标题行）时
  /// 取到**完全同一套**颜色，而不是各写一份 if。
  static Color foregroundOf(SurfaceStyle s, ChoiceKind kind, bool selected) {
    if (kind == ChoiceKind.tinted) return selected ? s.tintedText : s.text;
    if (kind == ChoiceKind.tile) return s.text;
    if (s.nocturne) {
      return switch (kind) {
        ChoiceKind.filled => selected ? s.accentText : s.text,
        ChoiceKind.tinted => selected ? s.selectedText : s.text,
        ChoiceKind.nav => selected ? s.selectedText : s.muted,
        ChoiceKind.tile => s.text,
      };
    }
    // 经典 / 蓝玻璃走 OutlinedButton 的 selectionStyle：底色与字色成对算好，
    // 这里只解出前景色，避免出现「实心底 + 同色字」。
    return s
            .selectionStyle(selected)
            .foregroundColor
            ?.resolve(const <WidgetState>{}) ??
        s.text;
  }

  Color foreground(SurfaceStyle s) => foregroundOf(s, kind, selected);

  FontWeight get weight =>
      selected && (kind == ChoiceKind.filled || kind == ChoiceKind.nav)
          ? FontWeight.w600
          : FontWeight.w400;

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final r = radius ?? 14.0;
    final pad = padding ?? EdgeInsets.symmetric(horizontal: Design.dz(14));
    if (!s.nocturne)
      return LiquidPress(
          enabled: onPressed != null, child: _classic(s, r, pad));
    final fg = onPressed == null ? s.disabled : foreground(s);
    final isFilled = kind == ChoiceKind.filled;
    final bg = selected
        ? (selectedFill ??
            switch (kind) {
              ChoiceKind.filled => null,
              ChoiceKind.tinted => s.accent.withValues(alpha: .05),
              ChoiceKind.nav => s.accent.withValues(alpha: .12),
              ChoiceKind.tile => s.text.withValues(alpha: .02),
            })
        : (fill ??
            switch (kind) {
              ChoiceKind.filled => s.text.withValues(alpha: .06),
              ChoiceKind.tinted => null,
              ChoiceKind.nav => null,
              ChoiceKind.tile => s.text.withValues(alpha: .02),
            });
    final side = selected
        ? switch (kind) {
            ChoiceKind.filled => BorderSide.none,
            ChoiceKind.tinted => BorderSide(
                color: selectedBorder ?? s.accent.withValues(alpha: .85)),
            _ => BorderSide.none,
          }
        : switch (kind) {
            ChoiceKind.nav || ChoiceKind.tile => BorderSide.none,
            _ => BorderSide(
                color: border ??
                    s.text.withValues(
                        alpha: kind == ChoiceKind.filled ? .17 : .10)),
          };
    final shadows = !selected || onPressed == null
        ? null
        : switch (kind) {
            // 实心选中态只留一层「隐隐的光」：贴下缘一点微光。
            //
            // 原来是 alpha .45 / blur 22 / offset 8——那已经是一块明显的光斑，
            // 摆在设置页里像按钮自己发光；而且 BoxShadow 的模糊是 raster 里的
            // 高斯，每重绘一次算一次。收到 .26 / 12 / 4 一半以下的面积，
            // 观感只剩贴着下缘的一层薄光，性能也顺带省了。
            ChoiceKind.filled => [
                BoxShadow(
                    color: s.accent.withValues(alpha: .26),
                    offset: Offset(0, Design.dz(4)),
                    blurRadius: Design.dz(12),
                    spreadRadius: -Design.dz(6)),
              ],
            ChoiceKind.tinted => [
                BoxShadow(
                    color: s.accent.withValues(alpha: .30),
                    blurRadius: 0,
                    spreadRadius: Design.dz(1)),
                BoxShadow(
                    color: s.accent.withValues(alpha: .40),
                    offset: Offset(0, Design.dz(14)),
                    blurRadius: Design.dz(34),
                    spreadRadius: -Design.dz(14)),
              ],
            _ => null,
          };
    final radiusValue = BorderRadius.circular(s.controlRadius * r / 14);
    return SizedBox(
        height: height == null ? null : Design.dz(height!),
        child: DecoratedBox(
            decoration: BoxDecoration(
                borderRadius: radiusValue,
                color: onPressed == null ? s.soft : bg,
                gradient: selected && isFilled && onPressed != null
                    ? s.accentFill
                    : null,
                border: side == BorderSide.none
                    ? null
                    : Border.fromBorderSide(side),
                boxShadow: shadows),
            child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                    borderRadius: radiusValue,
                    onTap: onPressed,
                    child: Padding(
                        padding: pad,
                        child: Align(
                            alignment: alignment,
                            widthFactor: shrink ? 1 : null,
                            heightFactor: shrink ? 1 : null,
                            child: DefaultTextStyle.merge(
                                style: TextStyle(
                                    color: fg,
                                    fontSize: Design.px(21),
                                    fontWeight: weight),
                                child: IconTheme.merge(
                                    data: IconThemeData(color: fg),
                                    child: child))))))));
  }

  /// 经典与液态玻璃皮肤走 OutlinedButton：保留 `controlRadius` 形状，
  /// 液态玻璃用 [LiquidMaterial] 光学层替代硬描边，经典保留主题令牌底色与描边。
  Widget _classic(SurfaceStyle s, double r, EdgeInsetsGeometry pad) {
    // 字色显式写进 DefaultTextStyle：OutlinedButton 只把前景色算在
    // ButtonStyle 里，`Text.style.color` 拿到的是 null，选中/未选中在
    // 组件树上看不出来（截图能对、契约测试对不上，改动一次就没人敢动了）。
    final fg = onPressed == null ? s.disabled : foregroundOf(s, kind, selected);
    final navUnselected = kind == ChoiceKind.nav && !selected;
    final button = OutlinedButton(
        onPressed: onPressed,
        style: (kind == ChoiceKind.tinted || kind == ChoiceKind.tile
                ? s.weakSelectionStyle(selected)
                : s.selectionStyle(selected))
            .copyWith(
                side: s.liquidGlass
                    ? WidgetStatePropertyAll(selected && kind != ChoiceKind.tile
                        ? BorderSide(
                            color: selectedBorder ??
                                s.accent.withValues(alpha: s.dark ? .76 : .70),
                            width: 1.2)
                        : BorderSide.none)
                    : navUnselected
                        ? const WidgetStatePropertyAll(BorderSide.none)
                        : null,
                backgroundColor: s.liquidGlass
                    ? WidgetStatePropertyAll(selected
                        ? (selectedFill ??
                            s.accent.withValues(
                                alpha: kind == ChoiceKind.filled
                                    ? (s.dark ? .24 : .18)
                                    : s.selectionTintOpacity))
                        : Colors.transparent)
                    : navUnselected
                        ? const WidgetStatePropertyAll(Colors.transparent)
                        : null,
                padding: WidgetStatePropertyAll(pad),
                minimumSize: const WidgetStatePropertyAll(Size.zero),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                alignment: alignment),
        child: DefaultTextStyle.merge(
            style: TextStyle(
                color: fg, fontSize: Design.px(21), fontWeight: weight),
            child:
                IconTheme.merge(data: IconThemeData(color: fg), child: child)));
    final buttonRadius = BorderRadius.circular(s.controlRadius);
    return SizedBox(
        height: height == null ? null : Design.dz(height!),
        child: s.liquidGlass && (kind != ChoiceKind.nav || selected)
            ? LiquidMaterial(
                radius: buttonRadius,
                shadow: false,
                child: button)
            : button);
  }
}

/// `.tbtn`：行尾的主题色文字动作（「时间轴 ›」「接管明细 ›」「查看全部 24 ›」）。
class DesignTextAction extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool chevron;
  const DesignTextAction(this.label,
      {super.key, this.onPressed, this.chevron = true});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final color = onPressed == null ? s.disabled : s.accent;
    return SizedBox(
        height: Design.compactControlHeight,
        child: LiquidPress(
            enabled: onPressed != null,
            child: TextButton(
                onPressed: onPressed,
                style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(label,
                      style: TextStyle(fontSize: Design.dz(15), color: color)),
                  if (chevron) ...[
                    SizedBox(width: Design.dz(4)),
                    Icon(Icons.chevron_right, size: Design.dz(16), color: color)
                  ]
                ]))));
  }
}

/// `.lbtn`：30 高的小胶囊按钮（「刷新连接」「授权媒体访问」「检查更新」）。
class DesignSmallAction extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  const DesignSmallAction(this.label, {super.key, this.icon, this.onPressed});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final enabled = onPressed != null;
    final color =
        enabled ? (s.liquidGlass ? s.tintedText : s.accent) : s.disabled;
    final button = OutlinedButton(
        onPressed: onPressed,
        style: s.weakSelectionStyle(false).copyWith(
            foregroundColor: WidgetStatePropertyAll(color),
            backgroundColor: s.nocturne
                ? WidgetStatePropertyAll(s.text.withValues(alpha: .04))
                : s.liquidGlass
                    ? const WidgetStatePropertyAll(Colors.transparent)
                    : null,
            side: s.liquidGlass
                ? const WidgetStatePropertyAll(BorderSide.none)
                : s.nocturne
                    ? WidgetStatePropertyAll(
                        BorderSide(color: s.text.withValues(alpha: .12)))
                    : null,
            padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 12)),
            minimumSize: const WidgetStatePropertyAll(Size.zero),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: Design.dz(17), color: color),
            SizedBox(width: Design.dz(6))
          ],
          Text(label, style: TextStyle(fontSize: Design.dz(15), color: color))
        ]));
    return SizedBox(
        height: Design.compactControlHeight,
        child: LiquidPress(
            enabled: enabled,
            child: s.liquidGlass
                ? LiquidMaterial(
                    radius: BorderRadius.circular(s.controlRadius),
                    shadow: false,
                    child: button)
                : button));
  }
}

/// `.blk .lb` / 表单行左标签：15 号、白 40%。
class DesignFieldLabel extends StatelessWidget {
  final String text;
  const DesignFieldLabel(this.text, {super.key});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Text(text,
        style: TextStyle(fontSize: Design.dz(15), color: s.muted));
  }
}

/// 设计稿的开关：`.sw` 46×26 胶囊 + 20 的圆滑块。三皮肤共用尺寸，按当前皮肤着色：
/// - 暗夜：开态用 `s.accentFill` 渐变，关态 12% 墨色底 + 10% 描边；
/// - 液态玻璃：外包 [LiquidMaterial] 光学层，开态半透主题色 + 亮边，关态透出玻璃底 + 镜面边；
/// - 经典：开态纯色 `s.accent`（不混暗夜渐变），关态 `s.soft` + `s.edge` 描边。
class DesignSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;
  const DesignSwitch(
      {super.key, required this.value, this.onChanged, this.semanticLabel});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final enabled = onChanged != null;
    // 圆点一律白色部件 + 投影，避免浅色模式下落成正文深色或暗夜开态变成深色黑洞。
    const knob = Colors.white;
    final trackRadius = Design.dz(Design.switchHeight / 2);
    final radius = BorderRadius.circular(trackRadius);
    final BoxDecoration trackDecoration;
    if (s.nocturne) {
      trackDecoration = BoxDecoration(
          gradient: value ? s.accentFill : null,
          color: value ? null : s.text.withValues(alpha: .12),
          border: value
              ? null
              : Border.all(color: s.text.withValues(alpha: .10)),
          borderRadius: radius);
    } else if (s.liquidGlass) {
      trackDecoration = BoxDecoration(
          color: value
              ? s.accent.withValues(alpha: s.dark ? .82 : .88)
              : Colors.transparent,
          border: Border.all(
              color: value
                  ? Colors.white.withValues(alpha: s.dark ? .34 : .60)
                  : (s.dark
                      ? Colors.white.withValues(alpha: .24)
                      : const Color(0xFF0F243C).withValues(alpha: .15))),
          borderRadius: radius);
    } else {
      trackDecoration = BoxDecoration(
          color: value ? s.accent : s.soft,
          border: value ? null : Border.all(color: s.edge),
          borderRadius: radius);
    }
    final track = Material(
        color: Colors.transparent,
        child: InkWell(
            borderRadius: radius,
            onTap: enabled ? () => onChanged!(!value) : null,
            child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: Design.dz(Design.switchWidth),
                height: Design.dz(Design.switchHeight),
                decoration: trackDecoration,
                child: AnimatedAlign(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    alignment:
                        value ? Alignment.centerRight : Alignment.centerLeft,
                    child: Padding(
                        padding: EdgeInsets.all(Design.dz(3)),
                        child: Container(
                            width: Design.dz(20),
                            height: Design.dz(20),
                            decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: knob,
                                boxShadow: [
                                  BoxShadow(
                                      color: Colors.black.withValues(
                                          alpha: s.dark ? .30 : .18),
                                      blurRadius: Design.dz(3),
                                      offset: Offset(0, Design.dz(1)))
                                ])))))));
    final control = Semantics(
        label: semanticLabel,
        toggled: value,
        enabled: enabled,
        button: true,
        child: Opacity(
            opacity: enabled ? 1 : .45,
            child: s.liquidGlass
                ? LiquidMaterial(radius: radius, shadow: false, child: track)
                : track));
    return LiquidPress(enabled: enabled, borderRadius: radius, child: control);
  }
}

/// 统一的小圆形/圆角图标按钮（弹窗关闭、返回键），按当前皮肤渲染。
class DesignCircleButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final BorderRadius? borderRadius;
  final Color? iconColor;
  final bool tooltip;
  const DesignCircleButton(
      {super.key,
      required this.icon,
      required this.label,
      this.onTap,
      required this.size,
      required this.iconSize,
      this.borderRadius,
      this.iconColor,
      this.tooltip = false});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final enabled = onTap != null;
    final radius = borderRadius ?? BorderRadius.circular(size / 2);
    final fg = !enabled
        ? s.disabled
        : (iconColor ??
            (s.nocturne ? s.text.withValues(alpha: .78) : s.text));
    final inner = Material(
        color: Colors.transparent,
        shape: borderRadius == null ? const CircleBorder() : null,
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            customBorder: borderRadius == null ? const CircleBorder() : null,
            borderRadius: borderRadius,
            onTap: onTap,
            highlightColor: s.accent.withValues(alpha: .24),
            hoverColor: s.accent.withValues(alpha: .08),
            focusColor: s.accent.withValues(alpha: .16),
            splashColor: s.accent.withValues(alpha: .16),
            overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
              if (states.contains(WidgetState.pressed)) {
                return s.accent.withValues(alpha: .24);
              }
              if (states.contains(WidgetState.focused)) {
                return s.accent.withValues(alpha: .16);
              }
              if (states.contains(WidgetState.hovered)) {
                return s.accent.withValues(alpha: .08);
              }
              return null;
            }),
            child: SizedBox(
                width: size,
                height: size,
                child: Center(child: Icon(icon, size: iconSize, color: fg)))));
    final Widget surface = s.liquidGlass
        ? LiquidMaterial(radius: radius, shadow: false, child: inner)
        : DecoratedBox(
            decoration: BoxDecoration(
                color: s.nocturne ? s.text.withValues(alpha: .06) : s.soft,
                border: Border.all(
                    color:
                        s.nocturne ? s.text.withValues(alpha: .09) : s.edge),
                borderRadius: radius),
            child: inner);
    final button = LiquidPress(
        enabled: enabled,
        borderRadius: radius,
        child: Semantics(
            button: true, enabled: enabled, label: label, child: surface));
    return tooltip ? Tooltip(message: label, child: button) : button;
  }
}

/// 统一的圆形主播放/暂停键，三套皮肤（暗夜渐变、液态玻璃光学层、经典实色）与
/// 统一的按下/悬停/涟漪反馈保持一致。
class DesignPlayButton extends StatelessWidget {
  final bool playing;
  final bool enabled;
  final VoidCallback? onTap;
  final double size;
  final double? iconSize;
  final bool strongGlow;
  final bool tooltip;

  const DesignPlayButton({
    super.key,
    required this.playing,
    required this.onTap,
    required this.size,
    this.enabled = true,
    this.iconSize,
    this.strongGlow = false,
    this.tooltip = true,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final active = enabled && onTap != null;
    final label = playing ? '暂停' : '播放';
    final radius = BorderRadius.circular(size / 2);
    final ink = Material(
      type: MaterialType.transparency,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: active ? onTap : null,
        highlightColor: s.accentText.withValues(alpha: .22),
        hoverColor: s.accentText.withValues(alpha: .08),
        focusColor: s.accentText.withValues(alpha: .16),
        splashColor: s.accentText.withValues(alpha: .16),
        overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.pressed)) {
            return s.accentText.withValues(alpha: .22);
          }
          if (states.contains(WidgetState.focused)) {
            return s.accentText.withValues(alpha: .16);
          }
          if (states.contains(WidgetState.hovered)) {
            return s.accentText.withValues(alpha: .08);
          }
          return null;
        }),
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child: Icon(
              playing ? Icons.pause : Icons.play_arrow,
              size: iconSize ?? size * .52,
              color: active ? s.accentText : s.disabled,
            ),
          ),
        ),
      ),
    );
    final Widget surface;
    if (s.liquidGlass) {
      surface = LiquidMaterial(
        radius: radius,
        shadow: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active
                ? s.accent.withValues(alpha: s.dark ? .84 : .92)
                : Colors.transparent,
            border: Border.all(
              color: Colors.white.withValues(
                alpha: active ? (s.dark ? .28 : .52) : .16,
              ),
            ),
          ),
          child: ink,
        ),
      );
    } else if (s.nocturne) {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: active ? s.accentFill : null,
          color: active ? null : s.soft,
          boxShadow: active
              ? [
                  if (strongGlow)
                    BoxShadow(
                      color: s.accent.withValues(alpha: .10),
                      spreadRadius: Design.px(5),
                    ),
                  BoxShadow(
                    color: s.accent.withValues(alpha: strongGlow ? .45 : .26),
                    offset:
                        strongGlow ? Offset(0, Design.px(16)) : Offset.zero,
                    blurRadius: strongGlow ? Design.px(38) : size * .34,
                    spreadRadius: strongGlow ? -Design.px(12) : -size * .1,
                  ),
                ]
              : null,
        ),
        child: ink,
      );
    } else {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? s.accent : s.soft,
        ),
        child: ink,
      );
    }
    final button = LiquidPress(
      enabled: active,
      borderRadius: radius,
      child: Semantics(
        button: true,
        enabled: active,
        label: label,
        child: surface,
      ),
    );
    return tooltip ? Tooltip(message: label, child: button) : button;
  }
}

/// 桌面卡片底部的统一动作按钮（外层保持 [OutlinedButton]，同时按当前皮肤应用对应样式与按压反馈）。
class DesignCardActionButton extends StatelessWidget {
  final Key? buttonKey;
  final Widget child;
  final VoidCallback? onPressed;
  final double height;
  final EdgeInsetsGeometry padding;
  final TextStyle? textStyle;

  const DesignCardActionButton({
    super.key,
    this.buttonKey,
    required this.child,
    required this.onPressed,
    required this.height,
    required this.padding,
    this.textStyle,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final enabled = onPressed != null;
    final button = OutlinedButton(
      key: buttonKey,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: Size.zero,
        padding: padding,
        textStyle: textStyle,
        backgroundColor: s.liquidGlass
            ? Colors.transparent
            : (s.nocturne ? s.text.withValues(alpha: .05) : null),
        side: s.liquidGlass
            ? BorderSide.none
            : (s.nocturne
                ? BorderSide(color: s.text.withValues(alpha: .12))
                : null),
      ),
      child: child,
    );
    return SizedBox(
      width: double.infinity,
      height: height,
      child: LiquidPress(
        enabled: enabled,
        child: s.liquidGlass
            ? LiquidMaterial(
                radius: BorderRadius.circular(s.controlRadius),
                shadow: false,
                child: button,
              )
            : button,
      ),
    );
  }
}

/// 统一的滑块未激活轨道色，按当前皮肤区分。
Color designSliderInactiveTrack(SurfaceStyle s) => s.nocturne
    ? s.text.withValues(alpha: .12)
    : s.liquidGlass
        ? s.text.withValues(alpha: s.dark ? .18 : .14)
        : s.edge;

/// 统一的胶囊滑块拇指（15×26）：暗夜走顶亮底柔渐变，经典走纯白+细边，液态玻璃走高光玻璃感。
class DesignSliderThumb extends SliderComponentShape {
  final SurfaceStyle style;
  const DesignSliderThumb(this.style);

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size(Design.dz(15), Design.dz(26));

  @override
  void paint(PaintingContext context, Offset center,
      {required Animation<double> activationAnimation,
      required Animation<double> enableAnimation,
      required bool isDiscrete,
      required TextPainter labelPainter,
      required RenderBox parentBox,
      required SliderThemeData sliderTheme,
      required TextDirection textDirection,
      required double value,
      required double textScaleFactor,
      required Size sizeWithOverflow}) {
    final w = Design.dz(15), h = Design.dz(26);
    final rect = Rect.fromCenter(center: center, width: w, height: h);
    final rrect =
        RRect.fromRectAndRadius(rect, Radius.circular(Design.dz(8)));
    final shadowAlpha = style.nocturne
        ? .55
        : style.dark
            ? .34
            : .18;
    context.canvas.drawRRect(
        rrect.shift(Offset(0, Design.dz(2))),
        Paint()
          ..color = Colors.black.withValues(alpha: shadowAlpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, Design.dz(4)));
    if (style.nocturne) {
      context.canvas.drawRRect(
          rrect,
          Paint()
            ..shader = const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFFFFFFFF), Color(0xFFE2EAE6)])
                .createShader(rect));
    } else if (style.liquidGlass) {
      context.canvas.drawRRect(
          rrect, Paint()..color = Colors.white.withValues(alpha: .94));
      context.canvas.drawRRect(
          rrect.deflate(.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = Colors.white.withValues(alpha: .85));
    } else {
      context.canvas.drawRRect(rrect, Paint()..color = Colors.white);
      context.canvas.drawRRect(
          rrect.deflate(.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = style.edge);
    }
  }
}

/// 设计稿的行：`.set-row`（58 高、底部分隔线）与 `.tile`（52 高卡片行）。
class SettingRow extends StatelessWidget {
  final String label;
  final String? note;
  final Widget? trailing;
  final Widget? leading;
  final VoidCallback? onTap;
  final bool tile;
  final double height;
  final bool divider;
  final int noteLines;

  /// 纵向内边距为零，行高由 [height] 控制；说明在标签下面 3。
  const SettingRow(
      {super.key,
      required this.label,
      this.note,
      this.trailing,
      this.leading,
      this.onTap,
      this.tile = false,
      this.height = 58,
      this.divider = true,
      this.noteLines = 2});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final content = Row(children: [
      if (leading != null) ...[
        SizedBox(width: Design.dz(tile ? 20 : 26), child: leading),
        SizedBox(width: Design.dz(tile ? 12 : 12))
      ],
      Expanded(
          child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: Design.dz(tile ? 16 : 15),
                    color: s.text.withValues(alpha: tile ? .78 : .82))),
            if (note != null)
              Padding(
                  padding: EdgeInsets.only(top: Design.dz(3)),
                  child: Text(note!,
                      maxLines: noteLines,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: Design.dz(tile ? 12.5 : 12),
                          color: s.muted)))
          ])),
      if (trailing != null) ...[SizedBox(width: Design.dz(12)), trailing!]
    ]);
    final row = SizedBox(height: Design.dz(height), child: content);
    if (tile) {
      // `.tile`：52 高小卡片，三皮肤各自走自己的容器材质。
      final radius = BorderRadius.circular(s.controlRadius);
      final inner = SizedBox(
          height: Design.dz(height),
          child: Padding(
              padding: EdgeInsets.symmetric(horizontal: Design.dz(15)),
              child: content));
      final Widget interactive = onTap == null
          ? inner
          : Material(
              color: Colors.transparent,
              child: InkWell(
                  onTap: onTap, borderRadius: radius, child: inner));
      final Widget box = s.liquidGlass
          ? LiquidMaterial(radius: radius, shadow: false, child: interactive)
          : DecoratedBox(
              decoration: BoxDecoration(
                  color: s.nocturne ? s.text.withValues(alpha: .02) : s.soft,
                  borderRadius: radius,
                  border: Border.all(
                      color: s.nocturne
                          ? s.text.withValues(alpha: .07)
                          : s.edge)),
              child: interactive);
      return Padding(
          padding: EdgeInsets.only(bottom: Design.dz(6)),
          child: LiquidPress(enabled: onTap != null, child: box));
    }
    final dividerColor = s.nocturne
        ? s.text.withValues(alpha: .055)
        : s.edge.withValues(alpha: s.liquidGlass ? .45 : .7);
    final withLine = divider
        ? DecoratedBox(
            decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: dividerColor))),
            child: row)
        : row;
    if (onTap == null) return withLine;
    return InkWell(onTap: onTap, child: withLine);
  }
}
