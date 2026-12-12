import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../controller/launcher_controller.dart';
import '../model/vehicle_card_data.dart';
import '../platform/native_gateway.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'embedded_navigation.dart';
import 'glass_surface.dart';
import 'native_slice_builder.dart';
import 'vehicle_visuals.dart';

/// 车漆色板通过着色器程序化车漆参数实时切换，
/// 无需多套贴图。
///
/// 灰漆对应 2021 款实车官方色「天空灰」：中深银灰/水泥灰，不是蓝灰，也不偏绿。
/// ⚠️ 不要拿线上展厅的**配色球图标**像素当车漆色——那是焕新Pro版 UI 图标，
/// 自带蓝调（≈ #444A54），而且 ShowroomRenderer 会把 sRGB 经 γ=2.2 转线性，
/// 输入只要带一点蓝，线性空间就被放大近 2 倍，再叠加偏冷棚拍 IBL 会明显发蓝。
/// 这里用三通道相等的中性灰，让线性空间也保持中性；旧版 #515F55 偏绿同样不用。
class _PaintOption {
  final String name;
  final Color color;
  const _PaintOption(this.name, this.color);
}

// 两款车型共用的灰色，参考 01 车漆图校准。
const Color kShowroom01GreyPaint = Color(0xFF404146);

class _ModelOption {
  final String id;
  final String label;
  final String badge;
  const _ModelOption(this.id, this.label, this.badge);
}

const _modelOptions = [
  _ModelOption('05', '05', 'LYNK & CO 05'),
  _ModelOption('01', '01', 'LYNK & CO 01'),
];

/// 领克 05+ 探索绿。
const Color kShowroom05ExplorerGreen = Color(0xFF365B2B);
const Color _showroomWhite = Color(0xFFE7E7E3);
const Color _showroomBlack = Color(0xFF060707);

const _paintOptions05 = [
  _PaintOption('探索绿', kShowroom05ExplorerGreen),
  _PaintOption('领克灰', kShowroom01GreyPaint),
  _PaintOption('珍珠白', _showroomWhite),
  _PaintOption('极夜黑', _showroomBlack),
];

const _paintOptions01 = [
  _PaintOption('领克灰', kShowroom01GreyPaint),
  _PaintOption('珍珠白', _showroomWhite),
  _PaintOption('极夜黑', _showroomBlack),
];

enum _HeadlightMode {
  off(0),
  low(1),
  high(2);

  final int code;
  const _HeadlightMode(this.code);
}

class _ShowroomDoors {
  final bool lf;
  final bool rf;
  final bool lb;
  final bool rb;
  final bool trunk;

  const _ShowroomDoors({
    this.lf = false,
    this.rf = false,
    this.lb = false,
    this.rb = false,
    this.trunk = false,
  });

  factory _ShowroomDoors.fromSnapshot(VehicleDoorSnapshot s) => _ShowroomDoors(
        lf: s.frontLeft == true,
        rf: s.frontRight == true,
        lb: s.rearLeft == true,
        rb: s.rearRight == true,
        trunk: s.tailgate == true,
      );

  _ShowroomDoors copyWith({
    bool? lf,
    bool? rf,
    bool? lb,
    bool? rb,
    bool? trunk,
  }) =>
      _ShowroomDoors(
        lf: lf ?? this.lf,
        rf: rf ?? this.rf,
        lb: lb ?? this.lb,
        rb: rb ?? this.rb,
        trunk: trunk ?? this.trunk,
      );

  List<String> get openLabels => [
        if (lf) '左前门',
        if (rf) '右前门',
        if (lb) '左后门',
        if (rb) '右后门',
        if (trunk) '尾门',
      ];

  @override
  bool operator ==(Object other) =>
      other is _ShowroomDoors &&
      other.lf == lf &&
      other.rf == rf &&
      other.lb == lb &&
      other.rb == rb &&
      other.trunk == trunk;

  @override
  int get hashCode => Object.hash(lf, rf, lb, rb, trunk);
}

/// 桌面第 0 页：领克 01 3D 驻车展厅。
///
/// 居中渲染原生 OpenGL ES 外部纹理，支持单指拖动旋转（松手惯性回归自动转台）
/// 与双指缩放；离开本页或进入设置时自动暂停原生渲染线程。
class CarShowroomPage extends StatefulWidget {
  final LauncherController controller;
  const CarShowroomPage({super.key, required this.controller});

  @override
  State<CarShowroomPage> createState() => _CarShowroomPageState();
}

class _CarShowroomPageState extends State<CarShowroomPage> {
  static const _channel = MethodChannel('xyz.i4o.uni.launcher/showroom');

  int? _textureId;
  bool _creating = false;
  bool _unavailable = false;
  bool _lastVisible = false;
  int _lastWidth = 0;
  int _lastHeight = 0;
  bool? _lastDark;
  int? _lastAccent;
  int _selectedPaint = 0;
  String _selectedModel = '05';

  _ModelOption get _currentModelOption => _modelOptions.firstWhere(
        (m) => m.id == _selectedModel,
        orElse: () => _modelOptions.first,
      );

  List<_PaintOption> get _paintOptions =>
      _selectedModel == '01' ? _paintOptions01 : _paintOptions05;
  _ShowroomDoors? _lastPushedDoors;
  _HeadlightMode? _lastPushedLights;
  bool? _doorDebugOverride; // null = 跟随演示模式默认显示，true/false = 手动显隐
  _ShowroomDoors _debugDoors = const _ShowroomDoors();
  _HeadlightMode _debugLights = _HeadlightMode.off;
  String? _trunkToast;
  Timer? _toastTimer;
  DateTime _now = DateTime.now();
  Timer? _clockTimer;

  // 手势状态：记录上一次 focalPoint / scale，计算增量发给 GL 线程
  Offset? _lastFocal;
  double _lastScale = 1.0;
  bool _scaling = false;

  bool get _supported => widget.controller.gateway is AndroidGateway;

  void _log(String msg, {bool warn = false}) {
    debugPrint('[UniShowroomUI] $msg');
    if (!_supported) return;
    unawaited(_channel.invokeMethod<void>('log', {
      'level': warn ? 'W' : 'I',
      'msg': msg,
    }).catchError((Object _) {}));
  }

  void _invokeSafe(String method, [Object? args]) {
    unawaited(_channel.invokeMethod<void>(method, args).catchError((Object err) {
      _log('channel $method failed: $err', warn: true);
    }));
  }

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      final next = DateTime.now();
      if (mounted &&
          (next.minute != _now.minute ||
              next.hour != _now.hour ||
              next.day != _now.day)) {
        setState(() => _now = next);
      }
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _toastTimer?.cancel();
    if (_textureId != null) {
      _log('dispose textureId=$_textureId');
      _invokeSafe('dispose');
    }
    super.dispose();
  }

  void _syncSize(int width, int height, double dpr) {
    if (!_supported || _unavailable) return;
    // IP753 / 820A 车机：限制 GL 纹理边长以保帧率，但必须等比缩放。
    // 宽高分别 clamp 会改变宽高比，Texture 拉伸到显示区后车模会被横向拉宽
    // （1920x1080 车机的 1600x1000 buffer 比例 1.6，而显示区约 1.75）。
    const maxW = 1600, maxH = 1000;
    final sw = width.toDouble(), sh = height.toDouble();
    final scale = math.min(1.0, math.min(maxW / sw, maxH / sh));
    final w = math.max(128, (sw * scale).round());
    final h = math.max(128, (sh * scale).round());
    if (_textureId == null) {
      if (_creating) return;
      _creating = true;
      _lastWidth = w;
      _lastHeight = h;
      _log('syncSize init raw=${width}x$height dpr=${dpr.toStringAsFixed(2)} -> tex=${w}x$h');
      unawaited(_create(w, h));
      return;
    }
    if ((w - _lastWidth).abs() >= 4 || (h - _lastHeight).abs() >= 4) {
      _log('syncSize resize ${_lastWidth}x$_lastHeight -> ${w}x$h (raw=${width}x$height)');
      _lastWidth = w;
      _lastHeight = h;
      _invokeSafe('resize', {'width': w, 'height': h});
    }
  }

  Future<void> _create(int width, int height, {String? model}) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'create',
        {
          'width': width,
          'height': height,
          if (model != null) 'model': model,
        },
      );
      if (!mounted) {
        _invokeSafe('dispose');
        return;
      }
      final id = (result?['textureId'] as num?)?.toInt();
      if (id == null) {
        _log('create returned null textureId: $result', warn: true);
        setState(() {
          _creating = false;
          _unavailable = true;
        });
        return;
      }
      final savedModel = result?['model'] as String?;
      final effectiveModel = (savedModel != null &&
              _modelOptions.any((m) => m.id == savedModel))
          ? savedModel
          : _selectedModel;
      final options =
          effectiveModel == '01' ? _paintOptions01 : _paintOptions05;
      final savedPaint = ((result?['paint'] as num?)?.toInt() ?? 0) & 0xFFFFFFFF;
      int? matchedPaint;
      if (savedPaint != 0) {
        for (int i = 0; i < options.length; i++) {
          if (options[i].color.toARGB32() == savedPaint) {
            matchedPaint = i;
            break;
          }
        }
      }
      // 旧版本保存的是颜色值；调色后保留对应选项并写回新值。
      final legacyPaint = switch ((effectiveModel, savedPaint)) {
        ('05', 0xFF488B28) => 0,
        ('05', 0xFF268323) => 0,
        ('05', 0xFF3B652F) => 0,
        ('05', 0xFF6B737C) => 1,
        ('05', 0xFFE6ECF2) => 2,
        ('05', 0xFF0A0C10) => 3,
        ('01', 0xFFE6ECF2) => 1,
        ('01', 0xFF0A0C10) => 2,
        _ => null,
      };
      matchedPaint ??= legacyPaint;
      _log('create ok model=$effectiveModel textureId=$id tris=${result?['triangles']} savedPaint=0x${savedPaint.toRadixString(16)} matched=$matchedPaint');
      setState(() {
        _textureId = id;
        _creating = false;
        _selectedModel = effectiveModel;
        _selectedPaint = matchedPaint ?? 0;
      });
      _pushTheme(
        dark: _lastDark ?? true,
        accent: _lastAccent ?? 0xFF3FA0FF,
        force: true,
      );
      // 仅在原生端无已保存车漆（或色板未命中）时，把 Dart 默认选中色推给 GL 线程，
      // 避免重建纹理/冷启动时覆盖用户在 SharedPreferences 里选过的颜色。
      if (matchedPaint == null || legacyPaint != null) {
        _pushPaint();
      }
      _pushDoors(_currentDoors(widget.controller.native.value), force: true);
      _pushLights(_currentLights(widget.controller.native.value),
          focus: false, force: true);
      _pushVisible(_lastVisible, force: true);
    } catch (err) {
      _log('create exception: $err', warn: true);
      if (mounted) {
        setState(() {
          _creating = false;
          _unavailable = true;
        });
      }
    }
  }

  void _pushVisible(bool visible, {bool force = false}) {
    if (!force && visible == _lastVisible) return;
    _lastVisible = visible;
    if (_textureId == null) return;
    _invokeSafe('visible', visible);
  }

  void _pushTheme({
    required bool dark,
    required int accent,
    bool force = false,
  }) {
    if (!force && _lastDark == dark && _lastAccent == accent) return;
    _lastDark = dark;
    _lastAccent = accent;
    if (_textureId == null) return;
    _invokeSafe('theme', {'dark': dark, 'accent': accent});
  }

  bool _isDebugMode(Map<String, dynamic> native) {
    final demo = native['demo'] == true;
    return _doorDebugOverride ?? demo;
  }

  _ShowroomDoors _currentDoors(Map<String, dynamic> native) {
    if (_isDebugMode(native)) return _debugDoors;
    return _ShowroomDoors.fromSnapshot(VehicleDoorSnapshot.fromNative(native));
  }

  /// 读取大灯远/近光状态：实车模式预留 `vehicle.fields.highBeam` / `lowBeam` / `headlights`，
  /// 当前原生层尚未接入实车大灯采集时默认为 off；演示模式走 `_debugLights`。
  _HeadlightMode _currentLights(Map<String, dynamic> native) {
    if (_isDebugMode(native)) return _debugLights;
    final vehicle = native['vehicle'];
    if (vehicle is Map && vehicle['connected'] == true) {
      final fields = vehicle['fields'];
      if (fields is Map) {
        final high = fields['highBeam'];
        if (high is Map && high['valid'] == true && high['value'] == true) {
          return _HeadlightMode.high;
        }
        for (final key in const ['lowBeam', 'headlights']) {
          final f = fields[key];
          if (f is Map && f['valid'] == true && f['value'] == true) {
            return _HeadlightMode.low;
          }
        }
      }
    }
    return _HeadlightMode.off;
  }

  void _pushLights(_HeadlightMode mode, {bool focus = true, bool force = false}) {
    final prev = _lastPushedLights;
    if (!force && prev == mode) return;
    _lastPushedLights = mode;
    if (_textureId == null) return;
    // 仅在状态真正发生变化（非首次初始化）时触发车头大灯特写运镜
    final shouldFocus = focus && prev != null && prev != mode;
    _invokeSafe('lights', {
      'mode': mode.code,
      'focus': shouldFocus,
    });
  }

  void _toggleDebugLight(_HeadlightMode target) {
    final next = _debugLights == target ? _HeadlightMode.off : target;
    setState(() => _debugLights = next);
    _pushLights(next, focus: true, force: true);
    final msg = switch (next) {
      _HeadlightMode.off => '模拟：大灯已关闭',
      _HeadlightMode.low => '模拟：近光灯已开启',
      _HeadlightMode.high => '模拟：远光灯已开启',
    };
    _showTrunkNotice(msg);
  }

  void _showTrunkNotice(String message) {
    _toastTimer?.cancel();
    if (!mounted) return;
    setState(() => _trunkToast = message);
    _toastTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) setState(() => _trunkToast = null);
    });
  }

  Future<void> _onHoldTrunkTriggered() async {
    final native = widget.controller.native.value;
    final current = _currentDoors(native);
    final nextOpen = !current.trunk;

    if (_isDebugMode(native)) {
      _updateDebugDoors(_debugDoors.copyWith(trunk: nextOpen));
      _showTrunkNotice(nextOpen ? '模拟：后备箱已打开' : '模拟：后备箱已关闭');
      return;
    }

    if (!_supported) {
      _showTrunkNotice('当前环境不支持实车尾门控制');
      return;
    }

    try {
      final resp = await _channel.invokeMapMethod<String, dynamic>(
        'toggleTrunk',
        {'open': nextOpen},
      );
      _log('toggleTrunk open=$nextOpen resp=$resp');
      if (resp?['executed'] == true) {
        _showTrunkNotice(nextOpen ? '已发送打开后备箱指令' : '已发送关闭后备箱指令');
      } else {
        _showTrunkNotice('实车尾门控制接口待核对，已预留入口');
      }
    } catch (err) {
      _log('toggleTrunk failed: $err', warn: true);
      _showTrunkNotice('后备箱控制暂不可用');
    }
  }

  void _pushDoors(_ShowroomDoors doors, {bool force = false}) {
    if (!force && doors == _lastPushedDoors) return;
    _lastPushedDoors = doors;
    if (_textureId == null) return;
    _invokeSafe('doors', {
      'lf': doors.lf,
      'rf': doors.rf,
      'lb': doors.lb,
      'rb': doors.rb,
      'trunk': doors.trunk,
    });
  }

  void _updateDebugDoors(_ShowroomDoors next) {
    setState(() => _debugDoors = next);
    _pushDoors(next, force: true);
  }

  Widget _doorDebugChip(
    String label,
    bool active,
    SurfaceStyle s,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      key: ValueKey('showroom-door-$label'),
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: Design.px(12),
          vertical: Design.px(6),
        ),
        decoration: BoxDecoration(
          color: active
              ? s.accent.withValues(alpha: 0.28)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(Design.px(10)),
          border: Border.all(
            color: active ? s.accent : s.edge,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: Design.px(14),
            color: active ? s.text : s.muted,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  void _pushPaint() {
    if (_textureId == null) return;
    _invokeSafe('paint', _paintOptions[_selectedPaint].color.toARGB32());
  }

  void _selectPaint(int index) {
    _log('selectPaint index=$index name=${_paintOptions[index].name}');
    setState(() => _selectedPaint = index);
    _pushPaint();
  }

  void _selectModel(String modelId) {
    if (modelId == _selectedModel) return;
    _log('selectModel model=$modelId');
    setState(() {
      _selectedModel = modelId;
      _selectedPaint = 0;
    });
    if (_supported && !_unavailable && _lastWidth > 0 && _lastHeight > 0) {
      _creating = true;
      unawaited(_create(_lastWidth, _lastHeight, model: modelId));
    }
  }

  void _onScaleStart(ScaleStartDetails details) {
    _lastFocal = details.localFocalPoint;
    _lastScale = 1.0;
    _scaling = details.pointerCount >= 2;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_textureId == null) return;
    if (details.pointerCount >= 2) {
      _scaling = true;
      final ratio = details.scale / _lastScale;
      _lastScale = details.scale;
      if ((ratio - 1.0).abs() > 0.002) {
        _invokeSafe('zoom', {'factor': ratio});
      }
      return;
    }
    if (_scaling) return;
    final prev = _lastFocal;
    _lastFocal = details.localFocalPoint;
    if (prev == null) return;
    final delta = details.localFocalPoint - prev;
    if (delta.dx.abs() > 0.1 || delta.dy.abs() > 0.1) {
      _invokeSafe('orbit', {'dx': delta.dx, 'dy': delta.dy});
    }
  }

  void _onScaleEnd(ScaleEndDetails details) {
    if (_textureId == null) return;
    final wasScaling = _scaling;
    final vx = wasScaling ? 0.0 : details.velocity.pixelsPerSecond.dx;
    _lastFocal = null;
    _scaling = false;
    _log('gesture end mode=${wasScaling ? "zoom" : "orbit"} vx=${vx.toStringAsFixed(0)}');
    _invokeSafe('release', {'vx': vx});
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final allowed = EmbeddedContentPolicy.allowed(context);
    final visible = allowed && EmbeddedContentPolicy.visibleOf(context);
    final dark = s.dark;
    final accent = s.accent.toARGB32();
    if (allowed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _pushVisible(visible);
        _pushTheme(dark: dark, accent: accent);
      });
    }

    return Stack(
      key: const ValueKey('car-showroom-page'),
      fit: StackFit.expand,
      children: [
        // 0. 无界北欧极简影棚光影（边缘透明无缝融入 UNI 桌面底色）
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _ShowroomBackdropPainter(
                dark: dark,
                accent: s.accent,
              ),
            ),
          ),
        ),

        // 1. 3D 车模舞台（相机已做左文右车偏置，铺满无边框限制）
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: Design.px(16),
            vertical: Design.px(2),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final dpr = MediaQuery.devicePixelRatioOf(context);
              final pw = (box.maxWidth * dpr).round();
              final ph = (box.maxHeight * dpr).round();
              if (allowed) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _syncSize(pw, ph, dpr);
                });
              }
              return GestureDetector(
                key: const ValueKey('car-showroom-stage'),
                behavior: HitTestBehavior.opaque,
                onDoubleTap: () {
                  if (_textureId != null) {
                    _log('gesture doubleTap reset');
                    _invokeSafe('reset');
                  }
                },
                onScaleStart: _onScaleStart,
                onScaleUpdate: _onScaleUpdate,
                onScaleEnd: _onScaleEnd,
                child: allowed && _textureId != null
                    ? Texture(
                        key: const ValueKey('car-showroom-texture'),
                        textureId: _textureId!,
                        filterQuality: FilterQuality.medium,
                      )
                    : _ShowroomPlaceholder(
                        unavailable: _unavailable || !_supported || !allowed,
                        paintColor: _paintOptions[_selectedPaint].color,
                      ),
              );
            },
          ),
        ),

        // 2. 左侧车况状态条 + 大号时钟日期（与右侧车模形成左文右车平衡，长按开关车门模拟条）
        Positioned(
          left: Design.px(44),
          top: Design.px(36),
          child: GestureDetector(
            key: const ValueKey('showroom-badge'),
            behavior: HitTestBehavior.translucent,
            onLongPress: () {
              final next = !_isDebugMode(widget.controller.native.value);
              setState(() => _doorDebugOverride = next);
              _pushDoors(_currentDoors(widget.controller.native.value),
                  force: true);
            },
            child: NativeSliceBuilder(
              valueListenable: widget.controller.native,
              select: (n) => [n['demo'], n['vehicle'], n['body']],
              builder: (context, native) {
                final doors = _currentDoors(native);
                final lightMode = _currentLights(native);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) {
                    _pushDoors(doors);
                    _pushLights(lightMode);
                  }
                });
                return _TopLeftVehicleHud(
                  now: _now,
                  native: native,
                  openDoorLabels: doors.openLabels,
                  lightMode: lightMode,
                  modelBadge: _currentModelOption.badge,
                );
              },
            ),
          ),
        ),

        // 3. 车模旁悬浮「长按开/关后备箱」蓄力按钮（功能 2）
        Positioned(
          right: Design.px(32),
          top: Design.px(120),
          child: NativeSliceBuilder(
            valueListenable: widget.controller.native,
            select: (n) => [n['demo'], n['vehicle'], n['body']],
            builder: (context, native) {
              final trunkOpen = _currentDoors(native).trunk;
              return _HoldTrunkButton(
                key: const ValueKey('showroom-hold-trunk'),
                trunkOpen: trunkOpen,
                onTriggered: _onHoldTrunkTriggered,
              );
            },
          ),
        ),

        // 3.5 后备箱操作提示胶囊
        if (_trunkToast != null)
          Positioned(
            right: Design.px(32),
            top: Design.px(184),
            child: GlassSurface(
              radius: Design.px(14),
              child: Padding(
                key: const ValueKey('showroom-trunk-toast'),
                padding: EdgeInsets.symmetric(
                  horizontal: Design.px(14),
                  vertical: Design.px(8),
                ),
                child: Text(
                  _trunkToast!,
                  style: TextStyle(
                    fontSize: Design.px(13),
                    color: s.text,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),

        // 4. 车门 & 尾门状态模拟按钮条（演示模式默认显示，实车模式默认隐藏、长按左上角可唤出）
        Positioned(
          left: Design.px(44),
          bottom: Design.px(18),
          child: NativeSliceBuilder(
            valueListenable: widget.controller.native,
            select: (n) => [n['demo']],
            builder: (context, native) {
              if (!_isDebugMode(native)) return const SizedBox.shrink();
              final anyOpen = _debugDoors.openLabels.isNotEmpty;
              return GlassSurface(
                radius: Design.px(20),
                child: Padding(
                  key: const ValueKey('showroom-door-debug'),
                  padding: EdgeInsets.symmetric(
                    horizontal: Design.px(12),
                    vertical: Design.px(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '门控模拟',
                        style: TextStyle(
                          fontSize: Design.px(13),
                          color: s.muted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      SizedBox(width: Design.px(8)),
                      _doorDebugChip(
                        '左前',
                        _debugDoors.lf,
                        s,
                        () => _updateDebugDoors(
                            _debugDoors.copyWith(lf: !_debugDoors.lf)),
                      ),
                      SizedBox(width: Design.px(6)),
                      _doorDebugChip(
                        '右前',
                        _debugDoors.rf,
                        s,
                        () => _updateDebugDoors(
                            _debugDoors.copyWith(rf: !_debugDoors.rf)),
                      ),
                      SizedBox(width: Design.px(6)),
                      _doorDebugChip(
                        '左后',
                        _debugDoors.lb,
                        s,
                        () => _updateDebugDoors(
                            _debugDoors.copyWith(lb: !_debugDoors.lb)),
                      ),
                      SizedBox(width: Design.px(6)),
                      _doorDebugChip(
                        '右后',
                        _debugDoors.rb,
                        s,
                        () => _updateDebugDoors(
                            _debugDoors.copyWith(rb: !_debugDoors.rb)),
                      ),
                      SizedBox(width: Design.px(6)),
                      _doorDebugChip(
                        '尾门',
                        _debugDoors.trunk,
                        s,
                        () => _updateDebugDoors(
                            _debugDoors.copyWith(trunk: !_debugDoors.trunk)),
                      ),
                      SizedBox(width: Design.px(6)),
                      _doorDebugChip(
                        '近光',
                        _debugLights == _HeadlightMode.low,
                        s,
                        () => _toggleDebugLight(_HeadlightMode.low),
                      ),
                      SizedBox(width: Design.px(6)),
                      _doorDebugChip(
                        '远光',
                        _debugLights == _HeadlightMode.high,
                        s,
                        () => _toggleDebugLight(_HeadlightMode.high),
                      ),
                      SizedBox(width: Design.px(8)),
                      _doorDebugChip(
                        anyOpen ? '全关' : '全开',
                        anyOpen,
                        s,
                        () => _updateDebugDoors(anyOpen
                            ? const _ShowroomDoors()
                            : const _ShowroomDoors(
                                lf: true,
                                rf: true,
                                lb: true,
                                rb: true,
                                trunk: true,
                              )),
                      ),
                      SizedBox(width: Design.px(6)),
                      GestureDetector(
                        key: const ValueKey('showroom-door-debug-close'),
                        onTap: () {
                          setState(() => _doorDebugOverride = false);
                          _pushDoors(
                              _currentDoors(widget.controller.native.value),
                              force: true);
                        },
                        child: Icon(
                          Icons.close_rounded,
                          size: Design.px(18),
                          color: s.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),

        // 4. 右侧快捷切到卡片桌面入口
        Positioned(
          right: Design.px(24),
          top: Design.px(20),
          child: GlassSurface(
            radius: Design.px(24),
            child: InkWell(
              key: const ValueKey('showroom-to-cards'),
              borderRadius: BorderRadius.circular(Design.px(24)),
              onTap: () => unawaited(widget.controller.switchPage(0)),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: Design.px(18),
                  vertical: Design.px(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '卡片桌面',
                      style: TextStyle(
                        fontSize: Design.px(17),
                        color: s.text,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    SizedBox(width: Design.px(4)),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: Design.px(22),
                      color: s.muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // 5. 底部车型 + 车漆切换条（右侧对齐，避免与左下角门控模拟条重叠）
        Positioned(
          right: Design.px(32),
          bottom: Design.px(18),
          child: GlassSurface(
            radius: Design.px(28),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: Design.px(16),
                vertical: Design.px(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < _modelOptions.length; i++) ...[
                    if (i > 0) SizedBox(width: Design.px(6)),
                    GestureDetector(
                      key: ValueKey('showroom-model-${_modelOptions[i].id}'),
                      onTap: () => _selectModel(_modelOptions[i].id),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: EdgeInsets.symmetric(
                          horizontal: Design.px(11),
                          vertical: Design.px(5),
                        ),
                        decoration: BoxDecoration(
                          color: _selectedModel == _modelOptions[i].id
                              ? s.accent.withValues(alpha: 0.28)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(Design.px(14)),
                          border: Border.all(
                            color: _selectedModel == _modelOptions[i].id
                                ? s.accent
                                : s.edge,
                          ),
                        ),
                        child: Text(
                          _modelOptions[i].label,
                          style: TextStyle(
                            fontSize: Design.px(14),
                            fontWeight: _selectedModel == _modelOptions[i].id
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: _selectedModel == _modelOptions[i].id
                                ? s.text
                                : s.muted,
                          ),
                        ),
                      ),
                    ),
                  ],
                  Container(
                    width: 1,
                    height: Design.px(18),
                    margin: EdgeInsets.symmetric(horizontal: Design.px(14)),
                    color: s.edge,
                  ),
                  for (int i = 0; i < _paintOptions.length; i++) ...[
                    if (i > 0) SizedBox(width: Design.px(14)),
                    _PaintSwatch(
                      option: _paintOptions[i],
                      selected: i == _selectedPaint,
                      accent: s.accent,
                      onTap: () => _selectPaint(i),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PaintSwatch extends StatelessWidget {
  final _PaintOption option;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;
  const _PaintSwatch({
    required this.option,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final size = Design.px(26);
    return Semantics(
      button: true,
      selected: selected,
      label: '车漆 ${option.name}',
      child: GestureDetector(
        key: ValueKey('paint-${option.name}'),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: size,
          height: size,
          padding: EdgeInsets.all(Design.px(2.5)),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected
                  ? accent
                  : SurfaceStyle.of(context).muted.withValues(alpha: 0.35),
              width: selected ? 2.2 : 1.2,
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: option.color,
            ),
          ),
        ),
      ),
    );
  }
}

class _ShowroomPlaceholder extends StatelessWidget {
  final bool unavailable;
  final Color paintColor;
  const _ShowroomPlaceholder({
    required this.unavailable,
    required this.paintColor,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: Design.px(160),
            height: Design.px(160),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: s.accent.withValues(alpha: 0.35), width: 1.5),
              gradient: RadialGradient(
                colors: [
                  paintColor.withValues(alpha: 0.28),
                  Colors.transparent,
                ],
              ),
            ),
            child: Icon(
              Icons.directions_car_filled_rounded,
              size: Design.px(64),
              color: s.text.withValues(alpha: 0.85),
            ),
          ),
          SizedBox(height: Design.px(16)),
          Text(
            unavailable ? '领克 01 3D 展厅' : '正在加载领克 01 模型…',
            style: TextStyle(fontSize: Design.px(18), color: s.muted),
          ),
        ],
      ),
    );
  }
}

/// 左上角车况状态行 + 大号时钟/星期/日期（参考实景车机桌面排版）。
///
/// 实车信号说明：
/// - 续航 (`range`) 与油量/电量 (`fuelPercent` / `batteryPercent`) 直接读取官方传感器；
/// - `P R N D` 挡位在实车暂未接入 `GEAR_SELECTION` 信号，仅读到有效值或在演示模式
///   (`native['demo'] == true`) 下预览展示，实车无信号时自动隐藏，不伪造数据。
class _TopLeftVehicleHud extends StatelessWidget {
  final DateTime now;
  final Map<String, dynamic> native;
  final List<String> openDoorLabels;
  final _HeadlightMode lightMode;
  final String modelBadge;

  const _TopLeftVehicleHud({
    required this.now,
    required this.native,
    required this.openDoorLabels,
    required this.lightMode,
    required this.modelBadge,
  });

  static const _enDays = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  static const _zhDays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  String? _readGear(bool demo) {
    final vehicle = native['vehicle'];
    if (vehicle is Map && vehicle['connected'] == true) {
      final fields = vehicle['fields'];
      final field = fields is Map ? fields['gear'] : null;
      if (field is Map && field['valid'] == true) {
        final v = field['value']?.toString().toUpperCase();
        if (v == 'P' || v == 'R' || v == 'N' || v == 'D') return v;
      }
    }
    // 演示模式下展示 P 挡效果预览；实车未接入 GEAR_SELECTION 时返回 null 自动隐藏。
    return demo ? 'P' : null;
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final demo = native['demo'] == true;
    final gear = _readGear(demo);

    final rangeReading = VehicleCardReading.fromNative(native, 'range');
    final fuelReading = VehicleCardReading.fromNative(native, 'fuelPercent');
    final batteryReading =
        VehicleCardReading.fromNative(native, 'batteryPercent');

    final double? rangeKm =
        rangeReading.available ? rangeReading.value : (demo ? 426.0 : null);
    final double? energyPct = fuelReading.available
        ? fuelReading.value
        : (batteryReading.available
            ? batteryReading.value
            : (demo ? 76.0 : null));
    final bool isEv = !fuelReading.available && batteryReading.available;

    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final idx = (now.weekday - 1).clamp(0, 6);
    final enDay = _enDays[idx];
    final zhDay = _zhDays[idx];
    final dateText = '${now.month}/${now.day}';

    final fg = s.text;
    final fgMuted = s.muted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. 顶部车况条：P R N D 挡位胶囊 + 续航与油量/电量进度条（遵循 UNI 主题配色）
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (gear != null) ...[
              Container(
                key: const ValueKey('showroom-gear-pill'),
                padding: EdgeInsets.symmetric(
                  horizontal: Design.px(14),
                  vertical: Design.px(5),
                ),
                decoration: BoxDecoration(
                  color: s.dark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.white.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(Design.px(18)),
                  border: Border.all(
                    color: s.edge,
                    width: 1.1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final g in const ['P', 'R', 'N', 'D']) ...[
                      if (g != 'P') SizedBox(width: Design.px(9)),
                      Text(
                        g,
                        style: TextStyle(
                          fontSize: Design.px(16),
                          fontWeight:
                              g == gear ? FontWeight.w700 : FontWeight.w400,
                          color: g == gear
                              ? s.accent
                              : fgMuted.withValues(alpha: 0.45),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: Design.px(18)),
            ],
            // 续航里程 + 油量/电量进度条
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isEv
                          ? Icons.bolt_rounded
                          : Icons.local_gas_station_rounded,
                      size: Design.px(17),
                      color: s.accent,
                    ),
                    SizedBox(width: Design.px(5)),
                    Text(
                      rangeKm != null ? '${rangeKm.round()} km' : '— km',
                      style: TextStyle(
                        fontSize: Design.px(16),
                        fontWeight: FontWeight.w600,
                        color: fg,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: Design.px(5)),
                SizedBox(
                  width: Design.px(96),
                  height: Design.px(4.5),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(Design.px(3)),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: s.edge),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor:
                              ((energyPct ?? 0) / 100.0).clamp(0.0, 1.0),
                          child: ColoredBox(color: s.accent),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (lightMode != _HeadlightMode.off) ...[
              SizedBox(width: Design.px(14)),
              Builder(builder: (context) {
                // 遵循汽车仪表标准色：近光绿 (#10B981)，远光蓝 (#2563EB)
                final isHigh = lightMode == _HeadlightMode.high;
                final badgeColor = isHigh
                    ? const Color(0xFF2563EB)
                    : const Color(0xFF10B981);
                return Container(
                  key: const ValueKey('showroom-lights-indicator'),
                  padding: EdgeInsets.symmetric(
                    horizontal: Design.px(8),
                    vertical: Design.px(4),
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(Design.px(12)),
                    border: Border.all(
                      color: badgeColor.withValues(alpha: 0.60),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isHigh
                            ? Icons.wb_sunny_rounded
                            : Icons.highlight_rounded,
                        size: Design.px(14),
                        color: badgeColor,
                      ),
                      SizedBox(width: Design.px(4)),
                      Text(
                        isHigh ? '远光' : '近光',
                        style: TextStyle(
                          fontSize: Design.px(12),
                          fontWeight: FontWeight.w600,
                          color: badgeColor,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ),

        SizedBox(height: Design.px(22)),

        // 2. 大号极简时间 + 星期 + 日期
        Text(
          '$hh:$mm',
          style: TextStyle(
            fontSize: Design.px(74),
            height: 1.0,
            fontWeight: FontWeight.w200,
            letterSpacing: -1.5,
            color: fg,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        SizedBox(height: Design.px(8)),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              enDay,
              style: TextStyle(
                fontSize: Design.px(46),
                height: 1.04,
                fontWeight: FontWeight.w300,
                letterSpacing: 1.2,
                color: fg.withValues(alpha: 0.90),
              ),
            ),
            SizedBox(width: Design.px(8)),
            Padding(
              padding: EdgeInsets.only(top: Design.px(5)),
              child: Text(
                zhDay,
                style: TextStyle(
                  fontSize: Design.px(18),
                  fontWeight: FontWeight.w400,
                  color: fgMuted,
                ),
              ),
            ),
          ],
        ),
        Text(
          dateText,
          style: TextStyle(
            fontSize: Design.px(46),
            height: 1.08,
            fontWeight: FontWeight.w300,
            color: fg.withValues(alpha: 0.85),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),

        SizedBox(height: Design.px(18)),

        // 3. 克制的车型标识
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: Design.px(18),
              height: Design.px(2),
              color: s.accent.withValues(alpha: 0.75),
            ),
            SizedBox(width: Design.px(10)),
            Text(
              modelBadge,
              style: TextStyle(
                fontSize: Design.px(15),
                fontWeight: FontWeight.w600,
                letterSpacing: 2.8,
                color: fgMuted,
              ),
            ),
          ],
        ),

        // 4. 车门未关提示
        if (openDoorLabels.isNotEmpty) ...[
          SizedBox(height: Design.px(14)),
          Container(
            key: const ValueKey('showroom-door-alert'),
            padding: EdgeInsets.symmetric(
              horizontal: Design.px(12),
              vertical: Design.px(5),
            ),
            decoration: BoxDecoration(
              color: const Color(0x26EA580C),
              borderRadius: BorderRadius.circular(Design.px(14)),
              border: Border.all(color: const Color(0xAAF97316)),
            ),
            child: Text(
              '未关：${openDoorLabels.join(' · ')}',
              style: TextStyle(
                fontSize: Design.px(14),
                color: s.dark
                    ? const Color(0xFFFED7AA)
                    : const Color(0xFFC2410C),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 无界北欧极简影棚柔光：边缘完全透明融入 UNI 桌面底色，仅在车体周围营造极克制的景深。
class _ShowroomBackdropPainter extends CustomPainter {
  final bool dark;
  final Color accent;
  const _ShowroomBackdropPainter({required this.dark, required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // 1. 车体背后偏右中心的一层极柔和冷白/主题微光，托出车身轮廓
    final haloPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.20, 0.04),
        radius: 0.62,
        colors: dark
            ? [
                accent.withValues(alpha: 0.10),
                const Color(0x14FFFFFF),
                const Color(0x00000000),
              ]
            : [
                const Color(0x99FFFFFF),
                accent.withValues(alpha: 0.05),
                const Color(0x00FFFFFF),
              ],
        stops: const [0.0, 0.48, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, haloPaint);

    // 2. 下半部极淡的水平地平线承托渐变（上下边缘渐隐至透明，零割裂感）
    final floorPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.50, 0.68, 0.90, 1.0],
        colors: dark
            ? const [
                Color(0x00000000),
                Color(0x26080E16),
                Color(0x14080E16),
                Color(0x00000000),
              ]
            : const [
                Color(0x00B8CDD2),
                Color(0x28B8CDD2),
                Color(0x16B8CDD2),
                Color(0x00B8CDD2),
              ],
      ).createShader(rect);
    canvas.drawRect(rect, floorPaint);
  }

  @override
  bool shouldRepaint(covariant _ShowroomBackdropPainter oldDelegate) =>
      oldDelegate.dark != dark || oldDelegate.accent != accent;
}

/// 长按蓄力开/关后备箱按钮（按住 700ms 满圈触发，防误触）。
class _HoldTrunkButton extends StatefulWidget {
  final bool trunkOpen;
  final VoidCallback onTriggered;
  const _HoldTrunkButton({
    super.key,
    required this.trunkOpen,
    required this.onTriggered,
  });

  @override
  State<_HoldTrunkButton> createState() => _HoldTrunkButtonState();
}

class _HoldTrunkButtonState extends State<_HoldTrunkButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hold;
  bool _fired = false;

  @override
  void initState() {
    super.initState();
    _hold = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && !_fired) {
          _fired = true;
          unawaited(HapticFeedback.mediumImpact());
          widget.onTriggered();
          _hold.reverse(from: 1.0);
        }
      });
  }

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  void _startHold() {
    _fired = false;
    _hold.forward(from: 0.0);
  }

  void _cancelHold() {
    if (!_fired && _hold.value > 0) {
      _hold.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final active = widget.trunkOpen;
    return Semantics(
      button: true,
      label: active ? '长按关闭后备箱' : '长按打开后备箱',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 吸收长按手势，防止按住 700ms 蓄力时误触发外层桌面的长按编辑模式
        onLongPress: () {},
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => _startHold(),
          onPointerUp: (_) => _cancelHold(),
          onPointerCancel: (_) => _cancelHold(),
          child: GlassSurface(
          radius: Design.px(24),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: Design.px(14),
              vertical: Design.px(9),
            ),
            child: AnimatedBuilder(
              animation: _hold,
              builder: (context, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: Design.px(26),
                      height: Design.px(26),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CircularProgressIndicator(
                            value: _hold.value > 0 ? _hold.value : 1.0,
                            strokeWidth: 2.2,
                            color: _hold.value > 0
                                ? s.accent
                                : (active
                                    ? const Color(0xFFF97316)
                                    : s.edge),
                            backgroundColor: s.edge.withValues(alpha: 0.45),
                          ),
                          Icon(
                            active
                                ? Icons.keyboard_arrow_down_rounded
                                : Icons.directions_car_outlined,
                            size: Design.px(15),
                            color: active
                                ? const Color(0xFFF97316)
                                : s.text,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: Design.px(8)),
                    Text(
                      active ? '长按关尾门' : '长按开尾门',
                      style: TextStyle(
                        fontSize: Design.px(15),
                        color: s.text,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        ),
      ),
    );
  }
}
