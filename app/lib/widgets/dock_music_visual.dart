import 'dart:async';
import 'package:flutter/material.dart';
import '../model/lyric_timeline.dart';
import '../model/lyrics.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'audio_spectrum.dart';

/// Live audio spectrum block placed at the right end of the dock music bar.
/// Only mounted when the user enables "底栏频谱" in settings (default OFF).
class DockMusicVisual extends StatelessWidget {
  final Map<String, dynamic> media;
  final bool demo;
  final double height;
  const DockMusicVisual({
    super.key,
    required this.media,
    this.demo = false,
    this.height = 42,
  });

  @override
  Widget build(BuildContext context) {
    final parentTicker = TickerMode.valuesOf(context).enabled;
    return RepaintBoundary(
      key: const ValueKey('dock-music-spectrum'),
      child: Semantics(
        label: '底栏音频频谱',
        child: SizedBox(
          width: double.infinity,
          height: Design.px(height),
          child: Center(
            child: TickerMode(
              enabled: parentTicker,
              child: AudioSpectrum(
                playing: !demo && media['playing'] == true,
                height: height,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Single-line rotating lyric display for the upper row of the dock music
/// toolbar. Never truncates with "..." and never uses horizontal marquee:
/// long lyric lines wrap automatically and gently step down font size to keep
/// the full sentence legible inside the dock capsule.
class DockInlineLyric extends StatefulWidget {
  final Map<String, dynamic> media;
  final double scale;
  final String fallbackText;
  const DockInlineLyric({
    super.key,
    required this.media,
    required this.scale,
    required this.fallbackText,
  });

  @override
  State<DockInlineLyric> createState() => _DockInlineLyricState();
}

class _DockInlineLyricState extends State<DockInlineLyric>
    with WidgetsBindingObserver {
  Timer? _timer;
  Lyrics _lyrics = const Lyrics([]);
  Object? _rawTimeline;
  String _rawLyrics = '';
  bool _hasParsed = false;
  bool _tickersEnabled = false;
  bool _resumed = true;
  int _activeIndex = -1;
  String _measureKey = '';
  bool _cachedFitsOneLine = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final life = WidgetsBinding.instance.lifecycleState;
    _resumed = life == null || life == AppLifecycleState.resumed;
    _refresh(reset: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed) return;
    _resumed = resumed;
    _refresh(reset: resumed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled == _tickersEnabled) return;
    _tickersEnabled = enabled;
    _refresh(reset: enabled);
  }

  @override
  void didUpdateWidget(DockInlineLyric old) {
    super.didUpdateWidget(old);
    final trackChanged = widget.media['title'] != old.media['title'] ||
        widget.media['artist'] != old.media['artist'];
    if (trackChanged) {
      _hasParsed = false;
      _rawTimeline = null;
      _rawLyrics = '';
      _lyrics = const Lyrics([]);
      _activeIndex = -1;
    }
    _refresh(reset: trackChanged);
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _refresh({bool reset = false}) {
    final rawTimeline = widget.media['lyricTimeline'];
    final raw = widget.media['lyrics'] is String
        ? widget.media['lyrics'] as String
        : '';
    var sourceChanged = false;
    if (!_hasParsed ||
        reset ||
        (!identical(rawTimeline, _rawTimeline) &&
            rawTimeline != _rawTimeline) ||
        raw != _rawLyrics) {
      _hasParsed = true;
      _rawTimeline = rawTimeline;
      _rawLyrics = raw;
      final timeline = LyricTimeline.parse(rawTimeline);
      _lyrics = timeline.lines.isEmpty
          ? Lyrics.parse(raw)
          : Lyrics.fromTimeline(timeline);
      _activeIndex = -1;
      sourceChanged = true;
    }
    if (!_tickersEnabled || !_resumed) {
      _stopTimer();
      _updateLine(notify: false);
      return;
    }
    _updateLine(notify: !sourceChanged);
    final shouldRun = _lyrics.timed &&
        widget.media['playing'] == true &&
        widget.media['positionKnown'] == true;
    if (shouldRun) {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _updateLine(notify: true),
      );
    } else {
      _stopTimer();
    }
  }

  void _updateLine({required bool notify}) {
    final timeline = MediaTimeline.fromJson(widget.media);
    final pos =
        timeline.known ? timeline.at(DateTime.now().millisecondsSinceEpoch) : 0;
    var next = timeline.known ? _lyrics.activeAt(pos) : -1;
    final liveLine = widget.media['lyricLine']?.toString().trim() ?? '';
    if (liveLine.isNotEmpty && _lyrics.lines.isNotEmpty) {
      if (next < 0 ||
          next >= _lyrics.lines.length ||
          _lyrics.lines[next].text.trim() != liveLine) {
        for (var i = 0; i < _lyrics.lines.length; i++) {
          if (_lyrics.lines[i].text.trim() == liveLine) {
            next = i;
            break;
          }
        }
      }
    }
    if (next < 0 && _lyrics.lines.isNotEmpty) {
      next = 0;
    }
    if (next == _activeIndex) return;
    if (notify && mounted) {
      setState(() => _activeIndex = next);
    } else {
      _activeIndex = next;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
    super.dispose();
  }

  String _currentLine() {
    final liveLine = widget.media['lyricLine']?.toString().trim() ?? '';
    if (_lyrics.lines.isNotEmpty) {
      final idx = _activeIndex.clamp(0, _lyrics.lines.length - 1);
      final text = _lyrics.lines[idx].text.trim();
      if (text.isNotEmpty) return text;
    }
    if (liveLine.isNotEmpty) return liveLine;
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final lyric = _currentLine();
    final hasLyric = lyric.isNotEmpty;
    final text = hasLyric ? lyric : widget.fallbackText;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final scale = widget.scale.clamp(0.95, 1.25);

    return SizedBox(
      width: double.infinity,
      child: ColoredBox(
        key: const ValueKey('dock-lyrics'),
        color: Colors.transparent,
        child: LayoutBuilder(
          builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : Design.px(260);
        final singleStyle = TextStyle(
          fontSize: Design.px(15.5 * scale),
          fontWeight: FontWeight.w500,
          height: 1.15,
          color: hasLyric ? s.accent : s.text,
        );
        final dir = Directionality.of(context);
        final scaler = MediaQuery.textScalerOf(context);
        final mKey = '$text|${maxWidth.round()}|$scale|${dir.index}|$scaler';
        if (_measureKey != mKey) {
          _measureKey = mKey;
          final painter = TextPainter(
            text: TextSpan(text: text, style: singleStyle),
            textDirection: dir,
            textScaler: scaler,
            maxLines: 1,
          )..layout(maxWidth: maxWidth);
          _cachedFitsOneLine = !painter.didExceedMaxLines;
          painter.dispose();
        }
        final fitsOneLine = _cachedFitsOneLine;

        final displayStyle = fitsOneLine
            ? singleStyle
            : TextStyle(
                fontSize: Design.px(12.5 * scale),
                fontWeight: FontWeight.w500,
                height: 1.12,
                color: hasLyric ? s.accent : s.text,
              );

        final lineWidget = Align(
          key: ValueKey('dock-lyric-line-$text'),
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: Text(
            text,
            softWrap: true,
            overflow: TextOverflow.clip,
            textAlign: TextAlign.left,
            style: displayStyle,
          ),
        );

        return AnimatedSwitcher(
          duration: reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.centerLeft,
            children: [
              ...previousChildren,
              if (currentChild != null) currentChild,
            ],
          ),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.22),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: lineWidget,
        );
      },
        ),
      ),
    );
  }
}
