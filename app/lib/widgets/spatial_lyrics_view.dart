import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../model/lyric_timeline.dart' show LyricTimeline;
import '../model/lyrics.dart';
import '../model/minus_one_layout.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'lyric_karaoke.dart';

/// Full-stage 3D & kinetic particle lyrics for the Minus-One desktop.
///
/// Supports three spatial / particle presentation modes:
/// - [MinusOneLyricStyle.spatial3d]: ordered bottom-to-top Z-depth corridor
///   progression without diagonal corner crisscrossing.
/// - [MinusOneLyricStyle.glyphCloud3d]: left-to-right panoramic 3D wave with
///   dual-layer retire/enter cross-fade, randomized active char scaling, and
///   feathered radial mist bloom.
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

  const SpatialLyricsView({
    super.key,
    required this.media,
    required this.style,
    this.editing = false,
    this.onTapLyric,
  });

  @override
  State<SpatialLyricsView> createState() => _SpatialLyricsViewState();
}

class _SpatialLyricsViewState extends State<SpatialLyricsView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  Timer? _timer;
  Duration? _timerPeriod;
  final ValueNotifier<int> _positionNotifier = ValueNotifier<int>(0);
  late final AnimationController _transitionCtrl;
  Lyrics _lyrics = const Lyrics([]);
  LyricTimeline _timeline = LyricTimeline.empty;
  int _positionMs = 0;
  int _active = -1;
  int _retiringIdx = -1;
  String _retiringText = '';
  double _retireBaseU = 0.94;
  List<String> _retiringTokens = const [];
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
  final Map<String, List<String>> _tokenCache = {};
  double _lastHeroFont = 0;

  static final RegExp _glyphTokenPattern =
      RegExp(r"[A-Za-z\u00C0-\u024F0-9']+|\S");
  static final RegExp _glyphPunctPattern =
      RegExp(r'^[，。！？、；：,.!?;:·~—-]+$');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final life = WidgetsBinding.instance.lifecycleState;
    _resumed = life == null || life == AppLifecycleState.resumed;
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
    _refresh();
  }

  static Duration _transitionDurationFor(MinusOneLyricStyle style) =>
      style == MinusOneLyricStyle.particleMorph
          ? const Duration(milliseconds: 860)
          : const Duration(milliseconds: 520);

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
        widget.style != old.style;
    if (trackChanged) {
      _hasParsedSource = false;
      _rawTimeline = null;
      _rawLyrics = '';
      _payload = '';
      _lyrics = const Lyrics([]);
      _timeline = LyricTimeline.empty;
      _positionMs = 0;
      _positionNotifier.value = 0;
      _active = -1;
      _retiringIdx = -1;
      _retiringText = '';
      _retireBaseU = 0.94;
      _retiringTokens = const [];
      _particleCache.clear();
      _fallbackCache.clear();
      _samplingInFlight.clear();
      _tokenCache.clear();
      _transitionCtrl.duration = _transitionDurationFor(widget.style);
      _transitionCtrl.value = 1.0;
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
    final raw =
        widget.media['lyrics'] is String ? widget.media['lyrics'] as String : '';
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
        _active = -1;
        _retiringIdx = -1;
        _retiringText = '';
        _retireBaseU = 0.94;
        _retiringTokens = const [];
      }
    }
    if (!_tickersEnabled || !_resumed) {
      _stopTimer();
      return;
    }
    _updateLine(reset: changed || reset);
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

  void _updateLine({bool reset = false}) {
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
    final lineChanged = next != _active;
    final continuousStyle = widget.style == MinusOneLyricStyle.glyphCloud3d ||
        widget.style == MinusOneLyricStyle.particleMorph;
    final needsContinuousTick = (_timeline.hasWordTiming || continuousStyle) &&
        next >= 0 &&
        (pos != _positionMs || continuousStyle);
    if (!lineChanged && !needsContinuousTick && !reset) return;
    if (!mounted) return;

    if (!lineChanged && !reset && !continuousStyle) {
      // spatial3d karaoke tick: only notify active SoftKaraokeLine.
      _positionMs = pos;
      _positionNotifier.value = pos;
      return;
    }

    if (lineChanged &&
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
      _retiringTokens = widget.style == MinusOneLyricStyle.glyphCloud3d
          ? _tokensFor(_lyrics.lines[_active].text)
          : const [];
      _transitionCtrl.duration = _transitionDurationFor(widget.style);
      if (!MediaQuery.disableAnimationsOf(context)) {
        _transitionCtrl.forward(from: 0);
      } else {
        _transitionCtrl.value = 1;
      }
    } else if (reset &&
        (widget.style == MinusOneLyricStyle.glyphCloud3d ||
            widget.style == MinusOneLyricStyle.particleMorph)) {
      _retiringIdx = -1;
      _retiringText = '';
      _retireBaseU = 0.94;
      _retiringTokens = const [];
      _transitionCtrl.value = 1;
    }

    setState(() {
      _active = next;
      _positionMs = pos;
    });
    _positionNotifier.value = pos;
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

  /// Particle-morph progress. Unlike [_lineProgress], this is allowed to run
  /// past the line boundary so the last glyphs can finish leaving. The shared
  /// helper stays capped at 0.999 because glyph-cloud token indexing assumes it.
  double _particleLineU(int index, [int? positionMs]) {
    if (index < 0 || index >= _lyrics.lines.length) return 0;
    final start = _lyrics.lines[index].timeMs;
    if (start == null) return 0.45;
    final end = index + 1 < _lyrics.lines.length &&
            _lyrics.lines[index + 1].timeMs != null
        ? _lyrics.lines[index + 1].timeMs!
        : (start + 4000);
    final span = math.max(1200, math.min(9000, end - start));
    final pos = positionMs ?? _positionMs;
    return ((pos - start) / span).clamp(0.0, particleMorphExitU);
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
                  LyricLine(
                      widget.media['lyricPrevious'].toString().trim()),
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
          MinusOneLyricStyle.spatial3d =>
            _buildSentenceSpatial(s, w, h, lines, activeIdx),
          MinusOneLyricStyle.glyphCloud3d =>
            _buildGlyphWave(s, w, h, lines, activeIdx),
          MinusOneLyricStyle.particleMorph =>
            _buildParticleMorph(s, w, h, lines, activeIdx),
          MinusOneLyricStyle.standard => const SizedBox.shrink(),
        };
      },
    );
  }

  // ── 样式一：整句 3D 纵深走廊（自下而上有序推进，告别交叉跳位）──────────────
  static const _corridorSlots = <({
    double x,
    double y,
    double scale,
    double rx,
    double ry,
    double rz,
    double opacity,
    double fontSize,
  })>[
    // slot 0: active focal center
    (x: .50, y: .47, scale: 1.04, rx: .00, ry: .00, rz: .000, opacity: 1.00, fontSize: 52),
    // slot 1: prev 1 (receding gently up & back into top depth)
    (x: .47, y: .29, scale: .80, rx: .12, ry: .08, rz: -.018, opacity: .56, fontSize: 30),
    // slot 2: next 1 (approaching cleanly up from bottom depth)
    (x: .53, y: .66, scale: .80, rx: -.12, ry: -.08, rz: .018, opacity: .64, fontSize: 30),
    // slot 3: prev 2
    (x: .44, y: .16, scale: .64, rx: .20, ry: .12, rz: -.030, opacity: .28, fontSize: 22),
    // slot 4: next 2
    (x: .56, y: .80, scale: .64, rx: -.20, ry: -.12, rz: .030, opacity: .32, fontSize: 22),
    // slot 5: far top
    (x: .42, y: .07, scale: .50, rx: .26, ry: .16, rz: -.038, opacity: .12, fontSize: 17),
    // slot 6: far bottom
    (x: .58, y: .91, scale: .50, rx: -.26, ry: -.16, rz: .038, opacity: .14, fontSize: 17),
  ];

  Widget _buildSentenceSpatial(
    SurfaceStyle s,
    double w,
    double h,
    List<LyricLine> lines,
    int activeIdx,
  ) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final moveDuration =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 760);
    final fadeDuration =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 520);
    final topPad = widget.editing ? Design.px(56) : Design.px(12);
    final usableH = math.max(120.0, h - topPad);

    final start = math.max(0, activeIdx - 3);
    final end = math.min(lines.length - 1, activeIdx + 3);
    final backdropShadow = Shadow(
      color: (s.dark ? Colors.black : Colors.white)
          .withValues(alpha: s.dark ? .58 : .76),
      blurRadius: 16,
      offset: const Offset(0, 2),
    );

    final children = <Widget>[];
    for (var i = start; i <= end; i++) {
      final diff = i - activeIdx;
      final slotIdx = switch (diff) {
        0 => 0,
        -1 => 1,
        1 => 2,
        -2 => 3,
        2 => 4,
        -3 => 5,
        _ => 6,
      };
      final slot = _corridorSlots[slotIdx];
      final cx = w * slot.x;
      final cy = topPad + usableH * slot.y;
      final boxW = math.min(w * (diff == 0 ? .78 : .64), Design.px(1160));
      final estH = Design.px(slot.fontSize * 1.65);

      final text = lines[i].text;
      final fontPx = Design.px(slot.fontSize) *
          (diff == 0 && text.runes.length > 16 ? .82 : 1.0);
      final isFocus = diff == 0;
      final timelineLine = i < _timeline.lines.length ? _timeline.lines[i] : null;
      final baseStyle = TextStyle(
        fontSize: fontPx,
        height: 1.18,
        fontWeight: isFocus
            ? FontWeight.w700
            : (diff.abs() == 1 ? FontWeight.w500 : FontWeight.w400),
        color: isFocus
            ? s.tintedText
            : s.text.withValues(alpha: diff < 0 ? .78 : .86),
        shadows: [
          backdropShadow,
          if (isFocus) ...[
            Shadow(color: s.accent.withValues(alpha: .36), blurRadius: 22),
            Shadow(color: s.accent.withValues(alpha: .14), blurRadius: 6),
          ],
        ],
      );

      Widget label;
      if (isFocus &&
          timelineLine != null &&
          timelineLine.wordTimed &&
          timelineLine.text.trim() == text.trim()) {
        label = ValueListenableBuilder<int>(
          valueListenable: _positionNotifier,
          builder: (context, posMs, _) {
            final fill = timelineLine.wordFillAt(posMs);
            return SoftKaraokeLine(
              textKey: ValueKey('spatial-lyric-line-$i'),
              text: text,
              completed: fill.completed,
              currentWord: fill.currentWord,
              wordProgress01: fill.wordProgress01,
              style: baseStyle,
              sungColor: s.tintedText,
              unsungColor: s.text.withValues(alpha: .62),
              textAlign: TextAlign.center,
              maxLines: 2,
            );
          },
        );
      } else {
        label = Text(
          text,
          key: ValueKey('spatial-lyric-line-$i'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: baseStyle,
        );
      }

      final matrix = Matrix4.identity()
        ..setEntry(3, 2, 0.001)
        ..rotateX(slot.rx)
        ..rotateY(slot.ry)
        ..rotateZ(slot.rz)
        ..scaleByDouble(slot.scale, slot.scale, 1.0, 1.0);

      children.add(
        AnimatedPositioned(
          key: ValueKey('spatial-pos-$_payload-$i'),
          duration: moveDuration,
          curve: Curves.easeOutCubic,
          left: (cx - boxW / 2)
              .clamp(Design.px(12), math.max(Design.px(12), w - boxW - Design.px(12))),
          top: (cy - estH / 2).clamp(topPad, math.max(topPad, h - estH)),
          width: boxW,
          child: AnimatedOpacity(
            duration: fadeDuration,
            curve: Curves.easeOutCubic,
            opacity: slot.opacity,
            child: TweenAnimationBuilder<Matrix4>(
              tween: Matrix4Tween(begin: matrix, end: matrix),
              duration: moveDuration,
              curve: Curves.easeOutCubic,
              builder: (_, m, child) => Transform(
                alignment: Alignment.center,
                transform: m,
                child: child,
              ),
              child: isFocus && widget.onTapLyric != null
                  ? GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: widget.onTapLyric,
                      child: label,
                    )
                  : label,
            ),
          ),
        ),
      );
    }

    return Stack(
      key: const ValueKey('minus1-spatial-lyrics'),
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: children,
    );
  }

  // ── 样式二：逐字 3D 有序波浪（双代错峰交接 + 当前字随机放大加亮 + 柔光雾晕）──
  List<String> _tokensFor(String line) =>
      _tokenCache.putIfAbsent(line, () => _tokenizeGlyphs(line));

  static List<String> _tokenizeGlyphs(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return const [];
    final tokens = <String>[];
    final matches = _glyphTokenPattern.allMatches(trimmed);
    for (final m in matches) {
      final token = m.group(0)!;
      if (_glyphPunctPattern.hasMatch(token)) continue;
      tokens.add(token);
      if (tokens.length >= 16) break;
    }
    return tokens;
  }

  int _activeTokenIndex(
    int lineIdx,
    String lineText,
    List<String> tokens,
  ) {
    if (tokens.isEmpty) return -1;
    final timelineLine =
        lineIdx < _timeline.lines.length ? _timeline.lines[lineIdx] : null;
    if (timelineLine != null &&
        timelineLine.wordTimed &&
        timelineLine.text.trim() == lineText.trim()) {
      final fill = timelineLine.wordFillAt(_positionMs);
      final targetLen = fill.completed.length +
          (fill.currentWord.isNotEmpty ? (fill.wordProgress01 > .02 ? 1 : 0) : 0);
      var consumed = 0;
      for (var i = 0; i < tokens.length; i++) {
        consumed += tokens[i].length;
        if (targetLen <= consumed) return i;
      }
      return tokens.length - 1;
    }
    final progress = _lineProgress(lineIdx);
    return (progress * tokens.length).floor().clamp(0, tokens.length - 1);
  }

  Offset _wavePositionForToken({
    required int tokenIdx,
    required int totalTokens,
    required int lineIdx,
    required double w,
    required double topPad,
    required double usableH,
  }) {
    final twoRows = totalTokens > 7;
    final splitAt = twoRows ? (totalTokens / 2).ceil() : totalTokens;
    final row = twoRows && tokenIdx >= splitAt ? 1 : 0;
    final colIdx = row == 0 ? tokenIdx : tokenIdx - splitAt;
    final colCount = row == 0 ? splitAt : totalTokens - splitAt;
    final span = colCount > 1 ? colIdx / (colCount - 1) : 0.5;
    final marginX = colCount <= 4 ? 0.25 : 0.14;
    final xPct = marginX + span * (1.0 - marginX * 2);
    final baseRowY = twoRows ? (row == 0 ? 0.36 : 0.64) : 0.49;
    final waveY =
        math.sin(tokenIdx * 1.15 + lineIdx) * (twoRows ? 0.065 : 0.095);
    final yPct = (baseRowY + waveY).clamp(0.16, 0.84);
    return Offset(w * xPct, topPad + usableH * yPct);
  }

  Widget _buildGlyphWave(
    SurfaceStyle s,
    double w,
    double h,
    List<LyricLine> lines,
    int activeIdx,
  ) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final topPad = widget.editing ? Design.px(56) : Design.px(12);
    final usableH = math.max(120.0, h - topPad);
    final transT = reducedMotion ? 1.0 : _transitionCtrl.value;

    final backdropShadow = Shadow(
      color: (s.dark ? Colors.black : Colors.white)
          .withValues(alpha: s.dark ? .55 : .78),
      blurRadius: 14,
      offset: const Offset(0, 2),
    );

    final children = <Widget>[];

    // 1) Retiring previous line gently dissolves staggered L->R into Z depth (Zero sudden cut!)
    if (_retiringTokens.isNotEmpty && _retiringIdx >= 0 && transT < 0.99) {
      final nRet = _retiringTokens.length;
      for (var i = 0; i < nRet; i++) {
        final glyph = _retiringTokens[i];
        final ord = nRet > 1 ? i / (nRet - 1) : 0.0;
        final exitT =
            Curves.easeInCubic.transform(((transT - ord * 0.30) / 0.58).clamp(0.0, 1.0));
        final op = (1.0 - exitT) * 0.85;
        if (op <= 0.02) continue;

        final pos = _wavePositionForToken(
          tokenIdx: i,
          totalTokens: nRet,
          lineIdx: _retiringIdx,
          w: w,
          topPad: topPad,
          usableH: usableH,
        );
        final sizeFactor = glyph.length > 4
            ? .48
            : (glyph.length > 2 ? .60 : (glyph.length > 1 ? .76 : 1.0));
        final fontPx =
            Design.px((46.0 + _hash01(_retiringIdx, i + 7) * 28.0) * sizeFactor);
        final mistW = math.max(fontPx * 2.2, fontPx * (glyph.length * .78 + 1.1));
        final mistH = fontPx * 1.8;

        final rz = (_hash01(i, 13) - .5) * .20;
        final rx = (_hash01(i, 11) - .5) * .22;
        final scale = 1.0 - exitT * 0.24;
        final m = Matrix4.identity()
          ..setEntry(3, 2, 0.001)
          ..translateByDouble(0.0, -exitT * Design.px(42), 0.0, 1.0)
          ..rotateX(rx * 0.4 + exitT * 0.26)
          ..rotateZ(rz * 0.4)
          ..scaleByDouble(scale, scale, 1.0, 1.0);

        children.add(
          Positioned(
            key: ValueKey('glyph-retire-$_retiringIdx-$i'),
            left: (pos.dx - mistW / 2).clamp(0.0, math.max(0.0, w - mistW)),
            top: (pos.dy - mistH / 2).clamp(topPad, math.max(topPad, h - mistH)),
            width: mistW,
            height: mistH,
            child: Transform(
              alignment: Alignment.center,
              transform: m,
              child: Center(
                child: Text(
                  glyph,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: fontPx,
                    height: 1.0,
                    fontWeight: FontWeight.w600,
                    color: s.text.withValues(alpha: .88 * op),
                    shadows: [
                      Shadow(
                        color: backdropShadow.color.withValues(
                            alpha: backdropShadow.color.a * op),
                        blurRadius: backdropShadow.blurRadius,
                        offset: backdropShadow.offset,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }

    // 2) Active sentence in strict Left -> Right wave path + random active scale/glow
    final curText = lines[activeIdx].text;
    final tokens = _tokensFor(curText);
    final activeToken = _activeTokenIndex(activeIdx, curText, tokens);
    final nAct = tokens.length;

    for (var i = 0; i < nAct; i++) {
      final glyph = tokens[i];
      final ord = nAct > 1 ? i / (nAct - 1) : 0.0;
      final enterT = _retiringIdx < 0
          ? 1.0
          : Curves.easeOutCubic
              .transform(((transT - ord * 0.24) / 0.56).clamp(0.0, 1.0));
      final enterOp = enterT.clamp(0.0, 1.0);
      if (enterOp <= 0.01) continue;

      final isSinging = i == activeToken;
      final isSung = i < activeToken;

      final sizeFactor = glyph.length > 4
          ? .48
          : (glyph.length > 2 ? .60 : (glyph.length > 1 ? .76 : 1.0));
      final baseSize = (46.0 + _hash01(activeIdx, i + 7) * 28.0) * sizeFactor;
      final fontPx = Design.px(baseSize);

      final pos = _wavePositionForToken(
        tokenIdx: i,
        totalTokens: nAct,
        lineIdx: activeIdx,
        w: w,
        topPad: topPad,
        usableH: usableH,
      );

      final rx = (_hash01(i, 11) - .5) * .24;
      final ry = (_hash01(i, 12) - .5) * .28;
      final rz = (_hash01(i, 13) - .5) * .20;

      // Active singing glyph gets randomized base boost (1.16x..1.56x) + harmonic pulse
      final randomBoost = 1.16 + _hash01(activeIdx + 5, i) * 0.40;
      final pulse = randomBoost + math.sin(_clockSec * 9.0 + i) * 0.06;
      final scale = isSinging
          ? pulse * (0.85 + enterT * 0.15)
          : (isSung ? 0.90 + enterT * 0.12 : 0.78 + enterT * 0.14);

      final liftY = (1.0 - enterT) * Design.px(32);
      final matrix = Matrix4.identity()
        ..setEntry(3, 2, 0.001)
        ..translateByDouble(0.0, liftY, 0.0, 1.0)
        ..rotateX(isSinging ? 0.0 : (isSung ? rx * .35 : rx))
        ..rotateY(isSinging ? 0.0 : (isSung ? ry * .35 : ry))
        ..rotateZ(isSinging ? rz * .14 : (isSung ? rz * .45 : rz))
        ..scaleByDouble(scale, scale, 1.0, 1.0);

      final mistW =
          math.max(fontPx * 2.9, fontPx * (glyph.length * .82 + 1.6));
      final mistH = fontPx * 2.4;

      final Color glyphColor;
      if (isSinging) {
        glyphColor = Color.lerp(
          s.tintedText,
          s.dark ? Colors.white : const Color(0xFF062C25),
          s.dark ? .22 : .10,
        )!;
      } else if (isSung) {
        glyphColor = s.text.withValues(alpha: .90);
      } else {
        glyphColor = s.text.withValues(alpha: .46);
      }

      children.add(
        Positioned(
          key: ValueKey('glyph-node-$activeIdx-$i'),
          left: (pos.dx - mistW / 2).clamp(0.0, math.max(0.0, w - mistW)),
          top: (pos.dy - mistH / 2).clamp(topPad, math.max(topPad, h - mistH)),
          width: mistW,
          height: mistH,
          child: Transform(
            alignment: Alignment.center,
            transform: matrix,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: widget.onTapLyric,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  if (isSinging)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          radius: .65,
                          colors: [
                            s.accent.withValues(
                                alpha: (s.dark ? .36 : .28) * .95 * enterOp),
                            s.accent.withValues(
                                alpha: (s.dark ? .14 : .10) * .95 * enterOp),
                            Colors.transparent,
                          ],
                          stops: const [0.0, 0.48, 1.0],
                        ),
                      ),
                      child: SizedBox(width: mistW, height: mistH),
                    ),
                  Text(
                    glyph,
                    key: ValueKey(
                      'glyph-char-$i-${isSinging ? "active" : (isSung ? "sung" : "idle")}',
                    ),
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: fontPx,
                      height: 1.0,
                      fontWeight: isSinging
                          ? FontWeight.w800
                          : (isSung ? FontWeight.w600 : FontWeight.w500),
                      color: glyphColor.withValues(alpha: glyphColor.a * enterOp),
                      shadows: [
                        Shadow(
                          color: backdropShadow.color.withValues(
                              alpha: backdropShadow.color.a * enterOp),
                          blurRadius: backdropShadow.blurRadius,
                          offset: backdropShadow.offset,
                        ),
                        if (isSinging && !_lowPower) ...[
                          Shadow(
                            color: s.accent.withValues(alpha: .52 * enterOp),
                            blurRadius: 24,
                          ),
                          Shadow(
                            color: s.accent.withValues(alpha: .22 * enterOp),
                            blurRadius: 8,
                          ),
                        ] else if (isSung && !_lowPower)
                          Shadow(
                            color: s.accent.withValues(alpha: .16 * enterOp),
                            blurRadius: 12,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: Stack(
        key: const ValueKey('minus1-glyph-cloud-lyrics'),
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: children,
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
    final retireU =
        _retireBaseU + transT * (particleMorphExitU - _retireBaseU);
    final activeGatherU = _retiringIdx < 0
        ? math.max(u, 0.42)
        : math.max(u, transT * 0.44);

    final tracks = <_ParticleTrack>[
      if (hasRetiring)
        _ParticleTrack(
          u: retireU,
          gatherU: 1.0,
          cache: resolveTrackText(_retiringText, _retiringIdx),
        ),
      _ParticleTrack(
        u: u,
        gatherU: activeGatherU,
        cache: resolveTrackText(lines[activeIdx].text, activeIdx),
      ),
      if (nextIdx >= 0)
        _ParticleTrack(
          u: u - 1.0,
          gatherU: u - 1.0,
          cache: resolveTrackText(lines[nextIdx].text, nextIdx),
        ),
    ];

    return GestureDetector(
      key: const ValueKey('minus1-particle-lyrics'),
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTapLyric,
      child: Semantics(
        label: lines[activeIdx].text,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _ParticleMorphPainter(
              tracks: tracks,
              clockSec: _clockSec,
              baseColor: s.text,
              accentColor: s.tintedText,
              glowColor: s.accent,
              dark: s.dark,
              topPad: widget.editing ? Design.px(56) : Design.px(12),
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

double _particleEaseInOut(double t) => t < 0.5
    ? 4.0 * t * t * t
    : 1.0 - math.pow(-2.0 * t + 2.0, 3) / 2.0;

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
  static double _easeInOutCubic(double t) => t < 0.5
      ? 4.0 * t * t * t
      : 1.0 - math.pow(-2.0 * t + 2.0, 3) / 2.0;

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
