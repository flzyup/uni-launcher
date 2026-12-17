import 'dart:convert';
import 'package:flutter/services.dart';
import '../l10n/uni_l10n.dart';

class PickedWallpaper {
  final String path;
  final double luminance;
  final String name;
  final Duration duration;
  const PickedWallpaper(this.path, this.luminance,
      {this.name = '', this.duration = Duration.zero});

  static PickedWallpaper? fromMap(Map<dynamic, dynamic>? raw) {
    final path = raw?['path'];
    final luminance = raw?['luminance'];
    if (path is! String || path.isEmpty || luminance is! num) return null;
    return PickedWallpaper(path, luminance.toDouble().clamp(0, 1),
        name: raw?['name'] as String? ?? '',
        duration: Duration(milliseconds: raw?['durationMs'] as int? ?? 0));
  }
}

abstract class NativeGateway {
  Future<Map<String, dynamic>> bootstrap();

  /// 首帧快速通道：只要外观与布局（偏好级，不构造任何适配器快照）。
  ///
  /// 拿不到就返回 null，调用方按原来的单段引导继续；这条通道的存在只是让
  /// 「第一帧」不必等整份 bootstrap。
  Future<Map<String, dynamic>?> prelude() async => null;
  Stream<Map<String, dynamic>> get events;
  Future<void> action(String action,
      {String? value, String? zone, bool? enabled});
  Future<void> save(String value);
  void onHome(void Function() callback);

  /// 车机 HOME：不管当前在设置页、应用抽屉页还是编辑态，都落回第一屏。
  /// 和 [onHome] 分开是因为语义不同：[onHome] 是「桌面窗口被复用」（保留页码），
  /// 这条是「用户明确按了 HOME」（回第一屏）。
  void onHomeFirst(void Function() callback);
  Future<PickedWallpaper?> pickWallpaper() async => null;
  Future<List<PickedWallpaper>> listWallpapers() async => const [];
  Future<void> setDesktopPage(int page) async {}
  Future<bool> resumeOnlineMediaSource() async => false;
}

class AndroidGateway implements NativeGateway {
  static const methods = MethodChannel('xyz.i4o.uni.launcher/platform');
  static const eventChannel = EventChannel('xyz.i4o.uni.launcher/events');
  void Function()? _home, _homeFirst, _rebound, _openRecents;
  void Function(String panel)? _openPanel;
  /// 原生请求打开设置页；带 [tab] 时直接落到那一栏（例如 UNI 菜单的「垃圾清理」）。
  void Function(String? tab)? _settings;
  void onOpenSettings(void Function(String? tab) callback) {
    _settings = callback;
  }

  /// 双击 HOME 键或按键增强在未启用全局底栏时，请主窗口呼出最近任务。
  void onOpenRecents(void Function() callback) {
    _openRecents = callback;
  }

  /// 桌面前台时由主窗口直接承载底栏面板，避免额外启动第 3 个全局面板引擎。
  void onOpenPanel(void Function(String panel) callback) {
    _openPanel = callback;
  }

  /// 底栏引擎点音乐块：那个 isolate 里没有桌面，原生转一条
  /// `focus-music-card` 请主窗口把音乐卡铺满。
  void Function()? _focusMusicCard;
  void onFocusMusicCard(void Function() callback) {
    _focusMusicCard = callback;
  }

  /// 引擎被新窗口接管（Activity 重建）时回调：本进程的 Dart 树还活着，但
  /// 平台视图归旧窗口所有、已经被关掉，必须整体重建。
  void onHostRebound(void Function() callback) {
    _rebound = callback;
  }

  @override
  Future<Map<String, dynamic>> bootstrap() async => Map<String, dynamic>.from(
      jsonDecode(await methods.invokeMethod<String>('snapshot') ?? '{}'));
  @override
  Future<Map<String, dynamic>?> prelude() async {
    try {
      final raw = await methods.invokeMethod<Object?>('prelude');
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // 快通道是「更好」而不是「必须」：任何异常都退回单段引导。
      return null;
    }
  }
  @override
  Stream<Map<String, dynamic>> get events => eventChannel
      .receiveBroadcastStream()
      .map((value) => Map<String, dynamic>.from(jsonDecode(value as String)));
  @override
  Future<void> action(String action,
      {String? value, String? zone, bool? enabled}) async {
    await methods.invokeMethod(
        'action',
        jsonEncode({
          'action': action,
          if (value != null) 'value': value,
          if (zone != null) 'zone': zone,
          if (enabled != null) 'enabled': enabled
        }));
  }

  @override
  Future<void> save(String value) async {
    if (await methods.invokeMethod<bool>('saveDesign', value) != true)
      throw StateError(l10n('保存未完成'));
  }

  @override
  Future<PickedWallpaper?> pickWallpaper() async {
    final raw = await methods.invokeMapMethod<String, dynamic>('pickWallpaper');
    if (raw?['openTransfer'] == true) {
      throw PlatformException(code: 'open-wallpaper-transfer');
    }
    return PickedWallpaper.fromMap(raw);
  }

  @override
  Future<List<PickedWallpaper>> listWallpapers() async {
    final entries = await methods.invokeListMethod<Map>('listWallpapers');
    return (entries ?? const <Map>[])
        .map(PickedWallpaper.fromMap)
        .whereType<PickedWallpaper>()
        .toList();
  }

  @override
  Future<void> setDesktopPage(int page) =>
      methods.invokeMethod<void>('desktopPage', page);

  @override
  Future<bool> resumeOnlineMediaSource() async {
    try {
      return await methods.invokeMethod<bool>('resumeOnlineSource') == true;
    } catch (_) {
      // 引擎里没有这条通道（例如底栏引擎）时按「没续上」处理。
      return false;
    }
  }

  @override
  void onHome(void Function() callback) {
    _home = callback;
    methods.setMethodCallHandler((call) async {
      if (call.method == 'home') _home?.call();
      if (call.method == 'home-first') _homeFirst?.call();
      if (call.method == 'open-settings') {
        final args = call.arguments;
        _settings?.call(args is Map ? args['tab'] as String? : null);
      }
      if (call.method == 'rehost') _rebound?.call();
      if (call.method == 'focus-music-card') _focusMusicCard?.call();
      if (call.method == 'open-recents') _openRecents?.call();
      if (call.method == 'open-panel' && call.arguments is String) {
        _openPanel?.call(call.arguments as String);
      }
    });
  }

  @override
  void onHomeFirst(void Function() callback) {
    _homeFirst = callback;
  }
}
