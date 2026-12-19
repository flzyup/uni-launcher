import 'lyric_timeline.dart';

class LyricLine {
  final int? timeMs;
  final String text;
  final String translation;
  const LyricLine(this.text, [this.timeMs, this.translation = '']);
}

/// LRC or plain text from the active source. Never invent timing for plain text.
class Lyrics {
  final List<LyricLine> lines;
  final bool timed;
  const Lyrics(this.lines, {this.timed = false});
  factory Lyrics.parse(Object? payload) {
    if (payload is! String || payload.length > 131072) return const Lyrics([]);
    final tags = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
    final offsetTag = RegExp(r'\[offset:([+-]?\d+)\]', caseSensitive: false)
        .firstMatch(payload);
    final offset = int.tryParse(offsetTag?.group(1) ?? '') ?? 0;
    final timed = <LyricLine>[], plain = <LyricLine>[];
    for (final raw in payload.split(RegExp(r'\r?\n')).take(2000)) {
      final matches = tags.allMatches(raw).toList();
      final text = raw.replaceAll(tags, '').trim();
      if (text.isEmpty ||
          RegExp(r'^\[[a-z]+:.*\]$', caseSensitive: false).hasMatch(text))
        continue;
      if (matches.isEmpty) {
        plain.add(LyricLine(text));
        continue;
      }
      for (final match in matches) {
        final seconds = int.parse(match.group(2)!);
        if (seconds >= 60) continue;
        final fraction = (match.group(3) ?? '').padRight(3, '0');
        final time = int.parse(match.group(1)!) * 60000 +
            seconds * 1000 +
            int.parse(fraction) +
            offset;
        timed.add(LyricLine(text, time.clamp(0, 2147483647)));
      }
    }
    timed.sort((a, b) => a.timeMs!.compareTo(b.timeMs!));
    return timed.isEmpty ? Lyrics(plain) : Lyrics(timed, timed: true);
  }
  /// The same document the cluster cast panel renders.
  ///
  /// The card used to parse `media['lyrics']` on its own while the cast panel read
  /// `media['lyricTimeline']`. Two documents means two answers: the card highlighted a credit
  /// line at 0–3 s that the word-timed document does not contain, and the panel showed the gap
  /// the catalogue left behind. A timeline in the payload now wins over the raw text.
  factory Lyrics.fromTimeline(LyricTimeline timeline) {
    if (timeline.lines.isEmpty) return const Lyrics([]);
    return Lyrics(
        List<LyricLine>.unmodifiable(timeline.lines
            .map((line) => LyricLine(line.text, line.timeMs, line.translation))),
        timed: true);
  }

  int activeAt(int positionMs) {
    if (!timed || lines.isEmpty || positionMs < lines.first.timeMs!) return -1;
    int low = 0, high = lines.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (lines[mid].timeMs! <= positionMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }
}

class MediaTimeline {
  final int positionMs, durationMs, sampledAtMs;
  final double speed;
  final bool playing, known;
  MediaTimeline.fromJson(Map<String, dynamic> media)
      : positionMs = (media['positionMs'] as num?)?.toInt() ?? 0,
        durationMs = (media['durationMs'] as num?)?.toInt() ?? 0,
        sampledAtMs = (media['sampledAtMs'] as num?)?.toInt() ?? 0,
        speed = (media['speed'] as num?)?.toDouble() ?? 1,
        playing = media['playing'] == true,
        known = media['positionKnown'] == true;
  int at(int nowMs) {
    final rate = speed > 0 ? speed : 1.0;
    final elapsed = playing && sampledAtMs > 0
        ? (nowMs - sampledAtMs).clamp(0, 86400000) * rate
        : 0;
    return (positionMs + elapsed)
        .round()
        .clamp(0, durationMs > 0 ? durationMs : 2147483647);
  }
}

/// Minimum backward position delta (ms) during active playback treated as an
/// intentional user seek when the native anchor itself moved backward (or > drift cap).
const int kLyricBackwardSeekThresholdMs = 1500;

/// Larger backward drift tolerance (ms) when native `PlaybackState` anchor
/// itself moved forward (e.g. a player re-syncing after prolonged extrapolation
/// clock skew without any backward seek).
const int kLyricBackwardDriftThresholdMs = 4000;

/// Canonical track identity for lyric clock isolation across song/source changes.
String lyricTrackSignature(Map<String, dynamic> media) {
  final source = media['source']?.toString() ?? '';
  final title = media['title']?.toString() ?? '';
  final artist = media['artist']?.toString() ?? '';
  return '$source|$title|$artist';
}

/// Monotonic playback clock for lyric rendering.
///
/// Absorbs small backward re-anchors emitted when native `MediaAdapter`
/// re-syncs coarse 1-second AVRCP / session `PlaybackState` positions during
/// continuous playback, while immediately allowing intentional backward seeks,
/// paused slider scrubs, track restarts, track switches, and lyric refreshes.
class LyricPlaybackClock {
  bool _initialized = false;
  String _trackSignature = '';
  String _lyricSignature = '';
  int _positionMs = 0;
  int _lastAnchorPosMs = 0;
  bool _wasPlaying = false;

  int get positionMs => _positionMs;

  void reset() {
    _initialized = false;
    _trackSignature = '';
    _lyricSignature = '';
    _positionMs = 0;
    _lastAnchorPosMs = 0;
    _wasPlaying = false;
  }

  ({int positionMs, bool backwardSeek}) sample(
    MediaTimeline timeline, {
    required int nowMs,
    required String trackSignature,
    required String lyricSignature,
    bool forceReset = false,
  }) {
    if (!timeline.known) {
      _initialized = false;
      _trackSignature = trackSignature;
      _lyricSignature = lyricSignature;
      _positionMs = 0;
      _lastAnchorPosMs = timeline.positionMs;
      _wasPlaying = timeline.playing;
      return (positionMs: 0, backwardSeek: false);
    }

    final rawPos = timeline.at(nowMs);
    final contextChanged = !_initialized ||
        forceReset ||
        trackSignature != _trackSignature ||
        lyricSignature != _lyricSignature;
    if (contextChanged) {
      _initialized = true;
      _trackSignature = trackSignature;
      _lyricSignature = lyricSignature;
      _positionMs = rawPos;
      _lastAnchorPosMs = timeline.positionMs;
      _wasPlaying = timeline.playing;
      return (positionMs: rawPos, backwardSeek: false);
    }

    if (rawPos >= _positionMs) {
      _positionMs = rawPos;
      _lastAnchorPosMs = timeline.positionMs;
      _wasPlaying = timeline.playing;
      return (positionMs: rawPos, backwardSeek: false);
    }

    final backwardDelta = _positionMs - rawPos;
    final nativeMovedBackward = timeline.positionMs < _lastAnchorPosMs;
    final backwardThresholdMs =
        nativeMovedBackward || !_wasPlaying || !timeline.playing
            ? kLyricBackwardSeekThresholdMs
            : kLyricBackwardDriftThresholdMs;
    final pausedSeek = !_wasPlaying &&
        !timeline.playing &&
        timeline.positionMs != _lastAnchorPosMs;
    final restartToZero = timeline.positionMs <= 200 &&
        _lastAnchorPosMs >= 500 &&
        _positionMs >= 600 &&
        timeline.positionMs < _lastAnchorPosMs;
    if (backwardDelta >= backwardThresholdMs ||
        pausedSeek ||
        restartToZero) {
      _positionMs = rawPos;
      _lastAnchorPosMs = timeline.positionMs;
      _wasPlaying = timeline.playing;
      return (positionMs: rawPos, backwardSeek: true);
    }

    // Absorb minor backward re-anchor / pause-edge drift; keep anchor metadata fresh.
    _lastAnchorPosMs = timeline.positionMs;
    _wasPlaying = timeline.playing;
    return (positionMs: _positionMs, backwardSeek: false);
  }
}

/// Finds the line matching [liveLine] closest to [anchor], breaking ties forward
/// so repeated chorus lines never snap backward to an earlier verse/chorus.
int matchNearestLyricLine(Lyrics lyrics, String liveLine, int anchor) {
  final needle = liveLine.trim();
  if (needle.isEmpty || lyrics.lines.isEmpty) return -1;
  final clampedAnchor = anchor < 0
      ? 0
      : (anchor >= lyrics.lines.length ? lyrics.lines.length - 1 : anchor);
  if (lyrics.lines[clampedAnchor].text.trim() == needle) {
    return clampedAnchor;
  }
  var best = -1;
  var bestDist = 1 << 30;
  for (var i = 0; i < lyrics.lines.length; i++) {
    if (lyrics.lines[i].text.trim() != needle) continue;
    final dist = (i - clampedAnchor).abs();
    if (dist < bestDist || (dist == bestDist && i >= clampedAnchor)) {
      bestDist = dist;
      best = i;
    }
  }
  return best;
}

/// Resolves the active lyric line from [positionMs] and optional realtime
/// [liveLine], preventing lagging broadcasts or duplicate chorus lines from
/// pulling timed/word-timed lyrics backward during normal playback.
int resolveLyricActiveLine({
  required Lyrics lyrics,
  required bool timelineKnown,
  required int positionMs,
  required String liveLine,
  required int currentActive,
  required bool allowBackward,
  bool hasWordTiming = false,
  String suppressedLiveLine = '',
}) {
  var next = timelineKnown ? lyrics.activeAt(positionMs) : -1;
  final trimmedLive = liveLine.trim();
  final useLiveLine = trimmedLive.isNotEmpty &&
      trimmedLive != suppressedLiveLine &&
      lyrics.lines.isNotEmpty &&
      !(hasWordTiming && timelineKnown);
  if (useLiveLine) {
    final anchor = next >= 0 ? next : (currentActive >= 0 ? currentActive : 0);
    final found = matchNearestLyricLine(lyrics, trimmedLive, anchor);
    if (found >= 0 &&
        (!lyrics.timed || !timelineKnown || allowBackward || found >= next)) {
      next = found;
    }
  }
  if (!allowBackward &&
      lyrics.timed &&
      timelineKnown &&
      currentActive >= 0 &&
      next < currentActive) {
    next = currentActive;
  }
  return next;
}
