import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../controller/launcher_controller.dart';
import '../platform/log_tools.dart';
import '../platform/uni_log.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import '../widgets/choice_button.dart';
import '../widgets/launcher_dialog.dart';
import '../widgets/native_slice_builder.dart';
import '../widgets/scroll_edge_fade.dart';
import '../widgets/setting_block.dart';
import '../l10n/uni_l10n.dart';

/// Diagnostics panel: hand the log package to a phone over the local network
/// and inspect the log system state.
///
/// A head unit often has no debugger attached, so the package is the only way
/// to get evidence off the car: it carries the log files plus a runtime
/// snapshot (permissions, vehicle channel, spectrum, ambient light, anchors,
/// every setting key).
///
/// 版式按 sim f14：三列统计 → 导出目录 → 固定落盘级别 → 扫码导出卡片 →
/// 预览与清空 → 磁盘余量三行 → 「包内有什么」两张说明卡。
class DiagnosticsSettings extends StatefulWidget {
  final LauncherController controller;

  const DiagnosticsSettings({super.key, required this.controller});

  @override
  State<DiagnosticsSettings> createState() => _DiagnosticsSettingsState();
}

class _DiagnosticsSettingsState extends State<DiagnosticsSettings> {
  Map<String, dynamic>? _status;
  String _preview = '';
  bool _previewOpen = false;
  bool _busy = false;

  /// 能不能往公共目录写文件（扫码导出诊断包的前提）。
  bool _storageWritable = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final status = await LogTools.status();
    if (!mounted) return;
    setState(() {
      _status = status;
      // 只有原生**明确说**不可写才拦：老原生侧没有这个字段，
      // 按「不可写」处理会让导出直接卡住，比让它按自己的报错走更糟。
      _storageWritable = status['storageWritable'] != false;
    });
  }

  /// 弹系统授权框要存储权限。
  Future<bool> _requestPermission() async {
    if (_busy) return false;
    setState(() => _busy = true);
    final granted = await LogTools.ensureStoragePermission();
    if (!mounted) return granted;
    setState(() {
      _busy = false;
      _storageWritable = granted;
    });
    UniLog.event(UniLogTags.log, '申请存储权限', fields: {'granted': granted});
    if (!granted) {
      showLauncherToast(context, l10n('没有存储权限，请在系统设置里允许「文件和存储」'));
    }
    return granted;
  }

  Future<void> _clear() async {
    if (_busy) return;
    setState(() => _busy = true);
    final message = await LogTools.clear();
    if (!mounted) return;
    setState(() => _busy = false);
    await _refresh();
    if (message.isNotEmpty) showLauncherToast(context, message);
    UniLog.event(UniLogTags.log, '清空日志');
  }

  Future<void> _loadPreview() async {
    final text = await LogTools.preview(lines: 40);
    if (!mounted) return;
    setState(() {
      _preview = text;
      _previewOpen = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final status = _status ?? const <String, dynamic>{};
    final bytes = (status['bytes'] as num?)?.toInt() ?? 0;
    final degraded = status['degraded'] == true;
    final anchors = (status['anchors'] as num?)?.toInt() ?? 0;
    // 落盘级别在原生侧固定为 DEBUG，界面按这条事实展示；旧固件回报的
    // INFO/WARN 不再影响这里，否则用户会以为当前档位可以降下去。
    const level = 'DEBUG';
    // 份数与落盘策略由原生 status 提供；老原生侧还没这几个字段时显示「—」，
    // 不拿 0 顶上（0 份是「可以清空」的错觉，实际是没读到）。
    int? num_(String key) => (status[key] as num?)?.toInt();
    final files = num_('files'),
        maxFileBytes = num_('maxFileBytes'),
        maxFiles = num_('maxFiles'),
        maxTotalBytes = num_('maxTotalBytes'),
        minFreeBytes = num_('minFreeBytes');
    String kb(int? value) =>
        value == null ? '—' : '${(value / 1024).round()} KB';
    String mb(int? value) => value == null
        ? '—'
        : '${(value / 1024 / 1024).toStringAsFixed(value % (1024 * 1024) == 0 ? 0 : 1)} MB';
    return SettingBlock(
        title: l10n('诊断日志'),
        note: degraded ? l10n('日志落盘已降级：磁盘空间不足，只写 Logcat') : null,
        trailing: _busy
            ? SizedBox(
                width: Design.dz(16),
                height: Design.dz(16),
                child: const CircularProgressIndicator(strokeWidth: 2))
            : DesignTextAction(l10n('刷新'),
                chevron: false, onPressed: () => _refresh()),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // 三列统计：k 10.5 小字 + v 19 的细数字。
          Row(children: [
            Expanded(child: _Stat(l10n('已落盘占用'), '${bytes ~/ 1024}', 'KB')),
            Expanded(child: _Stat(l10n('锚点节点'), '$anchors', l10n('个'))),
            Expanded(
                child: _Stat(
                    l10n('日志文件'), files == null ? '—' : '$files', l10n('份'))),
          ]),
          SizedBox(height: Design.dz(14)),
          Row(children: [
            DesignFieldLabel(l10n('导出目录')),
            SizedBox(width: Design.dz(10)),
            Expanded(
                child: Text('Download/UNI/',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: Design.dz(14),
                        color: s.text.withValues(alpha: .82)))),
            if (!_storageWritable) ...[
              SizedBox(width: Design.dz(8)),
              DesignSmallAction(l10n('申请存储权限'),
                  icon: Icons.lock_open_outlined,
                  onPressed: _requestPermission),
            ],
            SizedBox(width: Design.dz(8)),
            _PermissionTag(granted: _storageWritable)
          ]),
          SizedBox(height: Design.dz(12)),
          DesignFieldLabel(l10n('落盘级别')),
          SizedBox(height: Design.dz(8)),
          _FixedLevel(level: level),
          SizedBox(height: Design.dz(8)),
          Text(l10n('固定按调试级完整写入；占用由总字节上限与磁盘余量保护控制。'),
              style: TextStyle(fontSize: Design.dz(12.5), color: s.muted)),
          SizedBox(height: Design.dz(12)),
          _LanDiagnosticsCard(
              controller: widget.controller,
              ensureStorage: () async =>
                  _storageWritable || await _requestPermission()),
          SizedBox(height: Design.dz(10)),
          Wrap(spacing: Design.dz(9), runSpacing: Design.dz(8), children: [
            _DiagButton(l10n('预览最近日志'),
                icon: Icons.visibility_outlined,
                onPressed: _busy ? null : _loadPreview),
            _DiagButton(l10n('清空日志'),
                ghost: true, onPressed: _busy ? null : _clear),
          ]),
          if (_previewOpen) ...[
            SizedBox(height: Design.dz(10)),
            Container(
                width: double.infinity,
                constraints: BoxConstraints(maxHeight: Design.dz(150)),
                padding: EdgeInsets.all(Design.dz(12)),
                decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .34),
                    borderRadius: BorderRadius.circular(Design.dz(12)),
                    border: Border.all(color: s.text.withValues(alpha: .07))),
                child: ScrollEdgeFade(
                    child: SingleChildScrollView(
                        child: Text(l10n(_preview),
                            style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: Design.dz(10.5),
                                height: 1.6,
                                color: s.muted))))),
          ],
          SizedBox(height: Design.dz(14)),
          DesignFieldLabel(l10n('磁盘余量')),
          SizedBox(height: Design.dz(6)),
          _KvRow(l10n('日志目录'), 'filesDir/logs/'),
          _KvRow(
              l10n('单文件 / 份数'),
              l10n(
                  '${kb(maxFileBytes)} · ${maxFiles == null ? '—' : l10n('$maxFiles 份')}')),
          _KvRow(l10n('总字节上限'), mb(maxTotalBytes), muted: l10n('两道约束取更严')),
          _KvRow(l10n('余量保护'),
              minFreeBytes == null ? '—' : l10n('剩余 < ${mb(minFreeBytes)} 停写')),
          SizedBox(height: Design.dz(14)),
          DesignFieldLabel(l10n('包内有什么')),
          SizedBox(height: Design.dz(8)),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                child: _InfoCard(
                    'summary.txt', l10n('环境、版本、权限、车机通道、子系统快照、锚点统计、设置全部取值'))),
            SizedBox(width: Design.dz(9)),
            Expanded(
                child: _InfoCard('logs/',
                    l10n('全部日志文件，按超限后不超过 4 MB；超出了只在最新的一条写 summary 注明')))
          ]),
          SizedBox(height: Design.dz(9)),
          _InfoCard(
              'system/',
              l10n(
                  '系统侧证据：/data/anr、lastanr、activity oom、dropbox 与 logcat 的 ANR / OOM / 崩溃事件，读不到的来源会在 summary 写明原因'))
        ]));
  }
}

/// 车机日志的扫码出口。二维码只指向局域网服务的诊断落地页，手机不会直接
/// 拿到某个旧文件路径；真正的 ZIP 在手机上点下载时才由车机即时打包。
class _LanDiagnosticsCard extends StatefulWidget {
  final LauncherController controller;

  /// 开启服务前先确认能导出。Android 9 在导出时还会向公共目录写 zip，
  /// 没授权的话手机点下载只会收到 500。
  final Future<bool> Function() ensureStorage;
  const _LanDiagnosticsCard(
      {required this.controller, required this.ensureStorage});

  @override
  State<_LanDiagnosticsCard> createState() => _LanDiagnosticsCardState();
}

class _LanDiagnosticsCardState extends State<_LanDiagnosticsCard> {
  bool _starting = false;

  static String _downloadUrl(String address) {
    final base = Uri.tryParse(address);
    if (base == null || base.host.isEmpty) return '';
    return base.replace(
        path: '/',
        queryParameters: const {'download': 'diagnostics'}).toString();
  }

  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    if (!await widget.ensureStorage()) {
      if (mounted) setState(() => _starting = false);
      return;
    }
    await widget.controller.command('transfer-start');
    if (mounted) setState(() => _starting = false);
  }

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
      valueListenable: widget.controller.native,
      select: (native) => native['transfer'],
      builder: (context, native) {
        final s = SurfaceStyle.of(context);
        final transfer = native['transfer'] is Map
            ? Map<String, dynamic>.from(native['transfer'] as Map)
            : const <String, dynamic>{};
        final running = transfer['running'] == true;
        final url = _downloadUrl('${transfer['url'] ?? ''}');
        final ready = running && url.isNotEmpty;
        final accent = s.tintedText;
        return Container(
            padding: EdgeInsets.fromLTRB(
                Design.dz(13), Design.dz(11), Design.dz(13), Design.dz(12)),
            decoration: BoxDecoration(
                color: s.nocturne
                    ? s.text.withValues(alpha: .025)
                    : s.controlSurface,
                borderRadius: BorderRadius.circular(Design.dz(13)),
                border: Border.all(
                    color: s.text.withValues(alpha: s.nocturne ? .07 : .09))),
            child:
                Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              if (ready)
                Container(
                    key: const ValueKey('diagnostics-log-qr'),
                    width: Design.dz(132),
                    height: Design.dz(132),
                    padding: EdgeInsets.all(Design.dz(6)),
                    // 扫码底板固定白、模块固定近黑，不跟皮肤走；换主题时
                    // 只有外框和说明文字变色，二维码本身始终可扫。
                    decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(Design.dz(9))),
                    child: RepaintBoundary(
                        child: QrImageView(
                            data: url,
                            size: Design.dz(120),
                            padding: EdgeInsets.zero,
                            backgroundColor: Colors.transparent,
                            eyeStyle: const QrEyeStyle(
                                eyeShape: QrEyeShape.square,
                                color: Color(0xFF0A0C0E)),
                            dataModuleStyle: const QrDataModuleStyle(
                                dataModuleShape: QrDataModuleShape.square,
                                color: Color(0xFF0A0C0E)))))
              else
                Container(
                    width: Design.dz(64),
                    height: Design.dz(64),
                    decoration: BoxDecoration(
                        color: accent.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(Design.dz(15)),
                        border:
                            Border.all(color: accent.withValues(alpha: .20))),
                    child: Icon(Icons.qr_code_2_rounded,
                        size: Design.dz(31),
                        color: accent.withValues(alpha: .78))),
              SizedBox(width: Design.dz(13)),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Row(children: [
                      Expanded(
                          child: Text(l10n('手机扫码拉取日志'),
                              style: TextStyle(
                                  fontSize: Design.dz(14.5),
                                  fontWeight: FontWeight.w500,
                                  color: s.text.withValues(alpha: .92)))),
                      Container(
                          padding: EdgeInsets.symmetric(
                              horizontal: Design.dz(7), vertical: Design.dz(3)),
                          decoration: BoxDecoration(
                              color: (ready ? accent : s.muted)
                                  .withValues(alpha: .08),
                              borderRadius:
                                  BorderRadius.circular(Design.dz(6))),
                          child: Text(
                              l10n(ready
                                  ? '等待扫码'
                                  : (_starting ? '正在开启…' : '局域网未开启')),
                              style: TextStyle(
                                  fontSize: Design.dz(11.5),
                                  color: ready ? accent : s.muted)))
                    ]),
                    SizedBox(height: Design.dz(4)),
                    Text(
                        l10n(ready
                            ? '手机浏览器会打开下载页，再取诊断日志 ZIP'
                            : '开启后手机与车机需连接同一 WiFi'),
                        style: TextStyle(
                            fontSize: Design.dz(12.5),
                            height: 1.45,
                            color: s.muted)),
                    if (ready) ...[
                      SizedBox(height: Design.dz(6)),
                      SelectableText(url,
                          key: const ValueKey('diagnostics-log-url'),
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: Design.dz(11.5),
                              color: accent.withValues(alpha: .9)))
                    ] else ...[
                      SizedBox(height: Design.dz(8)),
                      _DiagButton(l10n('开启局域网并显示二维码'),
                          icon: Icons.wifi_tethering_rounded,
                          onPressed: _starting ? null : _start)
                    ]
                  ]))
            ]));
      });
}

/// `.diag-tag`：24 高的小标签 + 5 的圆点。授予时是主题色，未授予时降成
/// 灰淡一档——灰色比主题色更「缺东西」，不会和右边的动作抢注意力。
class _PermissionTag extends StatelessWidget {
  final bool granted;
  const _PermissionTag({required this.granted});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final color = granted ? s.accent : s.muted;
    return Container(
        height: Design.dz(24),
        padding: EdgeInsets.symmetric(horizontal: Design.dz(9)),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .07),
            borderRadius: BorderRadius.circular(Design.dz(8)),
            border: Border.all(color: color.withValues(alpha: .26))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
              width: Design.dz(5),
              height: Design.dz(5),
              decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
          SizedBox(width: Design.dz(6)),
          Text(granted ? l10n('存储权限已授予') : l10n('存储权限未授予'),
              style: TextStyle(fontSize: Design.dz(12), color: color))
        ]));
  }
}

class _Stat extends StatelessWidget {
  final String label, value, unit;
  const _Stat(this.label, this.value, this.unit);
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(l10n(label),
          style: TextStyle(fontSize: Design.dz(12.5), color: s.muted)),
      SizedBox(height: Design.dz(4)),
      Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(l10n(value),
                style: TextStyle(
                    fontSize: Design.dz(19),
                    fontWeight: FontWeight.w300,
                    color: s.text.withValues(alpha: .9))),
            SizedBox(width: Design.dz(2)),
            Text(l10n(unit),
                style: TextStyle(fontSize: Design.dz(12.5), color: s.muted))
          ])
    ]);
  }
}

/// 固定落盘级别的只读状态条：左侧一个 DEBUG 徽标，右侧说明采集范围。
///
/// 这里刻意不做成可点的四段选择器。落盘级别必须始终是 DEBUG，
/// 诊断包才有完整的证据链；把它显示成按钮会让用户以为还能降档。
class _FixedLevel extends StatelessWidget {
  final String level;
  const _FixedLevel({required this.level});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final accent = s.tintedText;
    return Container(
        key: const ValueKey('log-level-fixed'),
        padding: EdgeInsets.symmetric(
            horizontal: Design.dz(12), vertical: Design.dz(9)),
        decoration: BoxDecoration(
            color: accent.withValues(alpha: s.nocturne ? .05 : .07),
            borderRadius: BorderRadius.circular(Design.dz(11)),
            border: Border.all(color: accent.withValues(alpha: .22))),
        child: Row(children: [
          Container(
              padding: EdgeInsets.symmetric(
                  horizontal: Design.dz(9), vertical: Design.dz(3)),
              decoration: BoxDecoration(
                  color: accent.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(Design.dz(6))),
              child: Text(level,
                  key: const ValueKey('log-level-value'),
                  style: TextStyle(
                      fontSize: Design.dz(12.5),
                      fontWeight: FontWeight.w600,
                      letterSpacing: .4,
                      color: accent))),
          SizedBox(width: Design.dz(10)),
          Expanded(
              child: Text(l10n('完整采集 · 固定不可调'),
                  style: TextStyle(
                      fontSize: Design.dz(13),
                      color: s.text.withValues(alpha: .82)))),
          Icon(Icons.lock_outline_rounded, size: Design.dz(14), color: s.muted)
        ]));
  }
}

class _KvRow extends StatelessWidget {
  final String name, value;
  final String? muted;
  const _KvRow(this.name, this.value, {this.muted});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Padding(
        padding: EdgeInsets.symmetric(vertical: Design.dz(5)),
        child: Row(children: [
          SizedBox(
              width: Design.dz(104),
              child: Text(l10n(name),
                  style: TextStyle(fontSize: Design.dz(14), color: s.muted))),
          Expanded(
              child: Text(l10n(value),
                  textAlign: TextAlign.left,
                  style: TextStyle(
                      fontSize: Design.dz(14),
                      color: s.text.withValues(alpha: .82)))),
          if (muted != null)
            Text(l10n(muted!),
                style: TextStyle(fontSize: Design.dz(12), color: s.muted))
        ]));
  }
}

class _InfoCard extends StatelessWidget {
  final String name, body;
  const _InfoCard(this.name, this.body);
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Container(
        padding: EdgeInsets.fromLTRB(
            Design.dz(12), Design.dz(10), Design.dz(12), Design.dz(11)),
        decoration: BoxDecoration(
            color:
                s.nocturne ? s.text.withValues(alpha: .025) : s.controlSurface,
            borderRadius: BorderRadius.circular(Design.dz(12)),
            border: Border.all(
                color: s.text.withValues(alpha: s.nocturne ? .07 : .09))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l10n(name),
              style: TextStyle(
                  fontSize: Design.dz(13.5),
                  fontWeight: FontWeight.w500,
                  color: s.tintedText)),
          SizedBox(height: Design.dz(4)),
          Text(l10n(body),
              style: TextStyle(
                  fontSize: Design.dz(12), height: 1.5, color: s.muted))
        ]));
  }
}

/// `.diag-btn`：44 高的胶囊按钮；幽灵按钮无底无边。
class _DiagButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool ghost;
  final VoidCallback? onPressed;
  const _DiagButton(this.label,
      {this.icon, this.ghost = false, this.onPressed});
  @override
  Widget build(BuildContext context) {
    final content = Row(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) ...[
        Icon(icon, size: Design.dz(15)),
        SizedBox(width: Design.dz(7))
      ],
      Text(l10n(label), style: TextStyle(fontSize: Design.dz(13.5)))
    ]);
    if (ghost) return TextButton(onPressed: onPressed, child: content);
    return ChoiceButton(
        selected: false,
        onPressed: onPressed,
        height: Design.controlHeight,
        shrink: true,
        child: content);
  }
}
