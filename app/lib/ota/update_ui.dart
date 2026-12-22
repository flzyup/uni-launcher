import 'dart:async';
import 'package:flutter/material.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import '../widgets/choice_button.dart';
import '../widgets/liquid_material.dart';
import '../widgets/liquid_press.dart';
import '../widgets/setting_block.dart';
import '../widgets/launcher_dialog.dart';
import '../widgets/scroll_edge_fade.dart';
import 'update_controller.dart';
import '../l10n/uni_l10n.dart';

class AboutPanel extends StatefulWidget {
  final UpdateController update;
  final String? vehicleLabel;
  const AboutPanel({super.key, required this.update, this.vehicleLabel});
  @override
  State<AboutPanel> createState() => _AboutPanelState();
}

class _AboutPanelState extends State<AboutPanel> {
  @override
  void initState() {
    super.initState();
    widget.update.refreshContributors();
  }

  String _stateLabel(UpdateController u) => switch (u.state) {
        'checking' => l10n('正在检查更新…'),
        'latest' => l10n('当前已是最新版本'),
        'found' => l10n('发现新版本 ${u.release?['version_name'] ?? ''}'),
        'downloading' => l10n('正在下载 ${(u.progress * 100).toStringAsFixed(0)}%'),
        'error' => u.error,
        'incompatible' => l10n('当前设备暂无兼容更新'),
        _ => l10n('尚未检查更新')
      };

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: widget.update,
      builder: (context, _) {
        final u = widget.update, s = SurfaceStyle.of(context);
        final version = '${u.info['versionName'] ?? '—'}';
        return ScrollEdgeFade(
            child: SingleChildScrollView(
                key: const PageStorageKey('about-scroll'),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 页头不是块：44 的版本号（版本号吃主题色）→ 构建码。
                      Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(l10n('UNI桌面 '),
                                style: TextStyle(
                                    fontSize: Design.dz(44),
                                    height: 1.1,
                                    fontWeight: FontWeight.w300)),
                            Text(l10n(version),
                                style: TextStyle(
                                    fontSize: Design.dz(44),
                                    height: 1.1,
                                    fontWeight: FontWeight.w300,
                                    color: s.accent))
                          ]),
                      SizedBox(height: Design.dz(6)),
                      Text(l10n('构建码 ${u.info['versionCode'] ?? '—'}'),
                          style: TextStyle(
                              fontSize: Design.dz(13), color: s.muted)),
                      SizedBox(height: Design.dz(16)),
                      SettingBlock(
                          title: l10n('软件更新'),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SettingRow(
                                    label: l10n(_stateLabel(u)),
                                    trailing: DesignSmallAction(l10n('检查更新'),
                                        onPressed: () => showUpdateDialog(
                                            context, u,
                                            manual: true))),
                                SettingRow(
                                    label: l10n('更新版本通道'),
                                    trailing: _channelPicker(u)),
                                SettingRow(
                                    label: l10n('自动检查更新'),
                                    trailing: DesignSwitch(
                                        key: const ValueKey('auto-update'),
                                        value: u.enabled,
                                        onChanged: u.setEnabled)),
                                SettingRow(
                                    label: l10n('检查周期'),
                                    trailing: u.enabled
                                        ? _intervalPicker(u, s)
                                        : Text('—',
                                            style: TextStyle(
                                                fontSize: Design.dz(13.5),
                                                color: s.muted))),
                                SettingRow(
                                    label: l10n('上次检查'),
                                    divider: false,
                                    trailing: Text(
                                        l10n(u.lastChecked == null
                                            ? '—'
                                            : u.lastChecked!
                                                .toLocal()
                                                .toString()
                                                .substring(0, 16)),
                                        style: TextStyle(
                                            fontSize: Design.dz(13.5),
                                            color:
                                                s.text.withValues(alpha: .7))))
                              ])),
                      SizedBox(height: Design.dz(11.67)),
                      SettingBlock(
                          title: l10n('贡献者'),
                          child: SettingRow(
                              label: l10n(u.contributors.isEmpty
                                  ? 'UNI Desktop Contributors'
                                  : u.contributors.join(' · ')),
                              divider: false,
                              trailing: Text(l10n('设计工程'),
                                  style: TextStyle(
                                      fontSize: Design.dz(13),
                                      color: s.muted))))
                    ])));
      });

  Widget _channelPicker(UpdateController u) {
    final busy = u.state == 'downloading' || u.state == 'verifying';
    final options = [
      (UpdateController.channelStable, l10n('稳定版')),
      (UpdateController.channelDev, l10n('开发版')),
    ];
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final (index, option) in options.indexed) ...[
        if (index > 0) SizedBox(width: Design.dz(8)),
        ChoiceButton(
          key: ValueKey('ota-channel-${option.$1}'),
          kind: ChoiceKind.filled,
          height: 36,
          radius: 10,
          shrink: true,
          selected: u.channel == option.$1,
          onPressed: busy
              ? null
              : () {
                  if (u.channel == option.$1) return;
                  unawaited(u.setChannel(option.$1).then((_) {
                    if (mounted) unawaited(u.check(manual: true));
                  }));
                },
          child: Text(l10n(option.$2),
              style: TextStyle(fontSize: Design.dz(13.5))),
        ),
      ],
    ]);
  }

  Widget _intervalPicker(UpdateController u, SurfaceStyle s) {
    final options = {
      30: l10n('30 分钟'),
      120: l10n('2 小时'),
      720: l10n('半天'),
      1440: l10n('1 天')
    };
    return PopupMenuButton<int>(
        initialValue: u.intervalMinutes,
        onSelected: u.setInterval,
        color: s.strong,
        itemBuilder: (context) => [
              for (final entry in options.entries)
                PopupMenuItem(value: entry.key, child: Text(l10n(entry.value)))
            ],
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(
              l10n(options[u.intervalMinutes] ??
                  l10n('${u.intervalMinutes} 分钟')),
              style: TextStyle(
                  fontSize: Design.dz(13.5),
                  color: s.text.withValues(alpha: .8))),
          SizedBox(width: Design.dz(2)),
          Icon(Icons.chevron_right,
              size: Design.dz(16), color: s.text.withValues(alpha: .3))
        ]));
  }
}

Future<void> showUpdateDialog(BuildContext context, UpdateController u,
    {bool manual = false}) async {
  if (u.dialogOpen) return;
  u.dialogOpen = true;
  if (manual) unawaitedCheck(u);
  try {
    await showLauncherSheet(context,
        title: l10n('软件更新'),
        titleWidget: Row(children: [
          CustomPaint(
              size: Size.square(Design.px(35)),
              painter: _UpdateIconPainter(SurfaceStyle.of(context).accent)),
          SizedBox(width: Design.px(16)),
          Text(l10n('软件更新'),
              style: TextStyle(
                  fontSize: Design.px(34), fontWeight: FontWeight.w500)),
        ]),
        width: 1000,
        builder: (context) => AnimatedBuilder(
            animation: u,
            builder: (context, _) {
              final s = SurfaceStyle.of(context);
              final r = u.release, a = r?['artifact'];
              final busy = u.state == 'downloading' || u.state == 'verifying';
              Widget badge(String label, String v, Color color) => DecoratedBox(
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(
                          (s.controlRadius * .5).clamp(0.0, Design.px(10))),
                      border: Border.all(color: color),
                      color: color.withValues(alpha: .12)),
                  child: Padding(
                      padding: EdgeInsets.all(Design.px(10)),
                      child: Text('$label  $v',
                          style: TextStyle(
                              color: color, fontSize: Design.px(20)))));
              Widget secondaryAction(String label, VoidCallback onPressed) {
                final button = OutlinedButton(
                    onPressed: onPressed,
                    style: s.liquidGlass
                        ? s.weakSelectionStyle(false).copyWith(
                            side: const WidgetStatePropertyAll(BorderSide.none),
                            backgroundColor: const WidgetStatePropertyAll(
                                Colors.transparent))
                        : null,
                    child: Text(l10n(label)));
                return LiquidPress(
                    child: s.liquidGlass
                        ? LiquidMaterial(
                            radius: BorderRadius.circular(s.controlRadius),
                            shadow: false,
                            child: button)
                        : button);
              }

              return ScrollEdgeFade(
                  child: SingleChildScrollView(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                    if (r != null) ...[
                      Text(l10n('UNI桌面 ${r['version_name']}'),
                          style: TextStyle(fontSize: Design.px(28))),
                      SizedBox(height: Design.px(14)),
                      Wrap(spacing: Design.px(12), children: [
                        badge(l10n('当前'), '${u.info['versionName'] ?? '—'}',
                            s.muted),
                        badge(l10n('新版本'), '${r['version_name']}', s.accent),
                        badge(
                            l10n('通道'),
                            (r['channel'] ?? u.channel) ==
                                    UpdateController.channelDev
                                ? l10n('开发版')
                                : l10n('稳定版'),
                            s.muted),
                      ]),
                      SizedBox(height: Design.px(20))
                    ],
                    if (u.state == 'found' && r != null)
                      _UpdateNotes(text: '${r['notes'] ?? ''}'),
                    if (busy) ...[
                      Text(
                          l10n(u.state == 'verifying'
                              ? l10n('正在校验安装包')
                              : l10n(
                                  '正在下载 ${(u.progress * 100).toStringAsFixed(0)}%')),
                          style: TextStyle(fontSize: Design.px(22))),
                      if (u.state == 'downloading' &&
                          a is Map &&
                          a['size_bytes'] is num)
                        Text(
                            '${((a['size_bytes'] as num) * u.progress / 1024 / 1024).toStringAsFixed(1)} / ${((a['size_bytes'] as num) / 1024 / 1024).toStringAsFixed(1)} MB',
                            style: TextStyle(
                                color: s.muted, fontSize: Design.px(18))),
                      SizedBox(height: Design.px(15)),
                      LinearProgressIndicator(
                          value: u.state == 'verifying' ? null : u.progress)
                    ],
                    if (u.state == 'checking') Text(l10n('正在检查更新…')),
                    if (u.state == 'latest') Text(l10n('当前已是最新版本')),
                    if (u.state == 'incompatible') Text(l10n('当前设备暂无兼容更新')),
                    if (u.state == 'idle') Text(l10n('尚未检查更新')),
                    if (u.state == 'permission')
                      Text(l10n('请允许此应用安装软件，返回后点击重新打开安装')),
                    if (u.state == 'install') Text(l10n('已打开系统安装界面，请确认安装')),
                    if (u.state == 'error' || u.state == 'invalid-package')
                      Text(l10n(u.error), style: TextStyle(color: s.muted)),
                    SizedBox(height: Design.px(22)),
                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      if (busy && u.state == 'downloading')
                        secondaryAction(l10n('取消下载'), u.cancel),
                      if (u.state == 'found') ...[
                        secondaryAction(l10n('稍后提醒'), () {
                          u.dismiss();
                          Navigator.pop(context);
                        }),
                        SizedBox(width: Design.px(12)),
                        LiquidPress(
                            child: FilledButton(
                                onPressed: () => u.download(),
                                child: Text(l10n(
                                    '下载更新${a is Map && a['size_bytes'] is num ? '  ${(a['size_bytes'] / 1024 / 1024).toStringAsFixed(1)} MB' : ''}'))))
                      ],
                      if (u.state == 'error' ||
                          u.state == 'invalid-package' ||
                          u.state == 'idle' ||
                          u.state == 'incompatible' ||
                          u.state == 'latest')
                        secondaryAction(
                            l10n('重新检查'), () => u.check(manual: true)),
                      if (u.state == 'permission' || u.state == 'install')
                        secondaryAction(l10n('重新打开安装'), u.install)
                    ])
                  ])));
            }));
  } finally {
    u.dialogOpen = false;
  }
}

void unawaitedCheck(UpdateController u) {
  u.check(manual: true);
}

class _UpdateIconPainter extends CustomPainter {
  final Color color;
  const _UpdateIconPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 64, size.height / 64);
    final p = Paint()
      ..color = color
      ..strokeWidth = 2.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawArc(const Rect.fromLTWH(13, 13, 38, 38), -2.9, 1.45, false, p);
    canvas.drawArc(const Rect.fromLTWH(13, 13, 38, 38), .2, 1.45, false, p);
    canvas.drawPath(
        Path()
          ..moveTo(32, 43)
          ..lineTo(32, 23)
          ..moveTo(25, 30)
          ..lineTo(32, 23)
          ..lineTo(39, 30),
        p);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _UpdateIconPainter oldDelegate) =>
      color != oldDelegate.color;
}

class _UpdateNotes extends StatefulWidget {
  final String text;
  const _UpdateNotes({required this.text});
  @override
  State<_UpdateNotes> createState() => _UpdateNotesState();
}

class _UpdateNotesState extends State<_UpdateNotes> {
  final scroll = ScrollController();
  Timer? timer;
  DateTime pausedUntil = DateTime.now().add(const Duration(seconds: 2));
  int direction = 1;
  bool reducedMotion = false;
  bool hovering = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    reducedMotion = MediaQuery.disableAnimationsOf(context);
    timer ??= Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (reducedMotion ||
          hovering ||
          DateTime.now().isBefore(pausedUntil) ||
          !scroll.hasClients) return;
      final max = scroll.position.maxScrollExtent;
      if (max <= 0) return;
      if (scroll.offset >= max && direction > 0 ||
          scroll.offset <= 0 && direction < 0) {
        direction = -direction;
        pausedUntil = DateTime.now().add(const Duration(seconds: 2));
        return;
      }
      scroll.jumpTo((scroll.offset + direction.toDouble()).clamp(0.0, max));
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
      onEnter: (_) => hovering = true,
      onExit: (_) {
        hovering = false;
        pausedUntil = DateTime.now().add(const Duration(seconds: 5));
      },
      child: Listener(
          onPointerDown: (_) =>
              pausedUntil = DateTime.now().add(const Duration(seconds: 5)),
          onPointerMove: (_) =>
              pausedUntil = DateTime.now().add(const Duration(seconds: 5)),
          onPointerSignal: (_) =>
              pausedUntil = DateTime.now().add(const Duration(seconds: 5)),
          child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: Design.px(240)),
              child: ScrollEdgeFade(
                  child: SingleChildScrollView(
                      controller: scroll,
                      child: Text(l10n(widget.text),
                          style: TextStyle(
                              fontSize: Design.px(21),
                              height: 1.6,
                              color: SurfaceStyle.of(context).muted)))))));
}
