import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../controller/launcher_controller.dart';
import '../model/vehicle_card_data.dart';
import '../model/vehicle_data.dart';
import '../platform/native_gateway.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'embedded_navigation.dart';
import 'glass_surface.dart';
import 'native_slice_builder.dart';
import 'vehicle_visuals.dart';
import 'showroom_vehicle_info.dart';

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

class _CarShowroomPageState extends State<CarShowroomPage>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('xyz.i4o.uni.launcher/showroom');
  static _CarShowroomPageState? _eventOwner;

  int? _textureId;
  bool _creating = false;
  bool _unavailable = false;
  int _createRetries = 0;
  Timer? _createRetryTimer;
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
  bool _configOpen = false; // 长按 3D 车模原地呼出的「爱车配置」浮层
  _ShowroomDoors _debugDoors = const _ShowroomDoors();
  _HeadlightMode _debugLights = _HeadlightMode.off;
  String? _trunkToast;
  Timer? _toastTimer;
  Timer? _overviewTimer;
  bool _overviewTiresReady = false;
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
    WidgetsBinding.instance.addObserver(this);
    widget.controller.showroomInfoMode.addListener(_onInfoModeChanged);
    if (_supported) {
      _eventOwner = this;
      _channel.setMethodCallHandler(_onShowroomEvent);
    }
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
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.showroomInfoMode.removeListener(_onInfoModeChanged);
    if (identical(_eventOwner, this)) {
      _eventOwner = null;
      _channel.setMethodCallHandler(null);
    }
    _clockTimer?.cancel();
    _toastTimer?.cancel();
    _overviewTimer?.cancel();
    _createRetryTimer?.cancel();
    if (_textureId != null) {
      _log('dispose textureId=$_textureId');
      _invokeSafe('dispose');
    }
    super.dispose();
  }

  void _onInfoModeChanged() {
    _overviewTimer?.cancel();
    _overviewTiresReady = false;
    if (widget.controller.showroomInfoMode.value) {
      _overviewTimer = Timer(const Duration(milliseconds: 700), () {
        if (mounted && widget.controller.showroomInfoMode.value) {
          setState(() => _overviewTiresReady = true);
        }
      });
    }
    if (_textureId != null) {
      _invokeSafe('overview', {'enabled': widget.controller.showroomInfoMode.value});
    }
    if (mounted) setState(() {});
  }

  Future<void> _onShowroomEvent(MethodCall call) async {
    if (!mounted || call.method != 'rendererFailed') return;
    final args = call.arguments;
    if (args is! Map || args['textureId'] != _textureId || _textureId == null) return;
    _log('renderer failed: ${args['reason']}', warn: true);
    setState(() {
      _textureId = null;
      _creating = true;
    });
    _retryCreate(_lastWidth, _lastHeight, _selectedModel);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _unavailable && _supported) {
      _resetCreateFailure();
    }
  }

  void _resetCreateFailure() {
    _createRetryTimer?.cancel();
    setState(() {
      _unavailable = false;
      _creating = false;
      _createRetries = 0;
    });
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
      ).timeout(const Duration(seconds: 15));
      if (!mounted) {
        _invokeSafe('dispose');
        return;
      }
      final id = (result?['textureId'] as num?)?.toInt();
      if (id == null) {
        _log('create returned null textureId: $result', warn: true);
        _retryCreate(width, height, model);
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
        _createRetries = 0;
        _unavailable = false;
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
      if (widget.controller.showroomInfoMode.value) {
        _invokeSafe('overview', {'enabled': true});
      }
    } catch (err) {
      _log('create exception: $err', warn: true);
      if (mounted) _retryCreate(width, height, model);
    }
  }

  void _retryCreate(int width, int height, String? model) {
    if (!mounted) return;
    if (_createRetries >= 5) {
      setState(() { _creating = false; _unavailable = true; });
      return;
    }
    final delay = Duration(seconds: 1 << _createRetries.clamp(0, 3));
    _createRetries++;
    _log('create retry $_createRetries in ${delay.inSeconds}s');
    _createRetryTimer?.cancel();
    _createRetryTimer = Timer(delay, () {
      if (mounted) unawaited(_create(width, height, model: model));
    });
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
    widget.controller.showroomDebugLights.value = next.code;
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
      if (_supported && !_unavailable) _textureId = null;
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
    final infoMode = widget.controller.showroomInfoMode.value;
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
              return IgnorePointer(
                ignoring: infoMode,
                child: GestureDetector(
                key: const ValueKey('car-showroom-stage'),
                behavior: HitTestBehavior.opaque,
                onTap: _configOpen
                    ? () => setState(() => _configOpen = false)
                    : (_unavailable && _supported ? _resetCreateFailure : null),
                onLongPress: () {
                  _log('gesture longPress open showroom config');
                  setState(() => _configOpen = true);
                },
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
                        retryable: _unavailable && _supported && allowed,
                        paintColor: _paintOptions[_selectedPaint].color,
                      ),
              ));
            },
          ),
        ),

        Positioned.fill(
          child: IgnorePointer(
            ignoring: !infoMode,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 500),
              child: infoMode ? ShowroomVehicleInfo(
                controller: widget.controller,
                showTires: _overviewTiresReady,
                onClose: () => widget.controller.showroomInfoMode.value = false,
              ) : const SizedBox.shrink(),
            ),
          ),
        ),

        // 2. 左侧车况状态条 + 大号时钟日期（与右侧车模形成左文右车平衡，长按开关车门模拟条）
        Positioned(
          left: Design.px(44),
          top: Design.px(36),
          child: AnimatedSlide(
            offset: infoMode ? const Offset(-2, 0) : Offset.zero,
            duration: const Duration(milliseconds: 550),
            curve: Curves.easeInOutCubic,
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
          )),
        ),

        // 3. 车模旁悬浮「长按开/关后备箱」蓄力按钮（功能 2）
        if (!infoMode) Positioned(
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

        // 3.5 左下角中下位置极简 2×2 四轮胎压区（离日期与底栏均保留舒适呼吸空间）
        Positioned(
          left: Design.px(44),
          bottom: Design.px(128),
          child: AnimatedSlide(
            offset: infoMode ? const Offset(-2, 0) : Offset.zero,
            duration: const Duration(milliseconds: 550),
            curve: Curves.easeInOutCubic,
            child: NativeSliceBuilder(
            valueListenable: widget.controller.native,
            select: (n) => [n['demo'], n['vehicle']],
            builder: (context, native) => _ShowroomTpmsGrid(native: native),
          )),
        ),

        // 4. 车门 & 尾门状态模拟按钮条（演示模式默认显示，实车模式默认隐藏、长按左上角可唤出）
        if (!infoMode) Positioned(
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
                        'D档起步',
                        widget.controller.demoDriving.value,
                        s,
                        () {
                          widget.controller.simulateDriveStart();
                          _showTrunkNotice('模拟：D 档起步，已自动切至第 1 页');
                        },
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
        if (!infoMode) Positioned(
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

        // 5. 长按 3D 车模原地呼出的「爱车配置」半透明浮层（车型 + 动力 + 车漆）
        if (_configOpen)
          Positioned(
            right: Design.px(32),
            bottom: Design.px(22),
            child: GlassSurface(
              key: const ValueKey('showroom-config-sheet'),
              radius: Design.px(24),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: Design.px(20),
                  vertical: Design.px(16),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '爱车配置',
                          style: TextStyle(
                            fontSize: Design.px(15),
                            fontWeight: FontWeight.w600,
                            color: s.text,
                          ),
                        ),
                        SizedBox(width: Design.px(16)),
                        for (int i = 0; i < _modelOptions.length; i++) ...[
                          if (i > 0) SizedBox(width: Design.px(6)),
                          GestureDetector(
                            key: ValueKey(
                                'showroom-model-${_modelOptions[i].id}'),
                            onTap: () => _selectModel(_modelOptions[i].id),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: EdgeInsets.symmetric(
                                horizontal: Design.px(12),
                                vertical: Design.px(5),
                              ),
                              decoration: BoxDecoration(
                                color: _selectedModel == _modelOptions[i].id
                                    ? s.accent.withValues(alpha: 0.28)
                                    : Colors.transparent,
                                borderRadius:
                                    BorderRadius.circular(Design.px(14)),
                                border: Border.all(
                                  color: _selectedModel == _modelOptions[i].id
                                      ? s.accent
                                      : s.edge,
                                ),
                              ),
                              child: Text(
                                '领克 ${_modelOptions[i].label}',
                                style: TextStyle(
                                  fontSize: Design.px(13),
                                  fontWeight:
                                      _selectedModel == _modelOptions[i].id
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
                        SizedBox(width: Design.px(14)),
                        GestureDetector(
                          key: const ValueKey('showroom-config-close'),
                          onTap: () => setState(() => _configOpen = false),
                          child: Icon(
                            Icons.close_rounded,
                            size: Design.px(18),
                            color: s.muted,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: Design.px(12)),
                    ValueListenableBuilder<String>(
                      valueListenable: widget.controller.showroomPowertrain,
                      builder: (context, mode, _) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '动力',
                            style: TextStyle(
                              fontSize: Design.px(13),
                              color: s.muted,
                            ),
                          ),
                          SizedBox(width: Design.px(12)),
                          for (final entry in const [
                            ('auto', '自动'),
                            ('ice', '纯油'),
                            ('phev', 'PHEV'),
                          ]) ...[
                            if (entry.$1 != 'auto')
                              SizedBox(width: Design.px(6)),
                            GestureDetector(
                              key: ValueKey('showroom-powertrain-${entry.$1}'),
                              onTap: () => widget
                                  .controller.showroomPowertrain.value = entry.$1,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                padding: EdgeInsets.symmetric(
                                  horizontal: Design.px(10),
                                  vertical: Design.px(4),
                                ),
                                decoration: BoxDecoration(
                                  color: mode == entry.$1
                                      ? s.accent.withValues(alpha: 0.28)
                                      : Colors.transparent,
                                  borderRadius:
                                      BorderRadius.circular(Design.px(12)),
                                  border: Border.all(
                                    color: mode == entry.$1 ? s.accent : s.edge,
                                  ),
                                ),
                                child: Text(
                                  entry.$2,
                                  style: TextStyle(
                                    fontSize: Design.px(13),
                                    fontWeight: mode == entry.$1
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: mode == entry.$1 ? s.text : s.muted,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          Container(
                            width: 1,
                            height: Design.px(18),
                            margin: EdgeInsets.symmetric(
                                horizontal: Design.px(12)),
                            color: s.edge,
                          ),
                          for (int i = 0; i < _paintOptions.length; i++) ...[
                            if (i > 0) SizedBox(width: Design.px(12)),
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
  final bool retryable;
  final Color paintColor;
  const _ShowroomPlaceholder({
    required this.unavailable,
    required this.retryable,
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
            retryable ? '车模加载失败，点击重试'
                : unavailable ? '领克 01 3D 展厅' : '正在加载领克 01 模型…',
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
/// 顶部栏常驻的极简车机仪表状态条（紧跟左上角时间之后，全桌面页可见）：
/// 纯油单块或插混油电双块续航信息。
class ShowroomClusterBar extends StatefulWidget {
  final LauncherController controller;
  final VoidCallback onEnergyTap;
  const ShowroomClusterBar(
      {super.key, required this.controller, required this.onEnergyTap});

  @override
  State<ShowroomClusterBar> createState() => _ShowroomClusterBarState();
}

class _ShowroomClusterBarState extends State<ShowroomClusterBar> {
  LauncherController get controller => widget.controller;
  VoidCallback get onEnergyTap => widget.onEnergyTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller.showroomPowertrain,
        controller.demoDriving,
      ]),
      builder: (context, _) => NativeSliceBuilder(
        valueListenable: controller.native,
        select: (n) => [n['demo'], n['vehicle']],
        builder: (context, native) {
          final s = SurfaceStyle.of(context);
          final demo = native['demo'] == true;
          final drivingDemo = demo && controller.demoDriving.value;
          final powertrainPref = controller.showroomPowertrain.value;

          final rangeReading = VehicleCardReading.fromNative(native, 'range');
          final electricRangeReading =
              VehicleCardReading.fromNative(native, 'electricRange');
          final fuelReading =
              VehicleCardReading.fromNative(native, 'fuelPercent');
          final batteryReading =
              VehicleCardReading.fromNative(native, 'batteryPercent');

          final bool autoPhev = batteryReading.available ||
              electricRangeReading.available ||
              (demo && !fuelReading.available);
          final bool isPhev = switch (powertrainPref) {
            'ice' => false,
            'phev' => true,
            _ => autoPhev,
          };

          final double? totalRangeKm = rangeReading.available
              ? rangeReading.value
              : (demo ? 418.0 : null);
          final double? evRangeKm = electricRangeReading.available
              ? electricRangeReading.value
              : (demo && isPhev ? 68.0 : null);
          final double? fuelRangeKm = (isPhev &&
                  totalRangeKm != null &&
                  evRangeKm != null &&
                  totalRangeKm >= evRangeKm)
              ? (totalRangeKm - evRangeKm)
              : totalRangeKm;

          final double? fuelPct =
              fuelReading.available ? fuelReading.value : (demo ? 62.0 : null);
          final double? batteryPct = batteryReading.available
              ? batteryReading.value
              : (demo && isPhev ? 76.0 : null);

          final fg = s.text;
          const activeGreen = Color(0xFF22C55E);
          const lowWarnAmber = Color(0xFFF97316);
          final fuelBarColor = s.dark
              ? const Color(0xFFCBD5E1)
              : const Color(0xFF0EA5E9);
          Widget energyGauge({
            required Key key,
            required String label,
            required double? percent,
            required IconData icon,
            required Color barColor,
            required double barWidth,
          }) {
            final low = percent != null && percent <= 15.0;
            final effectiveColor = low ? lowWarnAmber : barColor;
            return Row(
              key: key,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: Design.px(15),
                        height: 1.05,
                        fontWeight: FontWeight.w600,
                        color: fg,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    SizedBox(height: Design.px(4)),
                    SizedBox(
                      width: Design.px(barWidth),
                      height: Design.px(4),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(Design.px(2.5)),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: fg.withValues(alpha: 0.18)),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor:
                                  ((percent ?? 0) / 100.0).clamp(0.0, 1.0),
                              child: ColoredBox(color: effectiveColor),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(width: Design.px(6)),
                Icon(
                  icon,
                  size: Design.px(19),
                  color: effectiveColor,
                ),
              ],
            );
          }

          final evLabel = evRangeKm != null
              ? '${evRangeKm.round()} km'
              : (batteryPct != null ? '${batteryPct.round()}%' : '— km');
          final fuelLabel = fuelRangeKm != null
              ? '${fuelRangeKm.round()} km'
              : (fuelPct != null ? '${fuelPct.round()}%' : '— km');

          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              key: const ValueKey('desktop-name'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Semantics(
                  button: true,
                  label: '车辆信息',
                  child: GestureDetector(
                    key: const ValueKey('showroom-energy-button'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onEnergyTap,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (isPhev) ...[
                  energyGauge(
                    key: const ValueKey('showroom-energy-ev'),
                    label: evLabel,
                    percent: batteryPct,
                    icon: Icons.bolt_rounded,
                    barColor: activeGreen,
                    barWidth: 64,
                  ),
                  SizedBox(width: Design.px(12)),
                  energyGauge(
                    key: const ValueKey('showroom-energy-fuel'),
                    label: fuelLabel,
                    percent: fuelPct,
                    icon: Icons.local_gas_station_rounded,
                    barColor: fuelBarColor,
                    barWidth: 64,
                  ),
                ] else
                  energyGauge(
                    key: const ValueKey('showroom-energy-fuel'),
                    label: fuelLabel,
                    percent: fuelPct,
                    icon: Icons.local_gas_station_rounded,
                    barColor: activeGreen,
                    barWidth: 84,
                  ),
                    ]),
                  ),
                ),
                    if (drivingDemo) ...[
                      SizedBox(width: Design.px(12)),
                      GestureDetector(
                        key: const ValueKey('showroom-demo-stop'),
                        onTap: controller.simulateDriveStop,
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: Design.px(10),
                            vertical: Design.px(4),
                          ),
                          decoration: BoxDecoration(
                            color: s.accent.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(Design.px(12)),
                            border: Border.all(
                              color: s.accent.withValues(alpha: 0.75),
                            ),
                          ),
                          child: Text(
                            '模拟停稳',
                            style: TextStyle(
                              fontSize: Design.px(13),
                              fontWeight: FontWeight.w600,
                              color: fg,
                            ),
                          ),
                        ),
                      ),
                    ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 3D 展厅左上角极简三行细体大时钟与车门未关提醒。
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

  static const _zhDays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final idx = (now.weekday - 1).clamp(0, 6);
    final zhDay = _zhDays[idx];
    final dateText = '${now.month}/${now.day}';
    final fg = s.text;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 三行大时钟：时间粗大突出，星期与日期保持原字号比例
        Text(
          '$hh:$mm',
          style: TextStyle(
            fontSize: Design.px(104),
            height: 1.0,
            fontWeight: FontWeight.w600,
            letterSpacing: -2.0,
            color: fg,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        SizedBox(height: Design.px(6)),
        Text(
          zhDay,
          style: TextStyle(
            fontSize: Design.px(56),
            height: 1.12,
            fontWeight: FontWeight.w200,
            letterSpacing: 1.0,
            color: fg.withValues(alpha: 0.94),
          ),
        ),
        SizedBox(height: Design.px(4)),
        Text(
          dateText,
          style: TextStyle(
            fontSize: Design.px(66),
            height: 1.06,
            fontWeight: FontWeight.w200,
            letterSpacing: -0.5,
            color: fg.withValues(alpha: 0.92),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),

        // 车门未关提示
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

/// 左下角极简 2×2 四轮胎压显示（无笨重底框，`< 1.85 bar` 低胎压自动橙红告警）。
class _ShowroomTpmsGrid extends StatelessWidget {
  final Map<String, dynamic> native;
  const _ShowroomTpmsGrid({required this.native});

  static const _lowBar = 1.85;
  static const _highBar = 3.10;

  double? _readBar(String key, double demoValue) {
    final f = VehicleField.fromNative(native, key);
    if (f.valid && f.value is num) return (f.value as num).toDouble();
    return native['demo'] == true ? demoValue : null;
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final fl = _readBar('pressureFrontLeft', 2.42);
    final fr = _readBar('pressureFrontRight', 2.43);
    final rl = _readBar('pressureRearLeft', 2.45);
    final rr = _readBar('pressureRearRight', 2.44);

    bool isWarn(double? v) => v != null && (v < _lowBar || v > _highBar);
    final anyWarn = isWarn(fl) || isWarn(fr) || isWarn(rl) || isWarn(rr);
    const warnColor = Color(0xFFF97316);
    final okBar = s.accent.withValues(alpha: s.dark ? 0.65 : 0.75);

    Widget cell(String keyName, String label, double? val) {
      final warn = isWarn(val);
      return SizedBox(
        key: ValueKey('showroom-tpms-$keyName'),
        width: Design.px(106),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: Design.px(2.5),
              height: Design.px(32),
              decoration: BoxDecoration(
                color: warn
                    ? warnColor
                    : (val != null ? okBar : s.text.withValues(alpha: 0.18)),
                borderRadius: BorderRadius.circular(Design.px(2)),
              ),
            ),
            SizedBox(width: Design.px(10)),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: Design.px(12),
                    height: 1.1,
                    color: warn ? warnColor : s.muted.withValues(alpha: 0.85),
                    fontWeight: warn ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
                SizedBox(height: Design.px(2)),
                Text(
                  val != null ? val.toStringAsFixed(2) : '—',
                  style: TextStyle(
                    fontSize: Design.px(23),
                    height: 1.1,
                    fontWeight: warn ? FontWeight.w500 : FontWeight.w300,
                    color: warn ? warnColor : s.text.withValues(alpha: 0.92),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Column(
      key: const ValueKey('showroom-tpms-grid'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              anyWarn ? '胎压异常' : '胎压',
              style: TextStyle(
                fontSize: Design.px(13),
                fontWeight: FontWeight.w500,
                letterSpacing: 1.2,
                color: anyWarn ? warnColor : s.muted.withValues(alpha: 0.80),
              ),
            ),
            SizedBox(width: Design.px(6)),
            Text(
              'bar',
              style: TextStyle(
                fontSize: Design.px(12),
                color: s.muted.withValues(alpha: 0.55),
              ),
            ),
          ],
        ),
        SizedBox(height: Design.px(10)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            cell('fl', '左前', fl),
            SizedBox(width: Design.px(16)),
            cell('fr', '右前', fr),
          ],
        ),
        SizedBox(height: Design.px(12)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            cell('rl', '左后', rl),
            SizedBox(width: Design.px(16)),
            cell('rr', '右后', rr),
          ],
        ),
      ],
    );
  }
}

/// 实感影棚地坪与柔焦地平线：四周与底边均自然羽化融入壁纸，杜绝任何矩形黑边切线。
class _ShowroomBackdropPainter extends CustomPainter {
  final bool dark;
  final Color accent;
  const _ShowroomBackdropPainter({required this.dark, required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final horizonY = size.height * 0.64;

    // 1. 柔焦展厅地坪（底部 0.90→1.0 自然羽化淡出，零硬切矩形边缘）
    final floorPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.46, 0.62, 0.78, 0.94, 1.0],
        colors: dark
            ? const [
                Color(0x00070C14),
                Color(0x88070C14),
                Color(0xB8060B12),
                Color(0x66050910),
                Color(0x00050910),
              ]
            : const [
                Color(0x00DCE4EA),
                Color(0x88DCE4EA),
                Color(0xB8D4DEE6),
                Color(0x66CAD6E0),
                Color(0x00CAD6E0),
              ],
      ).createShader(rect);
    canvas.drawRect(rect, floorPaint);

    // 2. 地平线柔光过渡带，连接远景天空与展台地坪
    final horizonBand = Rect.fromLTWH(
      0,
      horizonY - size.height * 0.08,
      size.width,
      size.height * 0.16,
    );
    final horizonPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.50, 1.0],
        colors: dark
            ? [
                const Color(0x00000000),
                accent.withValues(alpha: 0.11),
                const Color(0x00000000),
              ]
            : [
                const Color(0x00FFFFFF),
                const Color(0x50FFFFFF),
                const Color(0x00FFFFFF),
              ],
      ).createShader(horizonBand);
    canvas.drawRect(horizonBand, horizonPaint);

    // 3. 车底展台椭圆聚光池（四周羽化，托出车身与地面倒影）
    final poolRect = Rect.fromCenter(
      center: Offset(size.width * 0.56, size.height * 0.77),
      width: size.width * 0.68,
      height: size.height * 0.30,
    );
    final poolPaint = Paint()
      ..shader = RadialGradient(
        colors: dark
            ? [
                accent.withValues(alpha: 0.16),
                const Color(0x16FFFFFF),
                const Color(0x00000000),
              ]
            : [
                const Color(0x88FFFFFF),
                accent.withValues(alpha: 0.08),
                const Color(0x00FFFFFF),
              ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(poolRect);
    canvas.drawOval(poolRect, poolPaint);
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
