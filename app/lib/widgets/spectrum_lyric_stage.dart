import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../l10n/uni_l10n.dart';
import '../model/lyric_timeline.dart';
import '../model/lyrics.dart';
import '../model/screen_saver.dart';
import '../platform/audio_spectrum.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'spectrum_painter.dart';

/// Full-screen screensaver: a large centered spectrum whose bar tops carry
/// bouncing per-character lyrics, or user-defined text when [useCustomText].
class SpectrumLyricStage extends StatefulWidget {
  final Map<String, dynamic> media;
  final String customText;
  final bool useCustomText;
  final bool playing;
  final Color accent;
  final AudioSpectrumService? service;
  /// UNI特色屏 already insets this stage into the cluster safe band, so the
  /// lyrics and bars should use that band instead of leaving a second gap.
  final bool fillHeight;

  const SpectrumLyricStage({
    super.key,
    required this.media,
    required this.customText,
    this.useCustomText = false,
    required this.playing,
    required this.accent,
    this.service,
    this.fillHeight = false,
  });

  @override
  State<SpectrumLyricStage> createState() => _SpectrumLyricStageState();
}

class _SpectrumLyricStageState extends State<SpectrumLyricStage>
    with SingleTickerProviderStateMixin {
  static const _barCount = 36;
  static const _spectrumMaxBarWidth = 56.0;
  static const _spectrumBandFraction = 0.72;
  /// Cluster safe band is short, so bars take most of the stage and lyrics
  /// stay pinned just above that band instead of riding quiet peaks downward.
  static const _clusterBandFraction = 0.80;
  static const _ambientFadeX = 0.14;
  static const _lineTransition = Duration(milliseconds: 460);

  late AudioSpectrumService _service;
  late final Ticker _ticker;
  final List<double> _bars = List<double>.filled(_barCount, 0.08);
  final List<double> _glyphBars = List<double>.filled(_barCount, 0.08);
  Duration _elapsed = Duration.zero;
  Duration _lastTick = Duration.zero;
  String _shownText = '';
  String _outgoingText = '';
  Duration _transitionAt = Duration.zero;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? AudioSpectrumService.shared;
    _service.setDemand(this, true);
    _service.refreshStatus();
    _service.requestPermissionIfNeeded();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant SpectrumLyricStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      oldWidget.service?.setDemand(this, false);
      _service = widget.service ?? AudioSpectrumService.shared;
      _service.setDemand(this, true);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _service.setDemand(this, false);
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    final dtMs = _lastTick == Duration.zero
        ? 16.0
        : (elapsed - _lastTick).inMicroseconds / 1000.0;
    _lastTick = elapsed;
    _elapsed = elapsed;
    final live =
        widget.playing && _service.available && _service.levels.isNotEmpty;
    final t = elapsed.inMilliseconds / 1000.0;
    final dt = (dtMs / 1000.0).clamp(0.008, 0.05);
    // Frame-rate independent follow: bars stay lively, glyphs lag just enough
    // to ride a smooth envelope instead of every FFT step.
    final barFollow = 1 - math.exp(-dt * (live ? 14.0 : 6.0));
    final glyphFollow = 1 - math.exp(-dt * 5.4);
    for (var i = 0; i < _barCount; i++) {
      final target = live
          ? _bandLevel(_service.levels, i, _barCount)
          : (0.10 +
              0.16 *
                  (0.5 +
                      0.5 *
                          math.sin(t * 1.7 + i * 0.37) *
                          math.sin(t * 0.9 + i * 0.11)));
      final clamped = target.clamp(0.04, 1.0);
      _bars[i] += (clamped - _bars[i]) * barFollow;
      _glyphBars[i] += (_bars[i] - _glyphBars[i]) * glyphFollow;
    }
    if (mounted) setState(() {});
  }

  String _currentLyric() {
    final media = widget.media;
    for (final key in ['lyricLine', 'lyric', 'currentLyric']) {
      final live = '${media[key] ?? ''}'.trim();
      if (live.isNotEmpty) return live;
    }
    final timeline = LyricTimeline.parse(media['lyricTimeline']);
    final lyrics = timeline.lines.isEmpty
        ? Lyrics.parse(media['lyrics'])
        : Lyrics.fromTimeline(timeline);
    if (lyrics.lines.isEmpty) return '';
    final clock = MediaTimeline.fromJson(media);
    final pos =
        clock.known ? clock.at(DateTime.now().millisecondsSinceEpoch) : 0;
    var index = clock.known ? lyrics.activeAt(pos) : -1;
    if (index < 0) index = 0;
    return lyrics.lines[index.clamp(0, lyrics.lines.length - 1)].text.trim();
  }

  LyricWordFill _wordFill() {
    final timeline = LyricTimeline.parse(widget.media['lyricTimeline']);
    if (!timeline.hasWordTiming || timeline.lines.isEmpty) {
      return LyricWordFill.empty;
    }
    final clock = MediaTimeline.fromJson(widget.media);
    final pos =
        clock.known ? clock.at(DateTime.now().millisecondsSinceEpoch) : 0;
    final index = timeline.indexAt(pos);
    if (index < 0) return LyricWordFill.empty;
    return timeline.lines[index].wordFillAt(pos);
  }

  String _displayText() {
    if (widget.useCustomText) {
      final custom = widget.customText;
      if (custom.trim().isNotEmpty) return custom;
      return ScreenSaverConfig.defaultSpectrumText;
    }
    final lyric = _currentLyric();
    if (lyric.isNotEmpty) return lyric;
    final title = '${widget.media['title'] ?? ''}'.trim();
    return title.isNotEmpty ? title : l10n('等待播放');
  }

  void _syncShownText(String next, {required bool reducedMotion}) {
    if (next == _shownText) return;
    if (reducedMotion || _shownText.isEmpty) {
      _outgoingText = '';
      _shownText = next;
      _transitionAt = _elapsed;
      return;
    }
    _outgoingText = _shownText;
    _shownText = next;
    _transitionAt = _elapsed;
  }

  double _transitionProgress({required bool reducedMotion}) {
    if (reducedMotion) return 1;
    final ms = (_elapsed - _transitionAt).inMilliseconds;
    if (ms <= 0) return 0;
    return (ms / _lineTransition.inMilliseconds).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final display = _displayText();
    _syncShownText(display, reducedMotion: reducedMotion);
    final progress = _transitionProgress(reducedMotion: reducedMotion);
    if (progress >= 1) _outgoingText = '';
    final fill = widget.useCustomText ? LyricWordFill.empty : _wordFill();
    final time = _elapsed.inMilliseconds / 1000.0;
    final surface = SurfaceStyle.of(context);
    final style = surface.spectrumStyle;
    final edge =
        surface.dark ? surface.edge : surface.text.withValues(alpha: .44);

    return Semantics(
      label: display,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = math.min(box.maxWidth * 0.86, 1480.0);
          final height = widget.fillHeight
              ? box.maxHeight
              : math.min(box.maxHeight * 0.62, 520.0);
          final bandFraction = widget.fillHeight
              ? _clusterBandFraction
              : _spectrumBandFraction;
          return Center(
            child: SizedBox(
              key: const ValueKey('screensaver-spectrum-text'),
              width: width,
              height: height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              radius: .78,
                              colors: [
                                widget.accent.withValues(alpha: .15),
                                widget.accent.withValues(alpha: .04),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.52, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  CustomPaint(
                    key: const ValueKey('screensaver-spectrum-paint'),
                    painter: SpectrumLyricPainter(
                      bars: List<double>.from(_bars),
                      accent: widget.accent,
                      edge: edge,
                      style: style,
                      maxBarWidth: _spectrumMaxBarWidth,
                      bandFraction: bandFraction,
                      ambientHero: true,
                      fadeX: _ambientFadeX,
                    ),
                    child: SizedBox.expand(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (_outgoingText.isNotEmpty)
                            _BouncingGlyphs(
                              key:
                                  ValueKey('spectrum-lyric-out-$_outgoingText'),
                              chars: _outgoingText.characters.toList(),
                              bars: _glyphBars,
                              fill: LyricWordFill.empty,
                              custom: true,
                              accent: widget.accent,
                              time: time,
                              style: style,
                              maxBarWidth: _spectrumMaxBarWidth,
                              bandFraction: bandFraction,
                              pinAboveBand: widget.fillHeight,
                              transition: progress,
                              outgoing: true,
                            ),
                          _BouncingGlyphs(
                            key: ValueKey('spectrum-lyric-in-$_shownText'),
                            chars: _shownText.characters.toList(),
                            bars: _glyphBars,
                            fill: fill,
                            custom: widget.useCustomText,
                            accent: widget.accent,
                            time: time,
                            style: style,
                            maxBarWidth: _spectrumMaxBarWidth,
                            bandFraction: bandFraction,
                            pinAboveBand: widget.fillHeight,
                            transition: progress,
                            outgoing: false,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BouncingGlyphs extends StatelessWidget {
  final List<String> chars;
  final List<double> bars;
  final LyricWordFill fill;
  final bool custom;
  final Color accent;
  final double time;
  final String style;
  final double maxBarWidth;
  final double bandFraction;
  final bool pinAboveBand;
  final double transition;
  final bool outgoing;

  const _BouncingGlyphs({
    super.key,
    required this.chars,
    required this.bars,
    required this.fill,
    required this.custom,
    required this.accent,
    required this.time,
    required this.style,
    required this.maxBarWidth,
    required this.bandFraction,
    this.pinAboveBand = false,
    required this.transition,
    required this.outgoing,
  });

  @override
  Widget build(BuildContext context) {
    if (chars.isEmpty) return const SizedBox.expand();
    return LayoutBuilder(builder: (context, box) {
      final n = chars.length;
      if (box.maxWidth <= 0 || box.maxHeight <= 0) {
        return const SizedBox.expand();
      }
      var fontSize =
          (box.maxWidth / math.max(n, 8) * 0.78).clamp(20.0, Design.px(56));
      var gap = fontSize * 0.16;
      var total = n * fontSize + math.max(0, n - 1) * gap;
      while (total > box.maxWidth && fontSize > 16) {
        fontSize -= 1;
        gap = fontSize * 0.16;
        total = n * fontSize + math.max(0, n - 1) * gap;
      }
      fontSize = fontSize.roundToDouble();
      gap = gap.roundToDouble();
      if (pinAboveBand) {
        final lane = box.maxHeight * (1 - bandFraction);
        fontSize = math.min(fontSize, math.max(16.0, lane - 12)).roundToDouble();
        gap = (fontSize * 0.16).roundToDouble();
      }
      total = n * fontSize + math.max(0, n - 1) * gap;
      while (pinAboveBand && total > box.maxWidth && fontSize > 16) {
        fontSize -= 1;
        gap = (fontSize * 0.16).roundToDouble();
        total = n * fontSize + math.max(0, n - 1) * gap;
      }
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final startX =
          _snapPx(((box.maxWidth - total) / 2).clamp(0.0, box.maxWidth), dpr);
      final completed = fill.completed.characters.length;
      final currentLen = fill.currentWord.characters.length;
      final highlight = custom ? ((time * 3.2).floor() % n) : -1;
      return Stack(
        children: [
          for (var i = 0; i < n; i++)
            _glyph(
              index: i,
              left: _snapPx(startX + i * (fontSize + gap), dpr),
              width: fontSize,
              fontSize: fontSize,
              box: box,
              dpr: dpr,
              completed: completed,
              currentLen: currentLen,
              highlight: highlight,
            ),
        ],
      );
    });
  }

  Widget _glyph({
    required int index,
    required double left,
    required double width,
    required double fontSize,
    required BoxConstraints box,
    required double dpr,
    required int completed,
    required int currentLen,
    required int highlight,
  }) {
    final centerX = left + width / 2;
    final spectrumHeight = box.maxHeight * bandFraction;
    final peak = _interpolatedPeak(
      centerX: centerX,
      size: Size(box.maxWidth, spectrumHeight),
    );
    final level = _interpolatedLevel(centerX / box.maxWidth);
    final bounce = math.sin(time * 3.6 + index * 0.28) * (2.0 + 2.2 * level);
    final sung = custom
        ? index <= highlight
        : fill.wordTimed
            ? index < completed ||
                (index < completed + currentLen && fill.wordProgress01 > 0.15)
            : ((time * 2.4).floor() % chars.length) >= index;
    final current = custom
        ? index == highlight
        : fill.wordTimed &&
            index >= completed &&
            index < completed + currentLen;
    final baseColor = current
        ? Colors.white
        : sung
            ? accent
            : Colors.white.withValues(alpha: 0.78);
    final glyph = chars[index] == ' ' ? '\u00A0' : chars[index];
    final stagger = chars.length <= 1 ? 0.0 : index / (chars.length + 3);
    final local =
        ((transition - stagger * 0.42) / 0.58).clamp(0.0, 1.0).toDouble();
    final eased = Curves.easeInOutCubic.transform(local);
    final opacity = (outgoing ? (1 - eased) : eased).clamp(0.0, 1.0);
    final dy = outgoing ? -12.0 * eased : 14.0 * (1 - eased);
    // Cluster lyrics stay on the top edge of the bar band. Riding short
    // peaks would drop them into the middle of the safe area and reopen
    // the gap under the OEM toolbar.
    final lift = pinAboveBand
        ? box.maxHeight * bandFraction + 6 + bounce * 0.35 - dy
        : peak + 10 + bounce + (current && !outgoing ? 2 : 0) - dy;
    return Positioned(
      left: left,
      width: width,
      bottom: _snapPx(lift, dpr),
      child: Text(
        glyph,
        key: index == 0 && !outgoing
            ? const ValueKey('spectrum-lyric-glyph')
            : null,
        textAlign: TextAlign.center,
        maxLines: 1,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          height: 1,
          letterSpacing: 0,
          color: baseColor.withValues(alpha: baseColor.a * opacity),
          shadows: [
            Shadow(
              color: const Color(0xCC000000).withValues(alpha: 0.55 * opacity),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
            Shadow(
              color:
                  accent.withValues(alpha: (current ? 0.42 : 0.22) * opacity),
              blurRadius: 3,
            ),
          ],
        ),
      ),
    );
  }

  double _interpolatedLevel(double xNorm) {
    if (bars.isEmpty) return 0;
    final pos = (xNorm.clamp(0.0, 1.0) * bars.length) - 0.5;
    final i0 = pos.floor().clamp(0, bars.length - 1);
    final i1 = (i0 + 1).clamp(0, bars.length - 1);
    final t = (pos - i0).clamp(0.0, 1.0);
    return (bars[i0] + (bars[i1] - bars[i0]) * t).clamp(0.0, 1.0);
  }

  double _interpolatedPeak({
    required double centerX,
    required Size size,
  }) {
    if (bars.isEmpty || size.isEmpty) return 0;
    final pos = (centerX / size.width) * bars.length - 0.5;
    final i0 = pos.floor().clamp(0, bars.length - 1);
    final i1 = (i0 + 1).clamp(0, bars.length - 1);
    final t = (pos - i0).clamp(0.0, 1.0);
    double peakAt(int index) => spectrumPeakHeight(
          size,
          bars,
          style: style,
          index: index,
          count: bars.length,
          maxBarWidth: maxBarWidth,
          ambientHero: true,
          continuous: true,
        );
    final p0 = peakAt(i0);
    final p1 = peakAt(i1);
    final center = p0 + (p1 - p0) * t;
    final left = peakAt((i0 - 1).clamp(0, bars.length - 1));
    final right = peakAt((i1 + 1).clamp(0, bars.length - 1));
    // Neighbor blend keeps adjacent glyphs on one undulating line instead of
    // hopping independently with each bar.
    return left * 0.18 + center * 0.64 + right * 0.18;
  }
}

double _snapPx(double value, double dpr) {
  if (dpr <= 0) return value.roundToDouble();
  return (value * dpr).round() / dpr;
}

class SpectrumLyricPainter extends CustomPainter {
  final List<double> bars;
  final Color accent;
  final Color edge;
  final String style;
  final double maxBarWidth;
  final double bandFraction;
  final bool ambientHero;
  final double opacity;
  final double fadeTop;
  final double fadeX;

  SpectrumLyricPainter({
    required this.bars,
    required this.accent,
    required this.edge,
    required this.style,
    required this.maxBarWidth,
    required this.bandFraction,
    this.ambientHero = false,
    this.opacity = 1,
    this.fadeTop = 0,
    this.fadeX = 0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || bars.isEmpty) return;
    final spectrumHeight = size.height * bandFraction;
    canvas.save();
    canvas.translate(0, size.height - spectrumHeight);
    paintSpectrum(
      canvas,
      Size(size.width, spectrumHeight),
      levels: bars,
      accent: accent,
      edge: edge,
      style: style,
      count: bars.length,
      maxBarWidth: maxBarWidth,
      ambientHero: ambientHero,
      opacity: opacity,
      fadeTop: fadeTop,
      fadeX: fadeX,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant SpectrumLyricPainter oldDelegate) => true;
}

double _bandLevel(List<double> levels, int i, int count) {
  if (levels.isEmpty) return 0;
  final from = i * levels.length ~/ count;
  final to = math.min(
      levels.length, math.max(from + 1, (i + 1) * levels.length ~/ count + 1));
  var peak = 0.0;
  for (var j = from; j < to && j < levels.length; j++) {
    final value = levels[j];
    if (value.isFinite && value > peak) peak = value;
  }
  return peak.clamp(0.0, 1.0);
}
