import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/uni_l10n.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'launcher_dialog.dart';
import 'setting_block.dart';

/// 领克 820A（IP752 / 753）系统优化与后台精简设置页。
/// 所有开关直接读取系统实时状态，使用 PageStorageKey 保持滚动位置不回顶。
class SystemOptimizerPanel extends StatefulWidget {
  const SystemOptimizerPanel({super.key});

  @override
  State<SystemOptimizerPanel> createState() => _SystemOptimizerPanelState();
}

class _SystemOptimizerPanelState extends State<SystemOptimizerPanel> {
  static const _ch = MethodChannel('xyz.i4o.uni.launcher/system-optimizer');

  Map<String, dynamic> _status = const {};
  bool _loading = true;
  bool _busy = false;
  bool _aotRunning = false;
  String? _aotMsg;
  bool _aotOk = true;
  String? _bannerMsg;
  bool _bannerOk = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  static Map<String, dynamic> _asMap(Object? v) =>
      v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  Future<void> _refresh() async {
    try {
      final res = await _ch.invokeMethod<Object?>('status');
      if (!mounted) return;
      final map = _asMap(res);
      setState(() {
        _status = map;
        _aotRunning = map['aotRunning'] == true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _bannerOk = false;
        _bannerMsg = '读取状态失败：$e';
      });
    }
  }

  Future<void> _toggle(String key, bool enable) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final res = await _ch.invokeMethod<Object?>(
          'toggle', {'key': key, 'enable': enable});
      if (!mounted) return;
      final map = _asMap(res);
      setState(() {
        _busy = false;
        _bannerOk = map['ok'] == true;
        _bannerMsg = '${map['message'] ?? ''}';
        if (map['status'] is Map) {
          _status = _asMap(map['status']);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _bannerOk = false;
        _bannerMsg = '操作失败：$e';
      });
    }
  }

  Future<void> _runAot() async {
    if (_aotRunning) return;
    setState(() {
      _aotRunning = true;
      _aotOk = true;
      _aotMsg = '正在后台执行 ART AOT 预编译（UNI 桌面、高德、空调、导航等），约需 1~2 分钟...';
    });
    try {
      final res = await _ch.invokeMethod<Object?>('runAot');
      if (!mounted) return;
      final map = _asMap(res);
      final okCount = map['okCount'] ?? 0;
      final failCount = map['failCount'] ?? 0;
      final total = map['total'] ?? 0;
      final serverMsg = '${map['message'] ?? ''}';
      setState(() {
        _aotRunning = false;
        _aotOk = (total is num && total > 0) && (failCount is num && failCount == 0);
        _aotMsg = serverMsg.isNotEmpty
            ? serverMsg
            : 'ART AOT 预编译完成：成功 $okCount / 共 $total 个包'
                '${(failCount is num && failCount > 0) ? '（失败 $failCount）' : ''}';
        if (map['status'] is Map) {
          _status = _asMap(map['status']);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _aotRunning = false;
        _aotOk = false;
        _aotMsg = '预编译失败：$e';
      });
    }
  }

  Future<void> _confirmDisableVoice() {
    return showLauncherSheet<void>(
      context,
      title: '确认停用原厂语音？',
      compact: true,
      width: Design.dz(540),
      builder: (sheetCtx) {
        final s = SurfaceStyle.of(sheetCtx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '停用小咖与 XCTtsService 后：\n'
              '• 可释放约 385MB 内存并降低 30%+ 后台 CPU 占用\n'
              '• 自动安全移除无障碍中的 XKAppWatcherService（保留手势服务）\n'
              '• 「你好领克」唤醒、方向盘语音键及语音控车将失效\n'
              '• 不影响高德自带播报、蓝牙电话、空调触屏与倒车影像\n\n'
              '操作后需重启车机生效，随时可在此一键恢复。',
              style: TextStyle(
                  fontSize: Design.dz(14), height: 1.55, color: s.muted),
            ),
            SizedBox(height: Design.dz(18)),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              ChoiceButton(
                height: Design.controlHeight,
                shrink: true,
                selected: false,
                onPressed: () => Navigator.pop(sheetCtx),
                child: Text('取消', style: TextStyle(fontSize: Design.dz(14))),
              ),
              SizedBox(width: Design.dz(10)),
              ChoiceButton(
                height: Design.controlHeight,
                shrink: true,
                selected: true,
                onPressed: () {
                  Navigator.pop(sheetCtx);
                  _toggle('pkg_voice', true);
                },
                child: Text('确认停用', style: TextStyle(fontSize: Design.dz(14))),
              ),
            ]),
          ],
        );
      },
    );
  }

  Future<void> _confirmRestoreAll() {
    return showLauncherSheet<void>(
      context,
      title: '全部恢复原厂默认？',
      compact: true,
      width: Design.dz(520),
      builder: (sheetCtx) {
        final s = SurfaceStyle.of(sheetCtx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '将恢复 LGE 工程日志、两项动画倍率（1.0x）、高德开机自启，以及本页所有已禁用的系统包和原厂语音。',
              style: TextStyle(
                  fontSize: Design.dz(14), height: 1.55, color: s.muted),
            ),
            SizedBox(height: Design.dz(18)),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              ChoiceButton(
                height: Design.controlHeight,
                shrink: true,
                selected: false,
                onPressed: () => Navigator.pop(sheetCtx),
                child: Text('取消', style: TextStyle(fontSize: Design.dz(14))),
              ),
              SizedBox(width: Design.dz(10)),
              ChoiceButton(
                height: Design.controlHeight,
                shrink: true,
                selected: true,
                onPressed: () async {
                  Navigator.pop(sheetCtx);
                  setState(() => _busy = true);
                  try {
                    final res = await _ch.invokeMethod<Object?>('restoreAll');
                    if (!mounted) return;
                    final map = _asMap(res);
                    setState(() {
                      _busy = false;
                      _bannerOk = map['ok'] == true;
                      _bannerMsg = '${map['message'] ?? ''}';
                      if (map['status'] is Map) {
                        _status = _asMap(map['status']);
                      }
                    });
                  } catch (e) {
                    if (!mounted) return;
                    setState(() {
                      _busy = false;
                      _bannerOk = false;
                      _bannerMsg = '恢复失败：$e';
                    });
                  }
                },
                child: Text('确认恢复', style: TextStyle(fontSize: Design.dz(14))),
              ),
            ]),
          ],
        );
      },
    );
  }

  Widget _kvRow(SurfaceStyle s, String k, String v) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: Design.dz(7)),
      child: Row(children: [
        Expanded(
          child: Text(l10n(k),
              style: TextStyle(fontSize: Design.dz(14.5), color: s.muted)),
        ),
        Text(v,
            style: TextStyle(
                fontSize: Design.dz(14.5),
                fontWeight: FontWeight.w500,
                color: s.text)),
      ]),
    );
  }

  Widget _toggleRow(
    SurfaceStyle s, {
    required String title,
    required String subtitle,
    required String offLabel,
    required String onLabel,
    required bool isOn,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: Design.dz(8)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n(title),
                  style: TextStyle(
                      fontSize: Design.dz(15.5),
                      fontWeight: FontWeight.w500,
                      color: s.text)),
              SizedBox(height: Design.dz(3)),
              Text(l10n(subtitle),
                  style: TextStyle(fontSize: Design.dz(12.5), color: s.muted)),
            ],
          ),
        ),
        SizedBox(width: Design.dz(14)),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Text(
            l10n(isOn ? onLabel : offLabel),
            style: TextStyle(
              fontSize: Design.dz(13),
              fontWeight: isOn ? FontWeight.w500 : FontWeight.w400,
              color: isOn ? s.tintedText : s.muted,
            ),
          ),
          SizedBox(width: Design.dz(10)),
          DesignSwitch(
            value: isOn,
            semanticLabel: title,
            onChanged: _busy ? null : onChanged,
          ),
        ]),
      ]),
    );
  }

  Widget _groupRow(
    SurfaceStyle s,
    Map<String, dynamic> groups, {
    required String keyName,
    required String title,
    required String subtitle,
    bool divider = true,
  }) {
    final g = _asMap(groups[keyName]);
    final available = g['available'] == true;
    final allDisabled = g['allDisabled'] == true;
    final installed = (g['installed'] as num?)?.toInt() ?? 0;
    final disabled = (g['disabled'] as num?)?.toInt() ?? 0;
    final countHint =
        installed > 1 ? '（检测到 $installed 个组件，已禁 $disabled 个）' : '';

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (divider) SettingsDivider(margin: EdgeInsets.symmetric(vertical: Design.dz(4))),
      if (!available)
        Padding(
          padding: EdgeInsets.symmetric(vertical: Design.dz(8)),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n(title),
                      style: TextStyle(
                          fontSize: Design.dz(15.5),
                          fontWeight: FontWeight.w500,
                          color: s.muted)),
                  SizedBox(height: Design.dz(3)),
                  Text(l10n(subtitle),
                      style: TextStyle(
                          fontSize: Design.dz(12.5),
                          color: s.muted.withValues(alpha: .7))),
                ],
              ),
            ),
            Text(l10n('本机未装'),
                style: TextStyle(fontSize: Design.dz(13), color: s.muted)),
          ]),
        )
      else
        _toggleRow(
          s,
          title: title,
          subtitle: '$subtitle$countHint',
          offLabel: '启用',
          onLabel: '已禁用',
          isOn: allDisabled,
          onChanged: (v) => _toggle(keyName, v),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final groups = _asMap(_status['groups']);
    final voice = _asMap(groups['pkg_voice']);
    final amapAvail = _status['amapAvailable'] == true;
    final gap = SizedBox(height: Design.dz(11.67));

    return SingleChildScrollView(
      key: const PageStorageKey('system-optimizer-scroll'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_bannerMsg != null && _bannerMsg!.isNotEmpty) ...[
          SettingBlock(
            dense: true,
            child: Row(children: [
              Icon(
                _bannerOk ? Icons.check_circle_outline : Icons.info_outline,
                size: Design.dz(18),
                color: _bannerOk ? s.accent : Colors.orangeAccent,
              ),
              SizedBox(width: Design.dz(10)),
              Expanded(
                child: Text(_bannerMsg!,
                    style: TextStyle(fontSize: Design.dz(13.5), color: s.text)),
              ),
              DesignTextAction(l10n('关闭'),
                  chevron: false,
                  onPressed: () => setState(() => _bannerMsg = null)),
            ]),
          ),
          gap,
        ],
        SettingBlock(
          title: '车机运行状态',
          note: '820A（IP752 / 753）实时资源状态，所有开关直接读取系统真实状态',
          trailing: DesignTextAction(l10n('刷新'),
              chevron: false, onPressed: _refresh),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _kvRow(s, '可用内存（RAM）', '${_status['memorySummary'] ?? '--'}'),
            const SettingsDivider(),
            _kvRow(s, '/data/logger 分区',
                '${_status['loggerDiskSummary'] ?? '--'}'),
            const SettingsDivider(),
            _kvRow(s, 'LGE 工程日志状态', '${_status['lgeStateText'] ?? '--'}'),
          ]),
        ),
        gap,
        SettingBlock(
          title: '基础提速（零风险）',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _toggleRow(
              s,
              title: '关闭 7 路 LGE 工程落盘日志',
              subtitle: '停止持续写盘并标记清空 /data/logger（重启生效；需 system 域权限）',
              offLabel: '原厂',
              onLabel: '已关闭',
              isOn: _status['lgeDisabled'] == true,
              onChanged: (v) => _toggle('lge_logger', v),
            ),
            SettingsDivider(margin: EdgeInsets.symmetric(vertical: Design.dz(4))),
            _toggleRow(
              s,
              title: '窗口与转场动画 0.5x 加速',
              subtitle: '仅调整 window / transition 动画倍率，切应用与回桌面更跟手',
              offLabel: '1.0x',
              onLabel: '0.5x',
              isOn: _status['windowAnimFast'] == true,
              onChanged: (v) => _toggle('window_anim', v),
            ),
            SettingsDivider(margin: EdgeInsets.symmetric(vertical: Design.dz(4))),
            _toggleRow(
              s,
              title: '属性动画 0.5x 加速（animator_duration_scale）',
              subtitle: '默认 1.0x 保持桌面动效节奏；调为 0.5x 将加快全局属性动画',
              offLabel: '1.0x',
              onLabel: '0.5x',
              isOn: _status['animatorScaleFast'] == true,
              onChanged: (v) => _toggle('animator_scale', v),
            ),
            SettingsDivider(margin: EdgeInsets.symmetric(vertical: Design.dz(4))),
            if (amapAvail)
              _toggleRow(
                s,
                title: '禁止高德地图开机自启',
                subtitle: '仅禁 AutoStartupReceiver，省 ~285MB 内存，点卡片或图标仍可正常拉起',
                offLabel: '允许',
                onLabel: '已禁止',
                isOn: _status['amapDisabled'] == true,
                onChanged: (v) => _toggle('amap_autostart', v),
              )
            else
              _kvRow(s, '禁止高德地图开机自启', '本机未装高德组件'),
            SettingsDivider(margin: EdgeInsets.symmetric(vertical: Design.dz(4))),
            Padding(
              padding: EdgeInsets.symmetric(vertical: Design.dz(8)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n('核心应用 ART AOT 预编译'),
                              style: TextStyle(
                                  fontSize: Design.dz(15.5),
                                  fontWeight: FontWeight.w500,
                                  color: s.text)),
                          SizedBox(height: Design.dz(3)),
                          Text(
                              l10n('一次性编译 UNI 桌面、高德、空调与导航等核心包，重启不丢失，仅更新应用后再点一次'),
                              style: TextStyle(
                                  fontSize: Design.dz(12.5), color: s.muted)),
                        ],
                      ),
                    ),
                    SizedBox(width: Design.dz(14)),
                    DesignSmallAction(
                      _aotRunning ? '编译中...' : '一键预编译',
                      icon: Icons.bolt_rounded,
                      onPressed: _aotRunning ? null : _runAot,
                    ),
                  ]),
                  if (_aotRunning || (_aotMsg != null && _aotMsg!.isNotEmpty)) ...[
                    SizedBox(height: Design.dz(10)),
                    Container(
                      padding: EdgeInsets.symmetric(
                          horizontal: Design.dz(14), vertical: Design.dz(10)),
                      decoration: BoxDecoration(
                        color: (_aotRunning || _aotOk)
                            ? s.accent.withValues(alpha: 0.12)
                            : const Color(0xFFFFB74D).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(Design.dz(10)),
                        border: Border.all(
                          color: (_aotRunning || _aotOk)
                              ? s.accent.withValues(alpha: 0.30)
                              : const Color(0xFFFFB74D).withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(children: [
                        if (_aotRunning)
                          SizedBox(
                            width: Design.dz(16),
                            height: Design.dz(16),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: s.accent,
                            ),
                          )
                        else
                          Icon(
                            _aotOk
                                ? Icons.check_circle_outline
                                : Icons.error_outline,
                            size: Design.dz(18),
                            color: _aotOk ? s.accent : const Color(0xFFFFB74D),
                          ),
                        SizedBox(width: Design.dz(10)),
                        Expanded(
                          child: Text(
                            _aotMsg ?? '正在后台预编译核心应用...',
                            style: TextStyle(
                                fontSize: Design.dz(13), color: s.text),
                          ),
                        ),
                        if (!_aotRunning)
                          GestureDetector(
                            onTap: () => setState(() => _aotMsg = null),
                            child: Padding(
                              padding: EdgeInsets.only(left: Design.dz(10)),
                              child: Text(l10n('关闭'),
                                  style: TextStyle(
                                      fontSize: Design.dz(12.5),
                                      color: s.muted)),
                            ),
                          ),
                      ]),
                    ),
                  ],
                ],
              ),
            ),
          ]),
        ),
        gap,
        SettingBlock(
          title: '后台精简（按需独立开关）',
          note: '实时读取系统启用状态，所有禁用均可随时恢复；本机未安装的包会自动标灰。',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _groupRow(s, groups,
                keyName: 'pkg_360',
                title: '禁用 360 车机安全引擎',
                subtitle: 'com.qihoo360.vehiclesafe — 防止重启重置第三方 App 权限与自启',
                divider: false),
            _groupRow(s, groups,
                keyName: 'pkg_hicar',
                title: '禁用华为 HiCar 全家桶',
                subtitle: '包含 HiCar 主服务及 4 个华为近场/投屏组件（不用 HiCar 时可关）'),
            _groupRow(s, groups,
                keyName: 'pkg_eng',
                title: '禁用工程测试与诊断包',
                subtitle:
                    'gnssapitest / pacwamdvrtest / parkassisttest / debugtools / diagnostic'),
            _groupRow(s, groups,
                keyName: 'pkg_baidu',
                title: '禁用百度生态残留',
                subtitle: 'com.baidu.iov.dueros.activate / faceos'),
            _groupRow(s, groups,
                keyName: 'pkg_ads',
                title: '禁用开机广告（ecarx.ads）',
                subtitle: '屏蔽原厂广告推送组件'),
            _groupRow(s, groups,
                keyName: 'pkg_karaoke',
                title: '禁用全民 K 歌助手',
                subtitle: 'com.bajintech.karaok'),
            _groupRow(s, groups,
                keyName: 'pkg_autosecure',
                title: '禁用原厂车机管家',
                subtitle: 'ecarx.autosecure'),
            _groupRow(s, groups,
                keyName: 'pkg_violation',
                title: '禁用违章查询',
                subtitle: 'ecarx.violationinquiry'),
            _groupRow(s, groups,
                keyName: 'pkg_gallery',
                title: '禁用原车图库',
                subtitle: 'ecarx.gallery'),
          ]),
        ),
        gap,
        SettingBlock(
          title: '进阶省资源（按需谨慎开启）',
          child: voice['available'] == true
              ? _toggleRow(
                  s,
                  title: '停用原厂语音助理（小咖 + 语音合成）',
                  subtitle:
                      '省 ~385MB 内存与 30%+ CPU；将失效「你好领克」与方向盘语音键（不影响高德播报与蓝牙电话，需重启）',
                  offLabel: '保留',
                  onLabel: '已停用',
                  isOn: voice['allDisabled'] == true,
                  onChanged: (v) {
                    if (v) {
                      _confirmDisableVoice();
                    } else {
                      _toggle('pkg_voice', false);
                    }
                  },
                )
              : _kvRow(s, '停用原厂语音助理（小咖 + 语音合成）', '本机未装'),
        ),
        gap,
        SettingBlock(
          title: '安全红线与一键还原',
          note:
              '底层已硬编码保护车控、仪表、空调、倒车影像、蓝牙电话、SystemUI、桌面与行车记录仪等全部红线服务，任何开关都不会触碰。',
          child: Align(
            alignment: Alignment.centerLeft,
            child: DesignSmallAction(
              '恢复全部系统优化至原厂默认',
              icon: Icons.restore_rounded,
              onPressed: _busy ? null : _confirmRestoreAll,
            ),
          ),
        ),
      ]),
    );
  }
}
