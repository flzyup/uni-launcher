import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/native_gateway.dart';

bool isVideoWallpaper(String path) =>
    path.endsWith('.video.jpg') || path.toLowerCase().endsWith('.mp4');

final _managedVideoFile = RegExp(r'(^|/)video-[a-f0-9]{64}[.]mp4$');

/// Imported videos are stored next to their poster. An old configuration may
/// point at the managed MP4 directly. Other MP4s must go through import.
String wallpaperPosterPath(String path) {
  if (!path.toLowerCase().endsWith('.mp4')) return path;
  return _managedVideoFile.hasMatch(path)
      ? '${path.substring(0, path.length - 4)}.video.jpg'
      : '';
}

/// A cover stays under the texture and remains visible until video renders.
/// The main Android engine owns the player. Each request has its own owner so
/// a preview closing cannot release the desktop's new texture.
class VideoWallpaper extends StatefulWidget {
  final String path;
  final bool playing;
  const VideoWallpaper({super.key, required this.path, this.playing = true});

  @override
  State<VideoWallpaper> createState() => _VideoWallpaperState();
}

class _VideoWallpaperState extends State<VideoWallpaper>
    with WidgetsBindingObserver {
  static const _events = MethodChannel('xyz.i4o.uni.launcher/wallpaper-video');
  static final _owners = <int, _VideoWallpaperState>{};
  static int _nextOwner = 0;
  int? _owner;
  int? _texture;
  Size _size = const Size(1920, 1080);

  static Future<void> _onEvent(MethodCall call) async {
    if (call.method != 'released') return;
    final state = _owners[call.arguments];
    if (state != null && state.mounted) state.setState(state._clearOwner);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startIfVisible();
  }

  @override
  void didUpdateWidget(covariant VideoWallpaper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _stop();
      _startIfVisible();
    } else if (oldWidget.playing != widget.playing) {
      final owner = _owner;
      if (owner != null && _texture != null) {
        unawaited(_setPlaying(owner, widget.playing));
      } else if (widget.playing) {
        _startIfVisible();
      } else {
        // Let the poster cover a video that has yet to deliver its first frame.
        _stop();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startIfVisible();
    } else if (_owner != null) {
      _stop();
      setState(() {});
    }
  }

  void _startIfVisible() {
    if (_owner == null &&
        widget.playing &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      unawaited(_start());
    }
  }

  Future<void> _start() async {
    final owner = ++_nextOwner;
    _owner = owner;
    _owners[owner] = this;
    _events.setMethodCallHandler(_onEvent);
    try {
      final result = await AndroidGateway.methods.invokeMapMethod<String, num>(
          'playWallpaperVideo', {'owner': owner, 'cover': widget.path});
      if (!mounted || _owner != owner) return;
      if (result == null || result['id'] == null) {
        _clearOwner();
        return;
      }
      setState(() {
        _texture = result['id']?.toInt();
        _size = Size(result['width']?.toDouble() ?? 1920,
            result['height']?.toDouble() ?? 1080);
      });
    } on PlatformException {
      if (_owner == owner) _clearOwner();
    } on MissingPluginException {
      if (_owner == owner) _clearOwner();
    }
  }

  Future<void> _setPlaying(int owner, bool playing) => AndroidGateway.methods
      .invokeMethod<void>('setWallpaperVideoPlaying', {
        'owner': owner,
        'playing': playing,
      })
      .onError<PlatformException>((_, __) {})
      .onError<MissingPluginException>((_, __) {});

  void _clearOwner() {
    final owner = _owner;
    _owner = null;
    _texture = null;
    if (owner == null) return;
    _owners.remove(owner);
    if (_owners.isEmpty) _events.setMethodCallHandler(null);
  }

  void _stop() {
    final owner = _owner;
    _clearOwner();
    if (owner == null) return;
    unawaited(AndroidGateway.methods
        .invokeMethod<void>('stopWallpaperVideo', owner)
        .onError<PlatformException>((_, __) {})
        .onError<MissingPluginException>((_, __) {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texture = _texture;
    if (texture == null) return const SizedBox.expand();
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox.fromSize(
            size: _size,
            child: Texture(textureId: texture, freeze: !widget.playing)),
      ),
    );
  }
}
