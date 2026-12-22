import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../model/appearance.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'launcher_dialog.dart';
import 'native_slice_builder.dart';
import 'scroll_edge_fade.dart';
import '../l10n/uni_l10n.dart';

/// Opens the unified shortcut-app grid picker shared by both normal desktop
/// shortcut cards and Negative-One compact shortcut cards.
Future<List<String>?> showSharedShortcutPicker(
  BuildContext context,
  LauncherController controller, {
  List<String>? initial,
}) {
  final native = controller.native.value;
  final apps = (native['apps'] is List ? native['apps'] as List : const [])
      .whereType<Map>()
      .where((a) => a['enabled'] != false && a['launchable'] != false)
      .map((a) => Map<String, dynamic>.from(a))
      .toList();
  return showLauncherSheet<List<String>>(
    context,
    title: l10n('管理快捷应用'),
    closeLabel: l10n('关闭快捷应用管理'),
    width: Design.px(900),
    height: Design.px(660),
    glowType: 'shortcuts',
    builder: (_) => ShortcutGridPicker(
      apps: apps,
      initial: initial ?? controller.sharedShortcutApps,
      capacity: LauncherController.maxSharedShortcuts,
      controller: controller,
      optionKeyPrefix: 'shortcut-option-',
      saveKey: const ValueKey('shortcut-picker-save'),
    ),
  );
}

/// Opens the independent grid picker for bottom-dock quick apps (up to 6,
/// completely independent from desktop/Negative-One shortcut cards).
Future<void> showDockShortcutPicker(
  BuildContext context,
  LauncherController controller,
) async {
  final host = controller.native.value;
  final dock = host['globalDock'];
  // The UNI menu (and any other panel that does not list apps) only receives
  // the label projection, so opening the grid in place paints every icon as
  // the 9-block placeholder. Ask the panel window to switch onto the picker
  // first; that snapshot includes the real icons, and GlobalPanelApp presents
  // this sheet again once they have arrived.
  if (host['hostMode'] == 'global-panel' &&
      dock is Map &&
      dock['running'] == true &&
      dock['panel'] != 'dock-shortcuts-picker') {
    await controller.command('show-dock-panel', value: 'dock-shortcuts-picker');
    return;
  }
  if (await controller.presentGlobalPanel('dock-shortcuts-picker') ||
      !context.mounted) return;
  final native = controller.native.value;
  final apps = (native['apps'] is List ? native['apps'] as List : const [])
      .whereType<Map>()
      .where((a) => a['enabled'] != false && a['launchable'] != false)
      .map((a) => Map<String, dynamic>.from(a))
      .toList();
  final picked = await showLauncherSheet<List<String>>(
    context,
    title: l10n('底栏快捷应用'),
    closeLabel: l10n('关闭底栏快捷应用管理'),
    width: Design.px(900),
    height: Design.px(660),
    glowType: 'shortcuts',
    builder: (_) => ShortcutGridPicker(
      apps: apps,
      initial: controller.dockShortcutApps,
      capacity: Appearance.maxDockShortcuts,
      controller: controller,
      optionKeyPrefix: 'dock-shortcut-option-',
      saveKey: const ValueKey('dock-shortcut-picker-save'),
      onChanged: (next) => controller.setDockShortcutApps(next),
    ),
  );
  if (picked != null && !listEquals(picked, controller.dockShortcutApps)) {
    await controller.setDockShortcutApps(picked);
  }
}

/// Dashed rounded-rectangle border shared by the "+" add slot in both normal
/// and compact shortcut cards.
class DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;
  const DashedBorderPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..isAntiAlias = true;
    final rect = Rect.fromLTWH(.5, .5, size.width - 1, size.height - 1);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    final dash = (size.width * .1).clamp(4.0, 8.0);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end =
            distance + dash < metric.length ? distance + dash : metric.length;
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dash + 4;
      }
    }
  }

  @override
  bool shouldRepaint(covariant DashedBorderPainter old) =>
      old.color != color || old.radius != radius;
}

/// Fast-toggle grid app picker shared by desktop shortcut cards and Negative-One
/// compact shortcut cards. Tap any tile to immediately select or deselect; each
/// selected tile displays its order badge (`1..N`) and accent border.
class ShortcutGridPicker extends StatefulWidget {
  final List<Map<String, dynamic>> apps;
  final List<String> initial;
  final int capacity;
  final LauncherController controller;
  final String optionKeyPrefix;
  final Key saveKey;
  final ValueChanged<List<String>>? onChanged;
  const ShortcutGridPicker({
    super.key,
    required this.apps,
    required this.initial,
    required this.capacity,
    required this.controller,
    required this.optionKeyPrefix,
    required this.saveKey,
    this.onChanged,
  });

  @override
  State<ShortcutGridPicker> createState() => _ShortcutGridPickerState();
}

class _ShortcutGridPickerState extends State<ShortcutGridPicker> {
  late final List<String> selected = List.of(widget.initial);

  void _notifyChanged() => widget.onChanged?.call(List.of(selected));

  void _toggle(String id) {
    setState(() {
      if (selected.contains(id)) {
        selected.remove(id);
      } else if (selected.length < widget.capacity) {
        selected.add(id);
      }
    });
    _notifyChanged();
  }

  Uint8List? _iconBytes(Map<String, dynamic> app) {
    final own = app['iconBytes'];
    if (own is Uint8List && own.isNotEmpty) return own;
    final id = app['id'];
    final apps = widget.controller.native.value['apps'];
    if (id is! String || apps is! List) return null;
    for (final raw in apps) {
      if (raw is Map && raw['id'] == id && raw['iconBytes'] is Uint8List) {
        final bytes = raw['iconBytes'] as Uint8List;
        if (bytes.isNotEmpty) return bytes;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return NativeSliceBuilder(
      valueListenable: widget.controller.native,
      select: (n) => [n['apps'], n['appNames']],
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final installed = <String, Map<String, dynamic>>{
      for (final app in widget.apps)
        if (app['id'] is String) app['id'] as String: app,
    };
    final unavailable =
        selected.where((id) => !installed.containsKey(id)).toList();
    final launchableApps =
        widget.apps.where((app) => app['id'] is String).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Text(
            l10n('已选 ${selected.length} / ${widget.capacity}'),
            style: TextStyle(
              fontSize: Design.px(16),
              fontWeight: FontWeight.w500,
              color: selected.length >= widget.capacity ? s.accent : s.muted,
            ),
          ),
          const Spacer(),
          if (selected.isNotEmpty)
            DesignTextAction(
              l10n('清空'),
              onPressed: () {
                setState(selected.clear);
                _notifyChanged();
              },
            ),
        ]),
        if (unavailable.isNotEmpty) ...[
          SizedBox(height: Design.px(10)),
          Wrap(
            spacing: Design.px(8),
            runSpacing: Design.px(8),
            children: [
              for (final id in unavailable)
                Material(
                  color: s.text.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(Design.px(999)),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('${widget.optionKeyPrefix}$id'),
                    onTap: () {
                      setState(() => selected.remove(id));
                      _notifyChanged();
                    },
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: Design.px(12),
                        vertical: Design.px(6),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(
                          l10n('不可用：$id'),
                          style: TextStyle(
                              fontSize: Design.px(13), color: s.muted),
                        ),
                        SizedBox(width: Design.px(6)),
                        Icon(Icons.close_rounded,
                            size: Design.px(15), color: s.muted),
                      ]),
                    ),
                  ),
                ),
            ],
          ),
        ],
        SizedBox(height: Design.px(14)),
        Expanded(
          child: launchableApps.isEmpty
              ? Center(
                  child: Text(
                    l10n('暂无可添加的应用'),
                    style: TextStyle(fontSize: Design.px(18), color: s.muted),
                  ),
                )
              : ScrollEdgeFade(
                  child: GridView.builder(
                    key: const ValueKey('shortcut-picker-grid'),
                    padding: EdgeInsets.zero,
                    itemCount: launchableApps.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 5,
                      mainAxisSpacing: Design.px(12),
                      crossAxisSpacing: Design.px(12),
                      mainAxisExtent: Design.px(116),
                    ),
                    itemBuilder: (context, index) {
                      final app = launchableApps[index];
                      final id = app['id'] as String;
                      final order = selected.indexOf(id);
                      final chosen = order >= 0;
                      final canTap =
                          chosen || selected.length < widget.capacity;
                      final bytes = _iconBytes(app);
                      final name = widget.controller.appName(app);
                      final radius = BorderRadius.circular(s.controlRadius);
                      final dimAlpha = canTap ? 1.0 : 0.42;
                      return Material(
                        color: (chosen
                                ? s.accent.withValues(alpha: s.dark ? .16 : .12)
                                : s.text.withValues(alpha: s.dark ? .045 : .04))
                            .withValues(
                                alpha: (chosen
                                        ? (s.dark ? .16 : .12)
                                        : (s.dark ? .045 : .04)) *
                                    dimAlpha),
                        shape: RoundedRectangleBorder(
                          borderRadius: radius,
                          side: BorderSide(
                            color: (chosen
                                    ? s.accent
                                    : s.edge.withValues(alpha: .72))
                                .withValues(
                                    alpha: (chosen ? 1.0 : .72) * dimAlpha),
                            width: chosen ? 1.5 : 1,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey('${widget.optionKeyPrefix}$id'),
                          onTap: canTap ? () => _toggle(id) : null,
                          child: Stack(children: [
                            Center(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(
                                  Design.px(8),
                                  Design.px(12),
                                  Design.px(8),
                                  Design.px(10),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    ClipRRect(
                                      borderRadius:
                                          BorderRadius.circular(Design.px(12)),
                                      child: SizedBox.square(
                                        dimension: Design.px(48),
                                        child: bytes is Uint8List
                                            ? Image.memory(
                                                bytes,
                                                cacheWidth: 96,
                                                gaplessPlayback: true,
                                                opacity: canTap
                                                    ? null
                                                    : const AlwaysStoppedAnimation(
                                                        0.42),
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) =>
                                                    Icon(Icons.apps,
                                                        size: Design.px(28),
                                                        color: s.muted
                                                            .withValues(
                                                                alpha: s.muted
                                                                        .a *
                                                                    dimAlpha)),
                                              )
                                            : Icon(Icons.apps,
                                                size: Design.px(28),
                                                color: s.muted.withValues(
                                                    alpha:
                                                        s.muted.a * dimAlpha)),
                                      ),
                                    ),
                                    SizedBox(height: Design.px(8)),
                                    Text(
                                      l10n(name),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: Design.px(13.5),
                                        fontWeight: chosen
                                            ? FontWeight.w500
                                            : FontWeight.w400,
                                        color: (chosen ? s.text : s.muted)
                                            .withValues(
                                                alpha: (chosen
                                                        ? s.text.a
                                                        : s.muted.a) *
                                                    dimAlpha),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              top: Design.px(7),
                              right: Design.px(7),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                width: Design.px(22),
                                height: Design.px(22),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: chosen ? s.accent : Colors.transparent,
                                  border: Border.all(
                                    color: (chosen
                                            ? s.accent
                                            : s.edge.withValues(alpha: .9))
                                        .withValues(
                                            alpha:
                                                (chosen ? 1.0 : .9) * dimAlpha),
                                    width: 1.2,
                                  ),
                                ),
                                child: chosen
                                    ? Center(
                                        child: Text(
                                          '${order + 1}',
                                          style: TextStyle(
                                            fontSize: Design.px(11.5),
                                            fontWeight: FontWeight.w700,
                                            color: s.accentText,
                                            height: 1,
                                          ),
                                        ),
                                      )
                                    : null,
                              ),
                            ),
                          ]),
                        ),
                      );
                    },
                  ),
                ),
        ),
        SizedBox(height: Design.px(12)),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          ChoiceButton(
            key: widget.saveKey,
            height: Design.dz(42),
            radius: Design.dz(12),
            shrink: true,
            selected: true,
            padding: EdgeInsets.symmetric(horizontal: Design.px(24)),
            onPressed: () => Navigator.pop(context, selected),
            child: Text(
              l10n('完成'),
              style: TextStyle(
                fontSize: Design.px(16),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ]),
      ],
    );
  }
}
