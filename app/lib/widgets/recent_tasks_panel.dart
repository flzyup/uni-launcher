import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'glass_surface.dart';
import 'native_slice_builder.dart';
import 'scene_background.dart';
import '../l10n/uni_l10n.dart';

Map<String, dynamic> _mapOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

final _activeRecentsRoutes = Expando<ModalRoute<void>>('activeRecentsRoutes');
bool _openingFallbackRecents = false;

void _closeRecentsRoute(NavigatorState nav, ModalRoute<void> route) {
  if (!route.isActive) return;
  if (route.isCurrent) {
    nav.pop();
    return;
  }
  nav.popUntil((r) => r == route);
  if (route.isCurrent) nav.pop();
}

/// Closes any in-app fallback recents overlay active on [nav].
void dismissFallbackRecents(NavigatorState nav) {
  final active = _activeRecentsRoutes[nav];
  if (active != null && active.isActive) {
    _closeRecentsRoute(nav, active);
  }
}

/// Toggles the in-app fallback recents panel when the global dock overlay is unavailable.
Future<void> toggleFallbackRecents(
  BuildContext context,
  LauncherController controller, {
  void Function(NavigatorState nav)? onBeforeOpen,
}) async {
  final nav = Navigator.of(context);
  final active = _activeRecentsRoutes[nav];
  if (active != null && active.isActive) {
    _closeRecentsRoute(nav, active);
    return;
  }
  if (_openingFallbackRecents) return;
  _openingFallbackRecents = true;
  NavigatorState? pushedNav;
  _FallbackRecentsRoute? route;
  Future<void>? routeFuture;
  try {
    if (await controller.presentGlobalPanel('recents') || !context.mounted) {
      return;
    }
    pushedNav = Navigator.of(context);
    final existing = _activeRecentsRoutes[pushedNav];
    if (existing != null && existing.isActive) {
      _closeRecentsRoute(pushedNav, existing);
      return;
    }
    onBeforeOpen?.call(pushedNav);
    route = _FallbackRecentsRoute(controller: controller);
    _activeRecentsRoutes[pushedNav] = route;
    routeFuture = pushedNav.push(route);
  } finally {
    _openingFallbackRecents = false;
  }
  await routeFuture;
  if (identical(_activeRecentsRoutes[pushedNav], route)) {
    _activeRecentsRoutes[pushedNav] = null;
  }
}

class _FallbackRecentsRoute extends PageRouteBuilder<void> {
  _FallbackRecentsRoute({required LauncherController controller})
      : super(
            opaque: false,
            pageBuilder: (_, __, ___) => LayoutBuilder(
                  builder: (_, constraints) {
                    final dock = constraints.maxWidth * 96 / 1920;
                    return Column(children: [
                      Expanded(child: RecentTasksPanel(controller: controller)),
                      IgnorePointer(child: SizedBox(height: dock)),
                    ]);
                  },
                ),
            transitionDuration: const Duration(milliseconds: 150),
            reverseTransitionDuration: const Duration(milliseconds: 130),
            transitionsBuilder: (_, animation, __, page) => FadeTransition(
                opacity: CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                    reverseCurve: Curves.easeInCubic),
                child: page));

  @override
  Widget buildModalBarrier() => LayoutBuilder(builder: (context, constraints) {
        final dock = constraints.maxWidth * 96 / 1920;
        return Column(children: [
          Expanded(child: super.buildModalBarrier()),
          SizedBox(height: dock),
        ]);
      });
}

class RecentTasksPanel extends StatelessWidget {
  final LauncherController controller;
  const RecentTasksPanel({super.key, required this.controller});

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
      valueListenable: controller.native,
      select: (state) {
        final gd = state['globalDock'];
        final gdMap = gd is Map ? gd : null;
        return [
          state['recentTasks'],
          gdMap?['recentsReady'],
          gdMap?['recentsClearSupported'],
        ];
      },
      builder: (context, state) {
            final tasks = state['recentTasks'] is List
                ? state['recentTasks'] as List
                : const [];
            final dock = _mapOf(state['globalDock']);
            final s = SurfaceStyle.of(context);
            // 和「全部应用」同一套整页：外圈留白，里面一张玻璃面板。
            // 液态玻璃 / 暗夜背后是当前壁纸；经典用主题底色，不再单独铺一层场景。
            final glassy = s.liquidGlass || s.nocturne;
            final framed = Padding(
                padding: EdgeInsets.fromLTRB(Design.px(28), Design.px(28),
                    Design.px(28), Design.px(12)),
                child: GlassSurface(
                    key: const ValueKey('recents-page-material'),
                    sheet: s.liquidGlass,
                    page: s.nocturne,
                    padding: EdgeInsets.fromLTRB(Design.px(32), Design.px(20),
                        Design.px(32), Design.px(20)),
                    child: Column(children: [
                      _Header(controller: controller, count: tasks.length),
                      SizedBox(height: Design.px(26)),
                      Expanded(
                          child: dock['recentsReady'] != true
                              ? const Center(child: CircularProgressIndicator())
                              : tasks.isEmpty
                                  ? const _EmptyTasks()
                                  : _TaskStrip(
                                      controller: controller, tasks: tasks)),
                      SizedBox(height: Design.px(18)),
                      _Footer(
                          controller: controller,
                          enabled: dock['recentsClearSupported'] == true &&
                              tasks.isNotEmpty),
                    ])));
            final canvas = SizedBox.expand(
                child: FittedBox(
                    fit: BoxFit.fill,
                    child: SizedBox(
                        width: Design.canvasWidth,
                        height: Design.px(984),
                        child: framed)));
            if (!glassy) return ColoredBox(color: s.background, child: canvas);
            return SceneBackground(
                appearance: controller.appearance,
                wallpaperCacheWidth: 960,
                animateDynamicWallpaper: false,
                measureBrightness: false,
                child: canvas);
          });
}

class _Header extends StatelessWidget {
  final LauncherController controller;
  final int count;
  const _Header({required this.controller, required this.count});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return SizedBox(
        height: Design.px(60),
        child: Row(children: [
          Icon(Icons.check_box_outline_blank_rounded,
              size: Design.px(30), color: s.accent),
          SizedBox(width: Design.px(16)),
          Text(l10n('最近任务'),
              style: TextStyle(
                  fontSize: Design.px(30), fontWeight: FontWeight.w500)),
          SizedBox(width: Design.px(16)),
          Text(l10n('$count 个应用'),
              style: TextStyle(fontSize: Design.px(18), color: s.muted)),
          const Spacer(),
          IconAction(
              key: const ValueKey('recent-tasks-close'),
              icon: Icons.close,
              label: l10n('关闭最近任务'),
              size: Design.px(52),
              iconSize: Design.px(26),
              soft: true,
              onTap: () {
                if (controller.isGlobalDock) {
                  controller.command('dismiss-dock-panel');
                } else {
                  Navigator.of(context).maybePop();
                }
              }),
        ]));
  }
}

class _TaskStrip extends StatelessWidget {
  final LauncherController controller;
  final List tasks;
  const _TaskStrip({required this.controller, required this.tasks});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width = tasks.length == 1
            ? Design.px(780)
            : tasks.length == 2
                ? Design.px(620)
                : Design.px(460);
        final height =
            (width * 9 / 16 + Design.px(88)).clamp(0.0, box.maxHeight);
        final total = tasks.length * width +
            (tasks.length - 1).clamp(0, tasks.length) * Design.px(24);
        final list = ListView.separated(
            key: const ValueKey('recent-task-list'),
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: tasks.length,
            separatorBuilder: (_, __) => SizedBox(width: Design.px(24)),
            itemBuilder: (context, index) {
              final task = _mapOf(tasks[index]);
              final id = (task['taskId'] as num?)?.toInt();
              final locked = task['locked'] == true;
              return Center(
                  child: SizedBox(
                      width: width,
                      height: height,
                      child: Dismissible(
                          key: ValueKey('recent-task-dismiss-$id'),
                          direction: DismissDirection.vertical,
                          dismissThresholds: const {
                            DismissDirection.up: .28,
                            DismissDirection.down: .28,
                          },
                          confirmDismiss: (_) async {
                                  if (id == null || locked) return false;
                                  await controller.command('remove-recent-task',
                                      value: '$id');
                                  // Native recent-task state owns removal. Keep
                                  // this frame until its refreshed snapshot
                                  // arrives so Dismissible is never orphaned.
                                  return false;
                                },
                          background: _DismissBackground(up: false, locked: locked),
                          secondaryBackground:
                              _DismissBackground(up: true, locked: locked),
                          child:
                              _TaskCard(controller: controller, task: task))));
            });
        return Center(
            child: SizedBox(
                width: total <= box.maxWidth ? total.toDouble() : box.maxWidth,
                height: height,
                child: list));
      });
}

class _DismissBackground extends StatelessWidget {
  final bool up;
  final bool locked;
  const _DismissBackground({required this.up, required this.locked});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Align(
        alignment: up ? Alignment.bottomCenter : Alignment.topCenter,
        child: Padding(
            padding: EdgeInsets.symmetric(vertical: Design.px(24)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(up ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                  size: Design.px(34), color: s.accent),
              Text(locked ? l10n('已锁定') : l10n('松开清除'),
                  style: TextStyle(fontSize: Design.px(18), color: s.muted)),
            ])));
  }
}

class _TaskCard extends StatelessWidget {
  final LauncherController controller;
  final Map<String, dynamic> task;
  const _TaskCard({required this.controller, required this.task});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context),
        id = (task['taskId'] as num?)?.toInt(),
        icon = task['iconBytes'],
        snapshot = task['snapshotBytes'],
        label = controller.appName(task),
        locked = task['locked'] == true;
    return GlassSurface(
        key: ValueKey('recent-task-$id'),
        padding: EdgeInsets.zero,
        tone: SurfaceTone.strong,
        child: InkWell(
            onTap: id == null
                ? null
                : () {
                    if (!controller.isGlobalDock) {
                      Navigator.of(context).maybePop();
                    }
                    controller.command('open-recent-task', value: '$id');
                  },
            child: Column(children: [
              Expanded(
                  child: ClipRRect(
                      borderRadius:
                          BorderRadius.vertical(top: Radius.circular(s.radius)),
                      child: ColoredBox(
                          color: s.dark
                              ? const Color(0xFF090E12)
                              : const Color(0xFFD7E1DF),
                          child: snapshot is Uint8List
                              ? Image.memory(snapshot,
                                  cacheWidth: 512,
                                  width: double.infinity,
                                  height: double.infinity,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, __, ___) =>
                                      _TaskPlaceholder(icon: icon))
                              : _TaskPlaceholder(icon: icon)))),
              SizedBox(
                  height: Design.px(88),
                  child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: Design.px(20)),
                      child: Row(children: [
                        _TaskIcon(bytes: icon),
                        SizedBox(width: Design.px(14)),
                        Expanded(
                            child: Text(l10n(label),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: Design.px(23)))),
                        IconAction(
                            key: ValueKey('recent-task-lock-$id'),
                            icon: locked
                                ? Icons.lock_rounded
                                : Icons.lock_open_rounded,
                            label: l10n(locked ? l10n('解锁最近任务') : l10n('锁定最近任务')),
                            size: Design.px(44),
                            iconSize: Design.px(25),
                            framed: false,
                            foregroundColor: locked ? s.accent : s.muted,
                            onTap: id == null
                                ? null
                                : () => controller.command('toggle-recent-lock',
                                    value: '$id')),
                      ])))
            ])));
  }
}

class _TaskIcon extends StatelessWidget {
  final Object? bytes;
  const _TaskIcon({required this.bytes});
  @override
  Widget build(BuildContext context) => SizedBox.square(
      dimension: Design.px(48),
      child: bytes is Uint8List
          ? Image.memory(bytes! as Uint8List,
              cacheWidth: 96, gaplessPlayback: true, fit: BoxFit.contain)
          : Icon(Icons.apps_rounded, size: Design.px(34)));
}

class _TaskPlaceholder extends StatelessWidget {
  final Object? icon;
  const _TaskPlaceholder({required this.icon});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Center(
        child: icon is Uint8List
            ? Image.memory(icon! as Uint8List,
                cacheWidth: 96,
                gaplessPlayback: true,
                opacity: const AlwaysStoppedAnimation(.72),
                width: Design.px(96),
                height: Design.px(96))
            : Icon(Icons.apps_rounded,
                size: Design.px(82), color: s.muted.withValues(alpha: .72)));
  }
}

class _Footer extends StatelessWidget {
  final LauncherController controller;
  final bool enabled;
  const _Footer({required this.controller, required this.enabled});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    String gib(num bytes) => (bytes / (1024 * 1024 * 1024)).toStringAsFixed(2);
    return SizedBox(
        height: Design.px(64),
        child: Row(children: [
          TextButton.icon(
              key: const ValueKey('system-recents-clear'),
              onPressed: enabled
                  ? () => controller.command('clear-system-recents')
                  : null,
              icon: const Icon(Icons.cleaning_services_outlined),
              label: Text(l10n('一键清理')),
              style: const ButtonStyle(
                  backgroundColor: WidgetStatePropertyAll(Colors.transparent))),
          const Spacer(),
          NativeSliceBuilder(
              valueListenable: controller.native,
              select: (state) {
                final sys = state['systemStatus'];
                return sys is Map ? sys['memory'] : null;
              },
              builder: (context, state) {
                final memory = _mapOf(_mapOf(state['systemStatus'])['memory']),
                    total = memory['totalBytes'] as num?,
                    used = memory['usedBytes'] as num?;
                if (total == null || used == null) {
                  return const SizedBox.shrink();
                }
                return Text(l10n('已用 ${gib(used)} GB / ${gib(total)} GB'),
                    style: TextStyle(fontSize: Design.px(20), color: s.muted));
              }),
        ]));
  }
}

class _EmptyTasks extends StatelessWidget {
  const _EmptyTasks();
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.check_circle_outline_rounded,
          size: Design.px(72), color: s.accent),
      SizedBox(height: Design.px(20)),
      Text(l10n('暂无最近任务'), style: TextStyle(fontSize: Design.px(26), color: s.muted)),
    ]));
  }
}
