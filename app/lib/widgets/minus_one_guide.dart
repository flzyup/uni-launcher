import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/contrast.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'glass_surface.dart';
import 'launcher_dialog.dart';
import '../l10n/uni_l10n.dart';

/// Holds live-shell [GlobalKey] anchors for the Negative-One spotlight tutorial.
///
/// Instantiated only by [LauncherShell] (never inside Settings' live desktop
/// preview) so keys remain unique across the widget tree.
class MinusOneGuideAnchors {
  final GlobalKey heroStageKey = GlobalKey(debugLabel: 'minus1-guide-hero');
  final GlobalKey vehicleBrandKey =
      GlobalKey(debugLabel: 'minus1-guide-vehicle-brand');
  final GlobalKey dockShortcutsKey =
      GlobalKey(debugLabel: 'minus1-guide-dock-shortcuts');
  final GlobalKey uniMenuKey = GlobalKey(debugLabel: 'minus1-guide-uni-menu');
  final GlobalKey modeSwitcherKey = GlobalKey(debugLabel: 'minus1-guide-mode');
  final GlobalKey compactStripKey = GlobalKey(debugLabel: 'minus1-guide-strip');
  final GlobalKey defaultPageButtonKey =
      GlobalKey(debugLabel: 'minus1-guide-default-page');
}

/// Provides [MinusOneGuideAnchors] to live desktop widgets.
///
/// Subtrees such as Settings' live desktop preview shadow this scope with
/// `anchors: null` so preview copies never claim live [GlobalKey]s.
class MinusOneGuideScope extends InheritedWidget {
  final MinusOneGuideAnchors? anchors;
  const MinusOneGuideScope({
    super.key,
    required this.anchors,
    required super.child,
  });

  static MinusOneGuideAnchors? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MinusOneGuideScope>()?.anchors;

  @override
  bool updateShouldNotify(MinusOneGuideScope oldWidget) =>
      !identical(anchors, oldWidget.anchors);
}

class _GuideStepSpec {
  final String badge;
  final String title;
  final String body;
  final IconData icon;
  final bool calloutAbove;
  const _GuideStepSpec({
    required this.badge,
    required this.title,
    required this.body,
    required this.icon,
    this.calloutAbove = false,
  });
}

const _guideSteps = <_GuideStepSpec>[
  _GuideStepSpec(
    badge: '负一屏入门',
    title: '长按壁纸进入就地编辑',
    body: '长按空白处开启编辑，不遮挡壁纸',
    icon: Icons.touch_app_rounded,
  ),
  _GuideStepSpec(
    badge: '手势显隐',
    title: '四指弹开抓拢 / 双击显隐组件',
    body: '弹开或双击收起组件看壁纸；3D 车模一并收起，时间、日期和星期保留',
    icon: Icons.pinch_rounded,
  ),
  _GuideStepSpec(
    badge: '车辆信息',
    title: '点击左上角里程查看车辆',
    body: '显示车辆俯视图与车辆信息',
    icon: Icons.directions_car_rounded,
  ),
  _GuideStepSpec(
    badge: '底栏快捷',
    title: '底栏快捷应用入口',
    body: '点击底栏图标打开应用，收拢时点网格展开',
    icon: Icons.apps_rounded,
    calloutAbove: true,
  ),
  _GuideStepSpec(
    badge: '快捷编辑',
    title: '长按编辑底栏快捷应用',
    body: '长按底栏快捷图标，或从 UNI 菜单增删排序',
    icon: Icons.tune_rounded,
    calloutAbove: true,
  ),
  _GuideStepSpec(
    badge: '中心氛围',
    title: '自由切换壁纸中心展示',
    body: '一键切换纯壁纸、3D车模、悬浮歌词与频谱。长按车模可换车型与车漆',
    icon: Icons.auto_awesome_rounded,
  ),
  _GuideStepSpec(
    badge: '紧凑卡片',
    title: '拖动排序与自定义底部卡片',
    body: '拖动调序，「-」移除，「+」添加（最多 4 张）',
    icon: Icons.dashboard_customize_rounded,
    calloutAbove: true,
  ),
  _GuideStepSpec(
    badge: '默认桌面',
    title: '一键设置默认桌面',
    body: '设为默认后，开机与按 HOME 直达此屏',
    icon: Icons.home_rounded,
  ),
];

/// Full-canvas spotlight mask tutorial for the Negative-One wallpaper desktop.
class MinusOneGuideOverlay extends StatefulWidget {
  final LauncherController controller;
  final MinusOneGuideAnchors anchors;
  const MinusOneGuideOverlay({
    super.key,
    required this.controller,
    required this.anchors,
  });

  @override
  State<MinusOneGuideOverlay> createState() => _MinusOneGuideOverlayState();
}

class _MinusOneGuideOverlayState extends State<MinusOneGuideOverlay>
    with SingleTickerProviderStateMixin {
  final _overlayKey = GlobalKey();
  late final AnimationController _transition = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1,
  );

  Rect? _fromRect;
  Rect? _targetRect;
  double _fromRadius = 28;
  double _targetRadius = 28;
  int _lastMeasuredStep = -1;
  bool _lastMeasuredEditing = false;
  int _pendingStep = -1;
  bool _pendingEditing = false;
  bool _measureScheduled = false;
  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _scheduleMeasure(animate: false);
  }

  @override
  void didUpdateWidget(covariant MinusOneGuideOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    _maybeScheduleForCurrentState();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _maybeScheduleForCurrentState();
  }

  void _maybeScheduleForCurrentState() {
    final step = widget.controller.minusOneGuideStep;
    final editing = widget.controller.editing;
    if (step == _lastMeasuredStep && editing == _lastMeasuredEditing) return;
    if (_measureScheduled &&
        step == _pendingStep &&
        editing == _pendingEditing) {
      return;
    }
    _scheduleMeasure(animate: true);
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    _transition.dispose();
    super.dispose();
  }

  void _scheduleMeasure({required bool animate}) {
    _pendingStep = widget.controller.minusOneGuideStep;
    _pendingEditing = widget.controller.editing;
    _measureScheduled = true;
    _settleTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      _measureTarget(animate: animate);
      // Newly mounted edit-mode controls (mode switcher, default page pill)
      // complete layout on the frame after entering edit mode; run one follow-up
      // pass to guarantee exact alignment.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _measureTarget(animate: false);
      });
    });
    // On real head units, initial page-stack transitions (~260ms) may still be
    // settling on frame 1–2; re-measure once settled so spotlight never locks
    // onto an intermediate off-center transform.
    _settleTimer = Timer(const Duration(milliseconds: 340), () {
      if (mounted) _measureTarget(animate: false);
    });
  }

  Rect? _rectOf(GlobalKey key, Size canvas) {
    final overlayBox =
        _overlayKey.currentContext?.findRenderObject() as RenderBox?;
    final targetBox = key.currentContext?.findRenderObject() as RenderBox?;
    if (overlayBox == null ||
        targetBox == null ||
        !overlayBox.hasSize ||
        !targetBox.hasSize) {
      return null;
    }
    final topLeft =
        overlayBox.globalToLocal(targetBox.localToGlobal(Offset.zero));
    final bottomRight = overlayBox.globalToLocal(
        targetBox.localToGlobal(targetBox.size.bottomRight(Offset.zero)));
    final rect = Rect.fromPoints(topLeft, bottomRight);
    if (rect.width <= 1 || rect.height <= 1) return null;
    // Reject rects still translated offscreen during a page transition.
    if (rect.right <= Design.px(8) ||
        rect.left >= canvas.width - Design.px(8) ||
        rect.bottom <= Design.px(8) ||
        rect.top >= canvas.height - Design.px(8)) {
      return null;
    }
    return rect;
  }

  Rect _clampToCanvas(Rect rect, Size canvas) {
    final padX = Design.px(8);
    final padY = Design.px(4);
    final maxW = math.max(Design.px(40), canvas.width - padX * 2);
    final maxH = math.max(Design.px(32), canvas.height - padY * 2);
    final w = math.min(rect.width, maxW);
    final h = math.min(rect.height, maxH);
    final left = rect.left.clamp(padX, canvas.width - padX - w).toDouble();
    final top = rect.top.clamp(padY, canvas.height - padY - h).toDouble();
    return Rect.fromLTWH(left, top, w, h);
  }

  (Rect, double) _computeSpotlight(Size canvas, SurfaceStyle s) {
    final step = widget.controller.minusOneGuideStep;
    final a = widget.anchors;
    Rect clamp(Rect r) => _clampToCanvas(r, canvas);
    switch (step) {
      case 0:
        final hero = _rectOf(a.heroStageKey, canvas);
        final heroCentered = hero != null &&
            hero.left >= 0 &&
            hero.right <= canvas.width &&
            (hero.center.dx - canvas.width / 2).abs() <= canvas.width * .12;
        final center = Offset(
          heroCentered ? hero.center.dx : canvas.width / 2,
          hero?.center.dy ?? canvas.height * .40,
        );
        final w = math.min(Design.px(440), canvas.width * .38);
        final h = math.min(Design.px(236), (hero?.height ?? 440) * .56);
        return (
          clamp(Rect.fromCenter(center: center, width: w, height: h)),
          Design.px(36),
        );
      case 1:
        final hero = _rectOf(a.heroStageKey, canvas);
        final heroCentered = hero != null &&
            hero.left >= 0 &&
            hero.right <= canvas.width &&
            (hero.center.dx - canvas.width / 2).abs() <= canvas.width * .12;
        final center = Offset(
          heroCentered ? hero.center.dx : canvas.width / 2,
          hero?.center.dy ?? canvas.height * .40,
        );
        final w = math.min(Design.px(750), canvas.width * .56);
        final h = math.min(Design.px(250), (hero?.height ?? 440) * .58);
        return (
          clamp(Rect.fromCenter(center: center, width: w, height: h)),
          Design.px(36),
        );
      case 2:
        final brand = _rectOf(a.vehicleBrandKey, canvas);
        if (brand != null) {
          return (
            clamp(Rect.fromLTRB(
              brand.left - Design.px(14),
              brand.top - Design.px(10),
              brand.right + Design.px(14),
              brand.bottom + Design.px(10),
            )),
            Design.px(999),
          );
        }
        return (
          clamp(Rect.fromLTWH(
            Design.px(124),
            Design.px(10),
            Design.px(220),
            Design.px(44),
          )),
          Design.px(999),
        );
      case 3:
        final shortcutsRect = _rectOf(a.dockShortcutsKey, canvas);
        final uniRect = _rectOf(a.uniMenuKey, canvas);
        final ctrlRadius = s.controlRadius + Design.px(2);
        final target = shortcutsRect ?? uniRect;
        if (target != null) {
          return (
            clamp(Rect.fromLTRB(
              target.left - Design.px(8),
              target.top - Design.px(8),
              target.right + Design.px(8),
              target.bottom + Design.px(8),
            )),
            ctrlRadius,
          );
        }
        // GlobalDock renders in an external overlay window just below `canvas.height`.
        // Anchor a bottom-edge beacon right above the dock shortcut area so the
        // callout arrow points directly onto the live dock icons below.
        final count = widget.controller.dockShortcutApps.length;
        final double left;
        final double right;
        if (count > 0) {
          final visibleCount = count.clamp(1, 4);
          final w = Design.px(visibleCount * 46 + (visibleCount - 1) * 18);
          right = (canvas.width - Design.px(72))
              .clamp(Design.px(40), canvas.width - Design.px(8));
          left = (right - w - Design.px(16))
              .clamp(Design.px(8), right - Design.px(40));
        } else {
          right = canvas.width - Design.px(8);
          left = canvas.width - Design.px(78);
        }
        return (
          Rect.fromLTRB(left, canvas.height - Design.px(3), right, canvas.height),
          Design.px(2),
        );
      case 4:
        final shortcutsRect = _rectOf(a.dockShortcutsKey, canvas);
        final uniRect = _rectOf(a.uniMenuKey, canvas);
        final ctrlRadius = s.controlRadius + Design.px(2);
        if (shortcutsRect != null && uniRect != null) {
          return (
            clamp(Rect.fromLTRB(
              math.min(shortcutsRect.left, uniRect.left) - Design.px(8),
              math.min(shortcutsRect.top, uniRect.top) - Design.px(8),
              math.max(shortcutsRect.right, uniRect.right) + Design.px(8),
              math.max(shortcutsRect.bottom, uniRect.bottom) + Design.px(8),
            )),
            ctrlRadius,
          );
        }
        final target = shortcutsRect ?? uniRect;
        if (target != null) {
          return (
            clamp(Rect.fromLTRB(
              target.left - Design.px(8),
              target.top - Design.px(8),
              target.right + Design.px(8),
              target.bottom + Design.px(8),
            )),
            ctrlRadius,
          );
        }
        final count = widget.controller.dockShortcutApps.length;
        final double left;
        final double right = canvas.width - Design.px(8);
        if (count > 0) {
          final visibleCount = count.clamp(1, 4);
          final w = Design.px(visibleCount * 46 + (visibleCount - 1) * 18);
          left = (canvas.width - Design.px(80) - w - Design.px(8))
              .clamp(Design.px(8), right - Design.px(60));
        } else {
          left = canvas.width - Design.px(78);
        }
        return (
          Rect.fromLTRB(left, canvas.height - Design.px(3), right, canvas.height),
          Design.px(2),
        );
      case 5:
        final pill = _rectOf(a.modeSwitcherKey, canvas);
        final ctrlRadius = s.controlRadius + Design.px(4);
        if (pill != null) {
          return (
            clamp(Rect.fromLTRB(
              pill.left - Design.px(10),
              pill.top - Design.px(8),
              pill.right + Design.px(10),
              pill.bottom + Design.px(8),
            )),
            ctrlRadius,
          );
        }
        return (
          clamp(Rect.fromCenter(
            center: Offset(canvas.width / 2, Design.px(106)),
            width: Design.px(560),
            height: Design.px(56),
          )),
          ctrlRadius,
        );
      case 6:
        final strip = _rectOf(a.compactStripKey, canvas);
        if (strip != null &&
            strip.left >= -Design.px(12) &&
            strip.right <= canvas.width + Design.px(12)) {
          return (
            clamp(strip.inflate(Design.px(10))),
            math.max(Design.px(22), s.radius + Design.px(6)),
          );
        }
        return (
          clamp(Rect.fromLTWH(
            Design.px(22),
            canvas.height - Design.px(266),
            canvas.width - Design.px(44),
            Design.px(178),
          )),
          math.max(Design.px(22), s.radius + Design.px(6)),
        );
      case 7:
      default:
        final btn = _rectOf(a.defaultPageButtonKey, canvas);
        final ctrlRadius = s.controlRadius + Design.px(4);
        if (btn != null) {
          return (
            clamp(Rect.fromLTRB(
              btn.left - Design.px(8),
              btn.top - Design.px(6),
              btn.right + Design.px(8),
              btn.bottom + Design.px(6),
            )),
            ctrlRadius,
          );
        }
        return (
          clamp(Rect.fromLTWH(
            canvas.width - Design.px(560),
            Design.px(6),
            Design.px(164),
            Design.px(52),
          )),
          ctrlRadius,
        );
    }
  }

  void _measureTarget({required bool animate}) {
    final box = _overlayKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final s = SurfaceStyle.of(context);
    final (nextRect, nextRadius) = _computeSpotlight(box.size, s);
    final step = widget.controller.minusOneGuideStep;
    final editing = widget.controller.editing;
    final changed = _targetRect == null ||
        (nextRect.left - _targetRect!.left).abs() > .5 ||
        (nextRect.top - _targetRect!.top).abs() > .5 ||
        (nextRect.width - _targetRect!.width).abs() > .5 ||
        (nextRect.height - _targetRect!.height).abs() > .5 ||
        (nextRadius - _targetRadius).abs() > .5;
    _lastMeasuredStep = step;
    _lastMeasuredEditing = editing;
    if (!changed) return;

    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (animate && _targetRect != null && !reducedMotion) {
      _fromRect = _currentRect();
      _fromRadius = _currentRadius();
      _targetRect = nextRect;
      _targetRadius = nextRadius;
      _transition.forward(from: 0);
    } else {
      setState(() {
        _fromRect = nextRect;
        _targetRect = nextRect;
        _fromRadius = nextRadius;
        _targetRadius = nextRadius;
        _transition.value = 1;
      });
    }
  }

  Rect _currentRect() {
    final target = _targetRect ?? Rect.zero;
    final from = _fromRect ?? target;
    final t = Curves.easeOutCubic.transform(_transition.value);
    return Rect.lerp(from, target, t) ?? target;
  }

  double _currentRadius() {
    final t = Curves.easeOutCubic.transform(_transition.value);
    return _fromRadius + (_targetRadius - _fromRadius) * t;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = SurfaceStyle.of(context);
    final step = c.minusOneGuideStep.clamp(0, _guideSteps.length - 1);
    final spec = _guideSteps[step];

    return LayoutBuilder(
      key: _overlayKey,
      builder: (context, constraints) {
        final canvas = Size(constraints.maxWidth, constraints.maxHeight);
        final fallback =
            _targetRect == null ? _computeSpotlight(canvas, s) : null;
        final badge = step == 0
            ? IgnorePointer(
                child: RepaintBoundary(
                  child: _LongPressHintBadge(accent: s.accent),
                ),
              )
            : step == 1
                ? IgnorePointer(
                    child: RepaintBoundary(
                      child: _ImmersiveGestureHintBadge(accent: s.accent),
                    ),
                  )
                : null;
        return GestureDetector(
          key: const ValueKey('minus1-guide-overlay'),
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          onLongPress: () {},
          child: AnimatedBuilder(
            animation: _transition,
            builder: (context, _) {
              final cutout =
                  _targetRect != null ? _currentRect() : fallback!.$1;
              final radius =
                  _targetRect != null ? _currentRadius() : fallback!.$2;
              final clampedRadius = math.min(
                radius,
                math.min(cutout.width, cutout.height) / 2,
              );
              final cardWidth =
                  math.min(Design.px(620), canvas.width - Design.px(72));
              final margin = Design.px(36);
              final gap = Design.px(20);
              final preferredLeft = cutout.center.dx - cardWidth / 2;
              final cardLeft = preferredLeft
                  .clamp(margin, canvas.width - margin - cardWidth)
                  .toDouble();
              final arrowX = (cutout.center.dx - cardLeft)
                  .clamp(Design.px(44), cardWidth - Design.px(44))
                  .toDouble();

              final card = RepaintBoundary(
                child: _GuideCalloutCard(
                  controller: c,
                  step: step,
                  spec: spec,
                  width: cardWidth,
                  arrowX: arrowX,
                  arrowAtBottom: spec.calloutAbove,
                ),
              );

              return Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _SpotlightMaskPainter(
                        cutout: cutout,
                        radius: clampedRadius,
                        accent: s.accent,
                      ),
                    ),
                  ),
                  if (badge != null)
                    Positioned.fromRect(rect: cutout, child: badge),
                  Positioned(
                    left: cardLeft,
                    top: spec.calloutAbove ? null : cutout.bottom + gap,
                    bottom: spec.calloutAbove
                        ? (canvas.height - cutout.top) + gap
                        : null,
                    width: cardWidth,
                    child: card,
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _LongPressHintBadge extends StatelessWidget {
  final Color accent;
  const _LongPressHintBadge({required this.accent});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: Design.px(34),
          vertical: Design.px(20),
        ),
        decoration: BoxDecoration(
          color: const Color(0xEC0A111C),
          borderRadius: BorderRadius.circular(Design.px(24)),
          border: Border.all(color: accent.withValues(alpha: .55), width: 1.4),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .42),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: Design.px(102),
              height: Design.px(102),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.withValues(alpha: .16),
                border:
                    Border.all(color: accent.withValues(alpha: .72), width: 2.2),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: .28),
                    blurRadius: 24,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Center(
                child: Icon(
                  Icons.touch_app_rounded,
                  size: Design.px(50),
                  color: Colors.white,
                ),
              ),
            ),
            SizedBox(height: Design.px(14)),
            Text(
              l10n('长按空白壁纸'),
              style: TextStyle(
                fontSize: Design.px(19),
                fontWeight: FontWeight.w600,
                color: Colors.white,
                letterSpacing: Design.px(.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImmersiveGestureHintBadge extends StatelessWidget {
  final Color accent;
  const _ImmersiveGestureHintBadge({required this.accent});

  Widget _card(Widget diagram, String title, String detail, {Key? key}) =>
      Container(
        key: key,
        padding: EdgeInsets.symmetric(
            horizontal: Design.px(24), vertical: Design.px(16)),
        decoration: BoxDecoration(
          color: const Color(0xF00A111C),
          borderRadius: BorderRadius.circular(Design.px(20)),
          border: Border.all(color: accent.withValues(alpha: .55), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .40),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: Design.px(136),
              height: Design.px(88),
              child: diagram,
            ),
            SizedBox(height: Design.px(10)),
            Text(l10n(title),
              style: TextStyle(
                fontSize: Design.px(18),
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            SizedBox(height: Design.px(3)),
            Text(l10n(detail),
              style: TextStyle(
                fontSize: Design.px(14),
                color: Colors.white.withValues(alpha: .76),
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Wrap(
        spacing: Design.px(18),
        runSpacing: Design.px(14),
        alignment: WrapAlignment.center,
        children: [
          _card(
            CustomPaint(
              painter: _FourFingerGesturePainter(spread: true, accent: accent),
            ),
            l10n('四指弹开'),
            l10n('隐藏歌词与卡片'),
            key: const ValueKey('minus1-gesture-spread'),
          ),
          _card(
            CustomPaint(
              painter: _FourFingerGesturePainter(spread: false, accent: accent),
            ),
            l10n('四指抓拢'),
            l10n('恢复歌词与卡片'),
            key: const ValueKey('minus1-gesture-pinch'),
          ),
          _card(
            CustomPaint(
              painter: _DoubleTapGesturePainter(accent: accent),
            ),
            l10n('双击壁纸'),
            l10n('快速显隐切换'),
            key: const ValueKey('minus1-gesture-double-tap'),
          ),
        ],
      ),
    );
  }
}

/// Draws 4 stylized fingertips arranged around the center with directional
/// arrows indicating outward spread (`四指弹开`) or inward pinch (`四指抓拢`).
class _FourFingerGesturePainter extends CustomPainter {
  final bool spread;
  final Color accent;
  const _FourFingerGesturePainter({
    required this.spread,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final unit = math.min(size.width, size.height);

    // Subtle center focus ring: faint dashed/soft guide for spread, crisp target for pinch.
    canvas.drawCircle(
      center,
      unit * (spread ? .11 : .085),
      Paint()
        ..color = accent.withValues(alpha: spread ? .24 : .45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    if (!spread) {
      canvas.drawCircle(
        center,
        unit * .032,
        Paint()..color = accent.withValues(alpha: .85),
      );
    }

    // Four natural finger angles: thumb bottom-left, index top-left, middle top-center-right, ring right.
    const angles = <double>[
      -2.42, // top-left finger
      -1.36, // upper-middle finger
      -0.36, // right-upper finger
      2.22, // bottom-left thumb
    ];
    final fingerLen = unit * (spread ? .15 : .18);
    final fingerRadius = unit * .062;

    for (final angle in angles) {
      final dir = Offset(math.cos(angle), math.sin(angle));
      final tipDist = unit * (spread ? .13 : .39);
      final tipCenter = center + dir * tipDist;
      final tailCenter = tipCenter + dir * fingerLen;

      _drawFinger(canvas, tipCenter, tailCenter, angle, fingerRadius);

      if (spread) {
        // Outward arrow starts just beyond the finger tail so it never overlaps the finger body.
        final arrowStart = center + dir * (unit * .34);
        final arrowEnd = center + dir * (unit * .53);
        _drawArrow(canvas, arrowStart, arrowEnd, accent, unit);
      } else {
        // Inward arrow travels from just inside the fingertip toward the center target.
        final arrowStart = center + dir * (unit * .30);
        final arrowEnd = center + dir * (unit * .13);
        _drawArrow(canvas, arrowStart, arrowEnd, accent, unit);
      }
    }
  }

  void _drawFinger(
    Canvas canvas,
    Offset tip,
    Offset tail,
    double angle,
    double radius,
  ) {
    final len = (tail - tip).distance;
    canvas.save();
    canvas.translate(tip.dx, tip.dy);
    canvas.rotate(angle);

    // Finger body extending from tip (0,0) outward along +X (`len`).
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(-radius, -radius, len + radius, radius * 2),
      Radius.circular(radius),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.white.withValues(alpha: .92),
            Colors.white.withValues(alpha: .28),
          ],
        ).createShader(bodyRect.outerRect),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..color = Colors.white.withValues(alpha: .42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    // Fingernail pad near tip so it unmistakably reads as a fingertip.
    final nailRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(radius * .28, 0),
        width: radius * 1.05,
        height: radius * 1.02,
      ),
      Radius.circular(radius * .48),
    );
    canvas.drawRRect(
      nailRect,
      Paint()..color = accent.withValues(alpha: .35),
    );

    // Touch contact dot.
    canvas.drawCircle(
      Offset(-radius * .15, 0),
      radius * .34,
      Paint()..color = accent.withValues(alpha: .95),
    );
    canvas.restore();
  }

  void _drawArrow(
    Canvas canvas,
    Offset start,
    Offset end,
    Color color,
    double unit,
  ) {
    final delta = end - start;
    if (delta.distance < 2) return;
    final dir = delta / delta.distance;
    final perp = Offset(-dir.dy, dir.dx);
    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawLine(start, end, linePaint);

    final head = unit * .085;
    final path = Path()
      ..moveTo(end.dx - dir.dx * head + perp.dx * head * .65,
          end.dy - dir.dy * head + perp.dy * head * .65)
      ..lineTo(end.dx, end.dy)
      ..lineTo(end.dx - dir.dx * head - perp.dx * head * .65,
          end.dy - dir.dy * head - perp.dy * head * .65);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _FourFingerGesturePainter old) =>
      old.spread != spread || old.accent != accent;
}

class _DoubleTapGesturePainter extends CustomPainter {
  final Color accent;
  const _DoubleTapGesturePainter({required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final unit = math.min(size.width, size.height);
    final tapPoint = Offset(size.width * .46, size.height * .42);

    // Double ripple rings around the tap point.
    canvas.drawCircle(
      tapPoint,
      unit * .17,
      Paint()
        ..color = accent.withValues(alpha: .85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1,
    );
    canvas.drawCircle(
      tapPoint,
      unit * .29,
      Paint()
        ..color = accent.withValues(alpha: .44)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7,
    );

    // Stylized index fingertip approaching tap point from bottom-right.
    final angle = 0.85;
    final radius = unit * .085;
    final len = unit * .34;
    canvas.save();
    canvas.translate(tapPoint.dx + unit * .06, tapPoint.dy + unit * .06);
    canvas.rotate(angle);
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(-radius, -radius, len + radius, radius * 2),
      Radius.circular(radius),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.white.withValues(alpha: .94),
            Colors.white.withValues(alpha: .32),
          ],
        ).createShader(bodyRect.outerRect),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..color = Colors.white.withValues(alpha: .45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    canvas.drawCircle(
      Offset(-radius * .12, 0),
      radius * .35,
      Paint()..color = accent,
    );
    canvas.restore();

    // Small "×2" badge at top-right of the tap point.
    final tp = TextPainter(
      text: TextSpan(
        text: '×2',
        style: TextStyle(
          fontSize: unit * .21,
          fontWeight: FontWeight.w700,
          color: accent,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(size.width * .66, size.height * .16));
    tp.dispose();
  }

  @override
  bool shouldRepaint(covariant _DoubleTapGesturePainter old) =>
      old.accent != accent;
}

class _GuideCalloutCard extends StatelessWidget {
  final LauncherController controller;
  final int step;
  final _GuideStepSpec spec;
  final double width;
  final double arrowX;
  final bool arrowAtBottom;

  const _GuideCalloutCard({
    required this.controller,
    required this.step,
    required this.spec,
    required this.width,
    required this.arrowX,
    required this.arrowAtBottom,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final isLast = step == _guideSteps.length - 1;
    final minusOneIsDefault = controller.defaultPageIndex == -1;
    final currentDefaultLabel =
        controller.pageLabel(controller.defaultPageIndex);
    final arrowHeight = Design.px(11);
    final cardSurfaceColor = s.dark
        ? const Color(0xEB101925)
        : const Color(0xF5F7FAFE);

    final arrow = SizedBox(
      width: width,
      height: arrowHeight,
      child: CustomPaint(
        painter: _CalloutArrowPainter(
          arrowX: arrowX,
          pointDown: arrowAtBottom,
          fill: cardSurfaceColor,
          border: s.accent.withValues(alpha: .55),
        ),
      ),
    );

    final cardBody = GlassSurface(
      key: ValueKey('minus1-guide-step-$step'),
      sheet: true,
      radius: Design.px(24),
      borderColor: s.accent.withValues(alpha: .55),
      padding: EdgeInsets.fromLTRB(
        Design.px(28),
        Design.px(22),
        Design.px(28),
        Design.px(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: Design.px(13),
                  vertical: Design.px(5),
                ),
                decoration: BoxDecoration(
                  color: s.accent.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(Design.px(999)),
                  border: Border.all(color: s.accent.withValues(alpha: .42)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(spec.icon, size: Design.px(17), color: s.accent),
                    SizedBox(width: Design.px(7)),
                    Text(
                      l10n('步骤 ${step + 1} / ${_guideSteps.length} · ${l10n(spec.badge)}'),
                      style: TextStyle(
                        fontSize: Design.px(14.5),
                        fontWeight: FontWeight.w600,
                        color: s.accent,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              TextButton(
                key: const ValueKey('minus1-guide-skip'),
                style: TextButton.styleFrom(
                  foregroundColor: s.muted,
                  minimumSize: Size(0, Design.px(36)),
                  padding: EdgeInsets.symmetric(
                      horizontal: Design.px(12), vertical: Design.px(4)),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () =>
                    controller.dismissMinusOneGuide(markSeen: true),
                child: Text(
                  l10n('跳过引导'),
                  style: TextStyle(fontSize: Design.px(15.5)),
                ),
              ),
            ],
          ),
          SizedBox(height: Design.px(14)),
          Text(l10n(step == 4 && controller.dockShortcutApps.isEmpty
                ? l10n('自定义底栏快捷应用')
                : spec.title),
            style: TextStyle(
              fontSize: Design.px(26),
              fontWeight: FontWeight.w600,
              color: s.text,
              height: 1.25,
            ),
          ),
          SizedBox(height: Design.px(8)),
          Text(l10n(controller.dockShortcutApps.isEmpty && step == 3
                ? l10n('打开右侧 UNI 菜单即可添加底栏快捷应用')
                : controller.dockShortcutApps.isEmpty && step == 4
                    ? l10n('在 UNI 菜单「快捷应用」中勾选增删与排序')
                    : spec.body),
            style: TextStyle(
              fontSize: Design.px(17),
              color: s.text.withValues(alpha: .78),
              height: 1.4,
            ),
          ),
          if (isLast) ...[
            SizedBox(height: Design.px(12)),
            Container(
              padding: EdgeInsets.symmetric(
                  horizontal: Design.px(14), vertical: Design.px(9)),
              decoration: BoxDecoration(
                color: s.accent.withValues(alpha: .10),
                borderRadius: BorderRadius.circular(Design.px(12)),
                border: Border.all(color: s.accent.withValues(alpha: .26)),
              ),
              child: Row(
                children: [
                  Icon(
                    minusOneIsDefault
                        ? Icons.check_circle_rounded
                        : Icons.home_outlined,
                    size: Design.px(18),
                    color: s.accent,
                  ),
                  SizedBox(width: Design.px(8)),
                  Expanded(
                    child: Text(l10n(minusOneIsDefault
                          ? l10n('当前默认：负一屏')
                          : l10n('当前默认：$currentDefaultLabel')),
                      style: TextStyle(
                        fontSize: Design.px(15),
                        color: s.text.withValues(alpha: .88),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          SizedBox(height: Design.px(20)),
          Row(
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < _guideSteps.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      margin: EdgeInsets.only(right: Design.px(6)),
                      width: i == step ? Design.px(24) : Design.px(8),
                      height: Design.px(8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(Design.px(999)),
                        color: i == step
                            ? s.accent
                            : s.muted.withValues(alpha: .38),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              if (step > 0) ...[
                OutlinedButton(
                  key: const ValueKey('minus1-guide-prev'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: s.text,
                    side: BorderSide(color: s.edge),
                    minimumSize: Size(0, Design.px(44)),
                    padding: EdgeInsets.symmetric(horizontal: Design.px(18)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Design.px(12)),
                    ),
                  ),
                  onPressed: controller.previousMinusOneGuideStep,
                  child: Text(l10n('上一步'), style: TextStyle(fontSize: Design.px(15.5))),
                ),
                SizedBox(width: Design.px(10)),
              ],
              if (isLast && !minusOneIsDefault) ...[
                OutlinedButton(
                  key: const ValueKey('minus1-guide-set-default'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: s.accent,
                    side: BorderSide(color: s.accent.withValues(alpha: .72)),
                    minimumSize: Size(0, Design.px(44)),
                    padding: EdgeInsets.symmetric(horizontal: Design.px(18)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Design.px(12)),
                    ),
                  ),
                  onPressed: () async {
                    await controller.setMinusOneDefaultAndFinishGuide();
                    if (context.mounted) {
                      showLauncherToast(context, l10n('已将「负一屏」设为默认主屏'));
                    }
                  },
                  child: Text(
                    l10n('将负一屏设为默认'),
                    style: TextStyle(
                      fontSize: Design.px(15.5),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                SizedBox(width: Design.px(10)),
              ],
              FilledButton(
                key: ValueKey(
                    isLast ? 'minus1-guide-finish' : 'minus1-guide-next'),
                style: FilledButton.styleFrom(
                  backgroundColor: s.accent,
                  foregroundColor: foregroundOn(s.accent),
                  minimumSize: Size(0, Design.px(44)),
                  padding: EdgeInsets.symmetric(horizontal: Design.px(22)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Design.px(12)),
                  ),
                ),
                onPressed: isLast
                    ? () => controller.dismissMinusOneGuide(markSeen: true)
                    : controller.nextMinusOneGuideStep,
                child: Text(l10n(isLast
                      ? l10n('开始使用')
                      : (step == LauncherController.minusOneGuideFirstEditStep - 1
                          ? l10n('下一步 · 进入编辑')
                          : l10n('下一步'))),
                  style: TextStyle(
                    fontSize: Design.px(15.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: arrowAtBottom ? [cardBody, arrow] : [arrow, cardBody],
    );
  }
}

class _SpotlightMaskPainter extends CustomPainter {
  final Rect cutout;
  final double radius;
  final Color accent;
  const _SpotlightMaskPainter({
    required this.cutout,
    required this.radius,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (cutout.height <= Design.px(6)) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0xBC050A12),
      );
      final glowRect = Rect.fromLTRB(
        cutout.left,
        math.max(0, size.height - Design.px(24)),
        cutout.right,
        size.height,
      );
      canvas.drawRect(
        glowRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              accent.withValues(alpha: .34),
              Colors.transparent,
            ],
          ).createShader(glowRect),
      );
      final bar = RRect.fromRectAndRadius(
        Rect.fromLTRB(
          cutout.left,
          size.height - Design.px(4),
          cutout.right,
          size.height,
        ),
        Radius.circular(Design.px(2)),
      );
      canvas.drawRRect(
        bar,
        Paint()..color = accent.withValues(alpha: .95),
      );
      return;
    }

    final rrect = RRect.fromRectAndRadius(cutout, Radius.circular(radius));
    final scrim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(rrect);

    canvas.drawPath(
      scrim,
      Paint()..color = const Color(0xBC050A12),
    );

    // Soft outer halo + crisp accent spotlight ring around the cutout.
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..color = accent.withValues(alpha: .28),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = accent.withValues(alpha: .94),
    );
  }

  @override
  bool shouldRepaint(covariant _SpotlightMaskPainter oldDelegate) =>
      oldDelegate.cutout != cutout ||
      oldDelegate.radius != radius ||
      oldDelegate.accent != accent;
}

class _CalloutArrowPainter extends CustomPainter {
  final double arrowX;
  final bool pointDown;
  final Color fill;
  final Color border;
  const _CalloutArrowPainter({
    required this.arrowX,
    required this.pointDown,
    required this.fill,
    required this.border,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final halfW = Design.px(11);
    final path = Path();
    if (pointDown) {
      path
        ..moveTo(arrowX - halfW, 0)
        ..lineTo(arrowX, size.height)
        ..lineTo(arrowX + halfW, 0)
        ..close();
    } else {
      path
        ..moveTo(arrowX - halfW, size.height)
        ..lineTo(arrowX, 0)
        ..lineTo(arrowX + halfW, size.height)
        ..close();
    }
    canvas.drawPath(path, Paint()..color = fill);
    final stroke = Path();
    if (pointDown) {
      stroke
        ..moveTo(arrowX - halfW, 0)
        ..lineTo(arrowX, size.height)
        ..lineTo(arrowX + halfW, 0);
    } else {
      stroke
        ..moveTo(arrowX - halfW, size.height)
        ..lineTo(arrowX, 0)
        ..lineTo(arrowX + halfW, size.height);
    }
    canvas.drawPath(
      stroke,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = border,
    );
  }

  @override
  bool shouldRepaint(covariant _CalloutArrowPainter oldDelegate) =>
      oldDelegate.arrowX != arrowX ||
      oldDelegate.pointDown != pointDown ||
      oldDelegate.fill != fill ||
      oldDelegate.border != border;
}
