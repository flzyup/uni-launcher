import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../model/lyric_timeline.dart';
import '../model/lyrics.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'lyric_karaoke.dart';
import '../l10n/uni_l10n.dart';

/// Reused by the card and detail panel; scrolls only on a timestamp change.
class LyricsView extends StatefulWidget {
  final Map<String, dynamic> media;
  final bool compact;
  final int? currentLineMaxLines;
  final int? visibleLines;
  final double? lineHeight, fontSize;
  final TextAlign textAlign;

  /// 音乐卡稿子版式（f1 `.lmini`）：固定 N 行、不滚动、当前行放大发光。
  /// 这一档的 [fontSize] / [lineHeight] / [activeFontSize] / [activeLineHeight]
  /// 一律按逻辑像素算，不再过 [Design.px]——卡片是按可用宽度自己算比例缩放的。
  final bool mini;
  final bool wallpaperHero;
  final double? activeFontSize, activeLineHeight;
  const LyricsView(
      {super.key,
      required this.media,
      this.compact = false,
      this.currentLineMaxLines,
      this.visibleLines,
      this.lineHeight,
      this.fontSize,
      this.textAlign = TextAlign.center,
      this.mini = false,
      this.wallpaperHero = false,
      this.activeFontSize,
      this.activeLineHeight});
  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> with WidgetsBindingObserver {
  final scroll = ScrollController();
  Timer? timer;
  Duration? _timerPeriod;
  final ValueNotifier<int> _positionNotifier = ValueNotifier<int>(0);
  final LyricPlaybackClock _playbackClock = LyricPlaybackClock();
  String _suppressedLiveLine = '';
  Lyrics lyrics = const Lyrics([]);
  LyricTimeline _timeline = LyricTimeline.empty;
  int _positionMs = 0;
  int active = -1;
  String payload = '';
  Object? _rawTimeline;
  String _rawLyrics = '';
  bool _hasParsedSource = false;
  bool _tickersEnabled = false;
  bool _resumed = true;
  bool _lowPower = false;
  String _layoutSignature = '';
  List<double> _lineHeights = const [];
  List<double> _lineOffsets = const [0];
  String _miniMetricsSignature = '';
  final Map<int, Size> _miniExpandedMetrics = <int, Size>{};
  double get rowHeight => Design.px(widget.lineHeight ?? 36);
  int get visibleLines => widget.visibleLines ?? (widget.compact ? 1 : 3);
  bool get _karaokeActive => _timeline.hasWordTiming;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resumed = isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = isLifecycleVisible(state);
    if (resumed == _resumed) return;
    _resumed = resumed;
    refresh(reset: resumed);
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
    // A hidden page may have missed native samples. Catch up immediately,
    // without animating through the lyrics that elapsed while it was hidden.
    refresh(reset: tickerChanged && enabled);
  }

  @override
  void didUpdateWidget(LyricsView old) {
    super.didUpdateWidget(old);
    final trackChanged = widget.media['title'] != old.media['title'] ||
        widget.media['artist'] != old.media['artist'] ||
        widget.media['source'] != old.media['source'];
    if (trackChanged) {
      _hasParsedSource = false;
      _rawTimeline = null;
      _rawLyrics = '';
      payload = '';
      lyrics = const Lyrics([]);
      _timeline = LyricTimeline.empty;
      _playbackClock.reset();
      _suppressedLiveLine = '';
      _positionMs = 0;
      _positionNotifier.value = 0;
      active = -1;
      _miniMetricsSignature = '';
      _miniExpandedMetrics.clear();
    }
    refresh(reset: trackChanged);
  }

  void _stopTimer() {
    timer?.cancel();
    timer = null;
    _timerPeriod = null;
  }

  void refresh({bool reset = false}) {
    // One document for the card and for the cluster cast panel: the resolved timeline when the
    // snapshot carries one, the player's raw text only as a fallback. Both used to pick their
    // own source, so a credit line could be highlighted here while the panel showed a gap.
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
      // 外层只知道「源变了」，可 payload 必须能表达「换的是哪一首歌」：
      // 两首歌行数相同、首行都在 0 ms 时，只用长度打标签会让 changed 永远为 false，
      // 界面就停在上一首的词上。签名里带上曲目、来源与是否含逐字时间戳。
      final next = _signature(timeline, raw);
      changed = payload != next;
      if (changed) {
        payload = next;
        _timeline = timeline;
        lyrics = timeline.lines.isEmpty
            ? Lyrics.parse(raw)
            : Lyrics.fromTimeline(timeline);
        _suppressedLiveLine = '';
        active = -1;
        _miniMetricsSignature = '';
        _miniExpandedMetrics.clear();
      }
    }
    if (!_tickersEnabled || !_resumed) {
      _stopTimer();
      return;
    }
    updateLine(reset: changed || reset);
    final live = lyrics.timed &&
        widget.media['playing'] == true &&
        widget.media['positionKnown'] == true;
    if (live) {
      // 逐字进度只在播放位置真的会走时定时；820A 降级档一步 50 ms（20 FPS），
      // 与共享时钟的降级节拍一致，正常档仍是 33 ms。
      final period = _karaokeActive
          ? Duration(milliseconds: _lowPower ? 50 : 33)
          : const Duration(milliseconds: 250);
      if (timer == null || _timerPeriod != period) {
        _stopTimer();
        _timerPeriod = period;
        timer = Timer.periodic(period, (_) => updateLine());
      }
    } else {
      _stopTimer();
    }
  }

  /// Identity of the document currently on screen.
  ///
  /// Must cover *which track* the document belongs to. The first version keyed on
  /// `lines.length@firstTimeMs` alone, and two different songs whose lyrics both start with a
  /// credit line at 0 ms and happen to carry the same line count produced the same signature —
  /// so the widget never noticed the track change and kept painting the previous song's words.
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

  void updateLine({bool reset = false}) {
    final timeline = MediaTimeline.fromJson(widget.media);
    final sample = _playbackClock.sample(
      timeline,
      nowMs: DateTime.now().millisecondsSinceEpoch,
      trackSignature: lyricTrackSignature(widget.media),
      lyricSignature: payload,
      forceReset: reset,
    );
    final pos = sample.positionMs;
    final effectiveReset = reset || sample.backwardSeek;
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
      lyrics: lyrics,
      timelineKnown: timeline.known,
      positionMs: pos,
      liveLine: liveLine,
      currentActive: active,
      allowBackward: effectiveReset,
      hasWordTiming: _timeline.hasWordTiming,
      suppressedLiveLine: _suppressedLiveLine,
    );
    final lineChanged = next != active;
    final karaokeTick = _karaokeActive && next >= 0 && pos != _positionMs;
    if (!lineChanged && !karaokeTick && !effectiveReset) return;
    if (!mounted) return;
    if (!lineChanged && !effectiveReset) {
      // 30Hz karaoke tick: only notify active SoftKaraokeLine without rebuilding LyricsView.
      _positionMs = pos;
      _positionNotifier.value = pos;
      return;
    }
    setState(() {
      active = next;
      _positionMs = pos;
    });
    _positionNotifier.value = pos;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_tickersEnabled || !scroll.hasClients) return;
      final rawTarget = next < 0
          ? 0.0
          : next < _lineOffsets.length
              ? _lineOffsets[next]
              : next * rowHeight;
      final target = rawTarget.clamp(0.0, scroll.position.maxScrollExtent);
      if (effectiveReset || MediaQuery.disableAnimationsOf(context)) {
        scroll.jumpTo(target);
      } else {
        scroll.animateTo(target,
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
    _positionNotifier.dispose();
    scroll.dispose();
    super.dispose();
  }

  /// 稿子 f1 的迷你歌词窗：一屏 4 行左右，已唱两档更淡、未来更淡，当前行放大到
  /// 25 并带一层同色光晕。窗口跟着当前行滑动，不滚动也不需要 ScrollController。
  Widget _miniWindow(SurfaceStyle s) {
    final count = visibleLines;
    final total = lyrics.lines.length;
    final anchor = active < 0 ? 0 : active;
    // 奇数列（卡片 5 行、播放器 5 行）当前句正好居中；偶数列（4 行）按稿子
    // 留两行已唱、一行未唱，所以偏下一点。
    final bias = count.isOdd ? (count - 1) ~/ 2 : (count - 1) * 2 ~/ 3;
    final normalHeight = widget.lineHeight ?? 29;
    final activeHeight = widget.activeLineHeight ?? normalHeight;
    final normalSize = widget.fontSize ?? 17.5;
    final activeSize = widget.activeFontSize ?? normalSize;
    final windowHeight = normalHeight * (count - 1) + activeHeight;
    final target = anchor.toDouble();
    final reducedMotion = MediaQuery.disableAnimationsOf(context);

    // 只保留一套文字节点。active 的小数部分同时驱动行位置、字号、字重和光晕，
    // 避免 AnimatedSwitcher 把两张文字纹理叠在一起后再缩放产生拖影。
    return Semantics(
      label: l10n('歌词'),
      child: SizedBox(
        height: windowHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final trackHeight = constraints.hasBoundedHeight
                ? constraints.maxHeight
                : windowHeight;
            final activeCenter = (trackHeight - windowHeight) / 2 +
                normalHeight * bias +
                activeHeight / 2;
            final availableWidth = constraints.hasBoundedWidth
                ? constraints.maxWidth
                : double.maxFinite;
            final scaler = MediaQuery.textScalerOf(context);
            final dir = Directionality.of(context);
            final baseMeasureStyle = DefaultTextStyle.of(context).style.merge(
                  TextStyle(
                    fontSize: activeSize,
                    height: 1.16,
                    fontWeight: FontWeight.w500,
                  ),
                );
            final metricsSig =
                '$payload|${availableWidth.round()}|$activeSize|$activeHeight|'
                '${dir.index}|$scaler';
            if (_miniMetricsSignature != metricsSig) {
              _miniMetricsSignature = metricsSig;
              _miniExpandedMetrics.clear();
            }
            Size expandedMetricsFor(int index) {
              if (index < 0 || index >= total) {
                return Size(availableWidth, activeHeight);
              }
              return _miniExpandedMetrics.putIfAbsent(index, () {
                final painter = TextPainter(
                  text: TextSpan(
                    text: lyrics.lines[index].text,
                    style: baseMeasureStyle,
                  ),
                  textDirection: dir,
                  textScaler: scaler,
                  maxLines: 2,
                )..layout(maxWidth: double.infinity);
                final fullWidth = painter.width;
                final minimumBalancedWidth = activeSize * 4 < availableWidth
                    ? activeSize * 4
                    : availableWidth;
                final balancedWidth = fullWidth > availableWidth
                    ? (fullWidth / 2 + activeSize * .6 + 2.0)
                        .clamp(minimumBalancedWidth, availableWidth)
                        .toDouble()
                    : availableWidth;
                painter.layout(maxWidth: balancedWidth);
                final visualLines = painter.computeLineMetrics().length;
                final measuredHeight = painter.height;
                painter.dispose();
                final requiredHeight =
                    math.max(measuredHeight, activeSize * 1.16 * visualLines) +
                        2.0;
                return Size(
                  balancedWidth,
                  requiredHeight > activeHeight ? requiredHeight : activeHeight,
                );
              });
            }

            return ClipRect(
              child: TweenAnimationBuilder<double>(
                key: ValueKey('mini-lyric-track-$payload'),
                tween: Tween<double>(begin: target, end: target),
                duration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 360),
                curve: Curves.easeInOutCubic,
                builder: (context, animatedActive, _) {
                  final first = (animatedActive.floor() - bias - 2)
                      .clamp(0, total)
                      .toInt();
                  final last = (animatedActive.ceil() - bias + count + 2)
                      .clamp(0, total)
                      .toInt();
                  final lower = animatedActive.floor();
                  final upper = animatedActive.ceil();
                  final blend = animatedActive - lower;
                  final focusHeight =
                      expandedMetricsFor(lower).height * (1 - blend) +
                          expandedMetricsFor(upper).height * blend;
                  final lines = <Widget>[];

                  // 轻微波浪：离当前行越近字号和行距越宽松，再往外逐步收拢，过渡更顺滑。
                  double waveFactor(double d) {
                    if (d <= 1.0) return 1.0 - 0.78 * d;
                    if (d >= 2.6) return 0.0;
                    final t = (d - 1.0) / 1.6;
                    return 0.22 * (1.0 + math.cos(math.pi * t)) / 2.0;
                  }

                  final s0 = (focusHeight + normalHeight * 1.12) / 2;
                  final s1 = normalHeight * 1.08;
                  final s2 = normalHeight * 0.90;
                  final s3 = normalHeight * 0.82;
                  double offsetFor(double d) {
                    if (d <= 1.0) return d * s0;
                    if (d <= 2.0) return s0 + (d - 1.0) * s1;
                    if (d <= 3.0) return s0 + s1 + (d - 2.0) * s2;
                    return s0 + s1 + s2 + (d - 3.0) * s3;
                  }

                  for (var i = first; i < last; i++) {
                    final distance = i - animatedActive;
                    final absoluteDistance = distance.abs();
                    final emphasis = active < 0
                        ? 0.0
                        : (1 - absoluteDistance).clamp(0.0, 1.0);
                    final sizeWave =
                        active < 0 ? 0.0 : waveFactor(absoluteDistance);
                    final metrics = emphasis > .001
                        ? expandedMetricsFor(i)
                        : Size(availableWidth, activeHeight);
                    final expandedHeight = metrics.height;
                    final lineHeight = normalHeight +
                        (expandedHeight - normalHeight) * emphasis;
                    final lineWidth = availableWidth +
                        (metrics.width - availableWidth) * emphasis;
                    final center =
                        activeCenter + distance.sign * offsetFor(absoluteDistance);
                    final top = center - lineHeight / 2;
                    final on = active >= 0 && i == anchor;
                    // 未唱行/已唱行按距离柔和递减：邻近句清晰（.58/.62），更远句逐步退淡。
                    final nearBoost = absoluteDistance <= 1.0
                        ? 1.0
                        : (1.0 - (absoluteDistance - 1.0) / 1.6)
                            .clamp(0.0, 1.0);
                    final inactiveAlpha = active < 0
                        ? .19
                        : distance > 0
                            ? .28 + .30 * nearBoost
                            : distance >= -1.5
                                ? .34 + .28 * nearBoost
                                : .28 + .12 * nearBoost;
                    // Keep the same vibrant accent highlight & word-by-word
                    // karaoke sweep as the music card; wallpaperHero only adds
                    // a subtle dark drop shadow for legibility over photos.
                    final activeInk = s.tintedText;
                    final backdropShadow = widget.wallpaperHero
                        ? Shadow(
                            color: (s.dark ? Colors.black : Colors.white)
                                .withValues(alpha: s.dark ? .58 : .72),
                            blurRadius: 16,
                            offset: const Offset(0, 2),
                          )
                        : null;
                    final style = TextStyle(
                      fontSize:
                          normalSize + (activeSize - normalSize) * sizeWave,
                      height: 1.16,
                      fontWeight: FontWeight.lerp(
                          FontWeight.w400, FontWeight.w500, emphasis),
                      color: Color.lerp(
                        s.text.withValues(alpha: inactiveAlpha),
                        activeInk,
                        emphasis,
                      ),
                      shadows: emphasis <= .001 || _lowPower
                          ? (backdropShadow == null ? null : [backdropShadow])
                          : [
                              if (backdropShadow != null) backdropShadow,
                              Shadow(
                                color:
                                    s.accent.withValues(alpha: .38 * emphasis),
                                blurRadius: 22,
                              ),
                              Shadow(
                                color:
                                    s.accent.withValues(alpha: .14 * emphasis),
                                blurRadius: 5,
                              ),
                            ],
                    );
                    final lineKey =
                        ValueKey('lyric-line-$i-${on ? "active" : "idle"}');
                    final timelineLine =
                        i < _timeline.lines.length ? _timeline.lines[i] : null;
                    final Widget lineWidget;
                    if (on && timelineLine != null && timelineLine.wordTimed) {
                      final sungColor = Color.lerp(
                        s.text.withValues(alpha: inactiveAlpha),
                        activeInk,
                        emphasis,
                      )!;
                      final unsungColor = Color.lerp(
                        s.text.withValues(alpha: inactiveAlpha),
                        s.text.withValues(alpha: .42),
                        emphasis,
                      )!;
                      lineWidget = ValueListenableBuilder<int>(
                        valueListenable: _positionNotifier,
                        builder: (context, posMs, _) {
                          final fill = timelineLine.wordFillAt(posMs);
                          return SoftKaraokeLine(
                            textKey: lineKey,
                            text: lyrics.lines[i].text,
                            completed: fill.completed,
                            currentWord: fill.currentWord,
                            wordProgress01: fill.wordProgress01,
                            style: style,
                            sungColor: sungColor,
                            unsungColor: unsungColor,
                            textAlign: widget.textAlign,
                            maxLines: 2,
                          );
                        },
                      );
                    } else {
                      final expanding = emphasis > .001;
                      lineWidget = Text(l10n(lyrics.lines[i].text),
                        key: lineKey,
                        maxLines: expanding ? 2 : 1,
                        softWrap: expanding,
                        overflow: expanding
                            ? TextOverflow.clip
                            : TextOverflow.ellipsis,
                        textAlign: widget.textAlign,
                        style: style,
                      );
                    }
                    lines.add(Positioned(
                      left: 0,
                      right: 0,
                      top: top,
                      height: lineHeight,
                      child: Align(
                        alignment: widget.textAlign == TextAlign.start
                            ? Alignment.centerLeft
                            : Alignment.center,
                        child: SizedBox(width: lineWidth, child: lineWidget),
                      ),
                    ));
                  }
                  return Stack(clipBehavior: Clip.hardEdge, children: lines);
                },
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final count = visibleLines;
    final liveLine = widget.media['lyricLine']?.toString().trim() ?? '';
    if (widget.currentLineMaxLines != null) {
      final maxLines = widget.currentLineMaxLines!.clamp(1, 2);
      final lineIndex = active < 0 ? 0 : active;
      final current = liveLine.isNotEmpty
          ? liveLine
          : lyrics.lines.isNotEmpty
              ? lyrics.lines[lineIndex].text
              : widget.media['lyricsReason']?.toString() ?? l10n('当前音源未提供歌词');
      final timelineLine = lineIndex >= 0 && lineIndex < _timeline.lines.length
          ? _timeline.lines[lineIndex]
          : null;
      final hasLyric = liveLine.isNotEmpty || lyrics.lines.isNotEmpty;
      final style = TextStyle(
          fontSize: Design.px(widget.fontSize ?? 26),
          height: 1.2,
          color: hasLyric ? s.tintedText : s.muted);
      final Widget line;
      if (hasLyric &&
          timelineLine != null &&
          timelineLine.wordTimed &&
          timelineLine.text.trim() == current.trim()) {
        line = ValueListenableBuilder<int>(
            valueListenable: _positionNotifier,
            builder: (context, posMs, _) {
              final fill = timelineLine.wordFillAt(posMs);
              return SoftKaraokeLine(
                  textKey: const ValueKey('current-lyric-wrapped'),
                  text: current,
                  completed: fill.completed,
                  currentWord: fill.currentWord,
                  wordProgress01: fill.wordProgress01,
                  style: style,
                  sungColor: s.tintedText,
                  unsungColor: s.text.withValues(alpha: .52),
                  textAlign: TextAlign.center,
                  maxLines: maxLines);
            });
      } else {
        line = Text(l10n(current),
            key: const ValueKey('current-lyric-wrapped'),
            textAlign: TextAlign.center,
            softWrap: true,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: style);
      }
      return Semantics(
          label: l10n('当前歌词'),
          child: SizedBox(
              height: rowHeight * maxLines,
              width: double.infinity,
              child: Center(
                  child: SizedBox(
                      width: double.infinity,
                      child: LyricLineTransition(
                          transitionKey: ValueKey(
                              'dock-lyric-$payload-$lineIndex-$current'),
                          travel: .72,
                          child: line)))));
    }
    if (lyrics.lines.isEmpty && liveLine.isNotEmpty) {
      final lines = count == 1
          ? [liveLine]
          : [
              widget.media['lyricPrevious']?.toString() ?? '',
              liveLine,
              widget.media['lyricNext']?.toString() ?? '',
            ];
      final heroShadow = widget.wallpaperHero
          ? Shadow(
              color: (s.dark ? Colors.black : Colors.white)
                  .withValues(alpha: s.dark ? .58 : .72),
              blurRadius: 16,
              offset: const Offset(0, 2),
            )
          : null;
      final liveHeight = widget.wallpaperHero
          ? (widget.activeLineHeight ?? widget.lineHeight ?? rowHeight)
          : rowHeight;
      return SizedBox(
          height: liveHeight * count,
          child: LyricLineTransition(
              transitionKey: ValueKey('live-lyric-$liveLine'),
              travel: 1 / count,
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < lines.length; i++)
                      SizedBox(
                          height: liveHeight,
                          width: double.infinity,
                          child: Align(
                              alignment: widget.textAlign == TextAlign.start
                                  ? Alignment.centerLeft
                                  : Alignment.center,
                              child: Text(l10n(lines[i]),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: widget.textAlign,
                                  style: TextStyle(
                                      fontSize: widget.wallpaperHero
                                          ? ((lines.length == 1 || i == 1)
                                              ? (widget.activeFontSize ??
                                                  Design.px(36))
                                              : (widget.fontSize ??
                                                  Design.px(21)))
                                          : Design.px(widget.fontSize ?? 20),
                                      fontWeight: widget.wallpaperHero &&
                                              (lines.length == 1 || i == 1)
                                          ? FontWeight.w500
                                          : FontWeight.w400,
                                      color: (lines.length == 1 || i == 1)
                                          ? s.tintedText
                                          : s.text.withValues(
                                              alpha: widget.wallpaperHero
                                                  ? .56
                                                  : .55),
                                      shadows: heroShadow == null
                                          ? null
                                          : [
                                              heroShadow,
                                              if (lines.length == 1 || i == 1)
                                                Shadow(
                                                    color: s.accent
                                                        .withValues(alpha: .36),
                                                    blurRadius: 20),
                                            ]))))
                  ])));
    }
    if (lyrics.lines.isEmpty) {
      if (widget.wallpaperHero) return const SizedBox.shrink();
      // mini 的行高已经是逻辑像素。再乘一次 Design.px 会把占位缩成一小条，
      // 在撑开的歌词窗里上下各空出一大块。
      final leading = count > 0 ? count - 1 : 0;
      final emptyHeight = widget.mini
          ? (widget.lineHeight ?? rowHeight) * leading +
              (widget.activeLineHeight ?? widget.lineHeight ?? rowHeight)
          : rowHeight * count;
      return SizedBox(
          height: emptyHeight,
          child: Center(
              child: Text(l10n(widget.media['lyricsReason']?.toString() ?? l10n('当前音源未提供歌词')),
                  key: const ValueKey('lyrics-empty'),
                  maxLines: count == 1 ? 1 : null,
                  overflow: TextOverflow.ellipsis,
                  textAlign: widget.textAlign,
                  style: TextStyle(
                      fontSize: widget.mini
                          ? (widget.fontSize ?? 19)
                          : Design.px(widget.fontSize ?? 19),
                      color: s.muted))));
    }
    if (widget.mini) return _miniWindow(s);
    return Semantics(
        label: l10n('歌词'),
        child: LayoutBuilder(builder: (context, constraints) {
          final fontSize =
              Design.px(widget.fontSize ?? (widget.compact ? 20 : 22));
          final signature =
              '$payload|${constraints.maxWidth}|$fontSize|$rowHeight';
          if (_layoutSignature != signature) {
            final heights = <double>[];
            final offsets = <double>[0.0];
            for (final item in lyrics.lines) {
              final painter = TextPainter(
                  text: TextSpan(
                      text: item.text,
                      style: TextStyle(fontSize: fontSize, height: 1.18)),
                  textDirection: TextDirection.ltr)
                ..layout(maxWidth: constraints.maxWidth);
              final renderedLines = painter
                  .computeLineMetrics()
                  .length
                  .clamp(1, widget.visibleLines ?? 3);
              painter.dispose();
              heights.add(rowHeight * renderedLines);
              offsets.add(offsets.last + heights.last);
            }
            _layoutSignature = signature;
            _lineHeights = heights;
            _lineOffsets = offsets;
          }
          return SizedBox(
              height: rowHeight * count,
              child: ListView.builder(
                key: const ValueKey('lyrics-scroll'),
                controller: scroll,
                addRepaintBoundaries: false,
                addAutomaticKeepAlives: false,
                padding:
                    EdgeInsets.symmetric(vertical: rowHeight * (count - 1) / 2),
                itemCount: lyrics.lines.length,
                itemBuilder: (context, i) {
                  final on = i == active;
                  final lineKey =
                      ValueKey('lyric-line-$i-${on ? "active" : "idle"}');
                  final timelineLine =
                      i < _timeline.lines.length ? _timeline.lines[i] : null;
                  final baseStyle = TextStyle(
                      fontSize: fontSize,
                      height: 1.18,
                      color: on ? s.tintedText : s.muted,
                      fontWeight: on ? FontWeight.w500 : FontWeight.w400);
                  final Widget child;
                  if (on && timelineLine != null && timelineLine.wordTimed) {
                    child = ValueListenableBuilder<int>(
                      valueListenable: _positionNotifier,
                      builder: (context, posMs, _) {
                        final fill = timelineLine.wordFillAt(posMs);
                        return SoftKaraokeLine(
                          textKey: lineKey,
                          text: lyrics.lines[i].text,
                          completed: fill.completed,
                          currentWord: fill.currentWord,
                          wordProgress01: fill.wordProgress01,
                          style: baseStyle,
                          sungColor: s.tintedText,
                          unsungColor: s.muted,
                          textAlign: widget.textAlign,
                        );
                      },
                    );
                  } else {
                    child = Text(l10n(lyrics.lines[i].text),
                        key: lineKey,
                        softWrap: true,
                        textAlign: widget.textAlign,
                        style: baseStyle);
                  }
                  return SizedBox(
                      height:
                          _lineHeights.isEmpty ? rowHeight : _lineHeights[i],
                      child: Align(
                          alignment: widget.textAlign == TextAlign.start
                              ? Alignment.centerLeft
                              : Alignment.center,
                          child: child));
                },
              ));
        }));
  }
}
