import 'package:flutter/material.dart';
import 'spectrum_painter.dart';
import '../platform/audio_spectrum.dart';
import '../theme/launcher_theme.dart';
import '../theme/design_tokens.dart';
import 'border_beam.dart';
import '../l10n/uni_l10n.dart';

/// True when [media] carries a recognized non-empty track title.
bool mediaHasRecognizedTrack(Map<String, dynamic> media) =>
    '${media['title'] ?? ''}'.trim().isNotEmpty;

/// Spectrum animations only run when live playback is active for a recognized
/// song; otherwise spectrum bars reset cleanly to zero instead of freezing.
bool mediaSpectrumPlaying(Map<String, dynamic> media, {bool demo = false}) =>
    !demo && media['playing'] == true && mediaHasRecognizedTrack(media);

/// Only the tiny painted region repaints when a native FFT frame arrives.
/// There is no per-spectrum ticker, per-frame setState, bitmap, shader
/// animation or blur. While the FFT stream is live, packets are picked up on the shared
/// [DecorationClock] beat, so the spectrum shares its frame with the beams
/// instead of every packet forcing a frame of its own; without a live stream
/// (paused, hidden, capture unavailable) nothing ticks.
class AudioSpectrum extends StatefulWidget {
  final bool playing;
  final double height;
  final AudioSpectrumService? service;

  /// 指定画法（bars / segments / mirror / outline）；null 跟随设置里的频谱样式。
  /// 卡片、底栏、铺满档和负一屏都不传：用户在设置里换哪一款，这些位置一起换。
  final String? style;

  /// 柱数是否跟着实际宽度走。
  ///
  /// 桌面卡片从 3 格宽到 11 格宽差三倍多，写死 24 根时窄卡挤成一排细线、
  /// 宽卡稀得像刻度。底栏宽度固定，不传，仍是 24 段一一对应。
  final bool autoBars;

  /// 铺满播放页这种横跨整卡的频谱：按宽度加密到 28–52 段，避免 24 根被拉成粗条。
  final bool spread;

  /// 负一屏壁纸融合模式：采用半透明柔和渐变与镜面倒影，不画生硬底槽，
  /// 让壁纸色彩与细节自然透出。
  final bool ambientHero;

  /// 整体透明度，画在频谱自己的层里，不走外层 Opacity。
  final double opacity;

  /// 顶部淡出占高度的比例。0 表示不淡出。
  final double fadeTop;

  /// 左右两端淡出各占宽度的比例。0 表示不淡出。
  final double fadeX;
  const AudioSpectrum(
      {super.key,
      required this.playing,
      this.height = 42,
      this.service,
      this.style,
      this.autoBars = false,
      this.spread = false,
      this.ambientHero = false,
      this.opacity = 1,
      this.fadeTop = 0,
      this.fadeX = 0});
  @override
  State<AudioSpectrum> createState() => _AudioSpectrumState();
}

class _SpectrumFrames extends ChangeNotifier {
  void ping() => notifyListeners();
}

class _AudioSpectrumState extends State<AudioSpectrum>
    with WidgetsBindingObserver {
  late AudioSpectrumService service;
  bool visible = true, resumed = true, scheduled = false;
  String presentation = '';
  bool _wasAvailable = false;

  /// The painter's repaint listenable; driven by the shared clock.
  final _frames = _SpectrumFrames();
  int _paintedSequence = -1, _paintedFrames = -1;
  bool _demand = false;
  bool _driven = false;
  DecorationRate _rate = DecorationRate.full;

  @override
  void initState() {
    super.initState();
    service = widget.service ?? AudioSpectrumService.shared;
    presentation = service.status;
    _wasAvailable = service.available;
    _markPainted();
    resumed = _canRender(WidgetsBinding.instance.lifecycleState);
    service.addListener(statusChanged);
    WidgetsBinding.instance.addObserver(this);
    service.refreshStatus();
  }

  void _markPainted() {
    _paintedSequence = service.sequence;
    _paintedFrames = service.frames;
  }

  late final void Function(Duration played, Duration dt) _onClock = (_, __) {
    if (service.sequence == _paintedSequence &&
        service.frames == _paintedFrames) {
      return;
    }
    _markPainted();
    _frames.ping();
  };

  void _setDriven(bool on) {
    if (on == _driven) return;
    _driven = on;
    if (on) {
      DecorationClock.shared.add(_onClock, rate: _rate);
    } else {
      DecorationClock.shared.remove(_onClock);
    }
  }

  void _applyDemand(bool want) {
    final wasDriven = _driven;
    _demand = want;
    _setDriven(want && service.available);
    service.setDemand(this, want);
    if (!want && wasDriven) {
      _markPainted();
      _frames.ping();
    }
  }

  // Android 9 can mark a visible launcher inactive when its embedded map
  // or global dock owns window focus. Hidden/paused still stop capture.
  bool _canRender(AppLifecycleState? state) => isLifecycleVisible(state);

  void statusChanged() {
    if (!mounted) return;
    final statusFlipped = presentation != service.status;
    if (statusFlipped) {
      setState(() => presentation = service.status);
    }
    final availabilityFlipped = _wasAvailable != service.available;
    _wasAvailable = service.available;
    // The stream just became live (or ended): follow it onto / off the clock.
    final wasDriven = _driven;
    _setDriven(_demand && service.available);
    // When hidden or paused (`!_driven`), ignore routine FFT packets emitted
    // for other active consumers; only repaint once on status/availability
    // transitions (such as capture stopping to clear bars).
    if (!_driven && (wasDriven || availabilityFlipped || statusFlipped)) {
      _markPainted();
      _frames.ping();
    }
  }

  void scheduleDemand() {
    if (scheduled) return;
    scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scheduled = false;
      if (!mounted) return;
      _applyDemand(visible && resumed && widget.playing);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Rely on TickerMode rather than ModalRoute.isCurrent so floating popups
    // (opaque == false, e.g. UNI menu) never freeze the visible desktop spectrum;
    // opaque full-screen routes & settings already disable TickerMode.
    final nextVisible = TickerMode.valuesOf(context).enabled;
    final nextRate = SurfaceStyle.of(context).lowPower
        ? DecorationRate.degraded
        : DecorationRate.full;
    final changed = visible != nextVisible || _rate != nextRate;
    visible = nextVisible;
    _rate = nextRate;
    if (_driven) DecorationClock.shared.setRate(_onClock, _rate);
    if (changed || !_demand && visible && resumed && widget.playing) {
      scheduleDemand();
    }
  }

  @override
  void didUpdateWidget(AudioSpectrum old) {
    super.didUpdateWidget(old);
    final serviceChanged = old.service != widget.service;
    if (serviceChanged) {
      service.removeListener(statusChanged);
      service.setDemand(this, false);
      service = widget.service ?? AudioSpectrumService.shared;
      presentation = service.status;
      _wasAvailable = service.available;
      service.addListener(statusChanged);
      service.refreshStatus();
    }
    if (serviceChanged || old.playing != widget.playing) {
      scheduleDemand();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    resumed = _canRender(state);
    _applyDemand(visible && resumed && widget.playing);
    if (resumed) service.refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    service.removeListener(statusChanged);
    _setDriven(false);
    _applyDemand(false);
    _frames.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    // 无声 / 暂停时画不出音柱，只剩底部那一排「刻度」（painter 里的 track）。
    // 暗夜皮肤的 edge 是偏亮的蓝灰（#31475E），压在近黑底上看得到；浅色皮肤的
    // edge 却是接近白的（classic #CAD6E4、蓝玻璃半透明白），落在白底上等于没画
    // （用户 2026-11-13 反馈）。浅色单独压深一档：用正文墨色的低透明度当刻度色。
    final track = s.dark ? s.edge : s.text.withValues(alpha: .44);
    return SizedBox(
        height: Design.px(widget.height),
        child: Semantics(
            label: l10n('音频频谱，设备播放输出混音'),
            child: RepaintBoundary(
                child: Stack(fit: StackFit.expand, children: [
              CustomPaint(
                  key: const ValueKey('audio-spectrum-paint'),
                  painter: AudioSpectrumPainter(
                      service,
                      _frames,
                      s.accent,
                      track,
                      widget.style ?? s.spectrumStyle,
                      autoBars: widget.autoBars,
                      spread: widget.spread,
                      ambientHero: widget.ambientHero,
                      opacity: widget.opacity,
                      fadeTop: widget.fadeTop,
                      fadeX: widget.fadeX,
                      playing: widget.playing)),
              if (!service.granted && presentation == 'permission-required')
                Center(
                    child: TextButton.icon(
                        key: const ValueKey('enable-audio-spectrum'),
                        onPressed: service.requestPermission,
                        style: TextButton.styleFrom(
                            minimumSize: Size.zero,
                            padding: EdgeInsets.symmetric(
                                horizontal: Design.px(10),
                                vertical: Design.px(3))),
                        icon: Icon(Icons.graphic_eq, size: Design.px(20)),
                        label: Text(l10n('启用频谱'),
                            style: TextStyle(fontSize: Design.px(16))))),
            ]))));
  }
}

class AudioSpectrumPainter extends CustomPainter {
  final AudioSpectrumService service;
  final Listenable repaint;
  final Color accent, edge;
  final String style;
  final bool autoBars;
  final bool spread;
  final bool ambientHero;
  final bool playing;
  final double opacity, fadeTop, fadeX;
  AudioSpectrumPainter(
      this.service, this.repaint, this.accent, this.edge, this.style,
      {this.autoBars = false,
      this.spread = false,
      this.ambientHero = false,
      this.playing = true,
      this.opacity = 1,
      this.fadeTop = 0,
      this.fadeX = 0})
      : super(repaint: repaint);
  @override
  void paint(Canvas canvas, Size size) => paintSpectrum(canvas, size,
      levels: (playing && service.available) ? service.levels : const [],
      accent: accent,
      edge: edge,
      style: style,
      count: spread
          ? (size.width / 22).round().clamp(28, 52)
          : autoBars
              ? spectrumBarCountFor(size.width)
              : spectrumBandCount,
      ambientHero: ambientHero,
      opacity: opacity,
      fadeTop: fadeTop,
      fadeX: fadeX);
  @override
  bool shouldRepaint(AudioSpectrumPainter old) =>
      old.service != service ||
      old.repaint != repaint ||
      old.accent != accent ||
      old.edge != edge ||
      old.style != style ||
      old.autoBars != autoBars ||
      old.spread != spread ||
      old.ambientHero != ambientHero ||
      old.playing != playing ||
      old.opacity != opacity ||
      old.fadeTop != fadeTop ||
      old.fadeX != fadeX;
}
