part of 'card_content.dart';

Future<void> showAppsPanel(BuildContext context, LauncherController c) async {
  if (await c.presentGlobalPanel('apps') || !context.mounted) return;
  final dock = DockWindowScope.of(context);
  final s = SurfaceStyle.of(context);
  // 玻璃皮肤和暗夜都靠「采样下层」出效果：route 一旦不透明，桌面就整片不绘制，
  // 玻璃没有东西可采，只剩一块实色底（暗夜之前就是这样变成灰板的）。
  // 整页一律透：外观里的「玻璃」开关管的是模糊强度，不该把桌面重新挡住。
  final glassy = s.liquidGlass || s.nocturne;
  final route = Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: !glassy,
      pageBuilder: (_, __, ___) =>
          RepaintBoundary(child: _AppsPage(controller: c)),
      transitionDuration: const Duration(milliseconds: 150),
      reverseTransitionDuration: const Duration(milliseconds: 130),
      transitionsBuilder: (_, animation, __, child) => FadeTransition(
          opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic),
          child: child)));
  if (dock?.onPresented != null) {
    await WidgetsBinding.instance.endOfFrame;
    if (context.mounted) await dock!.onPresented!();
  }
  await route;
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
Future<void> showMusicPlayer(BuildContext context, LauncherController c,
    {String? cardId}) async {
  // 底栏窗口的引擎里没有桌面，只能请主窗口代开（原生死转发 focus-music-card）。
  if (c.isGlobalDock) {
    await c.command('focus-music-card');
    return;
  }
  if (c.focusMusicCard(cardId: cardId)) return;
  // 一张音乐卡都没有：退回老的媒体面板，至少还能换音源。
  if (!context.mounted) return;
  await showMediaPanel(context, c);
}

Future<void> showMediaPanel(BuildContext context, LauncherController c) async {
  if (await c.presentGlobalPanel('media') || !context.mounted) return;
  await showLauncherSheet<void>(context,
      title: '正在播放',
      titleWidget: MediaSourceBadge(controller: c, titleBar: true),
      closeLabel: '关闭音乐详情',
      width: Design.px(1040),
      glowType: 'music',
      // 稿子 f5 的 `.v2-src`：换音源在播放器里换，桌面卡片上不再放这颗键。
      actions: Builder(
          builder: (sheet) => IconAction(
              key: const ValueKey('media-app-picker'),
              icon: Icons.swap_horiz,
              label: '选择音乐应用',
              size: Design.px(54),
              iconSize: Design.px(25),
              soft: true,
              onTap: () => showMusicPicker(sheet, c))),
      builder: (context) => MediaPanel(controller: c));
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
    return CanvasScope(
        child: Scaffold(
            backgroundColor: glassy ? Colors.transparent : s.background,
            body: Padding(
                padding: EdgeInsets.all(Design.px(28)),
                child: glassy
                    ? GlassSurface(
                        key: const ValueKey('apps-page-material'),
                        // 整页压的是桌面，不是别的卡片：给实底就等于把桌面盖住。
                        sheet: s.liquidGlass,
                        page: s.nocturne,
                        padding: EdgeInsets.fromLTRB(
                            Design.px(32),
                            Design.px(20),
                            Design.px(32),
                            Design.px(20)),
                        child: content)
                    : content)));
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
  bool showSystem = true;

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
      valueListenable: widget.controller.native,
      select: (state) => [state['apps'], state['appNames']],
      builder: (context, state) {
        final s = SurfaceStyle.of(context);
        // 「显示系统应用」与「可启动」先落一层底表，两颗胶囊的计数和网格用同一份，
        // 数字才对得上格子。
        final base = (state['apps'] is List ? state['apps'] as List : const [])
            .whereType<Map>()
            .where((app) => showSystem || app['isSystem'] != true)
            .where((app) => app['launchable'] != false)
            .toList();
        final enabledApps =
            base.where((app) => app['enabled'] != false).toList();
        final disabledApps =
            base.where((app) => app['enabled'] == false).toList();
        final apps = enabled ? enabledApps : disabledApps;

        // 稿子 `.ap-panel`：20.83 圆角、20/30/30 内边距——筛选和网格同住一张卡，
        // 不再有左侧那条独立筛选列。
        final innerPadding = EdgeInsets.fromLTRB(
            Design.px(32), Design.px(22), Design.px(32), Design.px(22));
        final inner = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                _FilterPills(
                    enabled: enabled,
                    enabledCount: enabledApps.length,
                    disabledCount: disabledApps.length,
                    onPick: (value) => setState(() => enabled = value)),
                const Spacer(),
                // `.ap-tools .tip`
                Text('长按图标可编辑',
                    style: TextStyle(
                        fontSize: Design.px(16),
                        letterSpacing: Design.px(.24),
                        color: s.muted)),
              ]),
              SizedBox(height: Design.px(18)),
              Expanded(
                  child: apps.isEmpty
                      ? Center(
                          child: Text(enabled ? '暂无已启用应用' : '暂无已禁用应用',
                              style: TextStyle(
                                  color: s.muted, fontSize: Design.px(24))))
                      : LayoutBuilder(builder: (context, box) {
                          if (box.maxWidth <= 1) {
                            return const SizedBox.shrink();
                          }
                          final columns = (box.maxWidth / Design.px(200))
                              .floor()
                              .clamp(4, 8);
                          return GridView.builder(
                              key: ValueKey(enabled
                                  ? 'apps-enabled-grid'
                                  : 'apps-disabled-grid'),
                              padding: EdgeInsets.symmetric(
                                  vertical: Design.px(6)),
                              itemCount: apps.length,
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      mainAxisSpacing: Design.px(26),
                                      crossAxisSpacing: Design.px(16),
                                      mainAxisExtent: Design.px(146)),
                              itemBuilder: (_, i) => _AppTile(
                                  app: mapOf(apps[i]),
                                  controller: widget.controller,
                                  index: i));
                        })),
            ]);

        // 整页 + 暗夜：底与边都由外层那张整页玻璃给。这里再画一层 70% 的
        // 面板卡就是第二块板子，两层叠起来桌面又没了（而且内层还会再压一次
        // 顶部高光，边界更硬）。
        // 整页 + 暗夜：底与边由外层那张整页玻璃给。这里再铺一层和设置页
        // `SettingBlock` 同一档的淡块（文字色 2% + 7% 描边）—— 不是为了挡光，
        // 是让网格区从整页底上「浮」出来一层。没有这层，整页是一整块平面，
        // 一眼看过去就只剩「透不透」（2026-11-19 实车反馈）。
        final panel = widget.fullPage && s.nocturne
            ? DecoratedBox(
                key: const ValueKey('apps-panel'),
                decoration: BoxDecoration(
                    color: s.text.withValues(alpha: .02),
                    borderRadius: BorderRadius.circular(s.radius),
                    border: Border.all(color: s.text.withValues(alpha: .07))),
                child: Padding(padding: innerPadding, child: inner))
            : GlassSurface(
                key: const ValueKey('apps-panel'),
                sheet: s.liquidGlass,
                radius: s.radius,
                padding: innerPadding,
                child: inner);

        if (!widget.fullPage) return panel;
        return Column(children: [
          _header(context, s),
          SizedBox(height: Design.px(16)),
          Expanded(child: panel),
        ]);
      });

  /// `.ap-hd`：53.33 的返回方框 + 30 标题 + 右侧「显示系统应用」与开关。
  ///
  /// 原来用 IconButton + Material 默认内边距，命中区和图标位置都跟稿子对不上，
  /// 这里按 `.ap-hd .back` 的 53.33 / 圆角 16 / 5% 底 + 9% 描边自绘。
  Widget _header(BuildContext context, SurfaceStyle s) => SizedBox(
      height: Design.px(58),
      child: Row(children: [
        DesignCircleButton(
            icon: Icons.arrow_back_ios_new,
            label: '返回',
            onTap: () => Navigator.pop(context),
            size: Design.px(58),
            iconSize: Design.px(26),
            borderRadius: BorderRadius.circular(s.controlRadius),
            iconColor: s.nocturne ? s.text.withValues(alpha: .92) : s.text),
        SizedBox(width: Design.px(18)),
        Text('全部应用',
            style: TextStyle(
                fontSize: Design.px(32),
                fontWeight: FontWeight.w500,
                letterSpacing: Design.px(.36))),
        const Spacer(),
        Text('显示系统应用',
            style: TextStyle(fontSize: Design.px(20), color: s.muted)),
        SizedBox(width: Design.px(16)),
        KeyedSubtree(
            key: const ValueKey('apps-show-system'),
            child: DesignToggle(
                label: '显示系统应用',
                value: showSystem,
                onChanged: (value) => setState(() => showSystem = value))),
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
        ? (s.liquidGlass ? s.selectedText : s.accentText)
        : (s.nocturne ? s.muted : s.text);
    final countColor = on
        ? fg.withValues(alpha: .65)
        : (s.nocturne ? s.text.withValues(alpha: .45) : s.muted);
    final BoxDecoration deco;
    if (!on) {
      deco = BoxDecoration(borderRadius: innerRadius);
    } else if (s.nocturne) {
      deco = BoxDecoration(
          gradient: s.accentFill,
          borderRadius: innerRadius,
          boxShadow: [
            BoxShadow(
                color: s.accent.withValues(alpha: .40),
                offset: Offset(0, Design.px(8)),
                blurRadius: Design.px(20),
                spreadRadius: -Design.px(10))
          ]);
    } else if (s.liquidGlass) {
      deco = BoxDecoration(
          color: s.accent.withValues(alpha: s.selectionTintOpacity),
          borderRadius: innerRadius);
    } else {
      deco = BoxDecoration(color: s.accent, borderRadius: innerRadius);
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
    final icon = bytes is Uint8List
        ? Image.memory(bytes,
            width: iconSize,
            height: iconSize,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (context, error, stack) =>
                UniIcon('apps', size: Design.px(60), color: s.accent))
        : UniIcon('apps', size: Design.px(60), color: s.accent);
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
                // 禁用 / 不可启动的项压暗一点，否则没有底板就分不出能不能点。
                child: Opacity(
                    opacity: tap == null ? .45 : 1,
                    child: Center(
                        child: SizedBox.square(
                            dimension: iconSize,
                            child: ClipRRect(
                                borderRadius: _appIconRadius,
                                child: Center(child: icon))))))));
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
