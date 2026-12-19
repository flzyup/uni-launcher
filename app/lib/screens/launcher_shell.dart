import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../platform/native_gateway.dart';
import '../controller/launcher_controller.dart';
import '../model/minus_one_layout.dart';
import '../widgets/desktop.dart';
import '../widgets/native_slice_builder.dart';
import '../widgets/scene_background.dart';
import '../theme/design_tokens.dart';
import '../widgets/bottom_dock.dart';
import '../widgets/card_content.dart'
    show GlobalMusicPlayer, dismissAppsPanel, showAppsPanel, showMusicPlayer;
import '../widgets/file_transfer_popup.dart';
import '../widgets/navigation_app_picker.dart';
import '../widgets/music_app_picker.dart';
import '../widgets/recent_tasks_panel.dart';
import '../widgets/shortcut_grid_picker.dart';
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

class _LauncherShellState extends State<LauncherShell>
    with WidgetsBindingObserver {
  // Rebuilds used to report geometry on every controller notification; the
  // payload only changes when the layout, page or overlay state does.
  String? _sentViewport;
  final _guideAnchors = MinusOneGuideAnchors();
  late final UpdateController update = UpdateController();
  bool _foreground = true;
  String? _activeNativePanel;
  int _nativePanelEpoch = 0;
  bool _settingsWasOpen = false;
  @override
  void initState() {
    super.initState();
    _foreground = isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
    _settingsWasOpen = widget.controller.settings;
    widget.controller.addListener(_onControllerChanged);
    widget.controller.onOpenRecentsRequested = _openFallbackRecents;
    widget.controller.onMusicDialogRequested = _openDockMusicDialog;
    widget.controller.onOpenPanelRequested = _handleNativeOpenPanel;
    widget.controller.beforeExternalLaunch = () async {
      if (!mounted || _activeNativePanel == null) return;
      dismissFallbackRecents(Navigator.of(context));
      Navigator.of(context).popUntil((r) => r.isFirst);
      _activeNativePanel = null;
    };
    if (widget.controller.gateway is AndroidGateway) {
      update.onAvailable = () {
        if (mounted) showUpdateDialog(context, update);
      };
      update.initialize();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = isLifecycleVisible(state);
    if (_foreground == visible) return;
    setState(() => _foreground = visible);
  }

  void _openFallbackRecents() {
    if (!mounted) return;
    toggleFallbackRecents(
      context,
      widget.controller,
      onBeforeOpen: dismissAppsPanel,
    );
  }

  void _handleNativeOpenPanel(String kind) {
    if (!mounted || kind.isEmpty) return;
    unawaited(_presentNativePanel(kind));
  }

  void _onControllerChanged() {
    final open = widget.controller.settings;
    if (open && !_settingsWasOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.controller.settings) return;
        dismissFallbackRecents(Navigator.of(context));
        dismissAppsPanel(Navigator.of(context));
        Navigator.of(context).popUntil((r) => r.isFirst);
        _activeNativePanel = null;
      });
    }
    _settingsWasOpen = open;
  }

  Future<void> _presentNativePanel(String kind) async {
    if (!mounted) return;
    // 设置已经铺上时，迟到的全部应用不能再盖到设置上面。
    if (kind == 'apps' &&
        (widget.controller.settings ||
            widget.controller.ignoreStaleAppsPanel)) {
      dismissAppsPanel(Navigator.of(context));
      return;
    }
    if (kind == 'recents') {
      if (_activeNativePanel != null && _activeNativePanel != 'recents') {
        Navigator.of(context).popUntil((r) => r.isFirst);
        _activeNativePanel = null;
      }
      final epoch = ++_nativePanelEpoch;
      _activeNativePanel = 'recents';
      try {
        await widget.controller.runWithLocalPanels(() => toggleFallbackRecents(
              context,
              widget.controller,
              onBeforeOpen: dismissAppsPanel,
            ));
      } finally {
        if (_nativePanelEpoch == epoch && _activeNativePanel == 'recents') {
          _activeNativePanel = null;
        }
        unawaited(widget.controller.command('dismiss-host-recents'));
      }
      return;
    }
    if (kind == _activeNativePanel) {
      dismissFallbackRecents(Navigator.of(context));
      Navigator.of(context).popUntil((r) => r.isFirst);
      _activeNativePanel = null;
      return;
    }
    dismissFallbackRecents(Navigator.of(context));
    Navigator.of(context).popUntil((r) => r.isFirst);
    final epoch = ++_nativePanelEpoch;
    _activeNativePanel = kind;
    try {
      await widget.controller.runWithLocalPanels(() async {
        if (!mounted) return;
        switch (kind) {
          case 'climate':
            await showClimatePanel(context, widget.controller);
          case 'vehicle':
            await showVehiclePanel(context, widget.controller);
          case 'navigation':
            await showNavigationPicker(context, widget.controller);
          case 'music-picker':
            await showMusicPicker(context, widget.controller);
          case 'uni-menu':
            await showUniDockMenu(context, widget.controller);
          case 'dock-shortcuts':
            await showDockShortcutsMenu(context, widget.controller);
          case 'dock-shortcuts-picker':
            await showDockShortcutPicker(context, widget.controller);
          case 'cleaner':
            await widget.controller.openSettings(tab: 'cleaner');
          case 'transfer':
            await showFileTransferPopup(context, widget.controller);
          case 'apps':
            await showAppsPanel(context, widget.controller);
        }
      });
    } finally {
      if (_nativePanelEpoch == epoch && _activeNativePanel == kind) {
        _activeNativePanel = null;
      }
    }
  }

  void _openDockMusicDialog() {
    if (!mounted) return;
    showMusicPlayer(context, widget.controller, toggle: true);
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
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerChanged);
    if (widget.controller.onOpenPanelRequested == _handleNativeOpenPanel) {
      widget.controller.onOpenPanelRequested = null;
    }
    widget.controller.beforeExternalLaunch = null;
    update.dispose();
    pagePosition.dispose();
    super.dispose();
  }

  static bool _coveredByFullPanel(Map<String, dynamic> state) {
    final dock = state['globalDock'];
    if (dock is! Map) return false;
    final panel = dock['panel'];
    return panel == 'apps' || panel == 'recents';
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
        child: TickerMode(
            enabled: _foreground,
            child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => NativeSliceBuilder(
                    valueListenable: controller.native,
                    select: _coveredByFullPanel,
                    builder: (context, native) {
                      final coveredByFullPanel = _coveredByFullPanel(native);
                      final musicDialogOpen = controller.musicDialogOpen;
                      return Scaffold(
                          // The car's decor already reserves the OEM control bar. Its inset
                          // reports fluctuate when an ActivityView gains focus; never apply
                          // that inset a second time to the desktop or move the dock for it.
                          resizeToAvoidBottomInset: false,
                          body: SceneBackground(
                            appearance: controller.appearance,
                            forceOverlay: controller.settings,
                            playVideoWallpaper:
                                controller.gateway is AndroidGateway &&
                                    (ModalRoute.isCurrentOf(context) ?? true) &&
                                    !coveredByFullPanel &&
                                    !controller.settings,
                            pauseVideoWallpaper: musicDialogOpen,
                            animateDynamicWallpaper: _foreground &&
                                !coveredByFullPanel &&
                                !musicDialogOpen,
                            pagePosition: pagePosition,
                            child: SafeArea(
                                top: false,
                                bottom: false,
                                child: LayoutBuilder(builder: (context, box) {
                                  final scale =
                                      box.maxWidth / Design.canvasWidth;
                                  final nativeHeight = (controller.native
                                          .value['viewportHeightPx'] as num?)
                                      ?.toDouble();
                                  final height =
                                      nativeHeight != null && nativeHeight > 0
                                          ? (nativeHeight /
                                                  MediaQuery.devicePixelRatioOf(
                                                      context))
                                              .clamp(0.0, box.maxHeight)
                                          : box.maxHeight;
                                  if (controller.gateway is AndroidGateway) {
                                    final metrics = jsonEncode({
                                      'width': box.maxWidth,
                                      'maxHeight': box.maxHeight,
                                      'height': height,
                                      'nativeHeightPx': nativeHeight,
                                      'dpr': MediaQuery.devicePixelRatioOf(
                                          context),
                                      'page': controller.page,
                                      'settings': controller.settings
                                    });
                                    final pending = metrics;
                                    WidgetsBinding.instance
                                        .addPostFrameCallback(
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
                                                          TickerMode(
                                                              enabled:
                                                                  _foreground &&
                                                                      !coveredByFullPanel,
                                                              child: Header(
                                                                  controller:
                                                                      controller,
                                                                  position:
                                                                      pagePosition)),
                                                          Expanded(
                                                              child: ValueListenableBuilder<
                                                                      bool>(
                                                                  valueListenable:
                                                                      controller
                                                                          .showroomInfoMode,
                                                                  builder:
                                                                      (context,
                                                                          infoOpen,
                                                                          _) {
                                                                    final onCarDesktop = controller.page ==
                                                                            -1 &&
                                                                        controller.minusOne.centerMode ==
                                                                            MinusOneCenterMode.showroom;
                                                                    final overlayVisible =
                                                                        infoOpen &&
                                                                            (!onCarDesktop ||
                                                                                controller.settings);
                                                                    final desktopCovered =
                                                                        controller.settings ||
                                                                            overlayVisible;
                                                                    return Stack(
                                                                        fit: StackFit
                                                                            .expand,
                                                                        children: [
                                                                          Offstage(
                                                                              offstage: musicDialogOpen,
                                                                              child: IgnorePointer(
                                                                                  ignoring: desktopCovered,
                                                                                  child: AnimatedOpacity(
                                                                                      opacity: desktopCovered ? 0 : 1,
                                                                                      // Liquid panels sample wallpaper immediately;
                                                                                      // fading desktop cards beneath them changes
                                                                                      // the material during the page reveal.
                                                                                      duration: SurfaceStyle.of(context).liquidGlass ? Duration.zero : const Duration(milliseconds: 180),
                                                                                      child: TickerMode(enabled: _foreground && !desktopCovered && !coveredByFullPanel && !musicDialogOpen, child: Desktop(controller: controller, position: pagePosition))))),
                                                                          IgnorePointer(
                                                                              ignoring: !controller.settings || overlayVisible,
                                                                              child: AnimatedOpacity(
                                                                                  opacity: overlayVisible ? 0 : 1,
                                                                                  duration: const Duration(milliseconds: 180),
                                                                                  child: AnimatedSwitcher(
                                                                                      transitionBuilder: (child, animation) => LiquidReveal(opacity: animation, child: FadeTransition(opacity: SurfaceStyle.of(context).liquidGlass ? kAlwaysCompleteAnimation : animation, child: child)),
                                                                                      duration: const Duration(milliseconds: 180),
                                                                                      child: controller.settings
                                                                                          ? MinusOneGuideScope(
                                                                                              anchors: null,
                                                                                              child: SettingsScreen(key: const ValueKey('settings-page'), controller: controller, update: controller.gateway is AndroidGateway ? update : null),
                                                                                            )
                                                                                          : const SizedBox.shrink(key: ValueKey('settings-hidden'))))),
                                                                          IgnorePointer(
                                                                              ignoring: !overlayVisible,
                                                                              child: AnimatedSwitcher(
                                                                                  duration: const Duration(milliseconds: 220),
                                                                                  child: overlayVisible
                                                                                      ? Stack(
                                                                                          key: const ValueKey('vehicle-info-overlay'),
                                                                                          fit: StackFit.expand,
                                                                                          children: [
                                                                                            _VehicleInfoOverlayBody(controller: controller),
                                                                                          ],
                                                                                        )
                                                                                      : const SizedBox.shrink())),
                                                                          if (musicDialogOpen)
                                                                            GlobalMusicPlayer(controller: controller),
                                                                        ]);
                                                                  })),
                                                          // Dock visibility arrives on the native
                                                          // stream independently of configuration
                                                          // and controller notifications.
                                                          NativeSliceBuilder(
                                                              valueListenable:
                                                                  controller
                                                                      .native,
                                                              select: (state) {
                                                                final dock = state[
                                                                    'globalDock'];
                                                                if (dock
                                                                    is! Map) {
                                                                  return false;
                                                                }
                                                                return dock[
                                                                            'enabled'] ==
                                                                        true &&
                                                                    dock['running'] ==
                                                                        true &&
                                                                    dock['visible'] ==
                                                                        true;
                                                              },
                                                              builder: (context,
                                                                  state) {
                                                                final dock = state[
                                                                    'globalDock'];
                                                                final active = dock
                                                                        is Map &&
                                                                    dock['enabled'] ==
                                                                        true &&
                                                                    dock['running'] ==
                                                                        true &&
                                                                    dock['visible'] ==
                                                                        true;
                                                                return active
                                                                    ? const SizedBox
                                                                        .shrink()
                                                                    : BottomDock(
                                                                        controller:
                                                                            controller);
                                                              }),
                                                        ]),
                                                        if (controller
                                                                .minusOneGuideVisible &&
                                                            !controller
                                                                .settings &&
                                                            controller.page ==
                                                                -1)
                                                          Positioned.fill(
                                                            child:
                                                                MinusOneGuideOverlay(
                                                              controller:
                                                                  controller,
                                                              anchors:
                                                                  _guideAnchors,
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  )))));
                                })),
                          ));
                    }))));
  }
}

/// 非 3D 页的车辆信息浮层。GL 缓冲按展厅舞台的宽高比渲染，这里必须等比放入
/// 桌面区域；直接拉满会把车模横向或纵向拉变形。胎压标签和信息面板跟车模
/// 放在同一块等比区域里，轮位才对得上。
class _VehicleInfoOverlayBody extends StatelessWidget {
  final LauncherController controller;
  const _VehicleInfoOverlayBody({required this.controller});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Size?>(
      valueListenable: controller.showroomTextureSize,
      builder: (context, texSize, _) {
        return ValueListenableBuilder<int?>(
          valueListenable: controller.showroomTextureId,
          builder: (context, textureId, _) {
            return LayoutBuilder(builder: (context, constraints) {
              final frame = _frameFor(constraints.biggest, texSize);
              return Align(
                alignment: Alignment.center,
                child: SizedBox(
                  key: const ValueKey('vehicle-info-overlay-frame'),
                  width: frame.width,
                  height: frame.height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (textureId != null)
                        Texture(
                          key: const ValueKey('vehicle-info-overlay-texture'),
                          textureId: textureId,
                          filterQuality: FilterQuality.medium,
                        ),
                      ShowroomVehicleInfo(
                        controller: controller,
                        showTires: true,
                        onClose: () =>
                            controller.showroomInfoMode.value = false,
                      ),
                    ],
                  ),
                ),
              );
            });
          },
        );
      },
    );
  }

  /// 在 [bounds] 内取出与 GL 缓冲相同宽高比的最大矩形。没有缓冲尺寸时铺满。
  static Size _frameFor(Size bounds, Size? texSize) {
    if (texSize == null ||
        texSize.width <= 0 ||
        texSize.height <= 0 ||
        bounds.width <= 0 ||
        bounds.height <= 0) {
      return bounds;
    }
    final aspect = texSize.width / texSize.height;
    var width = bounds.width;
    var height = width / aspect;
    if (height > bounds.height) {
      height = bounds.height;
      width = height * aspect;
    }
    return Size(width, height);
  }
}
