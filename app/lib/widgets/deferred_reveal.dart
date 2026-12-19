import 'dart:collection';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Mounts expensive grid content (wallpaper previews) a couple of tiles per
/// frame, only after the hosting route has finished its open transition.
///
/// On the 820A a sheet that mounts 20–30 previews in its first frame decodes
/// images, records vector scenes and uploads textures inside the same frames
/// as the fade-in, so the open animation stutters and the screen flashes. The
/// placeholder costs nothing; real content then fades in progressively.
/// Content revealed once stays instant for the rest of the process.
class DeferredReveal extends StatefulWidget {
  /// Previews granted per frame once the route has settled.
  static int perFrame = 2;

  static final Set<Object> _revealed = <Object>{};
  static final Queue<_DeferredRevealState> _queue =
      Queue<_DeferredRevealState>();
  static bool _scheduled = false;

  /// Identity of the content; a key revealed before is shown immediately.
  final Object revealKey;
  final Widget placeholder;
  final Widget child;
  final Duration fadeIn;

  const DeferredReveal({
    super.key,
    required this.revealKey,
    required this.placeholder,
    required this.child,
    this.fadeIn = const Duration(milliseconds: 180),
  });

  @visibleForTesting
  static void resetForTest() {
    _revealed.clear();
    _queue.clear();
    _scheduled = false;
  }

  static void _enqueue(_DeferredRevealState state) {
    if (!_queue.contains(state)) _queue.add(state);
    _schedule();
  }

  static void _schedule() {
    if (_scheduled || _queue.isEmpty) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _scheduled = false;
      var budget = perFrame;
      while (budget > 0 && _queue.isNotEmpty) {
        final state = _queue.removeFirst();
        if (!state.mounted) continue;
        state._grant();
        budget--;
      }
      _schedule();
    });
  }

  @override
  State<DeferredReveal> createState() => _DeferredRevealState();
}

class _DeferredRevealState extends State<DeferredReveal> {
  bool _ready = false;
  bool _faded = false; // granted with a fade; the Stack shape is kept after it
  bool _fadeDone = false;
  Animation<double>? _routeAnimation;

  @override
  void initState() {
    super.initState();
    _ready = DeferredReveal._revealed.contains(widget.revealKey);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    final animation = ModalRoute.of(context)?.animation;
    if (identical(animation, _routeAnimation)) return;
    _routeAnimation?.removeStatusListener(_routeStatus);
    _routeAnimation = animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      DeferredReveal._enqueue(this);
    } else {
      animation.addStatusListener(_routeStatus);
    }
  }

  @override
  void didUpdateWidget(covariant DeferredReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revealKey != widget.revealKey &&
        DeferredReveal._revealed.contains(widget.revealKey) &&
        !_ready) {
      _ready = true;
    }
  }

  void _routeStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _routeAnimation?.removeStatusListener(_routeStatus);
    if (mounted && !_ready) DeferredReveal._enqueue(this);
  }

  void _grant() {
    if (_ready) return;
    DeferredReveal._revealed.add(widget.revealKey);
    setState(() {
      _ready = true;
      _faded = true;
    });
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_routeStatus);
    DeferredReveal._queue.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return widget.placeholder;
    if (!_faded) return widget.child;
    // Keyed children keep the content element (and its decoded image) alive
    // when the placeholder is dropped after the fade.
    return Stack(fit: StackFit.expand, children: [
      if (!_fadeDone)
        KeyedSubtree(
            key: const ValueKey('deferred-placeholder'),
            child: widget.placeholder),
      TweenAnimationBuilder<double>(
        key: const ValueKey('deferred-content'),
        tween: Tween<double>(begin: 0, end: 1),
        duration: widget.fadeIn,
        curve: Curves.easeOutCubic,
        builder: (context, value, child) =>
            Opacity(opacity: value, child: child),
        onEnd: () {
          if (mounted && !_fadeDone) setState(() => _fadeDone = true);
        },
        child: widget.child,
      ),
    ]);
  }
}
