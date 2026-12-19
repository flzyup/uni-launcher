import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../model/lyric_timeline.dart' show LyricTimeline, LyricWordFill;
import '../model/lyrics.dart';
import '../model/minus_one_layout.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'lyric_karaoke.dart';
import '../l10n/uni_l10n.dart';

/// Full-stage lyric presentation modes for the Minus-One desktop.
///
/// Supports all four lyric presentation modes:
/// - [MinusOneLyricStyle.standard]: centered wrap-around depth stack. The
///   active line faces the viewer in focus; lines above and below recede
///   symmetrically in scale, opacity, and blur.
/// - [MinusOneLyricStyle.spatial3d]: curved 3D perspective corridor. The active
///   line sits forward on the focal plane while upcoming lines glide in along
///   a right-to-center depth arc (`rotateY` yaw + 3-tier depth blur) and past
///   lines retreat up-left, keeping all strokes upright without italic skew.
/// - [MinusOneLyricStyle.glyphCloud3d]: sculptural 3D floating glyph wave with
///   breathing Z-depth stagger, forward sung-syllable surge, deep next-line
///   whisper preview, and staggered 3D retire/rise sentence transitions.
/// - [MinusOneLyricStyle.particleMorph]: incoming lines rise while stardust
///   particles gather left-to-right into crisp glyphs, and sung characters
///   immediately disperse sequentially into rising particles in parallel with
///   the incoming line. The last characters finish leaving with the line
///   instead of freezing on screen.
class SpatialLyricsView extends StatefulWidget {
  final Map<String, dynamic> media;
  final MinusOneLyricStyle style;
  final bool editing;
  final VoidCallback? onTapLyric;
  @visibleForTesting
  final int Function()? nowMs;

  const SpatialLyricsView({
    super.key,
    required this.media,
    required this.style,
    this.editing = false,
    this.onTapLyric,
    this.nowMs,
  });

  @override
  State<SpatialLyricsView> createState() => _SpatialLyricsViewState();
}

class _SpatialLyricsViewState extends State<SpatialLyricsView>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  Timer? _timer;
  Duration? _timerPeriod;
  final ValueNotifier<int> _positionNotifier = ValueNotifier<int>(0);
  final LyricPlaybackClock _playbackClock = LyricPlaybackClock();
  String _suppressedLiveLine = '';
  late final AnimationController _transitionCtrl;
  late final AnimationController _shiftCtrl;

  /// 整句 3D 的连续行坐标：当前句恒为 0，还没唱到的句子为正，唱完离开的为负。
  double _sentenceA = 0;
  double _shiftFrom = 0;
  double _shiftTo = 0;
  int _outgoingIdx = -1;
  Lyrics _lyrics = const Lyrics([]);
  LyricTimeline _timeline = LyricTimeline.empty;
  int _positionMs = 0;
  int _active = -1;
  int _retiringIdx = -1;
  String _retiringText = '';
  double _retireBaseU = 0.94;
  String _payload = '';
  Object? _rawTimeline;
  String _rawLyrics = '';
  bool _hasParsedSource = false;
  bool _tickersEnabled = false;
  bool _resumed = true;
  bool _lowPower = false;
  double _clockSec = 0;

  // Rasterized glyph particle cache & fallback/token caches.
  final Map<String, _LineParticleCache> _particleCache = {};
  final Map<String, _LineParticleCache> _fallbackCache = {};
  final Set<String> _samplingInFlight = {};
  final Map<String, List<_GlyphToken>> _tokenCache = {};
  final Map<String, _GlyphLayout> _glyphLayoutCache = {};
  final Map<String, double> _sentenceFontCache = {};
  double _lastHeroFont = 0;

  bool get _isSentenceMode =>
      widget.style == MinusOneLyricStyle.standard ||
      widget.style == MinusOneLyricStyle.spatial3d;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resumed = isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    _transitionCtrl = AnimationController(
      vsync: this,
      duration: _transitionDurationFor(widget.style),
      value: 1.0,
    )..addListener(() {
        if (!mounted) return;
        if (widget.style == MinusOneLyricStyle.glyphCloud3d ||
            widget.style == MinusOneLyricStyle.particleMorph) {
          setState(() {});
        }
      });
    _shiftCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 840),
      value: 1.0,
    )..addListener(() {
        if (!mounted) return;
        _sentenceA = _shiftFrom +
            (_shiftTo - _shiftFrom) *
                Curves.easeOutCubic.transform(_shiftCtrl.value);
        if (_isSentenceMode) setState(() {});
      });
    _refresh();
  }

  static Duration _transitionDurationFor(MinusOneLyricStyle style) =>
      switch (style) {
        MinusOneLyricStyle.particleMorph => const Duration(milliseconds: 860),
        MinusOneLyricStyle.glyphCloud3d => const Duration(milliseconds: 780),
        _ => const Duration(milliseconds: 520),
      };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = isLifecycleVisible(state);
    if (resumed == _resumed) return;
    _resumed = resumed;
    _refresh(reset: resumed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    final lowPower = SurfaceStyle.of(context).lowPower;
    if (enabled == _tickersEnabled && lowPower == _lowPower) return;
    final tickerChanged = enabled != _tickersEnabled;
    _tickersEnabled = enabled;
    _lowPower = lowPower;
    _refresh(reset: tickerChanged && enabled);
  }

  @override
  void didUpdateWidget(SpatialLyricsView old) {
    super.didUpdateWidget(old);
    final trackChanged = widget.media['title'] != old.media['title'] ||
        widget.media['artist'] != old.media['artist'] ||
        widget.media['source'] != old.media['source'] ||
        widget.style != old.style;
    if (trackChanged) {
      _hasParsedSource = false;
      _rawTimeline = null;
      _rawLyrics = '';
      _payload = '';
      _lyrics = const Lyrics([]);
      _timeline = LyricTimeline.empty;
      _playbackClock.reset();
      _suppressedLiveLine = '';
      _positionMs = 0;
      _positionNotifier.value = 0;
      _active = -1;
      _retiringIdx = -1;
      _retiringText = '';
      _retireBaseU = 0.94;
      _outgoingIdx = -1;
      _particleCache.clear();
      _fallbackCache.clear();
      _samplingInFlight.clear();
      _tokenCache.clear();
      _glyphLayoutCache.clear();
      _sentenceFontCache.clear();
      _transitionCtrl.duration = _transitionDurationFor(widget.style);
      _transitionCtrl.value = 1.0;
      _shiftCtrl.value = 1.0;
      _sentenceA = 0;
      _shiftFrom = 0;
      _shiftTo = 0;
    }
    _refresh(reset: trackChanged);
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
    _timerPeriod = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
    _positionNotifier.dispose();
    _transitionCtrl.dispose();
    _shiftCtrl.dispose();
    super.dispose();
  }

  String _signature(LyricTimeline timeline, String raw) {
    final title = widget.media['title']?.toString() ?? '';
    final artist = widget.media['artist']?.toString() ?? '';
    final source = widget.media['lyricsSource']?.toString() ?? '';
    final label = widget.media['lyricTimelineLabel']?.toString() ?? '';
    final body = timeline.lines.isEmpty
        ? 'raw:${raw.length}:${raw.hashCode}'
        : 'T${timeline.lines.length}@${timeline.lines.first.timeMs}'
            '-${timeline.lines.last.timeMs}:${timeline.lines.first.text.hashCode}'
            '${timeline.lines.last.text.hashCode}:w${timeline.hasWordTiming ? 1 : 0}';
    return '$title|$artist|$source|$label|$body';
  }

  void _refresh({bool reset = false}) {
    final rawTimeline = widget.media['lyricTimeline'];
    final raw = widget.media['lyrics'] is String
        ? widget.media['lyrics'] as String
        : '';
    var changed = false;
    if (!_hasParsedSource ||
        reset ||
        (!identical(rawTimeline, _rawTimeline) &&
            rawTimeline != _rawTimeline) ||
        raw != _rawLyrics) {
      _hasParsedSource = true;
      _rawTimeline = rawTimeline;
      _rawLyrics = raw;
      final timeline = LyricTimeline.parse(rawTimeline);
      final next = _signature(timeline, raw);
      changed = _payload != next;
      if (changed) {
        _payload = next;
        _timeline = timeline;
        _lyrics = timeline.lines.isEmpty
            ? Lyrics.parse(raw)
            : Lyrics.fromTimeline(timeline);
        _suppressedLiveLine = '';
        _active = -1;
        _retiringIdx = -1;
        _retiringText = '';
        _retireBaseU = 0.94;
        _outgoingIdx = -1;
        _shiftCtrl.value = 1.0;
        _sentenceA = 0;
        _shiftFrom = 0;
        _shiftTo = 0;
      }
    }
    if (!_tickersEnabled || !_resumed) {
      _stopTimer();
      return;
    }
    _updateLine(reset: reset, documentChanged: changed);
    final live = _lyrics.timed &&
        widget.media['playing'] == true &&
        widget.media['positionKnown'] == true;
    if (live) {
      final highFreq = _timeline.hasWordTiming ||
          widget.style == MinusOneLyricStyle.glyphCloud3d ||
          widget.style == MinusOneLyricStyle.particleMorph;
      final period = highFreq
          ? Duration(milliseconds: _lowPower ? 56 : 33)
          : const Duration(milliseconds: 220);
      if (_timer == null || _timerPeriod != period) {
        _stopTimer();
        _timerPeriod = period;
        _timer = Timer.periodic(period, (_) {
          _clockSec += period.inMilliseconds / 1000.0;
          _updateLine();
        });
      }
    } else {
      _stopTimer();
    }
  }

  int _currentNowMs() =>
      widget.nowMs?.call() ?? DateTime.now().millisecondsSinceEpoch;

  void _updateLine({bool reset = false, bool documentChanged = false}) {
    final timeline = MediaTimeline.fromJson(widget.media);
    final sample = _playbackClock.sample(
      timeline,
      nowMs: _currentNowMs(),
      trackSignature: lyricTrackSignature(widget.media),
      lyricSignature: _payload,
      forceReset: reset,
    );
    final pos = sample.positionMs;
    final effectiveReset = reset || documentChanged || sample.backwardSeek;
    final liveLine = widget.media['lyricLine']?.toString().trim() ?? '';
    if (reset) {
      _suppressedLiveLine = '';
    } else if (sample.backwardSeek) {
      _suppressedLiveLine = liveLine;
    } else if (_suppressedLiveLine.isNotEmpty &&
        liveLine != _suppressedLiveLine) {
      _suppressedLiveLine = '';
    }
    final next = resolveLyricActiveLine(
      lyrics: _lyrics,
      timelineKnown: timeline.known,
      positionMs: pos,
      liveLine: liveLine,
      currentActive: _active,
      allowBackward: effectiveReset,
      hasWordTiming: _timeline.hasWordTiming,
      suppressedLiveLine: _suppressedLiveLine,
    );
    final lineChanged = next != _active;
    final continuousStyle = widget.style == MinusOneLyricStyle.glyphCloud3d ||
        widget.style == MinusOneLyricStyle.particleMorph;
    final needsContinuousTick = (_timeline.hasWordTiming || continuousStyle) &&
        (next >= 0 || widget.style == MinusOneLyricStyle.particleMorph) &&
        (pos != _positionMs || continuousStyle);
    if (!lineChanged && !needsContinuousTick && !effectiveReset) return;
    if (!mounted) return;

    if (!lineChanged && !effectiveReset && !continuousStyle) {
      // spatial3d karaoke tick: only notify active SoftKaraokeLine.
      _positionMs = pos;
      _positionNotifier.value = pos;
      return;
    }

    if (effectiveReset &&
        (widget.style == MinusOneLyricStyle.glyphCloud3d ||
            widget.style == MinusOneLyricStyle.particleMorph)) {
      _retiringIdx = -1;
      _retiringText = '';
      _retireBaseU = 0.94;
      _transitionCtrl.value = 1;
    } else if (lineChanged &&
        _active >= 0 &&
        _active < _lyrics.lines.length &&
        (widget.style == MinusOneLyricStyle.glyphCloud3d ||
            widget.style == MinusOneLyricStyle.particleMorph)) {
      _retiringIdx = _active;
      _retiringText = _lyrics.lines[_active].text.trim();
      // Particle exit must continue from the progress actually on screen.
      // Clamping the high end (previously 0.96) rewound a nearly finished
      // line and made the tail hitch, shake, then vanish.
      _retireBaseU = widget.style == MinusOneLyricStyle.particleMorph
          ? math
              .max(0.45, _particleLineU(_active, pos))
              .clamp(0.45, particleMorphExitU)
          : _lineProgress(_active).clamp(0.45, 0.96);
      _transitionCtrl.duration = _transitionDurationFor(widget.style);
      if (!MediaQuery.disableAnimationsOf(context)) {
        _transitionCtrl.forward(from: 0);
      } else {
        _transitionCtrl.value = 1;
      }
    }
    if (_isSentenceMode) {
      _stepSentenceCorridor(next, reset: effectiveReset);
    }

    setState(() {
      _active = next;
      _positionMs = pos;
    });
    _positionNotifier.value = pos;
  }

  /// 整句 3D 换句：整叠沿行坐标上推一格，从当前值平滑推进到新句。
  /// 跳播、复位或系统关闭动效时直接落位，不在中间行上闪一下。
  void _stepSentenceCorridor(int next, {required bool reset}) {
    final from = _active;
    final reduce = !mounted || MediaQuery.disableAnimationsOf(context);
    final jump =
        reset || reduce || from < 0 || next < 0 || (next - from).abs() > 2;
    _shiftFrom = _shiftTo = (next < 0 ? 0 : next).toDouble();
    if (jump) {
      _shiftCtrl.value = 1.0;
      _outgoingIdx = -1;
    } else {
      _outgoingIdx = from;
      _shiftFrom = _sentenceA;
      _shiftCtrl.forward(from: 0);
    }
  }

  double _lineProgress(int index) {
    if (index < 0 || index >= _lyrics.lines.length) return 0;
    if (_lyrics.lines.length == 1) return 0.5;
    final start = _lyrics.lines[index].timeMs;
    if (start == null) return 0.45;
    final end = index + 1 < _lyrics.lines.length &&
            _lyrics.lines[index + 1].timeMs != null
        ? _lyrics.lines[index + 1].timeMs!
        : (start + 4000);
    final span = math.max(1200, math.min(9000, end - start));
    return ((_positionMs - start) / span).clamp(0.0, 0.999);
  }

  int _particleLineSpan(int index) {
    if (index < 0 || index >= _lyrics.lines.length) return 4000;
    final start = _lyrics.lines[index].timeMs;
    if (start == null) return 4000;
    final nextStart = index + 1 < _lyrics.lines.length
        ? _lyrics.lines[index + 1].timeMs
        : null;
    final gap = nextStart != null && nextStart > start ? nextStart - start : 0;
    if (_timeline.lines.length == _lyrics.lines.length &&
        _timeline.lines[index].durationMs > 0) {
      final dur = math.max(1200, _timeline.lines[index].durationMs);
      return gap > 0 ? math.min(dur, math.max(1200, gap)) : math.min(dur, 9000);
    }
    if (gap > 0 && gap <= 6500) return math.max(1200, gap);
    final est = (_lyrics.lines[index].text.trim().runes.length * 260)
        .clamp(2600, 6000);
    return gap > 0 ? math.min(est, math.max(1200, gap)) : est;
  }

  double _particleSignedU(int index, [int? positionMs]) {
    if (index < 0 || index >= _lyrics.lines.length) return 0;
    final start = _lyrics.lines[index].timeMs;
    if (start == null) return 0.45;
    final span = _particleLineSpan(index);
    final pos = positionMs ?? _positionMs;
    return ((pos - start) / span).clamp(-1.0, particleMorphExitU);
  }

  /// Particle-morph progress. Unlike [_lineProgress], this is allowed to run
  /// past the line boundary so the last glyphs can finish leaving. The shared
  /// helper stays capped at 0.999 because glyph-cloud token indexing assumes it.
  double _particleLineU(int index, [int? positionMs]) {
    if (index < 0 || index >= _lyrics.lines.length) return 0;
    if (_lyrics.lines[index].timeMs == null) return 0.45;
    return _particleSignedU(index, positionMs).clamp(0.0, particleMorphExitU);
  }

  static double _hash01(int a, int b) {
    final v = math.sin((a + 1) * 31.7 + (b + 1) * 17.3) * 43758.5453;
    return v - v.floorToDouble();
  }

  List<LyricLine> _resolvedLines() {
    final liveLine = widget.media['lyricLine']?.toString().trim() ?? '';
    return _lyrics.lines.isNotEmpty
        ? _lyrics.lines
        : (liveLine.isNotEmpty
            ? [
                if ((widget.media['lyricPrevious']?.toString().trim() ?? '')
                    .isNotEmpty)
                  LyricLine(widget.media['lyricPrevious'].toString().trim()),
                LyricLine(liveLine),
                if ((widget.media['lyricNext']?.toString().trim() ?? '')
                    .isNotEmpty)
                  LyricLine(widget.media['lyricNext'].toString().trim()),
              ]
            : const <LyricLine>[]);
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final lines = _resolvedLines();
    if (lines.isEmpty) {
      return const SizedBox.shrink();
    }

    final activeIdx = _lyrics.lines.isNotEmpty
        ? (_active < 0 ? 0 : _active.clamp(0, lines.length - 1))
        : (lines.length >= 2 &&
                (widget.media['lyricPrevious']?.toString().trim() ?? '')
                    .isNotEmpty
            ? 1
            : 0);

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final h = box.maxHeight;
        if (w <= 0 || h <= 0) return const SizedBox.shrink();
        return switch (widget.style) {
          MinusOneLyricStyle.standard =>
            _buildSentenceSpatial(s, w, h, lines, activeIdx, corridor: false),
          MinusOneLyricStyle.spatial3d =>
            _buildSentenceSpatial(s, w, h, lines, activeIdx, corridor: true),
          MinusOneLyricStyle.glyphCloud3d =>
            _buildGlyphWave(s, w, h, lines, activeIdx),
          MinusOneLyricStyle.particleMorph =>
            _buildParticleMorph(s, w, h, lines, activeIdx),
        };
      },
    );
  }

  // ── 样式零 / 样式一：标准居中（环幕景深栈）与 整句 3D（斜深弧廊）────────────
  // 标准居中（corridor=false）：居中对称景深栈，上下行向后收拢、无横向偏移。
  // 整句 3D（corridor=true）：非对称 S 型斜深弧廊，未唱句从右后方弧形旋入、
  // 唱过句向左上方退隐，采用 rotateY 偏航 + 三层景深虚化，保持竖笔端正无斜体伪影。
  Widget _buildSentenceSpatial(
    SurfaceStyle s,
    double w,
    double h,
    List<LyricLine> lines,
    int activeIdx, {
    required bool corridor,
  }) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final topPad = _stageTopPad;
    final usableH = math.max(120.0, h - topPad);
    final centerY = topPad + usableH * (corridor ? .44 : .48);
    final boxW =
        corridor ? math.min(w * .78, Design.px(1480)) : math.min(w * .84, Design.px(1660));
    final baseFont = math.min(Design.px(70), usableH * .17);
    final unit = Design.px(1);
    final a = reduce ? activeIdx.toDouble() : _sentenceA;
    final family = DefaultTextStyle.of(context).style;
    final backdrop = (s.dark ? Colors.black : Colors.white)
        .withValues(alpha: s.dark ? .58 : .76);
    final keyPrefix = corridor ? 'spatial' : 'standard';

    final children = <Widget>[];
    // 焦平面上的一层柔光：把视线收到当前句，也让歌词和壁纸隔开。
    children.add(Positioned(
      left: (w - boxW) / 2,
      top: centerY - baseFont * 1.8,
      width: boxW,
      height: baseFont * 3.6,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              radius: .62,
              colors: [
                s.accent.withValues(alpha: s.dark ? .15 : .09),
                s.accent.withValues(alpha: s.dark ? .05 : .03),
                Colors.transparent,
              ],
              stops: const [0, .5, 1],
            ),
          ),
        ),
      ),
    ));

    final span = corridor ? 2.8 : 3.9;
    final first = math.max(0, (a - span).ceil());
    final last = math.min(lines.length - 1, (a + span).floor());
    // 由远及近绘制：近的行盖在远的行上，和真实遮挡一致。
    final rowOrder = [for (var i = first; i <= last; i++) i]
      ..sort((p, q) => (q - a).abs().compareTo((p - a).abs()));
    for (final i in rowOrder) {
      final z = i - a;
      final text = lines[i].text;
      final fontPx = _fittedSentenceFont(text, family, baseFont, boxW);
      final rowH = fontPx * 1.18;

      final double scale;
      final double dx;
      final double dy;
      final double opacity;
      final double blur;
      final Matrix4 rowTransform;
      if (corridor) {
        final pose = corridorPose(z);
        scale = pose.scale;
        dx = pose.dx * unit;
        dy = pose.dy * unit;
        opacity = pose.opacity;
        blur = pose.blur;
        rowTransform = spatialLyricAffineMatrix(scale: scale, ry: pose.yaw);
      } else {
        final pose = sentencePose(z);
        scale = pose.scale;
        dx = 0;
        dy = pose.dy * unit;
        opacity = pose.opacity * (z < 0 ? .84 : 1);
        blur = pose.blur;
        rowTransform = spatialLyricAffineMatrix(scale: scale, rx: pose.tilt);
      }

      final rowTop = centerY + dy - rowH / 2;
      final alpha = opacity * _edgeFade(rowTop, rowTop + rowH, topPad, h);
      if (alpha <= .004) continue;
      final isFocus = z.abs() < .5;
      final glow = _lyricClamp01(1 - z.abs() * 2.2);
      final baseStyle = family.merge(TextStyle(
        fontSize: fontPx,
        height: 1.18,
        fontWeight: FontWeight.w700,
        color: (isFocus ? s.tintedText : s.text)
            .withValues(alpha: (isFocus ? 1 : .9) * alpha),
        shadows: [
          Shadow(
            color: backdrop.withValues(alpha: backdrop.a * alpha),
            blurRadius: 16,
            offset: const Offset(0, 2),
          ),
          if (glow > .01) ...[
            Shadow(
                color: s.accent.withValues(alpha: .34 * glow * alpha),
                blurRadius: 26),
            Shadow(
                color: s.accent.withValues(alpha: .12 * glow * alpha),
                blurRadius: 7),
          ],
        ],
      ));

      final timelineLine =
          i < _timeline.lines.length ? _timeline.lines[i] : null;
      // 当前句与正在离开的句子保留逐字擦除；离开时进度已走到句尾，整句是唱完色。
      final karaoke = (i == activeIdx || i == _outgoingIdx) &&
          timelineLine != null &&
          timelineLine.wordTimed &&
          timelineLine.text.trim() == text.trim();
      final Widget label;
      if (karaoke) {
        label = ValueListenableBuilder<int>(
          valueListenable: _positionNotifier,
          builder: (context, posMs, _) {
            final fill = timelineLine.wordFillAt(posMs);
            final unsung = s.text.withValues(alpha: .5 * alpha);
            if (fill.completed.isEmpty && fill.currentWord.isEmpty) {
              // 还没开口时保留投影：SoftKaraokeLine 的未唱分支会连投影一起丢掉，
              // 第一个字一开口投影才冒出来，会闪一下。
              return Text(l10n(text),
                key: ValueKey('$keyPrefix-lyric-line-$i'),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: baseStyle.copyWith(color: unsung),
              );
            }
            return SoftKaraokeLine(
              textKey: ValueKey('$keyPrefix-lyric-line-$i'),
              text: text,
              completed: fill.completed,
              currentWord: fill.currentWord,
              wordProgress01: fill.wordProgress01,
              style: baseStyle,
              sungColor: s.tintedText.withValues(alpha: alpha),
              unsungColor: unsung,
              textAlign: TextAlign.center,
            );
          },
        );
      } else {
        label = Text(l10n(text),
          key: ValueKey('$keyPrefix-lyric-line-$i'),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style:
              baseStyle.copyWith(color: s.text.withValues(alpha: .9 * alpha)),
        );
      }

      Widget row =
          SizedBox(width: boxW, height: rowH, child: Center(child: label));
      row = Transform(
        alignment: Alignment.center,
        transform: rowTransform,
        child: row,
      );
      final sigma = blur * unit;
      if (!_lowPower && sigma > .15) {
        // 景深虚化放在缩放之外，模糊半径按屏幕像素算；远处的行内容不变，
        // 单独隔一层 repaint boundary，当前句逐字重绘时不跟着重画。
        row = ImageFiltered(
          imageFilter: ui.ImageFilter.blur(
              sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal),
          child: RepaintBoundary(child: row),
        );
      }
      children.add(Positioned(
        key: ValueKey('$keyPrefix-pos-$_payload-$i'),
        left: (w - boxW) / 2 + dx,
        top: rowTop,
        width: boxW,
        height: rowH,
        child: row,
      ));
    }

    return GestureDetector(
      key: corridor
          ? const ValueKey('minus1-spatial-lyrics')
          : const ValueKey('minus1-hero-lyrics'),
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTapLyric,
      child: Semantics(
        label: l10n(lines[activeIdx].text),
        excludeSemantics: true,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: children,
        ),
      ),
    );
  }

  /// 编辑态胶囊悬浮在内容区上方，不再把歌词往下挤。
  double get _stageTopPad => Design.px(12);

  /// 舞台上下沿各留一段渐隐，行走到边上不会硬切。
  static double _edgeFade(
      double top, double bottom, double stageTop, double stageH) {
    final fade = math.min(Design.px(40), stageH * .12);
    final intoTop = ((top - stageTop) / fade).clamp(0.0, 1.0);
    final intoBottom = ((stageH - bottom) / fade).clamp(0.0, 1.0);
    return math.min(intoTop, intoBottom);
  }

  /// 整句 3D 的行永远是单行：放不下就整体缩字号（最小 36px）。
  /// 中途换行会让同一句在走廊里变高，行距随之上跳。
  double _fittedSentenceFont(
      String text, TextStyle family, double baseFont, double boxW) {
    final scaler = MediaQuery.textScalerOf(context);
    final key =
        '$text|${boxW.round()}|${baseFont.round()}|${scaler.scale(100).round()}';
    final cached = _sentenceFontCache[key];
    if (cached != null) return cached;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: family.merge(TextStyle(
            fontSize: baseFont, fontWeight: FontWeight.w700, height: 1.18)),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
      textWidthBasis: TextWidthBasis.longestLine,
    )..layout();
    final natural = painter.width;
    painter.dispose();
    var font = baseFont;
    if (natural > boxW && natural > 0) {
      font = math.max(
          math.min(Design.px(36), baseFont), baseFont * boxW / natural);
    }
    if (_sentenceFontCache.length > 48) _sentenceFontCache.clear();
    _sentenceFontCache[key] = font;
    return font;
  }

  // ── 样式二：逐字 3D 立体声浪 ──────────────────────────────────────────────
  // 一句词按阅读顺序排成一到两行、全句一个字号。入场时字从左到右依次从平躺翻起
  // 立正；演唱位置是一道向镜头鼓起的立体波——正唱的字放大、上浮、加亮，两侧的
  // 字跟着曲面转向；整句唱完后字再依次倒回去淡出。
  List<_GlyphToken> _tokensFor(String line) =>
      _tokenCache.putIfAbsent(line, () => _tokenizeGlyphs(line));

  /// 逐字 3D 的词元：中日韩一字一枚，拉丁文与数字按单词成枚，标点不上屏。
  /// [start] 是词元在原句里的起始下标，用来对齐逐字时间轴。
  static List<_GlyphToken> _tokenizeGlyphs(String line) {
    final body = line.trimLeft();
    final lead = line.length - body.length;
    final tokens = <_GlyphToken>[];
    var word = StringBuffer();
    var wordStart = 0;
    var offset = lead;
    void flushWord() {
      if (word.isEmpty) return;
      tokens.add(_GlyphToken(word.toString(), wordStart));
      word = StringBuffer();
    }

    for (final rune in body.trimRight().runes) {
      if (_isGlyphWordRune(rune)) {
        if (word.isEmpty) wordStart = offset;
        word.writeCharCode(rune);
      } else {
        flushWord();
        if (_isGlyphStandaloneRune(rune)) {
          tokens.add(_GlyphToken(String.fromCharCode(rune), offset));
        }
      }
      offset += rune > 0xFFFF ? 2 : 1;
    }
    flushWord();
    return tokens.length > glyphTokenCap
        ? tokens.sublist(0, glyphTokenCap)
        : tokens;
  }

  /// 把一行词元排成一到两行并定出每枚词元的中心：
  /// 1. 基准字号一行放得下 → 直接排；
  /// 2. 放不下 → 整体缩字号再试，尽量保住一行；
  /// 3. 最小字号仍放不下 → 在宽度最接近对半处断成两行，字号回到可读大小；
  ///    两行都放不下的超长句丢掉第二行尾部放不下的词元。
  _GlyphLayout _layoutGlyphLine(
      String text, List<_GlyphToken> tokens, double maxW, double baseFont) {
    final key = '$text|${maxW.round()}|${baseFont.round()}';
    final cached = _glyphLayoutCache[key];
    if (cached != null) return cached;
    if (_glyphLayoutCache.length > 12) _glyphLayoutCache.clear();

    final scaler = MediaQuery.textScalerOf(context);
    final family = DefaultTextStyle.of(context).style;
    double measure(_GlyphToken token, double font) {
      final painter = TextPainter(
        text: TextSpan(
          text: token.text,
          style: family.merge(TextStyle(
              fontSize: font, fontWeight: FontWeight.w700, height: 1)),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    // 原句里两枚词元之间隔着空格或被丢掉的标点时留一个词距。
    final wordGap = List<bool>.generate(
        tokens.length,
        (i) =>
            i > 0 &&
            tokens[i].start > tokens[i - 1].start + tokens[i - 1].text.length);
    double gapBefore(int i, double font) =>
        i == 0 ? 0 : font * (wordGap[i] ? .25 : .06);

    double rowWidth(List<double> widths, int start, int end, double font) {
      var sum = 0.0;
      for (var i = start; i < end; i++) {
        sum += widths[i] * glyphSlot + (i > start ? gapBefore(i, font) : 0);
      }
      return sum;
    }

    int balancedSplit(List<double> widths, int count, double font) {
      var bestSplit = math.max(1, count - 1);
      var bestCost = double.infinity;
      for (var k = 1; k < count; k++) {
        final cost =
            (rowWidth(widths, 0, k, font) - rowWidth(widths, k, count, font))
                    .abs() -
                (wordGap[k] ? font : 0);
        if (cost < bestCost) {
          bestCost = cost;
          bestSplit = k;
        }
      }
      return bestSplit;
    }

    final minFont = math.min(Design.px(28), baseFont);
    var kept = tokens.length;
    var font = baseFont;
    var widths = [for (final t in tokens) measure(t, font)];
    var split = tokens.length;
    if (rowWidth(widths, 0, kept, font) > maxW) {
      font =
          math.max(minFont, baseFont * maxW / rowWidth(widths, 0, kept, font));
      widths = [for (final t in tokens) measure(t, font)];
    }
    if (rowWidth(widths, 0, kept, font) > maxW) {
      font = math.max(minFont, baseFont * .74);
      widths = [for (final t in tokens) measure(t, font)];
      for (var attempt = 0; attempt < 4; attempt++) {
        split = balancedSplit(widths, kept, font);
        final widest = math.max(rowWidth(widths, 0, split, font),
            rowWidth(widths, split, kept, font));
        if (widest <= maxW) break;
        final shrunk = math.max(minFont, font * maxW / widest);
        if (shrunk >= font - .5) break;
        font = shrunk;
        widths = [for (final t in tokens) measure(t, font)];
      }
      if (rowWidth(widths, split, kept, font) > maxW) {
        while (kept > 1 && rowWidth(widths, split, kept, font) > maxW) {
          kept--;
        }
        split = balancedSplit(widths, kept, font);
      }
    }

    final rowCount = split < kept ? 2 : 1;
    final rowHeight = font * glyphRowHeight;
    final rowGap = font * .18;
    final centers = <Offset>[];
    void placeRow(int start, int end, int row) {
      var x = -rowWidth(widths, start, end, font) / 2;
      final y = rowCount == 1
          ? 0.0
          : (row == 0 ? -(rowHeight + rowGap) / 2 : (rowHeight + rowGap) / 2);
      for (var i = start; i < end; i++) {
        x += widths[i] * glyphSlot / 2;
        centers.add(Offset(x, y));
        x += widths[i] * glyphSlot / 2 +
            (i + 1 < end ? gapBefore(i + 1, font) : 0);
      }
    }

    if (rowCount == 1) {
      placeRow(0, kept, 0);
    } else {
      placeRow(0, split, 0);
      placeRow(split, kept, 1);
    }
    final layout = _GlyphLayout(
      tokens: tokens.sublist(0, kept),
      fontPx: font,
      widths: widths.sublist(0, kept),
      centers: centers,
    );
    _glyphLayoutCache[key] = layout;
    return layout;
  }

  Widget _buildGlyphWave(
    SurfaceStyle s,
    double w,
    double h,
    List<LyricLine> lines,
    int activeIdx,
  ) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final topPad = _stageTopPad;
    final usableH = math.max(120.0, h - topPad);
    final lineY = topPad + usableH * .42;
    final maxW = math.min(w * .86, Design.px(1680));
    final baseFont = math.min(Design.px(78), usableH * .2);
    final family = DefaultTextStyle.of(context).style;
    final backdrop = (s.dark ? Colors.black : Colors.white)
        .withValues(alpha: s.dark ? .55 : .78);
    final transMs =
        _transitionCtrl.duration?.inMilliseconds.toDouble() ?? 780.0;
    final transT = reduce ? 1.0 : _transitionCtrl.value;
    final text = lines[activeIdx].text;
    final layout = _layoutGlyphLine(text, _tokensFor(text), maxW, baseFont);

    List<Shadow> shadowsFor(double alpha,
            {double lift = 0, bool glow = false}) =>
        [
          Shadow(
            color: backdrop.withValues(alpha: backdrop.a * alpha),
            blurRadius: 14,
            offset: const Offset(0, 2),
          ),
          // 上浮的字在下方投出更散的影子，是「离开画面」的深度线索。
          if (lift > .02)
            Shadow(
              color: Colors.black
                  .withValues(alpha: (s.dark ? .42 : .2) * lift * alpha),
              offset: Offset(0, layout.fontPx * .16 * lift),
              blurRadius: layout.fontPx * .3 * lift,
            ),
          if (glow && !_lowPower) ...[
            Shadow(
                color: s.accent.withValues(alpha: .62 * alpha), blurRadius: 30),
            Shadow(
                color: s.accent.withValues(alpha: .3 * alpha), blurRadius: 9),
          ],
        ];

    Widget tile(
      int lineNo,
      int index,
      _GlyphToken token,
      _GlyphLayout lineLayout,
      double spreadScale,
      Matrix4 matrix,
      double alpha,
      Color color,
      List<Shadow> shadows,
    ) {
      final center = lineLayout.centers[index];
      final tileW = lineLayout.widths[index] * glyphSlot;
      final tileH = lineLayout.fontPx * glyphTileHeight;
      return Positioned(
        key: ValueKey('glyph-node-$lineNo-$index'),
        left: w / 2 + center.dx * spreadScale - tileW / 2,
        top: lineY + center.dy - tileH / 2,
        width: tileW,
        height: tileH,
        child: Transform(
          // 绕字底附近翻转：字像从桌面上立起来，而不是绕自身中心打转。
          alignment: const Alignment(0, .42),
          transform: matrix,
          child: Center(
            child: Text(l10n(token.text),
              key: ValueKey('glyph-char-$lineNo-$index'),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: family.merge(TextStyle(
                fontSize: lineLayout.fontPx,
                height: 1,
                fontWeight: FontWeight.w700,
                color: color.withValues(alpha: color.a * alpha),
                shadows: shadows,
              )),
            ),
          ),
        ),
      );
    }

    final children = <Widget>[];
    final handingOver =
        _retiringIdx >= 0 && _retiringIdx != activeIdx && transT < .999;
    final whisperOffsetY = Design.px(116);
    final lineProg = _lineProgress(activeIdx);

    // 0) 远景下一句预告：安静浮在下方深景，句末轻微唤醒，交替下半程平滑淡入。
    if (activeIdx + 1 < lines.length) {
      final nextText = lines[activeIdx + 1].text.trim();
      if (nextText.isNotEmpty) {
        final whisperReveal =
            handingOver ? _lyricClamp01((transT - .35) / .55) : 1.0;
        final wake = lineProg > .78 ? (lineProg - .78) / .22 : 0.0;
        final whisperAlpha = whisperReveal * (.34 + wake * .16);
        if (whisperAlpha > .01) {
          final whisperFont = baseFont * (.46 + wake * .03);
          final whisperTop =
              lineY + whisperOffsetY - wake * Design.px(10) - whisperFont * .6;
          Widget whisper = Text(l10n(nextText),
            key: ValueKey('glyph-whisper-${activeIdx + 1}'),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: family.merge(TextStyle(
              fontSize: whisperFont,
              fontWeight: FontWeight.w600,
              letterSpacing: .4,
              color: s.text.withValues(alpha: whisperAlpha),
              shadows: [
                Shadow(
                  color: backdrop.withValues(alpha: backdrop.a * whisperAlpha),
                  blurRadius: 12,
                  offset: const Offset(0, 2),
                ),
              ],
            )),
          );
          final whisperSigma = (1.6 - wake * .6) * Design.px(1);
          if (!_lowPower && whisperSigma > .2) {
            whisper = ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: whisperSigma,
                sigmaY: whisperSigma,
                tileMode: TileMode.decal,
              ),
              child: whisper,
            );
          }
          children.add(Positioned(
            key: ValueKey('glyph-whisper-slot-${activeIdx + 1}'),
            left: (w - maxW) / 2,
            top: whisperTop,
            width: maxW,
            child: Center(child: whisper),
          ));
        }
      }
    }

    // 1) 本句消失（退场行）：从左到右逐字向后仰倒、上漂退入深景并淡出。
    if (handingOver && _retiringText.isNotEmpty) {
      final done = _layoutGlyphLine(
          _retiringText, _tokensFor(_retiringText), maxW, baseFont);
      final staggerOut = math.min(18.0, 220 / math.max(1, done.tokens.length));
      for (var i = 0; i < done.tokens.length; i++) {
        final raw = _lyricClamp01((transT * transMs - i * staggerOut) / 460);
        if (raw >= .999) continue;
        final e = _glyphEaseInOut(raw);
        final alpha = 1 - e;
        if (alpha <= .008) continue;
        final sc = 1 - e * .26;
        children.add(tile(
          _retiringIdx,
          i,
          done.tokens[i],
          done,
          1.0,
          spatialLyricAffineMatrix(
            dy: -e * done.fontPx * .65,
            scale: sc,
            rx: e * .96,
            ry: -e * .24,
          ),
          alpha,
          s.text.withValues(alpha: .9),
          shadowsFor(alpha),
        ));
      }
    }

    if (layout.tokens.isEmpty) {
      // 整句只有标点：原样居中显示，不拆词元。
      children.add(Center(
        child: Text(l10n(text),
          key: ValueKey('spatial-lyric-line-$activeIdx'),
          maxLines: 1,
          textAlign: TextAlign.center,
          style: family.merge(TextStyle(
            fontSize: baseFont,
            fontWeight: FontWeight.w700,
            color: s.text,
          )),
        ),
      ));
    }

    // 2) 当前句（含交替升起）：从远景预告位沿 3D 弧线升至中心，字元依次翻立为雕塑波。
    final enterLineE = handingOver
        ? Curves.easeOutCubic.transform(_lyricClamp01(transT / .78))
        : 1.0;
    final lineDy = (1 - enterLineE) * whisperOffsetY;
    final lineScale = .72 + enterLineE * .28;
    final n = layout.tokens.length;
    final timelineLine =
        activeIdx < _timeline.lines.length ? _timeline.lines[activeIdx] : null;
    final cursor = timelineLine != null &&
            timelineLine.wordTimed &&
            timelineLine.text.trim() == text.trim()
        ? glyphTokenCursor([for (final t in layout.tokens) t.text.length],
            glyphFilledChars(timelineLine.wordFillAt(_positionMs)))
        : lineProg * n;
    final staggerIn = math.min(24.0, 260 / math.max(1, n));
    final lifts = [for (var i = 0; i < n; i++) glyphWaveBump(i - cursor)];
    // 鼓起的字画在上面；一样平时按阅读顺序，保证每帧叠放稳定。
    final order = List<int>.generate(n, (i) => i)
      ..sort((p, q) {
        final byLift = lifts[p].compareTo(lifts[q]);
        return byLift != 0 ? byLift : p.compareTo(q);
      });
    for (final i in order) {
      final token = layout.tokens[i];
      final d = i - cursor;
      final lift = lifts[i];
      final waveReady = !handingOver || transT > .52;
      final isSinging = waveReady && d > -1 && d <= 0 && cursor < n;
      final isSung = waveReady && d <= -1;
      final charRaw = handingOver
          ? _lyricClamp01((transT * transMs - 60 - i * staggerIn) / 420)
          : 1.0;
      final charEased = glyphEaseOutBack(charRaw);
      final alpha =
          _lyricClamp01(charRaw * 2.2) * (.42 + .58 * enterLineE);
      final waveArc =
          math.sin(i * .65 + _clockSec * 2.2) * layout.fontPx * .075;
      final depthScale = .94 + math.cos(i * .7) * .04;
      final scale = lineScale *
          (depthScale + .38 * lift * enterLineE) *
          (.88 + .12 * charEased);
      final dy = lineDy +
          (waveArc - layout.fontPx * .22 * lift) * enterLineE +
          (1 - charRaw) * layout.fontPx * .14;
      final rx = -(1 - charEased) * .80 +
          (1 - lift) * math.sin(i * .9) * .12 * enterLineE;
      final ry = 1.25 * glyphWaveTurn * glyphWaveSlope(d) * charEased;
      final matrix = spatialLyricAffineMatrix(
        dy: dy,
        scale: scale,
        rx: rx,
        ry: ry,
      );
      final color = isSinging
          ? Color.lerp(s.tintedText, s.accent, s.dark ? .42 : .22)!
          : (isSung ? s.text : s.text.withValues(alpha: .46));
      children.add(tile(
        activeIdx,
        i,
        token,
        layout,
        lineScale,
        matrix,
        alpha,
        color,
        shadowsFor(alpha, lift: lift * enterLineE, glow: isSinging),
      ));
    }

    return GestureDetector(
      key: const ValueKey('minus1-glyph-cloud-lyrics'),
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTapLyric,
      child: Semantics(
        label: l10n(text),
        excludeSemantics: true,
        child: RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: children,
          ),
        ),
      ),
    );
  }

  // ── 样式三：粒子聚散（并行升降 + 下一句粒子自左向右聚拢 + 已放完字即时消散）──
  Future<void> _ensureLineSampled(
    String text,
    double heroFont,
    double stageW,
    double stageH,
    int lineSeed,
    bool lowPower,
  ) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final key = '$trimmed|${heroFont.round()}|${stageW.round()}';
    if (_particleCache.containsKey(key) || _samplingInFlight.contains(key)) {
      return;
    }
    _samplingInFlight.add(key);

    final chars = trimmed.runes.map((r) => String.fromCharCode(r)).toList();
    final n = chars.length;
    final baseStyle = TextStyle(
      fontSize: heroFont,
      fontWeight: FontWeight.w700,
      height: 1.0,
    );

    final widths = <double>[];
    var totalW = 0.0;
    for (final ch in chars) {
      final tp = TextPainter(
        text: TextSpan(text: ch, style: baseStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final cw = math.max(heroFont * 0.42, tp.width * 1.08);
      tp.dispose();
      widths.add(cw);
      totalW += cw;
    }

    final glyphs = <_GlyphMetric>[];
    final points = <_MorphParticle>[];
    var cursorX = -totalW / 2;

    final boxSize = (heroFont * 1.38).ceil().clamp(24, 160);
    final step = math.max(2, (heroFont / 15).round());
    final maxPerChar = lowPower ? 18 : 34;

    for (var charIdx = 0; charIdx < n; charIdx++) {
      final w = widths[charIdx];
      final gx = cursorX + w / 2;
      cursorX += w;
      final ch = chars[charIdx];
      glyphs.add(_GlyphMetric(ch: ch, charIdx: charIdx, totalChars: n, dx: gx));

      try {
        final recorder = ui.PictureRecorder();
        final c = Canvas(recorder);
        final tp = TextPainter(
          text: TextSpan(
            text: ch,
            style: baseStyle.copyWith(color: Colors.white),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          c,
          Offset((boxSize - tp.width) / 2, (boxSize - tp.height) / 2),
        );
        tp.dispose();
        final pic = recorder.endRecording();
        final img = await pic.toImage(boxSize, boxSize);
        pic.dispose();
        final bytes = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        img.dispose();

        if (bytes != null) {
          final rawPts = <Offset>[];
          final data = bytes.buffer.asUint8List();
          for (var py = 0; py < boxSize; py += step) {
            for (var px = 0; px < boxSize; px += step) {
              final alpha = data[(py * boxSize + px) * 4 + 3];
              if (alpha > 105) {
                rawPts.add(Offset(gx + (px - boxSize / 2), py - boxSize / 2));
              }
            }
          }
          final take = math.min(maxPerChar, rawPts.length);
          final stride = take > 0 ? rawPts.length / take : 1.0;
          for (var k = 0; k < take; k++) {
            final pt = rawPts[(k * stride).floor()];
            points.add(_makeParticle(
              pt: pt,
              charIdx: charIdx,
              totalChars: n,
              k: k,
              lineSeed: lineSeed,
              stageW: stageW,
              stageH: stageH,
            ));
          }
        }
      } catch (_) {
        // Fallback seeded points are added below if rasterization fails
      }

      if (points.where((p) => p.charIdx == charIdx).isEmpty) {
        final fallbackCount = lowPower ? 10 : 18;
        for (var k = 0; k < fallbackCount; k++) {
          final fx = gx + (_hash01(charIdx * 13 + k, 3) - 0.5) * w * 0.72;
          final fy = (_hash01(k, charIdx + 7) - 0.5) * heroFont * 0.78;
          points.add(_makeParticle(
            pt: Offset(fx, fy),
            charIdx: charIdx,
            totalChars: n,
            k: k,
            lineSeed: lineSeed,
            stageW: stageW,
            stageH: stageH,
          ));
        }
      }
    }

    _samplingInFlight.remove(key);
    _fallbackCache.remove(key);
    if (_particleCache.length > 24) {
      _particleCache.remove(_particleCache.keys.first);
    }
    _particleCache[key] = _LineParticleCache(
      heroFont: heroFont,
      glyphs: glyphs,
      points: points,
    );
    if (mounted && widget.style == MinusOneLyricStyle.particleMorph) {
      setState(() {});
    }
  }

  _MorphParticle _makeParticle({
    required Offset pt,
    required int charIdx,
    required int totalChars,
    required int k,
    required int lineSeed,
    required double stageW,
    required double stageH,
  }) {
    final angle = (_hash01(charIdx * 17 + k, lineSeed) - 0.5) * math.pi * 2;
    final dist = (0.14 + _hash01(k, charIdx + 9) * 0.24) * stageW;
    return _MorphParticle(
      charIdx: charIdx,
      totalChars: totalChars,
      dx: pt.dx,
      dy: pt.dy,
      sdx: pt.dx + math.cos(angle) * dist * 0.48,
      sdy: pt.dy + math.sin(angle) * dist * 0.34 + stageH * 0.08,
      edx: pt.dx + (math.cos(angle) * 0.66 - 0.10) * dist * 0.54,
      edy: pt.dy + (math.sin(angle) * 0.42 - 0.48) * dist * 0.44,
      size: 1.55 + _hash01(k, charIdx + 21) * 1.85,
      phase: _hash01(k, charIdx) * math.pi * 2,
      glow: _hash01(charIdx + k, 13) > 0.38,
    );
  }

  _LineParticleCache _instantFallbackCache(
    String text,
    double heroFont,
    double stageW,
    double stageH,
    int lineSeed,
  ) {
    final chars = text.trim().runes.map((r) => String.fromCharCode(r)).toList();
    final n = chars.length;
    final stepW = heroFont * 0.96;
    var cursorX = -(stepW * n) / 2;
    final glyphs = <_GlyphMetric>[];
    final points = <_MorphParticle>[];
    for (var i = 0; i < n; i++) {
      final gx = cursorX + stepW / 2;
      cursorX += stepW;
      glyphs.add(_GlyphMetric(ch: chars[i], charIdx: i, totalChars: n, dx: gx));
      for (var k = 0; k < 14; k++) {
        final fx = gx + (_hash01(i * 11 + k, 5) - 0.5) * heroFont * 0.65;
        final fy = (_hash01(k, i + 17) - 0.5) * heroFont * 0.72;
        points.add(_makeParticle(
          pt: Offset(fx, fy),
          charIdx: i,
          totalChars: n,
          k: k,
          lineSeed: lineSeed,
          stageW: stageW,
          stageH: stageH,
        ));
      }
    }
    return _LineParticleCache(
      heroFont: heroFont,
      glyphs: glyphs,
      points: points,
    );
  }

  Widget _buildParticleMorph(
    SurfaceStyle s,
    double w,
    double h,
    List<LyricLine> lines,
    int activeIdx,
  ) {
    final heroFont = (w * 0.044).clamp(Design.px(32), Design.px(74));
    if ((_lastHeroFont - heroFont).abs() > 2.0) {
      _lastHeroFont = heroFont;
    }

    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final transT = reducedMotion ? 1.0 : _transitionCtrl.value;
    final timeline = MediaTimeline.fromJson(widget.media);
    final preSong = _lyrics.lines.isNotEmpty &&
        _active < 0 &&
        _lyrics.timed &&
        timeline.known &&
        _lyrics.lines.first.timeMs != null &&
        _positionMs < _lyrics.lines.first.timeMs!;
    final u = _particleLineU(activeIdx);
    final nextIdx = activeIdx + 1 < lines.length ? activeIdx + 1 : -1;

    _LineParticleCache resolveTrackText(String text, int seed) {
      final trimmed = text.trim();
      final key = '$trimmed|${heroFont.round()}|${w.round()}';
      final cached = _particleCache[key];
      if (cached != null) return cached;
      // Trigger background high-res stroke rasterization once while serving cached fallback.
      if (!_samplingInFlight.contains(key)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _ensureLineSampled(trimmed, heroFont, w, h, seed, s.lowPower);
        });
      }
      if (_fallbackCache.length > 16) {
        _fallbackCache.remove(_fallbackCache.keys.first);
      }
      return _fallbackCache.putIfAbsent(
        key,
        () => _instantFallbackCache(trimmed, heroFont, w, h, seed),
      );
    }

    // Retiring line finishes on the 860ms clock from wherever it actually was,
    // up to [particleMorphExitU]. It does not rewind, and it does not depend
    // on the next line's length — including when there is no next line.
    final hasRetiring =
        _retiringText.isNotEmpty && _retiringIdx >= 0 && transT < 0.99;
    final retireU = _retireBaseU + transT * (particleMorphExitU - _retireBaseU);
    final activeGatherU =
        _retiringIdx < 0 ? math.max(u, 0.42) : math.max(u, transT * 0.44);

    // 下一句严格按自身时间戳计算预入场窗口，间奏/空白期不提前浮起或卡在屏幕上。
    final double? nextU = nextIdx < 0
        ? null
        : (_lyrics.timed && lines[nextIdx].timeMs != null && timeline.known
            ? _particleSignedU(nextIdx).clamp(-1.0, 0.0)
            : (u - 1.0));
    final introU = preSong ? _particleSignedU(0).clamp(-1.0, 0.0) : 0.0;

    final tracks = <_ParticleTrack>[
      if (hasRetiring)
        _ParticleTrack(
          u: retireU,
          gatherU: 1.0,
          cache: resolveTrackText(_retiringText, _retiringIdx),
        ),
      if (preSong) ...[
        if (introU >= -0.65)
          _ParticleTrack(
            u: introU,
            gatherU: introU,
            cache: resolveTrackText(lines.first.text, 0),
          ),
      ] else ...[
        if (u < particleMorphExitU)
          _ParticleTrack(
            u: u,
            gatherU: activeGatherU,
            cache: resolveTrackText(lines[activeIdx].text, activeIdx),
          ),
        if (nextIdx >= 0 && nextU != null && nextU >= -0.65)
          _ParticleTrack(
            u: nextU,
            gatherU: nextU,
            cache: resolveTrackText(lines[nextIdx].text, nextIdx),
          ),
      ],
    ];

    return GestureDetector(
      key: const ValueKey('minus1-particle-lyrics'),
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTapLyric,
      child: Semantics(
        label: l10n(lines[activeIdx].text),
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _ParticleMorphPainter(
              tracks: tracks,
              clockSec: _clockSec,
              baseColor: s.text,
              accentColor: s.tintedText,
              glowColor: s.accent,
              dark: s.dark,
              topPad: Design.px(12),
            ),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }

  Duration fadeDuration(bool reducedMotion) =>
      reducedMotion ? Duration.zero : const Duration(milliseconds: 280);
}

class _GlyphToken {
  final String text;
  final int start;
  const _GlyphToken(this.text, this.start);
}

/// 一句词排好版的结果：字号、每枚词元的排版宽度与中心。
class _GlyphLayout {
  final List<_GlyphToken> tokens;
  final double fontPx;
  final List<double> widths;

  /// 相对舞台中轴与这句中心行的偏移。
  final List<Offset> centers;
  const _GlyphLayout({
    required this.tokens,
    required this.fontPx,
    required this.widths,
    required this.centers,
  });
}

/// 整句 3D 一行的位姿。[z] 是连续行坐标：当前句为 0，还没唱到的为正（越远越小、
/// 唱过的为负），上下对称。越远越小、越虚、越淡，并向后仰——上面的行顶边朝镜头、
/// 下面的行底边朝镜头，整叠像一块把人环在中间的曲面屏。位移与虚化量按 1920
/// 画布像素给出，由调用方用 [Design.px] 换算；[tilt] 是绕 X 轴的后仰角（弧度）。
({double scale, double dy, double opacity, double blur, double tilt})
    sentencePose(double z) {
  final az = z.abs();
  final recede = 1 - 1 / (1 + .36 * az);
  return (
    scale: 1 / (1 + .56 * az),
    dy: 440 * recede * z.sign,
    opacity: math.pow(.6, az).toDouble(),
    blur: az <= .3 ? 0 : (az - .3) * 1.15,
    tilt: -(math.pi / 2) * recede * z.sign,
  );
}

/// 整句 3D 斜深弧廊的位姿：当前句正中聚焦，未唱句从右后方弧形旋入，
/// 唱过句向左上方退隐；使用 [yaw]（绕 Y 轴偏航）避免斜体伪影，并用三层景深模糊区分层次。
({double scale, double dx, double dy, double yaw, double opacity, double blur})
    corridorPose(double z) {
  final az = z.abs();
  // 1:1 对齐设计稿的 translateZ(-145*az) 透视缩放衰减与非对称 S 形走廊轨迹，
  // 配合负透视分量（m[3,2] < 0）使外侧翼端朝向镜头收敛、内侧退入纵深。
  final depthFactor = 1.0 / (1.0 + .132 * az);
  final sCurve = math.sin(math.min(1.4, az * .72));
  final sign = z >= 0 ? 1.0 : -1.0;
  final tailFade = z >= 0
      ? 1.0 - _lyricClamp01((az - 2.05) / .50)
      : 1.0 - _lyricClamp01((az - 2.15) / .55);
  return (
    scale: (1.0 / (1.0 + .34 * az)) * depthFactor,
    dx: (z >= 0 ? 165.0 : -136.0) * sCurve * depthFactor,
    dy: (z >= 0
            ? 144.0 * math.pow(az, .92)
            : -165.0 * math.pow(az, .95)) *
        depthFactor,
    yaw: -sign * math.min(.42, az * .253),
    opacity: math.pow(z < 0 ? .50 : .64, az).toDouble() * tailFade,
    blur: az <= .35
        ? 0.0
        : (az <= 1.1 ? (az - .35) * .85 : .64 + (az - 1.1) * 2.2),
  );
}

double _glyphEaseInOut(double t) =>
    t < .5 ? 4 * t * t * t : 1 - math.pow(-2 * t + 2, 3) / 2.0;

/// 逐字 3D 一句最多排多少枚词元；超出的是整段歌词误成一行之类的脏数据。
const glyphTokenCap = 48;
const glyphRowHeight = 1.2;

/// 词元格子两侧各留 [glyphTilePad] 倍字宽，正唱的字放大后不会压到邻字。
const glyphTilePad = 0.07;
const glyphSlot = 1 + 2 * glyphTilePad;
const glyphTileHeight = 2.0;

/// 逐字入/出场翻转角（弧度）。
const glyphEnterFlip = 1.28;
const glyphExitFlip = 1.42;

/// Builds a 2D affine foreshortening matrix for spatial lyric rows and glyph
/// tiles without perspective entries (`row 3 == [0, 0, 0, 1]`), avoiding Skia
/// Ganesh `AtlasTextOp` vertex-stride mismatches on Adreno 530.
Matrix4 spatialLyricAffineMatrix({
  double dx = 0,
  double dy = 0,
  double scale = 1,
  double rx = 0,
  double ry = 0,
}) {
  final sx = scale * math.cos(ry).clamp(0.15, 1.0);
  final sy = scale * math.cos(rx).clamp(0.15, 1.0);
  final m = Matrix4.identity();
  if (dx != 0 || dy != 0) m.translateByDouble(dx, dy, 0.0, 1.0);
  m.scaleByDouble(sx, sy, 1.0, 1.0);
  return m;
}

/// 演唱波的宽度（词元数）、正唱的字的放大量、两侧的字随曲面转动的幅度。
const glyphWaveSigma = 1.0;
const glyphWaveLift = 0.28;
const glyphWaveTurn = 0.32;

double _lyricClamp01(double v) => v < 0 ? 0.0 : (v > 1 ? 1.0 : v);

/// 距演唱游标 [d] 枚词元处的鼓起高度，0..1；游标所在处为 1。
double glyphWaveBump(double d) =>
    math.exp(-(d * d) / (glyphWaveSigma * glyphWaveSigma));

/// 鼓起曲面对词元下标的斜率，决定两侧的字朝哪边转；关于游标中心反对称。
double glyphWaveSlope(double d) =>
    glyphWaveBump(d) * (-2 * d / (glyphWaveSigma * glyphWaveSigma));

/// 入场缓动：收尾略微过冲，字立正后向前倾一点再回正。
double glyphEaseOutBack(double t) {
  final x = t - 1;
  return 1 + 2 * x * x * x + x * x;
}

/// 把逐字时间轴的「已唱字数」换算成以词元为单位的连续游标：
/// 第 i 枚词元占据 [i, i+1)，游标落在哪一枚里，哪一枚就是正在唱的。
double glyphTokenCursor(List<int> tokenLengths, double filledChars) {
  var consumed = 0;
  final filled = math.max(0.0, filledChars);
  for (var i = 0; i < tokenLengths.length; i++) {
    final end = consumed + tokenLengths[i];
    if (filled < end) return i + (filled - consumed) / tokenLengths[i];
    consumed = end;
  }
  return tokenLengths.length.toDouble();
}

final RegExp _spacePattern = RegExp(r'\s');
final RegExp _glyphPunctPattern = RegExp(r'^[，。！？、；：,.!?;:·~—-]+$');

bool _isGlyphWordRune(int rune) =>
    (rune >= 0x30 && rune <= 0x39) ||
    (rune >= 0x41 && rune <= 0x5A) ||
    (rune >= 0x61 && rune <= 0x7A) ||
    (rune >= 0xC0 && rune <= 0x24F) ||
    rune == 0x27;

bool _isGlyphStandaloneRune(int rune) {
  if (rune <= 0x20) return false;
  final ch = String.fromCharCode(rune);
  return !_spacePattern.hasMatch(ch) && !_glyphPunctPattern.hasMatch(ch);
}

/// 时间轴里已经唱到的可见词元字数（排除空白与不上屏标点，严格对齐 [_tokenizeGlyphs]），
/// 含正在唱的那个词内部的比例进度。
int _glyphVisibleCodeUnits(String text) {
  var units = 0;
  for (final rune in text.runes) {
    if (_isGlyphWordRune(rune) || _isGlyphStandaloneRune(rune)) {
      units += rune > 0xFFFF ? 2 : 1;
    }
  }
  return units;
}

double glyphFilledChars(LyricWordFill fill) =>
    _glyphVisibleCodeUnits(fill.completed) +
    (fill.currentWord.isEmpty
        ? 0
        : _glyphVisibleCodeUnits(fill.currentWord) * fill.wordProgress01);

class _GlyphMetric {
  final String ch;
  final int charIdx;
  final int totalChars;
  final double dx;
  const _GlyphMetric({
    required this.ch,
    required this.charIdx,
    required this.totalChars,
    required this.dx,
  });
}

class _MorphParticle {
  final int charIdx;
  final int totalChars;
  final double dx;
  final double dy;
  final double sdx;
  final double sdy;
  final double edx;
  final double edy;
  final double size;
  final double phase;
  final bool glow;
  const _MorphParticle({
    required this.charIdx,
    required this.totalChars,
    required this.dx,
    required this.dy,
    required this.sdx,
    required this.sdy,
    required this.edx,
    required this.edy,
    required this.size,
    required this.phase,
    required this.glow,
  });
}

class _LineParticleCache {
  final double heroFont;
  final List<_GlyphMetric> glyphs;
  final List<_MorphParticle> points;
  const _LineParticleCache({
    required this.heroFont,
    required this.glyphs,
    required this.points,
  });
}

class _ParticleTrack {
  final double u;
  final double gatherU;
  final _LineParticleCache cache;
  const _ParticleTrack({
    required this.u,
    required this.gatherU,
    required this.cache,
  });
}

/// Line progress at which a particle-morph line has fully left the stage.
const particleMorphExitU = 1.40;

/// Shrink a particle line so its glyphs stay inside the stage.
/// [span] is the unscaled width of the line including the end glyphs.
/// Lines that already fit return 1.
double particleMorphLineFit(double span, double stageWidth) {
  final limit = stageWidth * 0.88;
  if (stageWidth <= 0 || span <= 0 || span <= limit) return 1;
  return limit / span;
}

double _particleTrackFit(_LineParticleCache cache, double stageWidth) {
  if (cache.glyphs.isEmpty || stageWidth <= 0) return 1;
  var minDx = cache.glyphs.first.dx;
  var maxDx = minDx;
  for (final g in cache.glyphs) {
    if (g.dx < minDx) minDx = g.dx;
    if (g.dx > maxDx) maxDx = g.dx;
  }
  return particleMorphLineFit((maxDx - minDx) + cache.heroFont, stageWidth);
}

double _particleClamp01(double v) => v < 0 ? 0.0 : (v > 1 ? 1.0 : v);

double _particleEaseInOut(double t) =>
    t < 0.5 ? 4.0 * t * t * t : 1.0 - math.pow(-2.0 * t + 2.0, 3) / 2.0;

/// How far a glyph has dispersed. [ordinal] is 0 at the first character and
/// 1 at the last. The last character finishes just after the line boundary
/// so it cannot sit on screen after the line has ended.
double particleMorphDisperseT(double lineU, double ordinal) {
  final ord = _particleClamp01(ordinal);
  final start = 0.16 + ord * 0.62;
  return _particleEaseInOut(_particleClamp01((lineU - start) / 0.28));
}

/// Remaining solid-glyph weight for a disperse amount in 0..1.
double particleMorphGlyphSolid(double disperseT) =>
    1.0 - _particleClamp01(disperseT * 1.15);

class _ParticleMorphPainter extends CustomPainter {
  final List<_ParticleTrack> tracks;
  final double clockSec;
  final Color baseColor;
  final Color accentColor;
  final Color glowColor;
  final bool dark;
  final double topPad;

  const _ParticleMorphPainter({
    required this.tracks,
    required this.clockSec,
    required this.baseColor,
    required this.accentColor,
    required this.glowColor,
    required this.dark,
    required this.topPad,
  });

  static double _clamp01(double v) => v < 0 ? 0.0 : (v > 1 ? 1.0 : v);
  static double _easeOutCubic(double t) => 1.0 - math.pow(1.0 - t, 3);
  static double _easeInOutCubic(double t) =>
      t < 0.5 ? 4.0 * t * t * t : 1.0 - math.pow(-2.0 * t + 2.0, 3) / 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = math.max(120.0, size.height - topPad);
    final centerX = w * 0.5;
    final dotPaint = Paint()..style = PaintingStyle.fill;

    for (final track in tracks) {
      final u = track.u;
      final gatherU = track.gatherU;
      final cache = track.cache;

      final double centerY;
      final double scale;
      final double lineAlpha;
      if (u < 0) {
        final riseT = _easeInOutCubic(_clamp01((u + 0.42) / 0.42));
        centerY = topPad + h * (0.72 - riseT * 0.25);
        scale = 0.60 + riseT * 0.40;
        lineAlpha = _clamp01((u + 0.65) * 2.2) * (0.55 + riseT * 0.45);
      } else if (u <= 1.0) {
        // Hold the line still while characters disperse in place. Starting
        // the lift at 0.94 used to yank the still-solid tail upward.
        centerY = topPad + h * 0.47;
        scale = 1.0;
        lineAlpha = 1.0;
      } else {
        final exitT =
            _easeInOutCubic(_clamp01((u - 1.0) / (particleMorphExitU - 1.0)));
        centerY = topPad + h * (0.47 - exitT * 0.12);
        scale = 1.0 - exitT * 0.05;
        lineAlpha = 1.0 - exitT;
      }

      if (lineAlpha <= 0.01) continue;
      final n = math.max(1, cache.glyphs.length);
      // 长句按字宽排开会画出屏幕，整行连同字号一起缩进舞台里。
      final fit = _particleTrackFit(cache, w);
      final placed = scale * fit;
      final fontPx = cache.heroFont * placed;

      // 1) Crisp glyph text layer (fades in right as L->R particles converge,
      //    and dissolves right after being sung behind the active cursor)
      for (final g in cache.glyphs) {
        final ord = n > 1 ? g.charIdx / (n - 1) : 0.0;
        final gatherStart = -0.36 + ord * 0.30;
        final gatherT = _easeOutCubic(_clamp01((gatherU - gatherStart) / 0.24));
        final disperseT = particleMorphDisperseT(u, ord);

        final solidAlpha = lineAlpha *
            _clamp01((gatherT - 0.44) / 0.56) *
            particleMorphGlyphSolid(disperseT);
        if (solidAlpha <= 0.03) continue;

        final isLit = u >= 0 && ord <= (u / 0.92) * 1.04;
        final tp = TextPainter(
          text: TextSpan(
            text: g.ch,
            style: TextStyle(
              fontSize: fontPx,
              fontWeight: FontWeight.w700,
              height: 1.0,
              color: (isLit ? accentColor : baseColor)
                  .withValues(alpha: solidAlpha),
              shadows: [
                Shadow(
                  color: (dark ? Colors.black : Colors.white)
                      .withValues(alpha: solidAlpha * (dark ? .46 : .68)),
                  blurRadius: 10,
                ),
                if (isLit)
                  Shadow(
                    color: glowColor.withValues(alpha: solidAlpha * .45),
                    blurRadius: 16,
                  ),
              ],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();

        tp.paint(
          canvas,
          Offset(
            centerX + g.dx * placed - tp.width / 2,
            centerY - tp.height / 2,
          ),
        );
        tp.dispose();
      }

      // 2) Stardust particles gathering left->right on entrance & dispersing
      //    sequentially right after each sung character
      for (final p in cache.points) {
        final ord = p.totalChars > 1 ? p.charIdx / (p.totalChars - 1) : 0.0;
        final gatherStart = -0.36 + ord * 0.30;
        final gatherT = _easeOutCubic(_clamp01((gatherU - gatherStart) / 0.24));
        final disperseT = particleMorphDisperseT(u, ord);

        final double rx;
        final double ry;
        final double pAlpha;
        final double r;

        if (gatherT < 0.99) {
          final k = 1.0 - gatherT;
          final swirl = k * 20.0 * math.sin(clockSec * 3.0 + p.phase);
          rx = p.dx + (p.sdx - p.dx) * k + swirl;
          ry = p.dy +
              (p.sdy - p.dy) * k +
              k * 12.0 * math.cos(clockSec * 3.0 + p.phase);
          pAlpha = lineAlpha * (0.28 + gatherT * 0.68);
          r = p.size * placed * (0.78 + (1.0 - gatherT) * 0.32);
        } else if (disperseT > 0.005) {
          // Straight drift into the exit point. A sine offset here reads as
          // the line shaking just before it disappears.
          rx = p.dx + (p.edx - p.dx) * disperseT;
          ry = p.dy + (p.edy - p.dy) * disperseT;
          pAlpha = lineAlpha * (1.0 - disperseT) * 0.92;
          r = p.size * placed * (1.0 - disperseT * 0.35);
        } else {
          continue;
        }

        if (pAlpha <= 0.02) continue;
        dotPaint.color =
            (p.glow ? glowColor : baseColor).withValues(alpha: pAlpha);
        canvas.drawCircle(
          Offset(centerX + rx * placed, centerY + ry * placed),
          math.max(1.0, r),
          dotPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ParticleMorphPainter old) {
    if (old.clockSec != clockSec ||
        old.baseColor != baseColor ||
        old.accentColor != accentColor ||
        old.glowColor != glowColor ||
        old.dark != dark ||
        old.topPad != topPad ||
        old.tracks.length != tracks.length) {
      return true;
    }
    for (var i = 0; i < tracks.length; i++) {
      final a = tracks[i];
      final b = old.tracks[i];
      if (!identical(a.cache, b.cache) ||
          a.u != b.u ||
          a.gatherU != b.gatherU) {
        return true;
      }
    }
    return false;
  }
}
