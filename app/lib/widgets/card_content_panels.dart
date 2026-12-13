part of 'card_content.dart';

final _activeAppsRoutes = Expando<ModalRoute<void>>('activeAppsRoutes');
bool _openingAppsPanel = false;

void _closeAppsRoute(NavigatorState nav, ModalRoute<void> route) {
  if (!route.isActive) return;
  if (route.isCurrent) {
    nav.pop();
    return;
  }
  nav.popUntil((r) => r == route);
  if (route.isCurrent) nav.pop();
}

/// Closes any in-app `_AppsPageRoute` currently active on [nav].
void dismissAppsPanel(NavigatorState nav) {
  final active = _activeAppsRoutes[nav];
  if (active != null && active.isActive) {
    _closeAppsRoute(nav, active);
  }
}

Future<void> showAppsPanel(BuildContext context, LauncherController c) async {
  final nav = Navigator.of(context);
  final active = _activeAppsRoutes[nav];
  if (active != null && active.isActive) {
    _closeAppsRoute(nav, active);
    return;
  }
  if (_openingAppsPanel) return;
  _openingAppsPanel = true;
  NavigatorState? pushedNav;
  _AppsPageRoute? pageRoute;
  Future<void>? routeFuture;
  DockWindowScope? dock;
  try {
    if (await c.presentGlobalPanel('apps') || !context.mounted) return;
    pushedNav = Navigator.of(context);
    final existing = _activeAppsRoutes[pushedNav];
    if (existing != null && existing.isActive) {
      _closeAppsRoute(pushedNav, existing);
      return;
    }
    dismissFallbackRecents(pushedNav);
    dock = DockWindowScope.of(context);
    // 底栏要留在这一页下面：route 不透明的话，底下那一截底栏根本不会画出来。
    // 模态遮罩默认铺满整屏，会把让出来的底栏点击吃掉，所以遮罩也要挖掉同一截。
    pageRoute =
        _AppsPageRoute(child: RepaintBoundary(child: _AppsPage(controller: c)));
    _activeAppsRoutes[pushedNav] = pageRoute;
    routeFuture = pushedNav.push(pageRoute);
  } finally {
    _openingAppsPanel = false;
  }
  if (dock?.onPresented != null) {
    await WidgetsBinding.instance.endOfFrame;
    if (context.mounted) await dock!.onPresented!();
  }
  await routeFuture;
  if (identical(_activeAppsRoutes[pushedNav], pageRoute)) {
    _activeAppsRoutes[pushedNav] = null;
  }
}

/// 卡片 / 底栏点进来：把这张音乐卡铺满整页（网格里只剩它一张，顶部栏与底栏照常
/// 显示，收起就回原页）。
///
/// [cardId] 是被点的那张卡（底栏没有具体卡片，留空）。桌面有两张音乐卡时必须
/// 传进来，否则会铺满 `cards` 里的第一张、顺带把桌面翻到那一页。
///
/// 这里**不再先转交全局底栏面板**（2026-11-13 实车反馈）：车机上底栏服务常态在跑，
/// `presentGlobalPanel('media')` 于是总是成立，点卡片出来的是另一套 1040 宽的旧弹层，
/// 而且它是压在桌面之上的独立 overlay —— 关掉后桌面还会僵住。桌面这一侧自己就能把
/// 卡片铺满，不需要那个窗口。
final _activeMusicDialogRoutes =
    Expando<ModalRoute<void>>('activeMusicDialogRoutes');

Future<void> showMusicPlayer(BuildContext context, LauncherController c,
    {String? cardId, bool toggle = false}) async {
  // 底栏窗口的引擎里没有桌面，只能请主窗口代开（原生死转发 focus-music-card）。
  if (c.isGlobalDock) {
    await c.command('focus-music-card');
    return;
  }
  final nav = Navigator.of(context);
  final existing = _activeMusicDialogRoutes[nav];
  if (existing != null && existing.isActive) {
    if (toggle) {
      _closeAppsRoute(nav, existing);
    }
    return;
  }
  if (c.focusMusicCard(
      cardId: cardId, allowCloseSettings: true, toggle: toggle)) {
    return;
  }
  // 桌面上删光了音乐卡片时，也以新版黑胶全屏播放器弹窗呈现（编辑态不弹窗）。
  if (!context.mounted || c.editing) return;
  final route = _MusicDialogRoute(
    builder: (dialogContext) => Dialog.fullscreen(
      backgroundColor: Colors.transparent,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          Design.px(32),
          Design.px(16),
          Design.px(32),
          Design.px(24),
        ),
        child: GlassSurface(
          padding: EdgeInsets.zero,
          card: true,
          sampleBackdrop: false,
          glow: SurfaceStyle.of(dialogContext).cardGlow('music'),
          child: ClipRect(
            child: _MusicCardFull(
              controller: c,
              onClose: () => Navigator.of(dialogContext).pop(),
            ),
          ),
        ),
      ),
    ),
  );
  _activeMusicDialogRoutes[nav] = route;
  await nav.push(route);
  if (identical(_activeMusicDialogRoutes[nav], route)) {
    _activeMusicDialogRoutes[nav] = null;
  }
}

class _MusicDialogRoute extends PopupRoute<void> {
  final WidgetBuilder builder;
  _MusicDialogRoute({required this.builder});

  @override
  Color? get barrierColor => Colors.black.withValues(alpha: .35);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildModalBarrier() {
    return LayoutBuilder(builder: (context, constraints) {
      final dock = constraints.maxWidth * 96 / 1920;
      return Column(children: [
        Expanded(child: super.buildModalBarrier()),
        SizedBox(height: dock),
      ]);
    });
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    return Padding(
      padding: EdgeInsets.only(bottom: Design.px(96)),
      child: builder(context),
    );
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    return FadeTransition(
      opacity: CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic),
      child: child,
    );
  }
}

class _AppsPageRoute extends PageRouteBuilder<void> {
  _AppsPageRoute({required Widget child})
      : super(
            opaque: false,
            pageBuilder: (_, __, ___) => child,
            transitionDuration: const Duration(milliseconds: 150),
            reverseTransitionDuration: const Duration(milliseconds: 130),
            transitionsBuilder: (_, animation, __, page) => FadeTransition(
                opacity: CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                    reverseCurve: Curves.easeInCubic),
                child: page));

  @override
  Widget buildModalBarrier() {
    return LayoutBuilder(builder: (context, constraints) {
      final dock = constraints.maxWidth * 96 / 1920;
      return Column(children: [
        Expanded(child: super.buildModalBarrier()),
        SizedBox(height: dock),
      ]);
    });
  }
}

class _AppsPage extends StatelessWidget {
  final LauncherController controller;
  const _AppsPage({required this.controller});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final content = AppPanel(controller: controller, fullPage: true);
    // 玻璃必须能采样后面的场景；旧实色页面底板会抹掉壁纸细节。
    // 暗夜同属玻璃一路：它也要看见桌面，只是靠自己那套近黑薄雾 + 高斯。
    final glassy = s.liquidGlass || s.nocturne;
    // 全局面板窗口本身就停在底栏上沿；主窗口这条路由要自己把底栏那一截让出来。
    final dockHole = controller.isGlobalDock ? 0.0 : Design.px(96);
    final page = Scaffold(
        backgroundColor: glassy ? Colors.transparent : s.background,
        body: Padding(
            padding: EdgeInsets.fromLTRB(
                Design.px(28), Design.px(28), Design.px(28), Design.px(12)),
            child: glassy
                ? GlassSurface(
                    key: const ValueKey('apps-page-material'),
                    // 整页压的是桌面，不是别的卡片：给实底就等于把桌面盖住。
                    sheet: s.liquidGlass,
                    page: s.nocturne,
                    padding: EdgeInsets.fromLTRB(Design.px(32), Design.px(20),
                        Design.px(32), Design.px(20)),
                    child: content)
                : content));
    return CanvasScope(
        child: Column(children: [
          Expanded(child: page),
          if (dockHole > 0)
            IgnorePointer(child: SizedBox(height: dockHole)),
        ]));
  }
}

class AppPanel extends StatefulWidget {
  final LauncherController controller;
  final bool fullPage;
  const AppPanel({super.key, required this.controller, this.fullPage = false});
  @override
  State<AppPanel> createState() => _AppPanelState();
}

class _AppPanelState extends State<AppPanel> {
  bool enabled = true;

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
      valueListenable: widget.controller.native,
      select: (state) => [state['apps'], state['appNames']],
      builder: (context, state) {
        final s = SurfaceStyle.of(context);
        // 系统应用默认都在。不可启动的内部组件仍然不进网格。
        final base = (state['apps'] is List ? state['apps'] as List : const [])
            .whereType<Map>()
            .where((app) => app['launchable'] != false)
            .toList();
        final enabledApps =
            base.where((app) => app['enabled'] != false).toList();
        final disabledApps =
            base.where((app) => app['enabled'] == false).toList();
        final apps = enabled ? enabledApps : disabledApps;

        final pills = _FilterPills(
            enabled: enabled,
            enabledCount: enabledApps.length,
            disabledCount: disabledApps.length,
            onPick: (value) => setState(() => enabled = value));
        // 整页把「已启用 / 已禁用」放进标题栏右侧，网格与标题左缘对齐。
        // 非整页（没有标题栏）仍把筛选留在网格上方。
        final innerPadding = widget.fullPage
            ? EdgeInsets.only(top: Design.px(8))
            : EdgeInsets.fromLTRB(
                Design.px(32), Design.px(22), Design.px(32), Design.px(22));
        final grid = Expanded(
            child: apps.isEmpty
                ? Center(
                    child: Text(enabled ? '暂无已启用应用' : '暂无已禁用应用',
                        style:
                            TextStyle(color: s.muted, fontSize: Design.px(24))))
                : LayoutBuilder(builder: (context, box) {
                    if (box.maxWidth <= 1) return const SizedBox.shrink();
                    final columns = (box.maxWidth / Design.px(200))
                        .floor()
                        .clamp(4, 8);
                    return GridView.builder(
                        key: ValueKey(enabled
                            ? 'apps-enabled-grid'
                            : 'apps-disabled-grid'),
                        padding:
                            EdgeInsets.symmetric(vertical: Design.px(6)),
                        itemCount: apps.length,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: columns,
                            mainAxisSpacing: Design.px(26),
                            crossAxisSpacing: Design.px(16),
                            mainAxisExtent: Design.px(146)),
                        itemBuilder: (_, i) {
                          final raw = apps[i];
                          return _AppTile(
                              app: raw is Map<String, dynamic>
                                  ? raw
                                  : mapOf(raw),
                              controller: widget.controller,
                              index: i);
                        });
                  }));
        final inner = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.fullPage) ...[
                Row(children: [pills]),
                SizedBox(height: Design.px(18)),
              ],
              grid,
            ]);

        // 整页玻璃（液态玻璃 / 暗夜）外层已经是一张带边框的面板。筛选和网格
        // 直接铺在这张面板里，不再套第二张带边框的内卡。
        // 经典没有外层玻璃，这一张面板就是唯一的边框。
        final glassyPage = widget.fullPage && (s.liquidGlass || s.nocturne);
        final panel = glassyPage
            ? Padding(
                key: const ValueKey('apps-panel'),
                padding: innerPadding,
                child: inner)
            : GlassSurface(
                key: const ValueKey('apps-panel'),
                sheet: s.liquidGlass,
                radius: s.radius,
                padding: innerPadding,
                child: inner);

        if (!widget.fullPage) return panel;
        return Column(children: [
          _header(context, s, trailing: pills),
          SizedBox(height: Design.px(12)),
          Expanded(child: panel),
        ]);
      });

  /// `.ap-hd`：标题在左，已启用 / 已禁用与右上角关闭键在最右。
  Widget _header(BuildContext context, SurfaceStyle s,
          {required Widget trailing}) =>
      SizedBox(
          height: Design.px(58),
          child: Row(children: [
            Text('全部应用',
                style: TextStyle(
                    fontSize: Design.px(32),
                    fontWeight: FontWeight.w500,
                    letterSpacing: Design.px(.36))),
            const Spacer(),
            trailing,
            SizedBox(width: Design.px(16)),
            IconAction(
                key: const ValueKey('apps-close'),
                icon: Icons.close,
                label: '关闭全部应用',
                size: Design.px(54),
                iconSize: Design.px(25),
                soft: true,
                onTap: () => Navigator.pop(context)),
          ]));
}

/// `.apf`：已启用 / 已禁用两颗胶囊，按当前主题着色。
class _FilterPills extends StatelessWidget {
  final bool enabled;
  final int enabledCount, disabledCount;
  final ValueChanged<bool> onPick;
  const _FilterPills(
      {required this.enabled,
      required this.enabledCount,
      required this.disabledCount,
      required this.onPick});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final outerRadius = BorderRadius.circular(s.controlRadius);
    final row = Padding(
        padding: EdgeInsets.all(Design.px(4.8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _pill(s, 'apps-enabled', '已启用', enabledCount, enabled, true),
          _pill(s, 'apps-disabled', '已禁用', disabledCount, !enabled, false),
        ]));
    if (s.liquidGlass) {
      return LiquidMaterial(radius: outerRadius, shadow: false, child: row);
    }
    return Container(
        decoration: BoxDecoration(
            color: s.nocturne ? s.text.withValues(alpha: .05) : s.soft,
            border: Border.all(
                color: s.nocturne ? s.text.withValues(alpha: .075) : s.edge),
            borderRadius: outerRadius),
        child: row);
  }

  Widget _pill(SurfaceStyle s, String key, String label, int count, bool on,
      bool pickEnabled) {
    final innerRadius = BorderRadius.circular(
        (s.controlRadius - Design.px(4)).clamp(0.0, s.controlRadius));
    final fg = on
        ? ChoiceButton.foregroundOf(s, ChoiceKind.filled, true)
        : (s.nocturne ? s.muted : s.text);
    final countColor = on
        ? fg.withValues(alpha: .72)
        : (s.nocturne ? s.text.withValues(alpha: .52) : s.muted);
    final BoxDecoration deco;
    if (!on) {
      deco = BoxDecoration(borderRadius: innerRadius);
    } else if (s.nocturne) {
      deco = BoxDecoration(
          gradient: s.nocturneFilledGradient,
          border: Border.fromBorderSide(s.nocturneFilledSide()),
          borderRadius: innerRadius,
          boxShadow: s.nocturneFilledShadows);
    } else if (s.liquidGlass) {
      deco = BoxDecoration(
          color: s.accent.withValues(alpha: s.dark ? .24 : .18),
          border: Border.all(
              color: s.accent.withValues(alpha: s.dark ? .76 : .70),
              width: 1.2),
          borderRadius: innerRadius);
    } else {
      deco = BoxDecoration(
          color: s.accent,
          border: Border.all(color: s.controlSelectedBorder),
          borderRadius: innerRadius);
    }
    return LiquidPress(
        child: GestureDetector(
            key: ValueKey(key),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              tapFeedback();
              onPick(pickEnabled);
            },
            child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                height: Design.px(48),
                padding: EdgeInsets.symmetric(horizontal: Design.px(26.4)),
                decoration: deco,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(label,
                      style: TextStyle(
                          fontSize: Design.px(18.6),
                          fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                          color: fg)),
                  SizedBox(width: Design.px(10.8)),
                  Text('$count',
                      style: TextStyle(
                          fontSize: Design.px(15),
                          fontWeight: FontWeight.w500,
                          color: countColor)),
                ]))));
  }
}

/// Keeps the pressed material, clipping path and visible icon frame on the
/// same bounds. Previously the InkWell filled the complete grid cell while
/// the frame was only 104px, which made the highlight visibly jump in size.
final BorderRadius _appHitRadius = BorderRadius.circular(Design.px(24));
final BorderRadius _appIconRadius = BorderRadius.circular(Design.px(21));

class _AppTile extends StatelessWidget {
  final Map<String, dynamic> app;
  final LauncherController controller;
  final int index;
  const _AppTile(
      {required this.app, required this.controller, required this.index});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context),
        bytes = app['iconBytes'],
        label = controller.appName(app),
        id = app['id']?.toString(),
        keyId = app['package']?.toString() ?? id ?? 'index-$index',
        settingsEntry = id != null &&
            (id.endsWith('/.DesktopSettings') ||
                id.endsWith('/xyz.i4o.uni.launcher.DesktopSettings')),
        tap =
            id == null || app['enabled'] == false || app['launchable'] == false
                ? null
                : settingsEntry
                    ? () {
                        if (!controller.isGlobalDock)
                          Navigator.of(context).pop();
                        controller.openSettings();
                      }
                    : () => controller.command('launch-app', value: id);
    final iconSize = Design.px(98);
    final dimmed = tap == null;
    final fallbackIconColor =
        dimmed ? s.accent.withValues(alpha: s.accent.a * .45) : s.accent;
    final icon = bytes is Uint8List
        ? Image.memory(bytes,
            cacheWidth: 128,
            width: iconSize,
            height: iconSize,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            opacity: dimmed ? const AlwaysStoppedAnimation(.45) : null,
            filterQuality: FilterQuality.medium,
            errorBuilder: (context, error, stack) =>
                UniIcon('apps', size: Design.px(60), color: fallbackIconColor))
        : UniIcon('apps', size: Design.px(60), color: fallbackIconColor);
    final frame = Material(
        key: ValueKey('app-icon-frame-$keyId'),
        color: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: _appHitRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            key: ValueKey('app-icon-ink-$keyId'),
            borderRadius: _appHitRadius,
            highlightColor: s.accent.withValues(alpha: .18),
            hoverColor: s.accent.withValues(alpha: .08),
            focusColor: s.accent.withValues(alpha: .12),
            splashColor: s.accent.withValues(alpha: .14),
            onLongPress: () => showAppMenu(context, controller, app),
            onTap: tap,
            child: SizedBox.square(
                dimension: Design.px(110),
                child: Center(
                    child: SizedBox.square(
                        dimension: iconSize,
                        child: ClipRRect(
                            borderRadius: _appIconRadius,
                            child: Center(child: icon)))))));
    return RepaintBoundary(
        child: Column(children: [
      Semantics(
          button: true,
          label: label,
          enabled: tap != null,
          child: Tooltip(
              message: label,
              child: LiquidPress(enabled: tap != null, child: frame))),
      SizedBox(height: Design.px(9)),
      // 名称行给死高度：中英混排的字体度量会差出 1px，交给 Column 自适应就会
      // 顶破 gridDelegate 的 mainAxisExtent（0.667 的溢出条，实测见过）。
      SizedBox(
          height: Design.px(26),
          child: Center(
              child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: Design.px(4)),
                  child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: tap == null
                          ? null
                          : () {
                              tapFeedback();
                              tap();
                            },
                      onLongPress: () => showAppMenu(context, controller, app),
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: Design.px(19),
                              height: 1.25,
                              letterSpacing: Design.px(.2),
                              color: tap == null
                                  ? s.muted
                                  : s.text.withValues(alpha: .88))))))),
    ]));
  }
}

Future<void> showAppMenu(BuildContext context, LauncherController c,
    Map<String, dynamic> app) async {
  final action = await showLauncherSheet<String>(context,
      title: c.appName(app),
      closeLabel: '关闭应用菜单',
      width: Design.px(520),
      height: Design.px(480),
      glowType: 'shortcuts',
      builder: (context) => Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
                key: const ValueKey('app-menu-rename'),
                leading: const Icon(Icons.edit_outlined),
                title: const Text('重命名'),
                onTap: () => Navigator.pop(context, 'rename')),
            ListTile(
                key: const ValueKey('app-menu-info'),
                leading: const Icon(Icons.info_outline),
                title: const Text('应用信息'),
                onTap: () => Navigator.pop(context, 'app-info')),
            ListTile(
                key: const ValueKey('app-menu-toggle-enabled'),
                leading: Icon(app['enabled'] == false
                    ? Icons.check_circle_outline
                    : Icons.block),
                title: Text(app['enabled'] == false ? '启用' : '禁用'),
                enabled: app['canChangeEnabled'] != false,
                onTap: app['canChangeEnabled'] == false
                    ? null
                    : () => Navigator.pop(
                        context,
                        app['enabled'] == false
                            ? 'app-enable'
                            : 'app-disable')),
            ListTile(
                key: const ValueKey('app-menu-uninstall'),
                leading: const Icon(Icons.delete_outline),
                title: const Text('卸载'),
                enabled: app['canUninstall'] == true,
                onTap: app['canUninstall'] == true
                    ? () => Navigator.pop(context, 'request-uninstall')
                    : null),
          ]));
  if (action == 'rename' && context.mounted) {
    final name = await showLauncherSheet<String>(context,
        title: '重命名应用',
        subtitle: '${app['label'] ?? app['package'] ?? ''}',
        closeLabel: '关闭应用重命名',
        width: Design.px(680),
        height: Design.px(390),
        glowType: 'shortcuts',
        builder: (_) => _AppNameEditor(initial: c.appName(app)));
    if (name != null && app['package'] != null) {
      await c.renameApp('${app['package']}', name);
    }
  } else if (action != null) {
    await c.command(action, value: '${app['package']}');
  }
}

class _AppNameEditor extends StatefulWidget {
  final String initial;
  const _AppNameEditor({required this.initial});
  @override
  State<_AppNameEditor> createState() => _AppNameEditorState();
}

class _AppNameEditorState extends State<_AppNameEditor> {
  late final input = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
            key: const ValueKey('app-name-input'),
            autofocus: true,
            controller: input,
            maxLength: 24,
            maxLines: 1,
            decoration: const InputDecoration(labelText: '桌面显示名称'),
            onSubmitted: (value) => Navigator.pop(context, value)),
        SizedBox(height: Design.px(24)),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(
              key: const ValueKey('app-name-reset'),
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('恢复系统名称')),
          SizedBox(width: Design.px(16)),
          FilledButton(
              key: const ValueKey('app-name-save'),
              onPressed: () => Navigator.pop(context, input.text),
              child: const Text('保存')),
        ])
      ]));
}
