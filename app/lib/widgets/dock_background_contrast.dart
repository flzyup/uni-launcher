import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

class DockBackgroundContrast extends StatefulWidget {
  final bool enabled;
  final Widget background;
  final Widget child;

  const DockBackgroundContrast({super.key, required this.enabled,
    required this.background, required this.child});

  static ValueNotifier<bool?>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ContrastScope>()?.dark;

  @override
  State<DockBackgroundContrast> createState() => _DockBackgroundContrastState();
}

class _ContrastScope extends InheritedWidget {
  final ValueNotifier<bool?> dark;
  const _ContrastScope({required this.dark, required super.child});

  @override
  bool updateShouldNotify(_ContrastScope oldWidget) => dark != oldWidget.dark;
}

class _DockBackgroundContrastState extends State<DockBackgroundContrast>
    with WidgetsBindingObserver {
  final _key = GlobalKey();
  final _dark = ValueNotifier<bool?>(null);
  Timer? _timer;
  bool _sampling = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncTimer();
  }

  @override
  void didUpdateWidget(DockBackgroundContrast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != oldWidget.enabled) _syncTimer();
  }

  void _syncTimer() {
    _timer?.cancel();
    if (!widget.enabled || !_foreground) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _sample());
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _sample());
  }

  Future<void> _sample() async {
    if (!mounted || !widget.enabled || !_foreground || _sampling) return;
    final boundary = _key.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || boundary.debugNeedsPaint) return;
    _sampling = true;
    ui.Image? image;
    try {
      image = await boundary.toImage(pixelRatio: .05);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null || !mounted || !widget.enabled) return;
      final pixels = bytes.buffer.asUint8List();
      final startY = (image.height * .90).floor();
      var light = 0.0;
      var count = 0;
      for (var y = startY; y < image.height; y++) {
        for (var x = 0; x < image.width; x++) {
          final i = (y * image.width + x) * 4;
          light += Color.fromARGB(255, pixels[i], pixels[i + 1], pixels[i + 2])
              .computeLuminance();
          count++;
        }
      }
      if (count == 0) return;
      final luminance = light / count;
      // Hysteresis prevents alternating colors around the threshold.
      final threshold = _dark.value == true ? .21 : .15;
      _dark.value = luminance < threshold;
    } catch (_) {
      // Preserve the last known contrast when the backdrop cannot be captured.
    } finally {
      image?.dispose();
      _sampling = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _dark.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ContrastScope(
      dark: _dark,
      child: Stack(fit: StackFit.expand, children: [
        RepaintBoundary(key: _key, child: widget.background),
        widget.child,
      ]));
}
