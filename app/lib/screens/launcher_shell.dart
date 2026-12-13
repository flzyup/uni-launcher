import 'dart:convert';
import 'package:flutter/material.dart';
import '../platform/native_gateway.dart';
import '../controller/launcher_controller.dart';
import '../widgets/desktop.dart';
import '../widgets/card_content.dart' show mapOf;
import '../widgets/native_slice_builder.dart';
import '../widgets/scene_background.dart';
import '../theme/design_tokens.dart';
import '../widgets/bottom_dock.dart';
import '../widgets/recent_tasks_panel.dart';
import '../widgets/liquid_material.dart';
import '../widgets/minus_one_guide.dart';
import '../widgets/showroom_vehicle_info.dart';
import '../theme/launcher_theme.dart';
import 'settings_screen.dart';
import '../ota/update_controller.dart';
import '../ota/update_ui.dart';

class LauncherShell extends StatefulWidget {
  final LauncherController controller;
  const LauncherShell({super.key, required this.controller});
  @override
  State<LauncherShell> createState() => _LauncherShellState();
}

class _LauncherShellState extends State<LauncherShell> {
  // Rebuilds used to report geometry on every controller notification; the
  // payload only changes when the layout, page or overlay state does.
  String? _sentViewport;
  final _guideAnchors = MinusOneGuideAnchors();
  late final UpdateController update = UpdateController();
  @override
  void initState() {
    super.initState();
    widget.controller.onOpenRecentsRequested = _openFallbackRecents;
    if (widget.controller.gateway is AndroidGateway) {
      update.onAvailable = () {
        if (mounted) showUpdateDialog(context, update);
      };
      update.initialize();
    }
  }

  void _openFallbackRecents() {
    if (!mounted) return;
    widget.controller.presentGlobalPanel('recents').then((handled) {
      if (handled || !mounted) return;
      showDialog<void>(
        context: context,
        builder: (_) => Dialog.fullscreen(
          child: RecentTasksPanel(controller: widget.controller),
        ),
      );
    });
  }

  late final ValueNotifier<double> pagePosition = ValueNotifier(
      widget.controller.stackIndexOf(widget.controller.page).toDouble());
  LauncherController get controller => widget.controller;

  void _reportViewport(String metrics) {
    if (metrics == _sentViewport) return;
    _sentViewport = metrics;
    AndroidGateway.methods
        .invokeMethod<void>('viewport', metrics)
        .catchError((Object _) {});
  }

  @override
  void dispose() {
    update.dispose();
    pagePosition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 根组件把 Shell 建成了 AnimatedBuilder 的 child（只建一次），所以这里自己
    // 订阅 controller：遥测变化只重建 Scaffold 以下的树，不再从 MaterialApp 重来。
    return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) controller.back();
        },
        child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => Scaffold(
                // The car's decor already reserves the OEM control bar. Its inset
                // reports fluctuate when an ActivityView gains focus; never apply
                // that inset a second time to the desktop or move the dock for it.
                resizeToAvoidBottomInset: false,
                body: SceneBackground(
                  appearance: controller.appearance,
                  forceOverlay: controller.settings,
                  protectText: true,
                  child: SafeArea(
                      top: false,
                      bottom: false,
                      child: LayoutBuilder(builder: (context, box) {
                        final scale = box.maxWidth / Design.canvasWidth;
                        final nativeHeight = (controller
                                .native.value['viewportHeightPx'] as num?)
                            ?.toDouble();
                        final height = nativeHeight != null && nativeHeight > 0
                            ? (nativeHeight /
                                    MediaQuery.devicePixelRatioOf(context))
                                .clamp(0.0, box.maxHeight)
                            : box.maxHeight;
                        if (controller.gateway is AndroidGateway) {
                          final metrics = jsonEncode({
                            'width': box.maxWidth,
                            'maxHeight': box.maxHeight,
                            'height': height,
                            'nativeHeightPx': nativeHeight,
                            'dpr': MediaQuery.devicePixelRatioOf(context),
                            'page': controller.page,
                            'settings': controller.settings
                          });
                          final pending = metrics;
                          WidgetsBinding.instance.addPostFrameCallback(
                              (_) => _reportViewport(pending));
                        }
                        return Align(
                            alignment: Alignment.topCenter,
                            child: SizedBox(
                                width: box.maxWidth,
                                height: height,
                                child: FittedBox(
                                    fit: BoxFit.fill,
                                    child: SizedBox(
                                        width: Design.canvasWidth,
                                        height: height / scale,
                                        child: MinusOneGuideScope(
                                          anchors: _guideAnchors,
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              Column(children: [
                                                Header(
                                                    controller: controller,
                                                    position: pagePosition),
                                                Expanded(
                                                    child: ValueListenableBuilder<
                                                            bool>(
                                                        valueListenable: controller
                                                            .showroomInfoMode,
                                                        builder: (context,
                                                            infoOpen, _) {
                                                          final overlayVisible =
                                                              infoOpen &&
                                                                  (controller
                                                                              .page !=
                                                                          LauncherController
                                                                              .showroomPage ||
                                                                      controller
                                                                          .settings);
                                                          return Stack(
                                                              fit: StackFit
                                                                  .expand,
                                                              children: [
                                                                IgnorePointer(
                                                                    ignoring: controller
                                                                            .settings ||
                                                                        overlayVisible,
                                                                    child: AnimatedOpacity(
                                                                        opacity: (controller
                                                                                    .settings ||
                                                                                overlayVisible)
                                                                            ? 0
                                                                            : 1,
                                                                        // Liquid panels sample wallpaper immediately;
                                                                        // fading desktop cards beneath them changes
                                                                        // the material during the page reveal.
                                                                        duration: SurfaceStyle.of(context)
                                                                                .liquidGlass
                                                                            ? Duration
                                                                                .zero
                                                                            : const Duration(
                                                                                milliseconds: 180),
                                                                        child: NativeSliceBuilder(
                                                                            valueListenable: controller
                                                                                .native,
                                                                            select:
                                                                                (state) {
                                                                              final panel = mapOf(state['globalDock'])['panel'];
                                                                              return panel == 'apps' || panel == 'recents';
                                                                            },
                                                                            builder:
                                                                                (context, state) {
                                                                              final panel = mapOf(state['globalDock'])['panel'];
                                                                              final coveredByFullPanel = panel == 'apps' || panel == 'recents';
                                                                              return TickerMode(
                                                                                  enabled: !controller.settings && !coveredByFullPanel,
                                                                                  child: Desktop(controller: controller, position: pagePosition));
                                                                            }))),
                                                                IgnorePointer(
                                                                    ignoring: !controller
                                                                            .settings ||
                                                                        overlayVisible,
                                                                    child: AnimatedOpacity(
                                                                        opacity: overlayVisible
                                                                            ? 0
                                                                            : 1,
                                                                        duration: const Duration(
                                                                            milliseconds:
                                                                                180),
                                                                        child: AnimatedSwitcher(
                                                                            transitionBuilder: (child, animation) => LiquidReveal(
                                                                                opacity: animation,
                                                                                child: FadeTransition(opacity: SurfaceStyle.of(context).liquidGlass ? kAlwaysCompleteAnimation : animation, child: child)),
                                                                            duration: const Duration(milliseconds: 180),
                                                                            child: controller.settings
                                                                                ? MinusOneGuideScope(
                                                                                    anchors: null,
                                                                                    child: SettingsScreen(key: const ValueKey('settings-page'), controller: controller, update: controller.gateway is AndroidGateway ? update : null),
                                                                                  )
                                                                                : const SizedBox.shrink(key: ValueKey('settings-hidden'))))),
                                                                IgnorePointer(
                                                                    ignoring:
                                                                        !overlayVisible,
                                                                    child: AnimatedSwitcher(
                                                                        duration: const Duration(
                                                                            milliseconds:
                                                                                220),
                                                                        child: overlayVisible
                                                                            ? Stack(
                                                                                key: const ValueKey('vehicle-info-overlay'),
                                                                                fit: StackFit.expand,
                                                                                children: [
                                                                                  ValueListenableBuilder<int?>(
                                                                                    valueListenable: controller.showroomTextureId,
                                                                                    builder: (context, textureId, _) => textureId != null
                                                                                        ? Texture(
                                                                                            key: const ValueKey('vehicle-info-overlay-texture'),
                                                                                            textureId: textureId,
                                                                                            filterQuality: FilterQuality.medium,
                                                                                          )
                                                                                        : const SizedBox.shrink(),
                                                                                  ),
                                                                                  ShowroomVehicleInfo(
                                                                                    controller: controller,
                                                                                    showTires: true,
                                                                                    onClose: () => controller.showroomInfoMode.value = false,
                                                                                  ),
                                                                                ],
                                                                              )
                                                                            : const SizedBox.shrink())),
                                                              ]);
                                                        })),
                                                // Dock visibility arrives on the native
                                                // stream independently of configuration
                                                // and controller notifications.
                                                NativeSliceBuilder(
                                                    valueListenable:
                                                        controller.native,
                                                    select: (state) {
                                                      final dock = mapOf(
                                                          state['globalDock']);
                                                      return dock['enabled'] ==
                                                              true &&
                                                          dock['running'] ==
                                                              true &&
                                                          dock['visible'] ==
                                                              true;
                                                    },
                                                    builder: (context, state) {
                                                      final dock = mapOf(
                                                          state['globalDock']);
                                                      final active = dock[
                                                                  'enabled'] ==
                                                              true &&
                                                          dock['running'] ==
                                                              true &&
                                                          dock['visible'] ==
                                                              true;
                                                      return active
                                                          ? const SizedBox.shrink()
                                                          : BottomDock(
                                                              controller:
                                                                  controller);
                                                    }),
                                              ]),
                                              if (controller
                                                      .minusOneGuideVisible &&
                                                  !controller.settings &&
                                                  controller.page == -1)
                                                Positioned.fill(
                                                  child: MinusOneGuideOverlay(
                                                    controller: controller,
                                                    anchors: _guideAnchors,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        )))));
                      })),
                ))));
  }
}
