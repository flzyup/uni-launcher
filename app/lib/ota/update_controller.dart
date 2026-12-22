import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform/uni_log.dart';
import '../l10n/uni_l10n.dart';

/// Production API and download endpoints; builds may override these explicitly.
const otaBase =
    String.fromEnvironment('UNI_OTA_URL', defaultValue: 'https://ota.i4o.xyz');
const otaHosts = String.fromEnvironment('UNI_OTA_DOWNLOAD_HOSTS',
    defaultValue:
        'share-ota.circleai.tech,share-1383848229.cos.ap-shanghai.myqcloud.com');
const otaHttpHosts = String.fromEnvironment('UNI_OTA_HTTP_DOWNLOAD_HOSTS',
    defaultValue: 'share-ota.circleai.tech');
const otaPlatform =
    String.fromEnvironment('UNI_OTA_PLATFORM', defaultValue: 'unknown');
const _bridge = MethodChannel('xyz.i4o.uni.launcher/platform');
const _otaEvents = MethodChannel('xyz.i4o.uni.launcher/ota-events');
const _maxUpdateBytes = 512 * 1024 * 1024;
const _partialMaxAge = Duration(days: 7);
const _completedMaxAge = Duration(days: 30);
const defaultContributors = [
  '卢AI玩',
  'Felix',
  '十一',
  'ChainStrong',
  '冰点',
  '是鱿鱼不是犹豫',
  '肥肥'
];

@visibleForTesting
bool isTrustedDownload(Uri uri, Set<String> hosts, Set<String> httpHosts) =>
    uri.userInfo.isEmpty &&
    hosts.contains(uri.host.toLowerCase()) &&
    (uri.scheme == 'https' ||
        (uri.scheme == 'http' && httpHosts.contains(uri.host.toLowerCase())));

class UpdateController extends ChangeNotifier with WidgetsBindingObserver {
  static const channelStable = 'stable';
  static const channelDev = 'dev';
  static const channels = [channelStable, channelDev];

  @visibleForTesting
  final bool allowHttpForTesting;
  @visibleForTesting
  final Set<String>? hostsForTesting;
  UpdateController({this.allowHttpForTesting = false, this.hostsForTesting});
  Map<String, dynamic> info = {};
  Map<String, dynamic>? release;
  List<String> contributors = List.of(defaultContributors);
  String state = 'idle', error = '', channel = channelStable;
  double progress = 0;
  bool enabled = false,
      cancelled = false,
      foreground = true,
      dialogOpen = false;
  int intervalMinutes = 30;
  bool _ready = false, _bootRequested = false, _startupChecked = false;
  bool _silentResult = false;
  DateTime? lastChecked, dismissedAt, lastAttempt, lastContributorsRefresh;
  bool _disposed = false;
  int? dismissedVersion;
  Timer? timer, startupTimer;
  VoidCallback? onAvailable;
  HttpClient? _downloadClient;
  bool _checking = false;
  Uri get _base {
    final uri = Uri.parse(otaBase);
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) throw StateError(l10n('更新服务尚未配置'));
    return uri;
  }

  Uri _url(String path, [Map<String, String>? q]) =>
      _base.resolve(path).replace(queryParameters: q);
  Future<void> initialize() async {
    WidgetsBinding.instance.addObserver(this);
    _otaEvents.setMethodCallHandler((call) async {
      if (call.method == 'boot-check') {
        _bootRequested = true;
        if (_ready) _startupCheck();
      }
    });
    try {
      info = Map<String, dynamic>.from(
          await _bridge.invokeMapMethod<String, dynamic>('otaInfo') ?? {});
      if (_disposed) return;
      await _pruneStalePartial();
      enabled = info['enabled'] == true;
      final savedInterval = (info['intervalMinutes'] as num?)?.toInt();
      intervalMinutes = const [30, 120, 720, 1440].contains(savedInterval)
          ? savedInterval!
          : 30;
      final savedChannel = info['channel']?.toString();
      channel = channels.contains(savedChannel) ? savedChannel! : channelStable;
      final dismissedMs = (info['dismissedAt'] as num?)?.toInt() ?? 0;
      dismissedVersion = (info['dismissedVersion'] as num?)?.toInt();
      if (dismissedMs > 0)
        dismissedAt = DateTime.fromMillisecondsSinceEpoch(dismissedMs);
      final cache = File('${info['directory']}/contributors.json');
      try {
        if (await cache.exists()) {
          _acceptContributors(jsonDecode(await cache.readAsString()));
          lastContributorsRefresh = await cache.lastModified();
        }
      } catch (_) {/* Keep bundled contributors on corrupt cache. */}
      if (_disposed) return;
      notifyListeners();
      _ready = true;
      _schedulePeriodic();
      if (_bootRequested) {
        _startupCheck();
      } else {
        startupTimer = Timer(const Duration(seconds: 30), _startupCheck);
      }
    } catch (_) {
      error = l10n('无法读取应用版本');
      notifyListeners();
    }
  }

  void _startupCheck() {
    if (_disposed || !_ready || _startupChecked) return;
    _startupChecked = true;
    startupTimer?.cancel();
    check(silent: true);
  }

  void _schedulePeriodic() {
    timer?.cancel();
    timer = enabled
        ? Timer.periodic(Duration(minutes: intervalMinutes), (_) {
            check();
          })
        : null;
  }

  bool get _mayPrompt {
    final code = (release?['version_code'] as num?)?.toInt();
    return code != null &&
        (dismissedVersion != code ||
            dismissedAt == null ||
            DateTime.now().difference(dismissedAt!) >=
                const Duration(minutes: 5));
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // A platform view or permission sheet can temporarily take focus while
    // the launcher remains visible. Flutter reports this as inactive.
    foreground =
        s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
    if (foreground && state == 'permission') _resumeInstallIfAllowed();
    if (foreground &&
        state == 'found' &&
        !_silentResult &&
        !dialogOpen &&
        _mayPrompt) onAvailable?.call();
  }

  Future<void> _resumeInstallIfAllowed() async {
    try {
      final allowed = await _bridge.invokeMethod<bool>('otaCanInstall');
      if (!_disposed &&
          foreground &&
          state == 'permission' &&
          allowed == true) {
        await install();
      }
    } catch (_) {/* The permission page or installer may be unavailable. */}
  }

  Future<void> setEnabled(bool v) async {
    enabled = v;
    _schedulePeriodic();
    notifyListeners();
    await _bridge.invokeMethod<void>('otaEnabled', v);
  }

  Future<void> setInterval(int minutes) async {
    if (!const [30, 120, 720, 1440].contains(minutes)) return;
    intervalMinutes = minutes;
    _schedulePeriodic();
    notifyListeners();
    await _bridge.invokeMethod<void>('otaInterval', minutes);
  }

  Future<void> setChannel(String next) async {
    if (!channels.contains(next) ||
        next == channel ||
        state == 'downloading' ||
        state == 'verifying') return;
    channel = next;
    release = null;
    state = 'idle';
    error = '';
    dismissedVersion = null;
    dismissedAt = null;
    notifyListeners();
    try {
      await _bridge.invokeMethod<void>('otaChannel', next);
    } catch (_) {/* Keep in-memory channel selection in non-Android tests. */}
  }

  Future<Map<String, dynamic>> _get(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request =
          await client.getUrl(uri).timeout(const Duration(seconds: 12));
      request.followRedirects = false;
      final res = await request.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) throw HttpException(l10n('服务暂不可用'));
      final bytes = <int>[];
      await for (final part in res.timeout(const Duration(seconds: 15))) {
        bytes.addAll(part);
        if (bytes.length > 65536) throw FormatException(l10n('响应过大'));
      }
      final v = jsonDecode(utf8.decode(bytes));
      if (v is! Map) throw FormatException(l10n('响应格式错误'));
      return Map<String, dynamic>.from(v);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> check({bool manual = false, bool silent = false}) async {
    if (_disposed ||
        _checking ||
        state == 'downloading' ||
        state == 'verifying') return;
    _checking = true;
    _silentResult = silent;
    lastAttempt = DateTime.now();
    UniLog.enter(UniLogTags.ota, 'ota/check',
        fields: {'manual': manual, 'silent': silent, 'channel': channel});
    if (manual) {
      state = 'checking';
      notifyListeners();
    }
    try {
      final data = await _get(_url('/v1/updates/check', {
        'package': 'xyz.i4o.uni.launcher',
        'version_code': '${info['versionCode']}',
        'sdk': '${info['sdk']}',
        'abis': (info['abis'] as List).join(','),
        'channel': channel,
        'platform': otaPlatform,
      }));
      if (data['schema_version'] != 1 || data['update_available'] is! bool)
        throw FormatException(l10n('响应格式错误'));
      lastChecked = DateTime.now();
      if (data['update_available'] == true) {
        final r = Map<String, dynamic>.from(data['release'] as Map);
        final a = Map<String, dynamic>.from(r['artifact'] as Map);
        final code = (r['version_code'] as num).toInt(),
            size = (a['size_bytes'] as num).toInt();
        if (r['package_name'] != 'xyz.i4o.uni.launcher' ||
            code <= (info['versionCode'] as num).toInt() ||
            (a['abi'] != 'universal' &&
                !(info['abis'] as List).contains(a['abi'])) ||
            size <= 0 ||
            size > _maxUpdateBytes ||
            !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch('${a['sha256']}'))
          throw FormatException(l10n('更新信息无效'));
        release = r;
        state = 'found';
        // 期望版本与当前版本都要记下来：装不上的时候，先确认装的是不是同一个包。
        UniLog.done(UniLogTags.ota, 'ota/check',
            fields: {
              'currentVersion': info['versionCode'],
              'releaseVersion': code,
              'abi': a['abi'],
              'sizeBytes': size,
            });
        if (!_disposed &&
            !manual &&
            !silent &&
            foreground &&
            !dialogOpen &&
            _mayPrompt) onAvailable?.call();
      } else {
        release = null;
        state = data['reason'] == 'no_compatible_release'
            ? 'incompatible'
            : 'latest';
        UniLog.done(UniLogTags.ota, 'ota/check',
            fields: {
              'currentVersion': info['versionCode'],
              'reason': data['reason'],
            });
      }
      error = '';
    } catch (e) {
      debugPrint('UNI OTA check failed: ${e.runtimeType}');
      UniLog.fail(UniLogTags.ota, 'ota/check',
          fields: {'error': '${e.runtimeType}', 'base': otaBase});
      if (manual) {
        state = 'error';
        error = otaBase.isEmpty ? l10n('更新服务尚未配置') : l10n('检查失败，请检查网络或稍后重试');
      }
    } finally {
      _checking = false;
      notifyListeners();
    }
  }

  bool _acceptContributors(dynamic d) {
    if (d is! Map || d['schema_version'] != 1 || d['contributors'] is! List)
      return false;
    final l = d['contributors'] as List;
    if (l.isEmpty || l.length > 100) return false;
    final names = <String>[];
    for (final x in l) {
      if (x is! String ||
          x.trim() != x ||
          x.isEmpty ||
          x.runes.length > 40 ||
          x.contains(RegExp(r'[\r\n\x00]')) ||
          names.contains(x)) return false;
      names.add(x);
    }
    contributors = names;
    return true;
  }

  Future<void> refreshContributors() async {
    if (lastContributorsRefresh != null &&
        DateTime.now().difference(lastContributorsRefresh!) <
            const Duration(hours: 24)) return;
    try {
      final d = await _get(_url('/v1/contributors'));
      if (_acceptContributors(d)) {
        await File('${info['directory']}/contributors.json')
            .writeAsString(jsonEncode(d), flush: true);
        lastContributorsRefresh = DateTime.now();
        notifyListeners();
      }
    } catch (_) {}
  }

  void dismiss() {
    final n = release?['version_code'];
    dismissedVersion = n is num ? n.toInt() : null;
    dismissedAt = DateTime.now();
    if (dismissedVersion != null)
      _bridge
          .invokeMethod<void>('otaDismiss', dismissedVersion)
          .catchError((Object _) {});
  }

  Future<void> _pruneStalePartial() async {
    final dir = info['directory'];
    if (dir is! String || dir.isEmpty) return;
    final partial = File('$dir/update.part');
    final identity = File('$dir/update.identity');
    final target = File('$dir/update.apk');
    try {
      if (await target.exists() &&
          (await target.length() > _maxUpdateBytes ||
              DateTime.now().difference(await target.lastModified()) >
                  _completedMaxAge)) {
        await target.delete();
      }
      if (!await partial.exists()) {
        if (await identity.exists()) await identity.delete();
      } else if (await target.exists() ||
          !await identity.exists() ||
          await partial.length() > _maxUpdateBytes ||
          DateTime.now().difference(await partial.lastModified()) >
              _partialMaxAge) {
        await partial.delete();
        if (await identity.exists()) await identity.delete();
      }
    } on FileSystemException {
      // Retry cleanup on the next launch or download.
    }
  }

  Future<void> download({bool refreshed = false}) async {
    if (state == 'downloading' || state == 'verifying') return;
    final r = release;
    if (r == null) return;
    cancelled = false;
    state = 'downloading';
    progress = 0;
    error = '';
    notifyListeners();
    try {
      final a = Map<String, dynamic>.from(r['artifact'] as Map);
      final expected = '${a['sha256']}'.toLowerCase(),
          size = (a['size_bytes'] as num).toInt();
      if (size <= 0 ||
          size > _maxUpdateBytes ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(expected)) {
        throw FormatException(l10n('更新信息无效'));
      }
      final dir = Directory('${info['directory']}');
      await dir.create(recursive: true);
      final partial = File('${dir.path}/update.part'),
          identity = File('${dir.path}/update.identity'),
          target = File('${dir.path}/update.apk');
      if (await target.exists()) {
        state = 'verifying';
        notifyListeners();
        final valid = await target.length() == size &&
            (await sha256.bind(target.openRead()).first).toString() == expected;
        if (cancelled) throw StateError('cancelled');
        if (valid) {
          if (await partial.exists()) await partial.delete();
          if (await identity.exists()) await identity.delete();
          progress = 1;
          state = 'install';
          notifyListeners();
          if (await install()) return;
          if (state != 'invalid-package') return;
          state = 'downloading';
          error = '';
          notifyListeners();
        }
        if (await target.exists()) await target.delete();
        state = 'downloading';
        notifyListeners();
      }
      final uri = Uri.parse('${a['url']}');
      final allowed = hostsForTesting ??
          otaHosts
              .split(',')
              .map((s) => s.trim().toLowerCase())
              .where((s) => s.isNotEmpty)
              .toSet();
      final httpAllowed = allowHttpForTesting && hostsForTesting != null
          ? hostsForTesting!
          : otaHttpHosts
              .split(',')
              .map((s) => s.trim().toLowerCase())
              .where((s) => s.isNotEmpty)
              .toSet();
      if (!isTrustedDownload(uri, allowed, httpAllowed))
        throw FormatException(l10n('下载地址不受信任'));
      if (!await identity.exists() ||
          await identity.readAsString() != '$expected:$size') {
        if (await partial.exists()) await partial.delete();
        await identity.writeAsString('$expected:$size', flush: true);
      }
      var start = await partial.exists() ? await partial.length() : 0;
      if (start > size) {
        await partial.delete();
        start = 0;
      }
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15)
        ..autoUncompress = false;
      _downloadClient = client;
      try {
        if (start < size) {
          final req =
              await client.getUrl(uri).timeout(const Duration(seconds: 20));
          req.followRedirects = false;
          if (start > 0)
            req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-');
          final res = await req.close().timeout(const Duration(seconds: 30));
          if (start > 0 && res.statusCode == 200) {
            start = 0;
          } else if (start > 0 && res.statusCode == 206) {
            final cr = res.headers.value(HttpHeaders.contentRangeHeader);
            if (cr != 'bytes $start-${size - 1}/$size')
              throw FormatException(l10n('续传范围无效'));
          } else if (start == 0 && res.statusCode == 200) {
          } else if (res.statusCode == 401 || res.statusCode == 403) {
            throw const _ExpiredUpdateUrl();
          } else {
            throw HttpException(l10n('下载不可用，请重新检查后重试'));
          }
          final sink = partial.openWrite(
              mode: start > 0 ? FileMode.append : FileMode.write);
          var count = start;
          var lastProgressNotice = DateTime.fromMillisecondsSinceEpoch(0);
          try {
            await for (final chunk
                in res.timeout(const Duration(seconds: 30))) {
              if (cancelled) throw StateError('cancelled');
              count += chunk.length;
              if (count > size) throw FormatException(l10n('文件过大'));
              sink.add(chunk);
              progress = count / size;
              final now = DateTime.now();
              if (count == size ||
                  now.difference(lastProgressNotice).inMilliseconds >= 200) {
                lastProgressNotice = now;
                notifyListeners();
              }
            }
            await sink.flush();
          } finally {
            await sink.close();
          }
          if (count != size) throw FormatException(l10n('下载未完成'));
        }
      } finally {
        client.close(force: true);
        _downloadClient = null;
      }
      if (cancelled) throw StateError('cancelled');
      state = 'verifying';
      notifyListeners();
      if (await partial.length() != size ||
          (await sha256.bind(partial.openRead()).first).toString() !=
              expected) {
        await partial.delete();
        throw FormatException(l10n('安装包校验失败'));
      }
      if (await target.exists()) await target.delete();
      await partial.rename(target.path);
      if (await identity.exists()) await identity.delete();
      state = 'install';
      notifyListeners();
      // 大小与 SHA-256 都要落日志：装不上的时候，先确认下载到的是不是同一个包。
      UniLog.done(UniLogTags.ota, 'ota/download',
          fields: {'sizeBytes': size, 'sha256': expected});
      await install();
    } on _ExpiredUpdateUrl {
      if (!refreshed && !cancelled) {
        state = 'idle';
        await check(manual: true);
        final previous = (r['artifact'] as Map)['sha256'];
        final current = release?['artifact'];
        if (state == 'found' &&
            current is Map &&
            current['sha256'] == previous) {
          await download(refreshed: true);
          return;
        }
      }
      state = 'error';
      error = l10n('下载链接已过期，请重新检查后重试');
      notifyListeners();
    } catch (e) {
      if (cancelled) {
        state = 'found';
      } else {
        state = 'error';
        error = l10n('下载或校验失败，请重新检查后重试');
      }
      UniLog.fail(UniLogTags.ota, 'ota/download',
          fields: {'error': '$e', 'cancelled': cancelled});
      notifyListeners();
    }
  }

  Future<bool> install() async {
    UniLog.enter(UniLogTags.ota, 'ota/install');
    try {
      final result = await _bridge.invokeMethod<String>('otaInstall');
      if (result == 'invalid-package') {
        final dir = info['directory'];
        if (dir is String && dir.isNotEmpty) {
          for (final name in ['update.apk', 'update.part', 'update.identity']) {
            final file = File('$dir/$name');
            if (await file.exists()) await file.delete();
          }
        }
        state = 'invalid-package';
        error = l10n('安装包不兼容或签名不一致，缓存已清理；请重新检查更新。若再次出现，请联系发布方核对签名。');
        UniLog.fail(UniLogTags.ota, 'ota/install', fields: {'reason': 'package-identity'});
        notifyListeners();
        return false;
      } else if (result == 'permission') {
        state = 'permission';
      } else {
        state = 'install';
      }
      UniLog.done(UniLogTags.ota, 'ota/install', fields: {'result': result});
      notifyListeners();
      return true;
    } catch (e) {
      state = 'error';
      error = l10n('无法打开安装界面，请重试');
      UniLog.fail(UniLogTags.ota, 'ota/install', fields: {'error': '$e'});
      notifyListeners();
      return false;
    }
  }

  void cancel() {
    cancelled = true;
    _downloadClient?.close(force: true);
  }

  @override
  void dispose() {
    _disposed = true;
    timer?.cancel();
    startupTimer?.cancel();
    _otaEvents.setMethodCallHandler(null);
    _downloadClient?.close(force: true);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class _ExpiredUpdateUrl implements Exception {
  const _ExpiredUpdateUrl();
}
