import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../platform/adaptive_quality.dart';
import '../platform/native_gateway.dart';
import '../controller/launcher_controller.dart';
import '../theme/launcher_theme.dart';
import '../widgets/bottom_dock.dart';
import '../widgets/file_transfer_popup.dart';
import '../widgets/card_content.dart';
import '../widgets/dock_window_scope.dart';
import '../widgets/navigation_app_picker.dart';
import '../widgets/music_app_picker.dart';
import '../widgets/recent_tasks_panel.dart';
import '../widgets/scene_background.dart';
import '../widgets/shortcut_grid_picker.dart';
import '../l10n/uni_l10n.dart';

/// Separate, reusable window above the dock; never resizes its surface.
class GlobalPanelApp extends StatefulWidget {
  final LauncherController controller;
  const GlobalPanelApp({super.key, required this.controller});
  @override
  State<GlobalPanelApp> createState() => _GlobalPanelAppState();
}

class _GlobalPanelAppState extends State<GlobalPanelApp> {
  final navigator = GlobalKey<NavigatorState>();
  int revision = -1;
  Uint8List? backdrop;
  void replaceBackdrop(Uint8List? bytes) {
    final previous = backdrop;
    setState(() => backdrop = bytes);
    if (previous != null && !identical(previous, bytes))
      MemoryImage(previous).evict();
  }

  @override
  void initState() {
    super.initState();
    widget.controller.native.addListener(syncPanel);
    widget.controller.beforeExternalLaunch = () async {
      await widget.controller.command('dismiss-dock-panel');
    };
    WidgetsBinding.instance.addPostFrameCallback((_) => syncPanel());
  }

  void syncPanel() {
    final dock = mapOf(widget.controller.native.value['globalDock']);
    final next = dock['panelRevision'] as int? ?? 0;
    if (revision == next) return;
    revision = next;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (navigator.currentState != null &&
        phase != SchedulerPhase.persistentCallbacks &&
        phase != SchedulerPhase.midFrameMicrotasks) {
      scheduleMicrotask(() => _presentPanel(dock, next));
    } else {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _presentPanel(dock, next));
    }
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _presentPanel(Map<String, dynamic> dock, int next) async {
    if (!mounted || revision != next) return;
    final nav = navigator.currentState;
    if (nav == null) return;
    nav.popUntil((r) => r.isFirst);
    final context = nav.overlay!.context;
    if (dock['panel'] == '') {
      replaceBackdrop(null);
      return;
    }
    if (dock['panel'] == 'recents') {
      replaceBackdrop(null);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && revision == next) {
        await widget.controller.command('panel-ready', value: '$next');
      }
      return;
    }
    // 「全部应用」在暗夜 / 蓝玻璃下是压着桌面的整页玻璃，靠这张桌面截图当背景：
    // 外观里没开玻璃时没有截图，整页就只能叠在透明窗口上（浅色会直接变深灰）。
    final appearance = widget.controller.appearance;
    if ((appearance.usesBackdropBlur ||
            appearance.themeStyle == 'nocturne') &&
        widget.controller.gateway is AndroidGateway) {
      final bytes = await AndroidGateway.methods
          .invokeMethod<Uint8List>('panel-backdrop');
      if (!mounted || revision != next || !context.mounted) return;
      if (bytes != null) {
        await precacheImage(MemoryImage(bytes), context);
        if (!mounted || revision != next || !context.mounted) return;
      }
      replaceBackdrop(bytes);
    }
    switch (dock['panel']) {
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
        // 和 UNI 菜单里那颗一样：落到设置页的「垃圾清理」栏，不另开窗口。
        await widget.controller.openSettings(tab: 'cleaner');
      case 'transfer':
        await showFileTransferPopup(context, widget.controller);
      case 'apps':
        await showAppsPanel(context, widget.controller);
      default:
        return;
    }
    // An older route finishing must not dismiss a newly selected panel.
    if (mounted && revision == next) {
      await widget.controller.command('dismiss-dock-panel', value: '$next');
    }
  }

  @override
  void dispose() {
    if (backdrop != null) MemoryImage(backdrop!).evict();
    widget.controller.native.removeListener(syncPanel);
    widget.controller.beforeExternalLaunch = null;
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SystemLocaleScope(
      child: AnimatedBuilder(
      animation: Listenable.merge([widget.controller, AdaptiveQuality.shared]),
      builder: (context, _) {
        final panel =
            mapOf(widget.controller.native.value['globalDock'])['panel'];
        final wallpaperPage = panel == 'apps';
        final hasLiveBackdrop = backdrop != null || wallpaperPage;
        return DockWindowScope(
            expand: (_) async {},
            hasBackdrop: hasLiveBackdrop,
            onPresented: () =>
                widget.controller.command('panel-ready', value: '$revision'),
            child: MaterialApp(
                navigatorKey: navigator,
                debugShowCheckedModeBanner: false,
                theme: launcherTheme(SurfaceStyle.from(
                    widget.controller.appearance,
                    widget.controller.native.value['dark'] == true,
                    adaptToWallpaper: true,
                    lowPower: AdaptiveQuality.shared.degraded)),
                color: Colors.transparent,
                home: Scaffold(
                    backgroundColor: Colors.transparent,
                    resizeToAvoidBottomInset: false,
                    body: panel == 'recents'
                        ? RecentTasksPanel(controller: widget.controller)
                        : backdrop != null
                            ? SizedBox.expand(
                                child: Image.memory(backdrop!,
                                    fit: BoxFit.fill, gaplessPlayback: true))
                            : wallpaperPage
                                ? SceneBackground(
                                    appearance: widget.controller.appearance,
                                    wallpaperCacheWidth: 960,
                                    animateDynamicWallpaper: false,
                                    measureBrightness: false,
                                    child: const SizedBox.expand())
                                : null)));
      }));
}
