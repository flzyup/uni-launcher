import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../controller/launcher_controller.dart';
import '../model/minus_one_layout.dart';
import '../model/vehicle_card_data.dart';
import '../platform/native_gateway.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'embedded_navigation.dart';
import 'glass_surface.dart';
import 'native_slice_builder.dart';
import 'vehicle_visuals.dart';
import 'showroom_vehicle_info.dart';
import '../l10n/uni_l10n.dart';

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
        if (lf) l10n('左前门'),
        if (rf) l10n('右前门'),
        if (lb) l10n('左后门'),
        if (rb) l10n('右后门'),
        if (trunk) l10n('尾门'),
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

/// 负一屏「3D车模」：领克 3D 驻车展厅。
///
/// 居中渲染原生 OpenGL ES 外部纹理，支持单指拖动旋转（松手惯性回归自动转台）
/// 与双指缩放；离开本页或进入设置时自动暂停原生渲染线程。
class CarShowroomPage extends StatefulWidget {
  final LauncherController controller;

  /// 车模纹理铺满整页时，把配置浮层抬到紧凑卡片之上。纹理本身仍画到卡片后面。
  final double chromeBottomInset;

  /// 负一屏四指抓放收起组件时隐藏车模。左上角时间、星期和日期不随车模隐藏。
  final bool modelHidden;
  const CarShowroomPage({
    super.key,
    required this.controller,
    this.chromeBottomInset = 0,
    this.modelHidden = false,
  });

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
  bool _configOpen = false; // 长按 3D 车模原地呼出的「爱车配置」浮层
  Timer? _overviewTimer;
  Timer? _overviewResetTimer;
  bool _overviewTiresReady = false;
  bool _overviewSent = false;

  bool get _carSelected =>
      widget.controller.minusOne.centerMode == MinusOneCenterMode.showroom;

  bool get _onShowroomPage =>
      widget.controller.page == -1 &&
      _carSelected &&
      !widget.controller.settings;

  bool get _showroomInfoActive =>
      widget.controller.showroomInfoMode.value && _onShowroomPage;

  bool get _overlayInfoActive =>
      widget.controller.showroomInfoMode.value && !_onShowroomPage;

  void _syncTextureId(int? id) {
    _textureId = id;
    if (widget.controller.showroomTextureId.value != id) {
      widget.controller.showroomTextureId.value = id;
    }
  }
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
    _overviewTimer?.cancel();
    _overviewResetTimer?.cancel();
    _createRetryTimer?.cancel();
    if (_textureId != null) {
      _log('dispose textureId=$_textureId');
      if (widget.controller.showroomTextureId.value == _textureId) {
        widget.controller.showroomTextureId.value = null;
      }
      _invokeSafe('dispose');
    }
    if (widget.controller.showroomTextureSize.value != null) {
      widget.controller.showroomTextureSize.value = null;
    }
    super.dispose();
  }

  void _onInfoModeChanged() {
    _overviewTimer?.cancel();
    _overviewResetTimer?.cancel();
    _overviewTiresReady = false;
    final open = widget.controller.showroomInfoMode.value;
    final onShowroom = _onShowroomPage;
    if (open && onShowroom) {
      _overviewTimer = Timer(const Duration(milliseconds: 700), () {
        if (mounted && _showroomInfoActive) {
          setState(() => _overviewTiresReady = true);
        }
      });
      if (_textureId != null) {
        _overviewSent = true;
        _invokeSafe('overview', {'enabled': true, 'immediate': false});
      }
    } else if (open && !onShowroom) {
      if (_textureId != null) {
        _overviewSent = true;
        _invokeSafe('overview', {'enabled': true, 'immediate': true});
        _pushVisible(true, force: true);
      }
    } else if (_textureId != null && _overviewSent) {
      _overviewSent = false;
      if (onShowroom) {
        _invokeSafe('overview', {'enabled': false, 'immediate': false});
      } else {
        _overviewResetTimer = Timer(const Duration(milliseconds: 260), () {
          if (!mounted || widget.controller.showroomInfoMode.value) return;
          if (_textureId != null) {
            _invokeSafe('overview', {'enabled': false, 'immediate': true});
            _pushVisible(false, force: true);
          }
        });
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _onShowroomEvent(MethodCall call) async {
    if (!mounted || call.method != 'rendererFailed') return;
    final args = call.arguments;
    if (args is! Map || args['textureId'] != _textureId || _textureId == null) return;
    _log('renderer failed: ${args['reason']}', warn: true);
    setState(() {
      _syncTextureId(null);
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
    final buffer = Size(w.toDouble(), h.toDouble());
    if (widget.controller.showroomTextureSize.value != buffer) {
      widget.controller.showroomTextureSize.value = buffer;
    }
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
        _syncTextureId(id);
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
      final open = widget.controller.showroomInfoMode.value;
      _overviewSent = open;
      if (open) {
        _invokeSafe('overview', {'enabled': true, 'immediate': !_onShowroomPage});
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

  _ShowroomDoors _currentDoors(Map<String, dynamic> native) {
    return _ShowroomDoors.fromSnapshot(VehicleDoorSnapshot.fromNative(native));
  }

  /// 读取大灯远/近光状态：实车模式预留 `vehicle.fields.highBeam` / `lowBeam` / `headlights`，
  /// 当前原生层尚未接入实车大灯采集时默认为 off。
  _HeadlightMode _currentLights(Map<String, dynamic> native) {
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
      if (_supported && !_unavailable) _syncTextureId(null);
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

  Future<void> _handleLongPress(Offset localPosition, Size stageSize) async {
    if (!mounted || widget.controller.editing || _showroomInfoActive) return;
    final hasSize = stageSize.width > 0 && stageSize.height > 0;
    final nx = hasSize ? (localPosition.dx / stageSize.width).clamp(0.0, 1.0) : 0.5;
    final ny = hasSize ? (localPosition.dy / stageSize.height).clamp(0.0, 1.0) : 0.5;
    bool hit = false;
    if (_textureId != null && hasSize) {
      try {
        hit = await _channel
                .invokeMethod<bool>('hitTest', {'x': nx, 'y': ny})
                .timeout(const Duration(milliseconds: 500),
                    onTimeout: () => false) ??
            false;
      } on MissingPluginException {
        hit = false;
      } on PlatformException {
        hit = false;
      }
    } else if (!_supported) {
      // Non-Android / FakeGateway widget-test fallback without GL renderer.
      hit = nx >= 0.22 && nx <= 0.88 && ny >= 0.25 && ny <= 0.78;
    }
    if (!mounted || widget.controller.editing || _showroomInfoActive) return;
    if (hit) {
      _log('gesture longPress open showroom config');
      setState(() => _configOpen = true);
    } else {
      _log('gesture longPress open desktop edit');
      if (_configOpen) setState(() => _configOpen = false);
      widget.controller.beginEdit();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final allowed = EmbeddedContentPolicy.allowed(context);
    // 抓放只收起车模、车况浮层和爱车配置。时间、星期、日期留在左上角。
    final concealModel = widget.modelHidden && _onShowroomPage;
    final visible = allowed &&
        !concealModel &&
        ((EmbeddedContentPolicy.visibleOf(context) && _carSelected) ||
            _overlayInfoActive);
    final dark = s.dark;
    final accent = s.accent.toARGB32();
    final infoMode = _showroomInfoActive && !concealModel;
    final modelFade = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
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
        // 1. 3D 车模舞台（相机已做左文右车偏置，铺满无边框限制）
        // 接地只保留 GL 里随车身转动的轻量接触阴影，不再铺一层与壁纸脱节的地坪渐变。
        // 抓放隐藏时停掉 GL，并忽略手势，避免看不见的车还在转。
        IgnorePointer(
          ignoring: concealModel,
          child: AnimatedOpacity(
            key: const ValueKey('showroom-model-visibility'),
            duration: modelFade,
            curve: Curves.easeOutCubic,
            opacity: concealModel ? 0 : 1,
            child: Padding(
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
                onLongPressStart: widget.controller.editing
                    ? null
                    : (details) => unawaited(
                        _handleLongPress(details.localPosition, box.biggest)),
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

        // 2. 左侧车况状态条 + 大号时钟日期（与右侧车模形成左文右车平衡）
        Positioned(
          left: Design.px(44),
          top: Design.px(36),
          child: AnimatedSlide(
            offset: infoMode ? const Offset(-2, 0) : Offset.zero,
            duration: const Duration(milliseconds: 550),
            curve: Curves.easeInOutCubic,
            child: KeyedSubtree(
            key: const ValueKey('showroom-badge'),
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

        // 3. 长按 3D 车模原地呼出的「爱车配置」半透明浮层（车型 + 动力 + 车漆）
        if (_configOpen && !widget.controller.editing && !concealModel)
          Positioned(
            right: Design.px(28),
            bottom: Design.px(168) + widget.chromeBottomInset,
            child: GlassSurface(
              key: const ValueKey('showroom-config-sheet'),
              sheet: true,
              radius: s.radius,
              padding: EdgeInsets.fromLTRB(
                Design.px(18),
                Design.px(12),
                Design.px(14),
                Design.px(14),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l10n('爱车配置'),
                        style: TextStyle(
                          fontSize: Design.px(18),
                          fontWeight: FontWeight.w600,
                          color: s.text,
                        ),
                      ),
                      SizedBox(width: Design.px(28)),
                      GestureDetector(
                        key: const ValueKey('showroom-config-close'),
                        onTap: () => setState(() => _configOpen = false),
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: EdgeInsets.all(Design.px(8)),
                          child: Icon(
                            Icons.close_rounded,
                            size: Design.px(26),
                            color: s.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: Design.px(14)),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (int i = 0; i < _modelOptions.length; i++) ...[
                        if (i > 0) SizedBox(width: Design.px(12)),
                        _ConfigChip(
                          key: ValueKey(
                              'showroom-model-${_modelOptions[i].id}'),
                          label: l10n('领克 ${_modelOptions[i].label}'),
                          selected: _selectedModel == _modelOptions[i].id,
                          onTap: () => _selectModel(_modelOptions[i].id),
                        ),
                      ],
                    ],
                  ),
                  SizedBox(height: Design.px(12)),
                  ValueListenableBuilder<String>(
                    valueListenable: widget.controller.showroomPowertrain,
                    builder: (context, mode, _) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final entry in [
                          ('auto', l10n('自动')),
                          ('ice', l10n('纯油')),
                          ('phev', 'PHEV'),
                        ]) ...[
                          if (entry.$1 != 'auto') SizedBox(width: Design.px(12)),
                          _ConfigChip(
                            key: ValueKey('showroom-powertrain-${entry.$1}'),
                            label: l10n(entry.$2),
                            selected: mode == entry.$1,
                            onTap: () => widget.controller.showroomPowertrain
                                .value = entry.$1,
                          ),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(height: Design.px(12)),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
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
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ConfigChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _ConfigChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: EdgeInsets.symmetric(
          horizontal: Design.px(20),
          vertical: Design.px(12),
        ),
        decoration: BoxDecoration(
          color: selected ? s.controlSelectedTint : s.controlSurface,
          borderRadius: BorderRadius.circular(s.controlRadius),
          border: Border.all(
            color: selected ? s.controlSelectedBorder : s.controlBorder,
          ),
        ),
        child: Text(l10n(label),
          style: TextStyle(
            fontSize: Design.px(18),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? s.accent : s.text,
          ),
        ),
      ),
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
    final size = Design.px(44);
    return Semantics(
      button: true,
      selected: selected,
      label: l10n('车漆 ${l10n(option.name)}'),
      child: GestureDetector(
        key: ValueKey('paint-${l10n(option.name)}'),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: size,
          height: size,
          padding: EdgeInsets.all(Design.px(3.5)),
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
            retryable ? l10n('车模加载失败，点击重试')
                : unavailable ? l10n('领克 01 3D 展厅') : l10n('正在加载领克 01 模型…'),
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
                    Text(l10n(label),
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
                  label: l10n('车辆信息'),
                  child: GestureDetector(
                    key: const ValueKey('showroom-energy-button'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onEnergyTap,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (isPhev) ...[
                  energyGauge(
                    key: const ValueKey('showroom-energy-ev'),
                    label: l10n(evLabel),
                    percent: batteryPct,
                    icon: Icons.bolt_rounded,
                    barColor: activeGreen,
                    barWidth: 64,
                  ),
                  SizedBox(width: Design.px(12)),
                  energyGauge(
                    key: const ValueKey('showroom-energy-fuel'),
                    label: l10n(fuelLabel),
                    percent: fuelPct,
                    icon: Icons.local_gas_station_rounded,
                    barColor: fuelBarColor,
                    barWidth: 64,
                  ),
                ] else
                  energyGauge(
                    key: const ValueKey('showroom-energy-fuel'),
                    label: l10n(fuelLabel),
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
                            l10n('模拟停稳'),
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

/// 3D 展厅左上角时钟：T2 左时右日分栏，竖向分割线跟随当前主题样式。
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

  static const _zhDays = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final idx = (now.weekday - 1).clamp(0, 6);
    final zhDay = _zhDays[idx];
    final yyyy = now.year.toString().padLeft(4, '0');
    final month = now.month.toString().padLeft(2, '0');
    final day = now.day.toString().padLeft(2, '0');
    final dateText = '$yyyy-$month-$day';
    final fg = s.text;

    final secondary = TextStyle(
      fontSize: Design.px(32),
      height: 1.15,
      letterSpacing: 0.3,
    );
    return Column(
      key: const ValueKey('showroom-clock'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              '$hh:$mm',
              style: TextStyle(
                fontSize: Design.px(92),
                height: 0.94,
                fontWeight: FontWeight.w600,
                letterSpacing: -1.4,
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            SizedBox(width: Design.px(18)),
            _ThemeVerticalDivider(style: s),
            SizedBox(width: Design.px(18)),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n(zhDay),
                  style: secondary.copyWith(
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
                SizedBox(height: Design.px(4)),
                Text(l10n(dateText),
                  style: secondary.copyWith(
                    fontWeight: FontWeight.w500,
                    color: fg.withValues(alpha: 0.78),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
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
              l10n('未关：${openDoorLabels.join(' · ')}'),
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

/// 匹配三套皮肤（暗夜 Nocturne / 液态蓝玻璃 / 经典）的竖向分割线。
class _ThemeVerticalDivider extends StatelessWidget {
  final SurfaceStyle style;
  const _ThemeVerticalDivider({required this.style});

  @override
  Widget build(BuildContext context) {
    final s = style;
    final height = Design.px(74);
    final width = Design.px(s.nocturne ? 3.0 : (s.liquidGlass ? 2.5 : 2.0));
    final Gradient gradient;
    final List<BoxShadow>? shadows;

    if (s.nocturne) {
      gradient = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          s.accent.withValues(alpha: s.dark ? 0.95 : 0.88),
          s.accent.withValues(alpha: 0.22),
        ],
      );
      shadows = s.dark
          ? [
              BoxShadow(
                color: s.accent.withValues(alpha: 0.30),
                blurRadius: Design.px(10),
              ),
            ]
          : null;
    } else if (s.liquidGlass) {
      gradient = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          s.edge.withValues(alpha: 0.20),
          s.accent.withValues(alpha: 0.82),
          s.edge.withValues(alpha: 0.20),
        ],
        stops: const [0.0, 0.5, 1.0],
      );
      shadows = null;
    } else {
      final lineColor = s.dark ? s.text : s.edge;
      gradient = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          lineColor.withValues(alpha: 0.08),
          lineColor.withValues(alpha: s.dark ? 0.36 : 0.72),
          lineColor.withValues(alpha: 0.08),
        ],
        stops: const [0.0, 0.5, 1.0],
      );
      shadows = null;
    }

    return Container(
      key: const ValueKey('showroom-clock-divider'),
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(width),
        gradient: gradient,
        boxShadow: shadows,
      ),
    );
  }
}



