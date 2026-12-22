import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../model/card_layout.dart';
import '../theme/launcher_theme.dart';
import '../theme/design_tokens.dart';
import 'card_content.dart';
import 'card_glyph.dart';
import 'choice_button.dart';
import 'clock_weather_card.dart';
import 'glass_surface.dart';
import 'launcher_dialog.dart';
import 'liquid_material.dart';
import 'liquid_press.dart';
import 'scroll_edge_fade.dart';
import 'uni_icon.dart';
import '../l10n/uni_l10n.dart';

part 'card_editor_sheet.dart';

class EditableCard extends StatefulWidget {
  final LauncherCard card;
  final LauncherController controller;
  final double unitX, unitY;
  final void Function(LauncherCard card, bool resize, Offset globalPosition)?
      onPlacementStart;
  const EditableCard(
      {super.key,
      required this.card,
      required this.controller,
      required this.unitX,
      required this.unitY,
      this.onPlacementStart});
  @override
  State<EditableCard> createState() => _EditableCardState();
}

class _EditableCardState extends State<EditableCard> {
  void start(bool resize, Offset globalPosition) {
    final c = widget.controller;
    if (!c.editing) {
      c.beginEdit();
      // The edit strip changes the grid's origin and cell height. Measure only
      // after its first layout, retaining the same physical pointer position.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && c.editing)
          widget.onPlacementStart?.call(widget.card, resize, globalPosition);
      });
    } else {
      widget.onPlacementStart?.call(widget.card, resize, globalPosition);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller,
        s = SurfaceStyle.of(context),
        card = widget.card;
    return GestureDetector(
        onLongPressStart: (d) => start(false, d.globalPosition),
        child: LiquidPress(
            // Keep live embedded maps free of whole-card touch spotlights and
            // press scaling; they interfere with map gestures and bake a white
            // wash into the fullscreen return snapshot.
            enabled: !c.editing && s.liquidOpticsMotion && card.type != 'nav',
            borderRadius: BorderRadius.circular(s.radius),
            scaleAmount: .012,
            child: GlassSurface(
                padding: EdgeInsets.zero,
                // 零界关掉分界线后，相邻卡片靠色阶分开，不能落成同一块底色。
                tone: s.zeroEdge
                    ? ((card.type == 'music' ||
                            ((card.x ~/ 4) + (card.y ~/ 3)).isOdd)
                        ? SurfaceTone.soft
                        : SurfaceTone.normal)
                    : SurfaceTone.normal,
                // 只有桌面卡片要卡底压暗带；面板、弹窗、设置块不要。
                card: true,
                // 音乐卡里的频谱叠在玻璃上。实时采样会让整屏跟着音柱闪。
                sampleBackdrop: card.type != 'music',
                glow: s.cardGlow(card.type),
                borderColor: c.editing ? s.accent.withValues(alpha: .72) : null,
                child: Stack(children: [
                  // Zero-shift in-place edit mode: CardContent always stays at top: 0
                  // so entering edit mode never shifts or compresses card layouts.
                  Positioned.fill(
                      child: RepaintBoundary(
                          child: ClipRect(
                              child: IgnorePointer(
                                  ignoring: c.editing,
                                  child: CardContent(
                                      card: card, controller: c))))),
                  if (c.editing && s.zeroEdge) ...[
                    Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: Design.px(28),
                        child: Row(children: [
                          _DeleteCardAction(card: card, controller: c),
                          Expanded(
                              child: GestureDetector(
                                  key: ValueKey('move-${card.id}'),
                                  behavior: HitTestBehavior.opaque,
                                  onPanStart: (d) =>
                                      start(false, d.globalPosition),
                                  onPanUpdate: (_) {},
                                  child: DecoratedBox(
                                      decoration: BoxDecoration(
                                          color: s.soft,
                                          border: Border(
                                              left: BorderSide(
                                                  color: s.zeroEdgeHairline
                                                      ? s.edge
                                                      : s.accent),
                                              right: BorderSide(
                                                  color: s.zeroEdgeHairline
                                                      ? s.edge
                                                      : s.accent),
                                              bottom: BorderSide(
                                                  color: s.accent,
                                                  width: s.zeroEdgeHairline
                                                      ? 1
                                                      : 2))),
                                      child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            UniIcon('move',
                                                color: s.accent,
                                                size: Design.px(15)),
                                            SizedBox(width: Design.px(6)),
                                            Text('${card.w} × ${card.h}',
                                                style: TextStyle(
                                                    color: s.text,
                                                    fontSize: Design.px(13),
                                                    fontWeight:
                                                        FontWeight.w600)),
                                          ])))),
                          _EditCardBadge(
                              card: card,
                              onTap: () => editCard(context, c, card)),
                        ])),
                    Positioned(
                        bottom: 0,
                        right: 0,
                        width: Design.px(32),
                        height: Design.px(32),
                        child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            key: ValueKey('resize-${card.id}'),
                            onPanStart: (d) => start(true, d.globalPosition),
                            onPanUpdate: (_) {},
                            child: DecoratedBox(
                                decoration: BoxDecoration(
                                    color: s.soft,
                                    border: Border(
                                        top: BorderSide(
                                            color: s.zeroEdgeHairline
                                                ? s.edge
                                                : s.accent),
                                        left: BorderSide(
                                            color: s.zeroEdgeHairline
                                                ? s.edge
                                                : s.accent))),
                                child: Center(
                                    child: UniIcon('resize',
                                        size: Design.px(16),
                                        color: s.accent))))),
                  ] else if (c.editing) ...[
                    // Top-left floating delete badge
                    Positioned(
                        top: Design.px(10),
                        left: Design.px(10),
                        child: _DeleteCardAction(card: card, controller: c)),
                    // Top-center floating drag pill (preserves move-<id> pan target
                    // while leaving the card body free for horizontal page swipes)
                    Positioned(
                        top: Design.px(10),
                        left: Design.px(56),
                        right: Design.px(56),
                        child: Center(
                            child: GestureDetector(
                                key: ValueKey('move-${card.id}'),
                                behavior: HitTestBehavior.opaque,
                                onPanStart: (d) =>
                                    start(false, d.globalPosition),
                                onPanUpdate: (_) {},
                                child: Container(
                                    height: Design.px(36),
                                    padding: EdgeInsets.symmetric(
                                        horizontal: Design.px(12)),
                                    decoration: BoxDecoration(
                                        color: s.strong.withValues(alpha: .82),
                                        borderRadius: BorderRadius.circular(
                                            s.controlRadius),
                                        border: Border.all(
                                            color:
                                                s.edge.withValues(alpha: .85))),
                                    child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          UniIcon('move',
                                              color: s.accent,
                                              size: Design.px(17)),
                                          SizedBox(width: Design.px(6)),
                                          Text('${card.w} × ${card.h}',
                                              style: TextStyle(
                                                  color: s.text,
                                                  fontSize: Design.px(13.5),
                                                  fontWeight: FontWeight.w500)),
                                        ]))))),
                    // Top-right floating edit button
                    Positioned(
                        top: Design.px(10),
                        right: Design.px(10),
                        child: _EditCardBadge(
                            card: card,
                            onTap: () => editCard(context, c, card))),
                    Positioned(
                        bottom: 0,
                        right: 0,
                        width: Design.px(64),
                        height: Design.px(64),
                        child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            key: ValueKey('resize-${card.id}'),
                            onPanStart: (d) => start(true, d.globalPosition),
                            onPanUpdate: (_) {},
                            child: Align(
                                alignment: Alignment.bottomRight,
                                child: Container(
                                    width: Design.px(40),
                                    height: Design.px(40),
                                    decoration: BoxDecoration(
                                        color: s.nocturne
                                            ? s.accent.withValues(alpha: .20)
                                            : s.strong.withValues(alpha: .80),
                                        border: Border.all(
                                            color: s.nocturne
                                                ? s.accent
                                                    .withValues(alpha: .48)
                                                : s.edge.withValues(alpha: .8)),
                                        borderRadius: BorderRadius.only(
                                            topLeft: Radius.circular(
                                                s.controlRadius))),
                                    child: Center(
                                        child: UniIcon('resize',
                                            size: Design.px(21),
                                            color: s.nocturne
                                                ? s.accent
                                                : s.text.withValues(alpha: .85))))))),
                  ]
                ]))));
  }
}

class _EditCardBadge extends StatelessWidget {
  final LauncherCard card;
  final VoidCallback onTap;
  const _EditCardBadge({required this.card, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final dim = s.zeroEdge ? Design.px(28) : Design.px(36);
    return Tooltip(
        message: l10n('编辑${l10n(card.title)}'),
        child: Semantics(
            button: true,
            label: l10n('编辑${l10n(card.title)}'),
            child: Material(
                color: s.zeroEdge ? s.soft : s.strong.withValues(alpha: .84),
                shape: RoundedRectangleBorder(
                    borderRadius: s.zeroEdge
                        ? BorderRadius.zero
                        : BorderRadius.circular(s.controlRadius),
                    side: BorderSide(
                        color: s.zeroEdge
                            ? (s.zeroEdgeHairline ? s.edge : s.accent)
                            : s.edge.withValues(alpha: .85))),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                    onTap: onTap,
                    child: SizedBox.square(
                        dimension: dim,
                        child: Icon(Icons.edit_outlined,
                            size: Design.px(18), color: s.text))))));
  }
}

class _DeleteCardAction extends StatelessWidget {
  final LauncherCard card;
  final LauncherController controller;
  const _DeleteCardAction({required this.card, required this.controller});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final dim = s.zeroEdge ? Design.px(28) : Design.px(36);
    return Tooltip(
        message: l10n('删除${l10n(card.title)}'),
        child: LiquidPress(
            child: Semantics(
                button: true,
                label: l10n('删除${l10n(card.title)}'),
                child: Material(
                    color: const Color(0xFFE05252),
                    shape: RoundedRectangleBorder(
                        borderRadius: s.zeroEdge
                            ? BorderRadius.zero
                            : BorderRadius.circular(s.controlRadius),
                        side: BorderSide(
                            color: s.zeroEdge
                                ? (s.zeroEdgeHairline
                                    ? s.edge
                                    : const Color(0xFFFF5D6C))
                                : Colors.white.withValues(alpha: .35))),
                    elevation: s.zeroEdge ? 0 : 2,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                        key: ValueKey('delete-${card.id}'),
                        onTap: () {
                          controller.remove(card.id);
                          showLauncherToast(context, l10n('卡片已移除'));
                        },
                        child: SizedBox.square(
                            dimension: dim,
                            child: Icon(Icons.remove_rounded,
                                size: Design.px(22), color: Colors.white)))))));
  }
}
