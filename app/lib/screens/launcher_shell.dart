import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../platform/native_gateway.dart';
import '../controller/launcher_controller.dart';
import '../model/minus_one_layout.dart';
import '../model/screen_saver.dart';
import '../widgets/desktop.dart';
import '../widgets/native_slice_builder.dart';
import '../widgets/scene_background.dart';
import '../widgets/screen_saver_overlay.dart';
import '../theme/design_tokens.dart';
import '../widgets/bottom_dock.dart';
import '../widgets/canvas_scope.dart';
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
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  // Rebuilds used to report geometry on every controller notification; the
  // payload only changes when the layout, page or overlay state does.
  String? _sentViewport;
  final _guideAnchors = MinusOneGuideAnchors();
  late final UpdateController update = UpdateController();
  bool _foreground = true;
  String? _activeNativePanel;
  int _nativePanelEpoch = 0;
  bool _settingsWasOpen = false;
  // Screensaver state machine: 'desktop' | 'countdown' | 'active'
  String _ssPhase = 'desktop';
  int _ssCountdownDigit = 3;
  bool _ssPreviewing = false;
  bool _ssFromMusicDialog = false;
  bool _ssDockHiddenSent = false;
  Timer? _ssIdleTimer;
  Timer? _ssCountdownTimer;
  ScreenSaverConfig? _lastScreenSaverConfig;
  int _lastPageForSs = -999;
  late final AnimationController _ssTransition = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    reverseDuration: const Duration(milliseconds: 300),
  );
  @override
  void initState() {
    super.initState();
    _foreground = isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
    _settingsWasOpen = widget.controller.settings;
    _lastScreenSaverConfig = widget.controller.appearance.screenSaver;
    _lastPageForSs = widget.controller.page;
    widget.controller.addListener(_onControllerChanged);
    widget.controller.native.addListener(_onNativeChanged);
    widget.controller.onOpenRecentsRequested = _openFallbackRecents;
    widget.controller.onMusicDialogRequested = _openDockMusicDialog;
    widget.controller.onOpenPanelRequested = _handleNativeOpenPanel;
    widget.controller.onPreviewScreenSaverRequested = _startScreenSaverPreview;
    widget.controller.beforeExternalLaunch = () async {
      _exitScreenSaver(immediate: true);
      if (!mounted || _activeNativePanel == null) return;
      dismissFallbackRecents(Navigator.of(context));
      Navigator.of(context).popUntil((r) => r.isFirst);
      _activeNativePanel = null;
    };
    if (widget.controller.gateway is AndroidGateway) {
      update.onAvailable = () {
        _exitScreenSaver(immediate: true);
        if (mounted) showUpdateDialog(context, update);
      };
      update.initialize();
    }
    _resetScreenSaverTimer();
  }

  static bool _cameraSuspended(Map<String, dynamic> native) {
    final dock = native['globalDock'];
    return dock is Map && dock['cameraSuspended'] == true;
  }

  bool _canRunScreenSaver(Map<String, dynamic> native,
      {bool ignoreSettings = false}) {
    final cfg = widget.controller.appearance.screenSaver;
    if (!_foreground) return false;
    if (!ignoreSettings && !cfg.enabled) return false;
    if (!ignoreSettings && widget.controller.settings) return false;
    if (widget.controller.editing) return false;
    if (widget.controller.musicDialogOpen &&
        cfg.mode != ScreenSaverConfig.modeMusicPlayer) {
      return false;
    }
    if (widget.controller.showroomInfoMode.value) return false;
    if (update.dialogOpen) return false;
    if (_cameraSuspended(native)) return false;
    if (!ignoreSettings &&
        cfg.pauseDuringNavigation &&
        isActiveNavigationGuidance(native)) {
      return false;
    }
    return true;
  }

  void _syncNativeDockHidden(bool hidden) {
    if (_ssDockHiddenSent == hidden) return;
    _ssDockHiddenSent = hidden;
    if (widget.controller.gateway is AndroidGateway) {
      unawaited(widget.controller
          .command('screensaver-dock', enabled: hidden)
          .catchError((Object _) => false));
    }
  }

  void _cancelScreenSaverTimers() {
    _ssIdleTimer?.cancel();
    _ssIdleTimer = null;
    _ssCountdownTimer?.cancel();
    _ssCountdownTimer = null;
  }

  void _resetScreenSaverTimer() {
    _cancelScreenSaverTimers();
    if (_ssPhase != 'desktop' || !mounted) return;
    final cfg = widget.controller.appearance.screenSaver;
    if (!_canRunScreenSaver(widget.controller.native.value)) return;
    final totalMs = cfg.effectiveTimeoutSeconds * 1000;
    final leadMs = cfg.countdownEnabled ? 3000 : 0;
    final waitMs = (totalMs - leadMs).clamp(0, totalMs);
    _ssIdleTimer = Timer(Duration(milliseconds: waitMs), () {
      if (!mounted || !_canRunScreenSaver(widget.controller.native.value)) {
        return;
      }
      if (cfg.countdownEnabled) {
        _startScreenSaverCountdown(preview: false);
      } else {
        _enterScreenSaver(preview: false);
      }
    });
  }

  void _startScreenSaverPreview() {
    if (!mounted) return;
    _cancelScreenSaverTimers();
    _enterScreenSaver(preview: true);
  }

  /// Navigator overlays such as the UNI dock menu sit above [LauncherShell],
  /// so fading the desktop cannot hide them. Close them before countdown or
  /// the screensaver surface comes up.
  void _dismissOverlaysForScreenSaver() {
    if (!mounted) return;
    final nav = Navigator.of(context);
    dismissFallbackRecents(nav);
    dismissAppsPanel(nav);
    nav.popUntil((r) => r.isFirst);
    _activeNativePanel = null;
    if (widget.controller.gateway is AndroidGateway) {
      unawaited(widget.controller
          .command('dismiss-dock-panel')
          .catchError((Object _) => false));
    }
  }

  void _startScreenSaverCountdown({required bool preview}) {
    _cancelScreenSaverTimers();
    if (!mounted) return;
    if (!_canRunScreenSaver(widget.controller.native.value,
        ignoreSettings: preview)) {
      return;
    }
    _dismissOverlaysForScreenSaver();
    setState(() {
      _ssPreviewing = preview;
      _ssPhase = 'countdown';
      _ssCountdownDigit = 3;
    });
    _scheduleNextCountdownTick();
  }

  void _scheduleNextCountdownTick() {
    _ssCountdownTimer?.cancel();
    _ssCountdownTimer = Timer(const Duration(seconds: 1), () {
      if (!mounted || _ssPhase != 'countdown') return;
      if (!_canRunScreenSaver(widget.controller.native.value,
          ignoreSettings: _ssPreviewing)) {
        _exitScreenSaver(immediate: true);
        return;
      }
      if (_ssCountdownDigit <= 1) {
        _enterScreenSaver(preview: _ssPreviewing);
      } else {
        setState(() => _ssCountdownDigit--);
        _scheduleNextCountdownTick();
      }
    });
  }

  void _enterScreenSaver({required bool preview}) {
    _cancelScreenSaverTimers();
    if (!mounted) return;
    if (!_canRunScreenSaver(widget.controller.native.value,
        ignoreSettings: preview)) {
      _exitScreenSaver(immediate: true);
      return;
    }
    _dismissOverlaysForScreenSaver();
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final seamlessPlayer = widget.controller.musicDialogOpen &&
        widget.controller.appearance.screenSaver.mode ==
            ScreenSaverConfig.modeMusicPlayer;
    setState(() {
      _ssPreviewing = preview;
      _ssFromMusicDialog = seamlessPlayer;
      _ssPhase = 'active';
    });
    _syncNativeDockHidden(true);
    if (reducedMotion) {
      _ssTransition.value = 1;
    } else {
      _ssTransition.forward();
    }
  }

  void _exitScreenSaver({bool immediate = false}) {
    _cancelScreenSaverTimers();
    final wasActive = _ssPhase != 'desktop' || _ssTransition.value > 0;
    if (!wasActive) {
      _resetScreenSaverTimer();
      return;
    }
    final reducedMotion =
        !mounted || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    _syncNativeDockHidden(false);
    if (!mounted) {
      _ssPhase = 'desktop';
      _ssPreviewing = false;
      _ssFromMusicDialog = false;
      return;
    }
    if (_ssPhase == 'countdown') {
      setState(() {
        _ssPhase = 'desktop';
        _ssPreviewing = false;
        _ssFromMusicDialog = false;
      });
      _resetScreenSaverTimer();
      return;
    }
    if (immediate || reducedMotion) {
      _ssTransition.value = 0;
      setState(() {
        _ssPhase = 'desktop';
        _ssPreviewing = false;
        _ssFromMusicDialog = false;
      });
      _resetScreenSaverTimer();
      return;
    }
    _ssTransition.reverse().whenComplete(() {
      if (!mounted || _ssTransition.value > 0) return;
      setState(() {
        _ssPhase = 'desktop';
        _ssPreviewing = false;
        _ssFromMusicDialog = false;
      });
      _resetScreenSaverTimer();
    });
  }

  void _onNativeChanged() {
    if (!mounted) return;
    if (_ssPhase != 'desktop' &&
        !_canRunScreenSaver(widget.controller.native.value,
            ignoreSettings: _ssPreviewing)) {
      _exitScreenSaver(immediate: true);
    } else if (_ssPhase == 'desktop') {
      final blocked = !_canRunScreenSaver(widget.controller.native.value);
      if (blocked && _ssIdleTimer != null) {
        _cancelScreenSaverTimers();
      } else if (!blocked && _ssIdleTimer == null) {
        _resetScreenSaverTimer();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = isLifecycleVisible(state);
    if (_foreground == visible) return;
    setState(() => _foreground = visible);
    if (!visible) {
      _exitScreenSaver(immediate: true);
    } else {
      _resetScreenSaverTimer();
    }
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
      if (!_ssPreviewing) _exitScreenSaver(immediate: true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.controller.settings) return;
        dismissFallbackRecents(Navigator.of(context));
        dismissAppsPanel(Navigator.of(context));
        Navigator.of(context).popUntil((r) => r.isFirst);
        _activeNativePanel = null;
      });
    }
    _settingsWasOpen = open;
    final nextCfg = widget.controller.appearance.screenSaver;
    if (_ssFromMusicDialog && !widget.controller.musicDialogOpen) {
      _exitScreenSaver(immediate: true);
    }
    if (nextCfg != _lastScreenSaverConfig ||
        widget.controller.page != _lastPageForSs) {
      _lastScreenSaverConfig = nextCfg;
      _lastPageForSs = widget.controller.page;
      if (_ssPhase == 'desktop') _resetScreenSaverTimer();
    }
    if (_ssPhase != 'desktop' &&
        !_canRunScreenSaver(widget.controller.native.value,
            ignoreSettings: _ssPreviewing)) {
      _exitScreenSaver(immediate: true);
    }
  }

  Future<void> _presentNativePanel(String kind) async {
    if (!mounted) return;
    // 设置刚打开的短暂窗口内，迟到的全部应用不能再盖到设置上面；稳定后允许用户从底栏主动打开。
    if (kind == 'apps' && widget.controller.ignoreStaleAppsPanel) {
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
    _cancelScreenSaverTimers();
    _syncNativeDockHidden(false);
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.native.removeListener(_onNativeChanged);
    if (widget.controller.onOpenPanelRequested == _handleNativeOpenPanel) {
      widget.controller.onOpenPanelRequested = null;
    }
    if (widget.controller.onPreviewScreenSaverRequested ==
        _startScreenSaverPreview) {
      widget.controller.onPreviewScreenSaverRequested = null;
    }
    widget.controller.beforeExternalLaunch = null;
    _ssTransition.dispose();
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
        if (didPop) return;
        if (_ssPhase != 'desktop' || _ssTransition.value > 0) {
          _exitScreenSaver();
          return;
        }
        controller.back();
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          if (_ssPhase == 'desktop') _resetScreenSaverTimer();
        },
        onPointerMove: (_) {
          if (_ssPhase == 'desktop') _resetScreenSaverTimer();
        },
        onPointerSignal: (_) {
          if (_ssPhase == 'desktop') _resetScreenSaverTimer();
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
                // 负一屏屏保沿用桌面这一层壁纸，动态/视频壁纸不停、不重开。
                final keepDesktopWallpaperLive = _ssPhase != 'active' ||
                    controller.appearance.screenSaver.mode ==
                        ScreenSaverConfig.modeMinusOne;
                return Scaffold(
                  // The car's decor already reserves the OEM control bar. Its inset
                  // reports fluctuate when an ActivityView gains focus; never apply
                  // that inset a second time to the desktop or move the dock for it.
                  resizeToAvoidBottomInset: false,
                  body: SceneBackground(
                    appearance: controller.appearance,
                    forceOverlay: controller.settings,
                    playVideoWallpaper: controller.gateway is AndroidGateway &&
                        (ModalRoute.isCurrentOf(context) ?? true) &&
                        !coveredByFullPanel &&
                        !controller.settings &&
                        keepDesktopWallpaperLive,
                    pauseVideoWallpaper:
                        musicDialogOpen || !keepDesktopWallpaperLive,
                    animateDynamicWallpaper: _foreground &&
                        !coveredByFullPanel &&
                        !musicDialogOpen &&
                        keepDesktopWallpaperLive,
                    pagePosition: pagePosition,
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
                        final desktopShell = Align(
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
                                                    enabled: _foreground &&
                                                        !coveredByFullPanel,
                                                    child: Header(
                                                        controller: controller,
                                                        position:
                                                            pagePosition)),
                                                Expanded(
                                                    child: ValueListenableBuilder<
                                                            bool>(
                                                        valueListenable:
                                                            controller
                                                                .showroomInfoMode,
                                                        builder: (context,
                                                            infoOpen, _) {
                                                          final onCarDesktop = controller
                                                                      .page ==
                                                                  -1 &&
                                                              controller
                                                                      .minusOne
                                                                      .centerMode ==
                                                                  MinusOneCenterMode
                                                                      .showroom;
                                                          final overlayVisible =
                                                              infoOpen &&
                                                                  (!onCarDesktop ||
                                                                      controller
                                                                          .settings);
                                                          final desktopCovered =
                                                              controller
                                                                      .settings ||
                                                                  overlayVisible;
                                                          return Stack(
                                                              fit: StackFit
                                                                  .expand,
                                                              children: [
                                                                Offstage(
                                                                    offstage:
                                                                        musicDialogOpen,
                                                                    child: IgnorePointer(
                                                                        ignoring: desktopCovered,
                                                                        child: AnimatedOpacity(
                                                                            opacity: desktopCovered ? 0 : 1,
                                                                            // Liquid panels sample wallpaper immediately;
                                                                            // fading desktop cards beneath them changes
                                                                            // the material during the page reveal.
                                                                            duration: SurfaceStyle.of(context).liquidGlass ? Duration.zero : const Duration(milliseconds: 180),
                                                                            child: TickerMode(enabled: _foreground && !desktopCovered && !coveredByFullPanel && !musicDialogOpen && _ssPhase != 'active', child: Desktop(controller: controller, position: pagePosition))))),
                                                                IgnorePointer(
                                                                    ignoring: !controller
                                                                            .settings ||
                                                                        overlayVisible,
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
                                                                    ignoring:
                                                                        !overlayVisible,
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
                                                              ]);
                                                        })),
                                                // Dock visibility arrives on the native
                                                // stream independently of configuration
                                                // and controller notifications.
                                                NativeSliceBuilder(
                                                    valueListenable:
                                                        controller.native,
                                                    select: (state) {
                                                      final dock =
                                                          state['globalDock'];
                                                      if (dock is! Map) {
                                                        return false;
                                                      }
                                                      return dock['enabled'] ==
                                                              true &&
                                                          dock['running'] ==
                                                              true &&
                                                          dock['visible'] ==
                                                              true;
                                                    },
                                                    builder: (context, state) {
                                                      final dock =
                                                          state['globalDock'];
                                                      final active =
                                                          dock is Map &&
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
                                              if (musicDialogOpen)
                                                NativeSliceBuilder(
                                                    valueListenable:
                                                        controller.native,
                                                    select: (state) {
                                                      final dock =
                                                          state['globalDock'];
                                                      return dock is Map &&
                                                          dock['enabled'] ==
                                                              true &&
                                                          dock['running'] ==
                                                              true &&
                                                          dock['visible'] ==
                                                              true;
                                                    },
                                                    builder: (context, state) {
                                                      final dock =
                                                          state['globalDock'];
                                                      final active =
                                                          dock is Map &&
                                                              dock['enabled'] ==
                                                                  true &&
                                                              dock['running'] ==
                                                                  true &&
                                                              dock['visible'] ==
                                                                  true;
                                                      final headerH =
                                                          Design.px(64);
                                                      final dockH = active
                                                          ? 0.0
                                                          : Design.px(controller
                                                              .appearance
                                                              .dockHeightPx);
                                                      final dimOpacity = (controller
                                                                  .appearance
                                                                  .screenSaver
                                                                  .dimPercent /
                                                              100.0)
                                                          .clamp(0.0, 0.8);
                                                      return AnimatedBuilder(
                                                          animation:
                                                              _ssTransition,
                                                          builder:
                                                              (context, _) {
                                                            final v =
                                                                _ssTransition
                                                                    .value;
                                                            final eased = _ssTransition
                                                                        .status ==
                                                                    AnimationStatus
                                                                        .reverse
                                                                ? Curves
                                                                    .easeInCubic
                                                                    .transform(
                                                                        v)
                                                                : Curves
                                                                    .easeOutCubic
                                                                    .transform(
                                                                        v);
                                                            final morph =
                                                                _ssFromMusicDialog
                                                                    ? eased
                                                                    : 0.0;
                                                            final inPlayerSs =
                                                                _ssFromMusicDialog &&
                                                                    (_ssPhase ==
                                                                            'active' ||
                                                                        v > 0);
                                                            return Positioned(
                                                                left: 0,
                                                                right: 0,
                                                                top: headerH *
                                                                    (1 - morph),
                                                                bottom: dockH *
                                                                    (1 - morph),
                                                                child:
                                                                    AbsorbPointer(
                                                                        absorbing: _ssFromMusicDialog &&
                                                                            _ssTransition
                                                                                .isAnimating,
                                                                        child:
                                                                            GlobalMusicPlayer(
                                                                          controller:
                                                                              controller,
                                                                          screensaverProgress:
                                                                              morph,
                                                                          dimOpacity:
                                                                              dimOpacity,
                                                                          onDismiss: inPlayerSs
                                                                              ? _exitScreenSaver
                                                                              : controller.dismissMusicDialog,
                                                                        )));
                                                          });
                                                    }),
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
                        return AnimatedBuilder(
                            animation: _ssTransition,
                            child: desktopShell,
                            builder: (context, child) {
                              final v = _ssTransition.value;
                              final eased = _ssTransition.status ==
                                      AnimationStatus.reverse
                                  ? Curves.easeInCubic.transform(v)
                                  : Curves.easeOutCubic.transform(v);
                              final showSs = _ssPhase == 'active' || v > 0;
                              final fadeDesktop = showSs && !_ssFromMusicDialog;
                              return Stack(fit: StackFit.expand, children: [
                                IgnorePointer(
                                    ignoring: fadeDesktop,
                                    child: Opacity(
                                        opacity: fadeDesktop
                                            ? (1 - eased).clamp(0.0, 1.0)
                                            : 1.0,
                                        child: Transform.scale(
                                            scale: fadeDesktop
                                                ? 1 - 0.035 * eased
                                                : 1.0,
                                            child: child))),
                                if (showSs && _ssFromMusicDialog)
                                  const Positioned.fill(
                                      child: IgnorePointer(
                                          child: SizedBox.shrink(
                                              key: ValueKey(
                                                  'screensaver-mode-musicPlayer')))),
                                if (showSs && !_ssFromMusicDialog)
                                  Positioned.fill(
                                      child: AbsorbPointer(
                                          absorbing: _ssTransition.isAnimating,
                                          child: Opacity(
                                              opacity: eased.clamp(0.0, 1.0),
                                              child: Transform.scale(
                                                  scale: 1.035 - 0.035 * eased,
                                                  child: CanvasScope(
                                                      child: ScreenSaverOverlay(
                                                          controller:
                                                              controller,
                                                          config: controller
                                                              .appearance
                                                              .screenSaver,
                                                          onWake: () =>
                                                              _exitScreenSaver())))))),
                                if (_ssPhase == 'countdown')
                                  Positioned.fill(
                                      child: CanvasScope(
                                          child: ScreenSaverCountdownOverlay(
                                              digit: _ssCountdownDigit,
                                              onCancel: () =>
                                                  _exitScreenSaver()))),
                              ]);
                            });
                      }),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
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
