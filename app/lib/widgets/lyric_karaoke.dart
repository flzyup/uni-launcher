import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../model/lyric_timeline.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import '../l10n/uni_l10n.dart';

/// Single-[Text] pixel-level karaoke line with a soft gradient wipe edge.
///
/// Uses a direct foreground linear gradient [Paint] on [TextStyle] (avoiding
/// an offscreen [ShaderMask] `saveLayer` per frame) and caches `TextPainter`
/// measurements across word-progress ticks.
class SoftKaraokeLine extends StatefulWidget {
  final Key? textKey;
  final String text;
  final String completed;
  final String currentWord;
  final double wordProgress01;
  final TextStyle style;
  final Color sungColor;
  final Color unsungColor;
  final TextAlign textAlign;
  final double softEdgePx;
  final int maxLines;

  const SoftKaraokeLine({
    super.key,
    this.textKey,
    required this.text,
    required this.completed,
    required this.currentWord,
    required this.wordProgress01,
    required this.style,
    required this.sungColor,
    required this.unsungColor,
    this.textAlign = TextAlign.start,
    this.softEdgePx = 10.0,
    this.maxLines = 1,
  });

  @override
  State<SoftKaraokeLine> createState() => _SoftKaraokeLineState();
}

class _SoftKaraokeLineState extends State<SoftKaraokeLine> {
  String _fullKey = '';
  double _fullW = 0.0;
  String _wordKey = '';
  double _doneW = 0.0;
  double _nextW = 0.0;
  String _runesText = '';
  List<int> _runes = const <int>[];

  static double _measureWidth(
    String value,
    TextStyle measureStyle,
    TextDirection dir,
    TextScaler scaler,
  ) {
    if (value.isEmpty) return 0.0;
    final painter = TextPainter(
      text: TextSpan(text: value, style: measureStyle),
      textDirection: dir,
      maxLines: 1,
      textScaler: scaler,
      textWidthBasis: TextWidthBasis.longestLine,
    )..layout(maxWidth: double.infinity);
    final w = painter.width;
    painter.dispose();
    return w;
  }

  static TextStyle _withoutColor(TextStyle base, Paint foreground) => TextStyle(
        inherit: base.inherit,
        fontSize: base.fontSize,
        fontWeight: base.fontWeight,
        fontStyle: base.fontStyle,
        letterSpacing: base.letterSpacing,
        wordSpacing: base.wordSpacing,
        textBaseline: base.textBaseline,
        height: base.height,
        leadingDistribution: base.leadingDistribution,
        locale: base.locale,
        foreground: foreground,
        background: base.background,
        shadows: base.shadows,
        fontFeatures: base.fontFeatures,
        fontVariations: base.fontVariations,
        decoration: base.decoration,
        decorationColor: base.decorationColor,
        decorationStyle: base.decorationStyle,
        decorationThickness: base.decorationThickness,
        fontFamily: base.fontFamily,
        fontFamilyFallback: base.fontFamilyFallback,
      );

  @override
  Widget build(BuildContext context) {
    if (widget.text.isEmpty) return const SizedBox.shrink();
    final progress = widget.wordProgress01.clamp(0.0, 1.0);
    if (widget.maxLines > 1) {
      return _wrappedLine(progress);
    }
    // Fully unsung or fully sung short-circuits without building a shader.
    if (widget.completed.isEmpty &&
        (widget.currentWord.isEmpty || progress <= 0.001)) {
      return Text(l10n(widget.text),
        key: widget.textKey,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        textAlign: widget.textAlign,
        style: widget.style.copyWith(color: widget.unsungColor, shadows: null),
      );
    }
    if (widget.completed.length >= widget.text.length &&
        widget.currentWord.isEmpty) {
      return Text(l10n(widget.text),
        key: widget.textKey,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        textAlign: widget.textAlign,
        style: widget.style.copyWith(color: widget.sungColor),
      );
    }

    return LayoutBuilder(builder: (context, constraints) {
      final maxW = constraints.hasBoundedWidth && constraints.maxWidth.isFinite
          ? constraints.maxWidth
          : 0.0;
      if (maxW <= 0.0) {
        return Text(l10n(widget.text),
          key: widget.textKey,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          textAlign: widget.textAlign,
          style: widget.style.copyWith(color: widget.sungColor),
        );
      }

      final scaler = MediaQuery.textScalerOf(context);
      final dir = Directionality.of(context);
      final measureStyle =
          widget.style.copyWith(color: Colors.white, shadows: null);
      final styleSig =
          '${measureStyle.fontSize}|${measureStyle.fontWeight?.value}|'
          '${measureStyle.letterSpacing}|${measureStyle.fontFamily}|'
          '${dir.index}|$scaler';

      final fullKey = '${l10n(widget.text)}|$styleSig';
      if (_fullKey != fullKey) {
        _fullKey = fullKey;
        _fullW = _measureWidth(widget.text, measureStyle, dir, scaler);
      }
      final wordKey = '${widget.completed}\u0000${widget.currentWord}|$styleSig';
      if (_wordKey != wordKey) {
        _wordKey = wordKey;
        _doneW = _measureWidth(widget.completed, measureStyle, dir, scaler);
        _nextW = widget.currentWord.isEmpty
            ? _doneW
            : _measureWidth(
                widget.completed + widget.currentWord,
                measureStyle,
                dir,
                scaler,
              );
      }

      final visibleW = _fullW > maxW ? maxW : _fullW;
      final wordW = (_nextW - _doneW).clamp(0.0, double.infinity);
      final wipeInTextPx = (_doneW + wordW * progress).clamp(0.0, visibleW);

      final textStartPx = switch (widget.textAlign) {
        TextAlign.center => ((maxW - visibleW) * 0.5).clamp(0.0, maxW),
        TextAlign.right || TextAlign.end => (maxW - visibleW).clamp(0.0, maxW),
        _ => 0.0,
      };
      final edge = widget.softEdgePx < 2.0 ? 2.0 : widget.softEdgePx;
      final wipePx = textStartPx + wipeInTextPx;
      final solidStop = ((wipePx - edge * 0.35) / maxW).clamp(0.0, 1.0);
      final fadeStop = ((wipePx + edge * 0.65) / maxW).clamp(solidStop, 1.0);

      final paint = Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(maxW, 0),
          [
            widget.sungColor,
            widget.sungColor,
            widget.unsungColor,
            widget.unsungColor,
          ],
          [0.0, solidStop, fadeStop, 1.0],
        );

      return SizedBox(
        width: double.infinity,
        child: Text(l10n(widget.text),
          key: widget.textKey,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          textAlign: widget.textAlign,
          style: _withoutColor(widget.style, paint),
        ),
      );
    });
  }

  /// A wrapped dock lyric cannot use one horizontal shader edge: every visual
  /// row would receive the same wipe position. Split only the currently sung
  /// rune instead. This keeps the two-line dock cheap while preserving a
  /// continuous-looking word transition for Latin words and CJK glyphs.
  Widget _wrappedLine(double progress) {
    if (_runesText != widget.text) {
      _runesText = widget.text;
      _runes = widget.text.runes.toList(growable: false);
    }
    final runes = _runes;
    final completedCount = widget.completed.runes.length.clamp(0, runes.length);
    final currentCount =
        widget.currentWord.runes.length.clamp(0, runes.length - completedCount);
    final fill = currentCount * progress;
    final fullyFilled = fill.floor().clamp(0, currentCount);
    final partial = (fill - fullyFilled).clamp(0.0, 1.0);
    final sungEnd = completedCount + fullyFilled;
    final partialEnd =
        partial > 0.001 && sungEnd < runes.length ? sungEnd + 1 : sungEnd;

    String slice(int start, int end) =>
        String.fromCharCodes(runes.sublist(start, end));

    final sungStyle = widget.style.copyWith(color: widget.sungColor);
    final unsungStyle =
        widget.style.copyWith(color: widget.unsungColor, shadows: null);
    final spans = <InlineSpan>[];
    if (sungEnd > 0) {
      spans.add(TextSpan(text: slice(0, sungEnd), style: sungStyle));
    }
    if (partialEnd > sungEnd) {
      spans.add(TextSpan(
          text: slice(sungEnd, partialEnd),
          style: widget.style.copyWith(
              color: Color.lerp(widget.unsungColor, widget.sungColor, partial),
              shadows: partial > .55 ? widget.style.shadows : null)));
    }
    if (partialEnd < runes.length) {
      spans.add(
          TextSpan(text: slice(partialEnd, runes.length), style: unsungStyle));
    }

    return Text.rich(
      TextSpan(children: spans),
      key: widget.textKey,
      maxLines: widget.maxLines,
      softWrap: true,
      overflow: TextOverflow.ellipsis,
      textAlign: widget.textAlign,
    );
  }
}

/// A single low-cost line/window transition shared by card and dock lyrics.
///
/// [AnimatedSwitcher] owns one transient ticker for the visible lyric view; the
/// word fill itself still comes from [LyricsView]'s existing media clock.
/// The old line is physically pulled upward while the new line rises from
/// below. Keeping both layers opaque and clipping them at a shared boundary
/// avoids the disconnected flash caused by a conventional cross-fade.
class LyricLineTransition extends StatelessWidget {
  final Key transitionKey;
  final Widget child;
  final Alignment alignment;
  final Duration duration;
  final double travel;

  const LyricLineTransition({
    super.key,
    required this.transitionKey,
    required this.child,
    this.alignment = Alignment.center,
    this.duration = const Duration(milliseconds: 320),
    this.travel = .6,
  });

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reducedMotion ? Duration.zero : duration,
      reverseDuration: reducedMotion ? Duration.zero : duration,
      switchInCurve: Curves.easeInOutCubic,
      switchOutCurve: Curves.easeInOutCubic,
      layoutBuilder: (currentChild, previousChildren) => ClipRect(
        child: Stack(
          alignment: alignment,
          fit: StackFit.passthrough,
          children: [
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        ),
      ),
      transitionBuilder: (child, animation) =>
          _LyricLineMotion(animation: animation, travel: travel, child: child),
      child: KeyedSubtree(key: transitionKey, child: child),
    );
  }
}

class _LyricLineMotion extends AnimatedWidget {
  final Widget child;
  final double travel;

  const _LyricLineMotion({
    required Animation<double> animation,
    required this.travel,
    required this.child,
  }) : super(listenable: animation);

  Animation<double> get animation => listenable as Animation<double>;

  @override
  Widget build(BuildContext context) {
    final value = animation.value.clamp(0.0, 1.0);
    final outgoing = animation.status == AnimationStatus.reverse;
    final progress = outgoing ? 1 - value : value;
    final offsetY = outgoing ? -travel * progress : travel * (1 - progress);
    return ClipRect(
      clipper: _LyricMotionClipper(progress: progress, outgoing: outgoing),
      child: FractionalTranslation(
        translation: Offset(0, offsetY),
        child: child,
      ),
    );
  }
}

class _LyricMotionClipper extends CustomClipper<Rect> {
  final double progress;
  final bool outgoing;

  const _LyricMotionClipper({required this.progress, required this.outgoing});

  @override
  Rect getClip(Size size) {
    final boundary = size.height * (1 - progress);
    return outgoing
        ? Rect.fromLTRB(0, 0, size.width, boundary)
        : Rect.fromLTRB(0, boundary, size.width, size.height);
  }

  @override
  bool shouldReclip(_LyricMotionClipper oldClipper) =>
      progress != oldClipper.progress || outgoing != oldClipper.outgoing;
}

/// One line whose sung part is painted in the highlight colour.
///
/// Two identical text layers are stacked and the top one is clipped to the measured width
/// of [sung]. The clip is a pixel width, not a glyph count, so the edge lands exactly where
/// the last sung glyph ends, at any font size or [MediaQuery.textScalerOf].
///
/// Single line only: a wrapped paragraph cannot be filled left-to-right across its rows, and
/// on the card and the dock a lyric line is one row by design.
class KaraokeText extends StatelessWidget {
  final String text;
  final String sung;
  final TextStyle style;
  final TextStyle sungStyle;
  final TextAlign textAlign;

  const KaraokeText({
    super.key,
    required this.text,
    required this.sung,
    required this.style,
    required this.sungStyle,
    this.textAlign = TextAlign.center,
  });

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    if (sung.isEmpty || !text.startsWith(sung)) return _layer(text, style);
    if (sung == text) return _layer(text, sungStyle);
    return LayoutBuilder(builder: (context, constraints) {
      if (!constraints.hasBoundedWidth) return _layer(text, style);
      final painter = TextPainter(
        text: TextSpan(text: sung, style: style),
        textDirection: Directionality.of(context),
        textAlign: textAlign,
        maxLines: 1,
        textScaler: MediaQuery.textScalerOf(context),
        textWidthBasis: TextWidthBasis.longestLine,
      )..layout(maxWidth: constraints.maxWidth);
      final edge = painter.width;
      painter.dispose();
      return Stack(
        clipBehavior: Clip.hardEdge,
        alignment: Alignment.center,
        children: [
          _layer(text, style),
          ClipRect(
            clipper: _EdgeClipper(edge),
            child: _layer(text, sungStyle),
          ),
        ],
      );
    });
  }

  Widget _layer(String value, TextStyle textStyle) => SizedBox(
        width: double.infinity,
        child: Text(l10n(value),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: textStyle,
        ),
      );
}

class _EdgeClipper extends CustomClipper<Rect> {
  final double edge;
  const _EdgeClipper(this.edge);

  @override
  Rect getClip(Size size) {
    final limit = edge < 0 ? 0.0 : (edge > size.width ? size.width : edge);
    return Rect.fromLTWH(0, 0, limit, size.height);
  }

  @override
  bool shouldReclip(_EdgeClipper old) => old.edge != edge;
}

/// Three-row lyric panel driven by a [LyricTimeline] and a playback position.
///
/// The parent owns the clock: it passes the position it already derives from the media
/// snapshot (corrected for pause, speed and seek), so this widget stays stateless and
/// testable. [estimatedKaraoke] is the opt-in guess for plain-LRC documents, where no
/// document knows which syllable is being sung.
class LyricKaraokePanel extends StatelessWidget {
  final LyricTimeline timeline;
  final int positionMs;
  final String emptyReason;
  final double fontSize;
  final double rowHeight;
  final bool estimatedKaraoke;

  LyricKaraokePanel({
    super.key,
    required this.timeline,
    required this.positionMs,
    this.emptyReason = '当前音源未提供歌词',
    this.fontSize = 26,
    this.rowHeight = 36,
    this.estimatedKaraoke = false,
  });

  @override
  Widget build(BuildContext context) {
    final surface = SurfaceStyle.of(context);
    final size = Design.px(fontSize);
    final row = Design.px(rowHeight);
    final secondary = Design.px(fontSize * 0.78);
    if (timeline.isEmpty) {
      return SizedBox(
        height: row * 3,
        child: Center(
          child: Text(l10n(emptyReason),
            key: const ValueKey('lyric-karaoke-empty'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: Design.px(fontSize * 0.72), color: surface.muted),
          ),
        ),
      );
    }
    final cursor = timeline.at(positionMs);
    final muted =
        TextStyle(fontSize: secondary, height: 1.18, color: surface.muted);
    final accent = TextStyle(
      fontSize: size,
      height: 1.18,
      color: surface.accent,
      fontWeight: FontWeight.w600,
    );
    final glow = TextStyle(
      fontSize: size,
      height: 1.18,
      color: surface.accent,
      fontWeight: FontWeight.w600,
      shadows: [
        Shadow(color: surface.accent.withValues(alpha: 0.45), blurRadius: 12)
      ],
    );

    final rows = <Widget>[];
    void addLine(
      String value,
      TextStyle base, {
      String sung = '',
    }) {
      rows.add(SizedBox(
        height: row,
        child: Align(
          alignment: Alignment.center,
          child: value.isEmpty
              ? const SizedBox.shrink()
              : KaraokeText(
                  text: value,
                  sung: sung,
                  style: base,
                  // Only the active row is ever given a prefix, so the glow layer is
                  // reserved for it; muted rows fall through the empty-prefix path.
                  sungStyle: glow,
                ),
        ),
      ));
    }

    if (cursor.interlude) {
      if (cursor.previous.isNotEmpty) addLine(cursor.previous, muted);
      addLine(cursor.next, accent);
    } else {
      if (cursor.previous.isNotEmpty) addLine(cursor.previous, muted);
      addLine(
        cursor.text,
        accent,
        sung: estimatedKaraoke ? cursor.estimatedSungPrefix : cursor.sungPrefix,
      );
      addLine(cursor.translation.isNotEmpty ? cursor.translation : cursor.next,
          muted);
    }
    return Semantics(
      label: l10n('歌词'),
      child: SizedBox(
        height: row * 3,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: rows,
        ),
      ),
    );
  }
}
