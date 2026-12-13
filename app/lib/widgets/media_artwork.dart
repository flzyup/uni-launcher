import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';

/// 兜底封面（也用于示例模式）：稿子那张暗紫同心圆，左上角 NOCTURNE，没有曲目文字。
///
/// 读不到原车封面时以前画的是一颗 48px 的音符图标，在一整块封面格里看着像「空白」
/// （用户 2026-11-13 实车反馈）。原图的「昼夜电台 / 环线」两块字已经抹掉，免得跟
/// 真实曲目对不上。
const _fallbackCover = 'assets/art/cover-default.png';

/// Shared decoded artwork store keyed by compact fingerprint (length + FNV-1a)
/// so [MediaArtwork], [ArtworkBackdrop], and [ArtworkPalette] decode each track's
/// base64 payload once and share the same [Uint8List] / [MemoryImage] cache entry
/// without retaining megabyte base64 strings as map keys.
class ArtworkStore {
  ArtworkStore._();
  static const int _maxEntries = 4;
  static final LinkedHashMap<String, Uint8List?> _decoded = LinkedHashMap();

  /// Compact, collision-resistant fingerprint for a base64 artwork payload.
  static String fingerprint(String value) {
    final len = value.length;
    if (len == 0) return '';
    // Sample up to 64 evenly distributed code units + head/tail + length.
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    final step = len > 64 ? len ~/ 64 : 1;
    for (var i = 0; i < len; i += step) {
      final cu = value.codeUnitAt(i);
      h1 = ((h1 ^ cu) * 0x01000193) & 0xFFFFFFFF;
      h2 = ((h2 ^ (cu + i)) * 0x85ebca6b) & 0xFFFFFFFF;
    }
    final tailStart = len > 16 ? len - 16 : 0;
    for (var i = tailStart; i < len; i++) {
      final cu = value.codeUnitAt(i);
      h1 = ((h1 ^ cu) * 0x01000193) & 0xFFFFFFFF;
    }
    return '$len:${h1.toRadixString(16)}:${h2.toRadixString(16)}';
  }

  static Uint8List? decode(String value) {
    if (value.isEmpty || value.length >= 1000000) return null;
    final key = fingerprint(value);
    if (_decoded.containsKey(key)) {
      final hit = _decoded.remove(key);
      _decoded[key] = hit;
      return hit;
    }
    Uint8List? bytes;
    try {
      final raw = base64Decode(value);
      bytes = raw.isEmpty ? null : raw;
    } catch (_) {
      bytes = null;
    }
    _decoded[key] = bytes;
    while (_decoded.length > _maxEntries) {
      final evicted = _decoded.remove(_decoded.keys.first);
      if (evicted != null) {
        PaintingBinding.instance.imageCache
            .evict(MemoryImage(evicted), includeLive: false);
      }
    }
    return bytes;
  }
}

class MediaArtwork extends StatefulWidget {
  final Map<String, dynamic> media;
  final bool demo;
  final int? cacheWidth;
  const MediaArtwork({
    super.key,
    required this.media,
    required this.demo,
    this.cacheWidth,
  });
  @override
  State<MediaArtwork> createState() => _MediaArtworkState();
}

class _MediaArtworkState extends State<MediaArtwork> {
  String _fingerprint = '';
  Uint8List? _bytes;

  void _syncBytes() {
    final value = !widget.demo && widget.media['artwork'] is String
        ? widget.media['artwork'] as String
        : '';
    if (value.isEmpty) {
      _fingerprint = '';
      _bytes = null;
      return;
    }
    final fp = ArtworkStore.fingerprint(value);
    if (fp == _fingerprint) return;
    _fingerprint = fp;
    _bytes = ArtworkStore.decode(value);
  }

  @override
  void initState() {
    super.initState();
    _syncBytes();
  }

  @override
  void didUpdateWidget(covariant MediaArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncBytes();
  }

  @override
  void dispose() {
    _bytes = null;
    _fingerprint = '';
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 示例模式与「读不到封面」共用同一张兜底图。
    Widget fallback() => Image.asset(_fallbackCover,
        fit: BoxFit.cover,
        cacheWidth: widget.cacheWidth,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium);
    if (widget.demo) return fallback();
    final bytes = _bytes;
    if (bytes == null || bytes.isEmpty) return fallback();
    return Image.memory(bytes,
        fit: BoxFit.cover,
        cacheWidth: widget.cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (_, error, stack) => fallback());
  }
}
