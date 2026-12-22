import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../controller/launcher_controller.dart';
import '../theme/launcher_theme.dart';
import '../theme/design_tokens.dart';
import 'glass_surface.dart';
import 'uni_icon.dart';
import 'navigation_app_picker.dart';
import '../l10n/uni_l10n.dart';

/// Desktop preview must never start a second map instance.
class EmbeddedContentPolicy extends InheritedWidget {
  final bool enabled;
  final bool visible;
  const EmbeddedContentPolicy(
      {super.key,
      required this.enabled,
      this.visible = true,
      required super.child});
  static bool allowed(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<EmbeddedContentPolicy>()?.enabled ??
      true;
  static bool visibleOf(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<EmbeddedContentPolicy>()?.visible ??
      true;
  @override
  bool updateShouldNotify(EmbeddedContentPolicy old) =>
      old.enabled != enabled || old.visible != visible;
}

/// 地图纹理尺寸相对卡片像素的缩放（「嵌入地图缩放」开关开启时生效）。
/// 注意：高德 `MainMapActivity` 的 `configChanges` 未声明 `CONFIG_DENSITY`，原生必须
/// 锁死物理屏幕 DPI 以防切全屏重建；因此开启缩放后像素缩为 0.875× 时，高德看到的
/// 逻辑 dp 面积也会同步缩水至约 77%，可能加重卡片内控件挤压/重叠。
const double mapTextureScale = 0.875;

class EmbeddedNavigationCard extends StatefulWidget {
  final LauncherController controller;
  final Map<String, dynamic> navigation;
  const EmbeddedNavigationCard(
      {super.key, required this.controller, required this.navigation});
  @override
  State<EmbeddedNavigationCard> createState() => _EmbeddedNavigationCardState();
}

class _EmbeddedNavigationCardState extends State<EmbeddedNavigationCard>
    with WidgetsBindingObserver {
  static const host = MethodChannel('xyz.i4o.uni.launcher/navigation');
  MethodChannel? channel;
  int? nativeId, textureId;
  int generation = 0;
  bool desiredVisible = false;
  bool? sentVisible;
  bool scheduled = false, syncing = false;
  bool _hasRenderedFrame = false;
  Size? desiredSize, sentSize;
  double? sentScale;
  Map<String, dynamic> status = {};
  final Map<int, Offset> pointers = {};
  final Map<int, int> pointerIds = {};
  Future<void> cleanup = Future<void>.value();
  /// 上一次见到的窗口 epoch（见 [LauncherController.hostEpoch]）。
  int _hostEpoch = -1;
  /// Active press feedback key ('picker' | 'open') for the floating map pill.
  /// Driven manually with GestureDetector instead of InkWell so a Material
  /// ripple/highlight can never linger into the resume snapshot or after HOME.
  String? _pressedAction;
  bool _launchingFullscreen = false;
  String get package => '${widget.navigation['package'] ?? ''}';

  /// 设置「嵌入地图缩放」关闭时按 1:1 渲染，开启时用 [mapTextureScale] 降分辨率。
  double get textureScale {
    final prefs = widget.controller.native.value['integrationPreferences'];
    return (prefs is Map && prefs['mapTextureScale'] == true)
        ? mapTextureScale
        : 1.0;
  }

  void releaseNative() {
    generation++;
    cancelTouches();
    final id = nativeId;
    channel?.setMethodCallHandler(null);
    channel = null;
    nativeId = textureId = null;
    _hasRenderedFrame = false;
    sentVisible = null;
    sentSize = null;
    sentScale = null;
    status = {};
    if (id != null) {
      cleanup = cleanup
          .then((_) => host.invokeMethod<void>('dispose', id))
          .catchError((Object _) {});
    }
  }

  /// 丢掉本地的原生句柄：窗口重建之后它们已经不存在了，这里不向原生发任何
  /// 消息（旧宿主连同一个窗口一起关掉了），下一帧按新宿主重新 create。
  void _forgetNative() {
    generation++;
    channel?.setMethodCallHandler(null);
    channel = null;
    nativeId = textureId = null;
    _hasRenderedFrame = false;
    sentVisible = sentSize = sentScale = null;
    status = {};
    pointers.clear();
    pointerIds.clear();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(EmbeddedNavigationCard old) {
    super.didUpdateWidget(old);
    if ('${old.navigation['package'] ?? ''}' != package ||
        old.navigation['canEmbed'] != widget.navigation['canEmbed']) {
      releaseNative();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    if (_pressedAction != null || _launchingFullscreen) {
      setState(() {
        _pressedAction = null;
        _launchingFullscreen = false;
      });
    }
  }

  void _setPressedAction(String? action) {
    if (_pressedAction == action || !mounted) return;
    setState(() => _pressedAction = action);
  }

  void _afterFrames(int remaining, VoidCallback action) {
    if (!mounted) return;
    if (remaining <= 0) {
      action();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _afterFrames(remaining - 1, action);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _launchFullscreen(LauncherController c) {
    if (_launchingFullscreen) return;
    _launchingFullscreen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_pressedAction != null) {
      setState(() => _pressedAction = null);
    }
    // Wait several frames so TextureView + SurfaceFlinger commit the cleared
    // pill before native captures the resume snapshot for fullscreen return.
    _afterFrames(4, () {
      _launchingFullscreen = false;
      if (!mounted) return;
      c.command('launch-navigation');
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    releaseNative();
    super.dispose();
  }

  void scheduleSync() {
    if (scheduled || syncing) return;
    scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scheduled = false;
      if (mounted) syncNative();
    });
  }

  /// 逻辑尺寸原样下发；原生端因高德未声明 CONFIG_DENSITY 保持物理 DPI，scale 只降
  /// 像素（开启后会减小高德可用 dp 面积，排查控件重叠时建议关闭保持 1:1）。
  Map<String, dynamic> dimensions(Size size) => {
        'width': size.width.toInt(),
        'height': size.height.toInt(),
        'scale': textureScale,
      };

  Future<void> syncNative() async {
    if (syncing) return;
    syncing = true;
    // 缩放开关变了：原生端在 create 时才读取 scale，必须整体重建实时地图。
    if (channel != null && sentScale != null && sentScale != textureScale) {
      releaseNative();
    }
    final epoch = generation;
    try {
      await cleanup;
      if (!mounted || epoch != generation) return;
      if (!desiredVisible || widget.controller.editing) cancelTouches();
      if (channel == null) {
        final size = desiredSize;
        if (!desiredVisible || size == null || status['phase'] == 'failed')
          return;
        final result = await host.invokeMapMethod<String, dynamic>(
            'create', dimensions(size));
        if (result == null || result['id'] is! num) {
          throw StateError('Missing navigation id');
        }
        final id = (result['id'] as num).toInt();
        if (!mounted || epoch != generation) {
          await host.invokeMethod<void>('dispose', id);
          return;
        }
        nativeId = id;
        sentSize = size;
        sentScale = textureScale;
        final current = MethodChannel('xyz.i4o.uni.launcher/map/$id');
        channel = current;
        updateStatus(result);
        int events = 0;
        current.setMethodCallHandler((call) async {
          if (mounted &&
              channel == current &&
              call.method == 'status' &&
              call.arguments is Map) {
            events++;
            updateStatus(Map<String, dynamic>.from(call.arguments));
          }
        });
        final initial =
            await current.invokeMapMethod<String, dynamic>('status');
        if (!mounted || channel != current) return;
        if (initial != null && events == 0) updateStatus(initial);
      }
      final current = channel;
      if (current == null || epoch != generation) return;
      final size = desiredSize;
      // During card editing the grid emits a series of transient sizes.
      // Keep the same live texture and resize the virtual display only once
      // after editing ends, avoiding repeated relayouts inside navigation.
      if (desiredVisible &&
          !widget.controller.editing &&
          size != null &&
          size != sentSize) {
        await current.invokeMethod<void>('resize', dimensions(size));
        if (!mounted || channel != current) return;
        sentSize = size;
      }
      final visible = desiredVisible;
      if (sentVisible != visible) {
        await current.invokeMethod<void>('visible', visible);
        if (!mounted || channel != current) return;
        sentVisible = visible;
      }
    } catch (error) {
      if (mounted && epoch == generation) {
        updateStatus({'phase': 'failed', 'ready': false, 'reason': l10n('地图连接已断开')});
      }
    } finally {
      syncing = false;
      if (mounted &&
          status['phase'] != 'failed' &&
          (epoch != generation ||
              (channel != null &&
                  (sentVisible != desiredVisible ||
                      (desiredVisible &&
                          !widget.controller.editing &&
                          sentSize != desiredSize))))) {
        scheduleSync();
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
  }

  void updateStatus(Map<String, dynamic> value) {
    final nextTexture = value['textureId'];
    final nextPhase = value['phase'];
    final nextReady = value['ready'] == true;
    final surfaceBlank = value['surfaceBlank'] == true;
    final nextRendered = (nextPhase == 'failed' ||
            nextPhase == 'unavailable' ||
            surfaceBlank)
        ? false
        : (_hasRenderedFrame || nextReady);
    if (mapEquals(status, value) &&
        _hasRenderedFrame == nextRendered &&
        (nextTexture is! num || textureId == nextTexture.toInt())) return;
    setState(() {
      status = value;
      _hasRenderedFrame = nextRendered;
      if (nextTexture is num) textureId = nextTexture.toInt();
    });
  }

  void sendTouch(int action, int index) {
    final current = channel;
    if (current == null || pointers.isEmpty) return;
    current.invokeMethod<void>('touch', {
      'action': action,
      'actionIndex': index,
      'pointers': [
        for (final entry in pointers.entries)
          {
            'id': pointerIds[entry.key],
            'x': entry.value.dx,
            'y': entry.value.dy
          }
      ],
    }).catchError((Object _) {});
  }

  void cancelTouches() {
    if (pointers.isNotEmpty) sendTouch(3, 0);
    pointers.clear();
    pointerIds.clear();
  }

  void touch(PointerEvent event, Size size, int action) {
    if (!desiredVisible ||
        widget.controller.editing ||
        channel == null ||
        size.isEmpty) return;
    final key = event.pointer;
    if (action == 0) {
      if (pointers.containsKey(key) || pointers.length >= 10) return;
      int id = 0;
      while (pointerIds.containsValue(id)) {
        id++;
      }
      pointerIds[key] = id;
    } else if (!pointers.containsKey(key)) {
      return;
    }
    pointers[key] = Offset(
        (event.localPosition.dx / size.width).clamp(0.0, 1.0).toDouble(),
        (event.localPosition.dy / size.height).clamp(0.0, 1.0).toDouble());
    final index = pointers.keys.toList().indexOf(key);
    if (action == 3) {
      cancelTouches();
      return;
    }
    sendTouch(
        pointers.length > 1 && action == 0
            ? 5
            : pointers.length > 1 && action == 1
                ? 6
                : action,
        index);
    if (action == 1) {
      pointers.remove(key);
      pointerIds.remove(key);
    }
  }

  Widget _floatingPillButton({
    required Key key,
    required String actionId,
    required String tooltip,
    required IconData icon,
    required double iconSize,
    required BorderRadius borderRadius,
    required VoidCallback onTap,
  }) {
    final pressed = _pressedAction == actionId;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _setPressedAction(actionId),
          onTapUp: (_) => _setPressedAction(null),
          onTapCancel: () => _setPressedAction(null),
          onTap: () {
            _setPressedAction(null);
            onTap();
          },
          child: Container(
            width: Design.px(60),
            height: Design.px(60),
            decoration: BoxDecoration(
              color: pressed ? const Color(0x2EFFFFFF) : Colors.transparent,
              borderRadius: borderRadius,
            ),
            child: Center(
              child: Icon(
                icon,
                size: iconSize,
                color: pressed ? Colors.white70 : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _floatingMapActions(BuildContext context, LauncherController c) {
    final refreshing = status['ready'] != true && _hasRenderedFrame;
    return Positioned(
      left: Design.px(14),
      bottom: Design.px(14),
      child: Container(
        key: const ValueKey('nav-floating-actions'),
        height: Design.px(60),
        decoration: BoxDecoration(
          color: const Color(0xB312161E),
          borderRadius: BorderRadius.circular(Design.px(30)),
          border: Border.all(color: const Color(0x3DFFFFFF), width: 1),
          boxShadow: const [
            BoxShadow(
              color: Color(0x40000000),
              blurRadius: 10,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (refreshing)
              Padding(
                padding: EdgeInsets.only(left: Design.px(12)),
                child: SizedBox(
                  key: const ValueKey('nav-floating-spinner'),
                  width: Design.px(16),
                  height: Design.px(16),
                  child: const CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white70,
                  ),
                ),
              ),
            _floatingPillButton(
              key: const ValueKey('nav-floating-picker'),
              actionId: 'picker',
              tooltip: l10n('切换导航应用'),
              icon: Icons.swap_horiz,
              iconSize: Design.px(30),
              borderRadius: BorderRadius.horizontal(
                  left: Radius.circular(Design.px(30))),
              onTap: () => showNavigationPicker(context, c),
            ),
            Container(
              width: 1,
              height: Design.px(28),
              color: const Color(0x33FFFFFF),
            ),
            _floatingPillButton(
              key: const ValueKey('nav-floating-open'),
              actionId: 'open',
              tooltip: l10n('全屏打开导航'),
              icon: Icons.open_in_full,
              iconSize: Design.px(28),
              borderRadius: BorderRadius.horizontal(
                  right: Radius.circular(Design.px(30))),
              onTap: () => _launchFullscreen(c),
            ),
          ],
        ),
      ),
    );
  }

  Widget liveMap(BoxConstraints constraints,
      {required bool showFloatingControls}) {
    final size = constraints.biggest;
    final scale = View.of(context).physicalSize.width / Design.canvasWidth;
    if (size.isFinite && !size.isEmpty && scale > 0) {
      desiredSize = Size((size.width * scale).round().clamp(1, 1920).toDouble(),
          (size.height * scale).round().clamp(1, 1080).toDouble());
      scheduleSync();
    }
    final showPill = showFloatingControls && !widget.controller.editing;
    return Stack(fit: StackFit.expand, children: [
      RawGestureDetector(
        gestures: widget.controller.editing
            ? <Type, GestureRecognizerFactory>{}
            : <Type, GestureRecognizerFactory>{
                EagerGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                  () => EagerGestureRecognizer(),
                  (instance) {},
                ),
              },
        child: Listener(
          key: const ValueKey('map-live-input'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => touch(e, size, 0),
          onPointerMove: (e) => touch(e, size, 2),
          onPointerUp: (e) => touch(e, size, 1),
          onPointerCancel: (e) => touch(e, size, 3),
          child: Stack(fit: StackFit.expand, children: [
            ColoredBox(
                key: const ValueKey('map-opaque-backdrop'),
                color: SurfaceStyle.of(context).snapshotBase),
            if (textureId != null)
              Texture(
                  key: const ValueKey('map-live-texture'),
                  textureId: textureId!),
            if (status['ready'] != true &&
                !_hasRenderedFrame &&
                (textureId == null || status['surfaceBlank'] == true))
              Positioned.fill(
                  child: IgnorePointer(
                      child: DecoratedBox(
                          key: const ValueKey('map-loading-veil'),
                          decoration: BoxDecoration(
                              color: SurfaceStyle.of(context).snapshotBase),
                          child: Center(
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                UniIcon('nav',
                                    size: Design.px(44),
                                    color: SurfaceStyle.of(context).accent),
                                SizedBox(height: Design.px(14)),
                                Text(
                                    l10n(status['reason']?.toString() ??
                                        l10n('正在载入实时地图')),
                                    style: TextStyle(
                                        fontSize: Design.px(18),
                                        color: SurfaceStyle.of(context).muted)),
                                SizedBox(height: Design.px(14)),
                                const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2)),
                              ])))))
            else if (!showPill && status['ready'] != true)
              const Positioned(
                  right: 12,
                  top: 12,
                  child: IgnorePointer(
                      child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2)))),
          ]),
        ),
      ),
      if (showPill) _floatingMapActions(context, widget.controller),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context), c = widget.controller;
    // 窗口重建、引擎被新窗口接管：实时地图归旧窗口所有，已经关掉了。这里只把
    // 本地句柄作废，下面的 scheduleSync() 会照新的原生宿主重建一张。
    final hostEpoch = c.hostEpoch;
    if (_hostEpoch != hostEpoch) {
      _hostEpoch = hostEpoch;
      if (channel != null) _forgetNative();
    }
    final displayName = c.appName(
        {'package': package, 'label': widget.navigation['label'] ?? l10n('高德地图')});
    final allowed = EmbeddedContentPolicy.allowed(context);
    final canEmbed = widget.navigation['canEmbed'] == true &&
        allowed &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;
    desiredVisible = canEmbed &&
        EmbeddedContentPolicy.visibleOf(context) &&
        !c.settings &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    scheduleSync();
    final failed =
        status['phase'] == 'failed' || status['phase'] == 'unavailable';
    final prefs = c.native.value['integrationPreferences'];
    final hideTitle =
        prefs is Map ? prefs['navigationCardTitleHidden'] != false : true;
    return Column(children: [
      if (!hideTitle)
        Padding(
            padding: EdgeInsets.symmetric(
                horizontal: Design.px(24), vertical: Design.px(14)),
            child: Row(children: [
              UniIcon('nav', color: s.accent, size: Design.px(25)),
              SizedBox(width: Design.px(12)),
              Expanded(
                  child: InkWell(
                      key: const ValueKey('nav-title-open'),
                      onTap: () => c.command('launch-navigation'),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(
                            child: Text(l10n(displayName),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: Design.px(23)))),
                      ]))),
              IconAction(
                  key: const ValueKey('nav-app-picker'),
                  icon: Icons.swap_horiz,
                  label: l10n('选择导航应用'),
                  size: Design.px(38),
                  onTap: () => showNavigationPicker(context, c)),
              IconAction(
                  icon: Icons.open_in_full,
                  label: l10n('全屏打开导航'),
                  size: Design.px(38),
                  onTap: () => c.command('launch-navigation')),
            ])),
      Expanded(
          child: canEmbed && !failed
              ? LayoutBuilder(
                  builder: (context, constraints) =>
                      liveMap(constraints, showFloatingControls: hideTitle))
              : Center(
                  child: Padding(
                      padding: EdgeInsets.all(Design.px(30)),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        UniIcon('nav', size: Design.px(60), color: s.accent),
                        SizedBox(height: Design.px(20)),
                        Text(l10n(!allowed
                                ? l10n('地图卡片预览')
                                : (!canEmbed
                                        ? widget.navigation['reason']
                                            ?.toString()
                                        : status['reason']?.toString()) ??
                                    l10n('等待导航应用')),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: Design.px(23), color: s.muted)),
                        SizedBox(height: Design.px(24)),
                        if (allowed)
                          FilledButton(
                              onPressed: () => c.command('launch-navigation'),
                              child: Text(l10n('全屏打开导航'))),
                        if (failed && allowed)
                          Wrap(
                              spacing: Design.px(12),
                              alignment: WrapAlignment.center,
                              children: [
                                TextButton(
                                    onPressed: () => setState(releaseNative),
                                    child: Text(l10n('重新尝试嵌入'))),
                                TextButton(
                                    onPressed: () =>
                                        showNavigationPicker(context, c),
                                    child: Text(l10n('切换导航应用'))),
                              ]),
                      ]))))
    ]);
  }
}
