part of 'card_content.dart';

/// 音乐页的配光色**不再写死**稿子的粉与紫：改成从当前封面取主色
/// （`ArtworkPalette`），取不到才退回设计稿那圈粉。用户 2026-11-27 指出
/// 换成别的封面时，固定粉光像镶了一圈不相干的红边。

/// 音乐卡的**铺满档**（稿子 f5 的版式）。
///
/// 点开后由壳层盖在头部和底栏之间，不挂在某一页上。关掉就拆掉这棵树。
/// 网格里 12×6 的音乐卡自己也走这套版式：左列封面 + 光晕倒影 + 频谱，
/// 右列标题 / 标签 / 歌词 / 进度 / 控制键。顶部栏与底栏仍在外面。
///
/// 稿子左侧本来是一条音量滑条（`.pl-vol2`）：原车没有可写的媒体音量通道，
/// 按用户 2026-11-13 的决定换成实时频谱，与右侧控制键同底。
class _MusicCardFull extends StatelessWidget {
  final LauncherController controller;

  /// 只出「舞台」不出整页：不铺封面模糊底、不加右上角换音源胶囊。
  ///
  /// 桌面上的大卡（8×6 起）复用这套版式，但卡片自己已经有玻璃底、
  /// 也不该在卡里换音源，所以由调用方套一层 `FittedBox` 等比缩放居中。
  final bool stageOnly;
  final VoidCallback? onClose;
  final bool showCloseButton;
  final bool showToolbar;
  final bool showSourceAppIcon;
  final double screensaverProgress;
  final bool clusterSafeContent;
  const _MusicCardFull(
      {required this.controller,
      this.stageOnly = false,
      this.onClose,
      this.showCloseButton = true,
      this.showToolbar = true,
      this.showSourceAppIcon = true,
      this.screensaverProgress = 0,
      this.clusterSafeContent = false});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    // 稿子 f5 的底色是 `rgba(3,4,6,.992)`。暗夜按稿子来；其他两套皮肤先不动。
    // 浅色暗夜不能再套这块近黑：整页会变成「桌面是白的、点开音乐就全黑」。
    //
    // 这一层是叠在**卡面玻璃已经压过一次**的壁纸上的（`_CardFocus` 外面套的是
    // `GlassSurface(card: true)`），所以它不能按单层的观感取值：86% 白 + 卡面
    // 40% 白实际是 92% 白，整页就是一块实心白板，壁纸一点都看不见（用户
    // 2026-11-19 截图「放大以后太实」）。先降到 66%，用户仍觉得不够透，再降到
    // 52%——合成后约 71%，桌面能认出来，字还压得住。深色维持 91%：那两团粉紫
    // 光是对着近黑底调的，透出壁纸会显脏。
    final backdrop = !s.nocturne
        ? Colors.transparent
        : (s.dark ? const Color(0xE8030406) : const Color(0x85F2F6F6));
    return NativeSliceBuilder(
        valueListenable: controller.native,
        select: (state) => [
              state['media'],
              state['demo'],
              state['mediaDemo'],
            ],
        builder: (context, state) {
          final media = mapOf(state['media']);
          final demo = mediaIsDemo(state);
          // 光色跟封面走：取色算好之前先不出这两层（不闪一下粉），
          // 算不出来（示例模式 / 无封面）才用设计稿的粉。
          final page = ArtworkTintBuilder(
              media: media,
              demo: demo,
              // 卡里复用时长宽由外面的 `FittedBox` 决定，所以这里不能套
              // `CanvasScope`（它会按父级宽度铺满 1600 画布再拉伸）。
              builder: (context, tint) => stageOnly
                  ? _page(context, state, tint)
                  : CanvasScope(child: _page(context, state, tint)));
          // Backdrop stays full-bleed on UNI特色屏; only the player chrome
          // sits inside the cluster top/bottom toolbar safe band. The 1920×720
          // cluster is shorter than the desktop player, so scale the chrome
          // down to the remaining safe height instead of overflowing.
          final content = clusterSafeContent
              ? ClusterLayout.insetFeatureContent(
                  LayoutBuilder(builder: (context, box) {
                    final width =
                        box.maxWidth.isFinite ? box.maxWidth : Design.canvasWidth;
                    final height = math.max(
                        box.maxHeight.isFinite ? box.maxHeight : 0.0,
                        Design.px(720));
                    return FittedBox(
                      fit: BoxFit.contain,
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: page,
                      ),
                    );
                  }),
                )
              : page;
          if (stageOnly) return content;
          return AnimatedBuilder(
              animation: controller,
              builder: (context, _) => controller.appearance.artworkBackdrop
                  ? ArtworkBackdrop(
                      media: media, demo: demo, child: content)
                  : ColoredBox(color: backdrop, child: content));
        });
  }

  Widget _page(BuildContext context, Map<String, dynamic> state, Color? tint) {
    final media = mapOf(state['media']);
    final demo = mediaIsDemo(state);
    final title = _mediaValue(state, 'title', l10n('午夜立交'), l10n('暂无播放'));
    final artist = _mediaValue(state, 'artist', l10n('昼夜电台'), l10n('等待媒体会话'));
    final album = _mediaValue(state, 'collection', l10n('环线'), '');
    final subtitle =
        [artist, album].where((value) => value.isNotEmpty).join(' · ');
    if (!stageOnly) {
      return _expandedPage(context, media,
          demo: demo,
          title: l10n(title),
          artist: artist,
          album: album,
          tint: tint);
    }
    // 大卡舞台仍是固定 1176×720：封面下挂一条频谱，下沿对齐进度时间。
    // 铺满弹窗走 `_expandedPage`，不再把这一小条居中扔在大卡片中间。
    final spectrum = _spectrumBand(
        playing: mediaSpectrumPlaying(media, demo: demo), height: 84);
    final cover = _Cover(media: media, demo: demo, tint: tint);
    final left = SizedBox(
        width: Design.px(372),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: Design.px(56)),
              cover,
              SizedBox(height: Design.px(29)),
              spectrum,
            ]));
    final row = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          left,
          SizedBox(width: Design.px(80)),
          SizedBox(
              width: Design.px(724),
              child: _side(context, media,
                  demo: demo, title: l10n(title), subtitle: l10n(subtitle))),
        ]);
    return Center(child: row);
  }

  /// 铺满弹窗：歌名在封面下面，右侧整列是歌词。
  /// 频谱淡在歌词下沿，不单独占一行。
  Widget _expandedPage(BuildContext context, Map<String, dynamic> media,
      {required bool demo,
      required String title,
      required String artist,
      required String album,
      required Color? tint}) {
    final s = SurfaceStyle.of(context);
    final wash = tint ?? ArtworkPalette.fallback;
    final wash2 = ArtworkTintBuilder.shift(wash, 38);
    final playing = mediaSpectrumPlaying(media, demo: demo);
    final ss = screensaverProgress.clamp(0.0, 1.0);
    final chromeOpacity = (1.0 - ss).clamp(0.0, 1.0);
    final showTopChrome = showToolbar && chromeOpacity > 0.001;
    final showSourceEntry = showSourceAppIcon && chromeOpacity > 0.001;
    final topChromeReserve = showToolbar
        ? Design.px(52) + (Design.px(8) - Design.px(52)) * ss
        : Design.px(8);
    return Stack(children: [
      if (s.nocturne && s.dark) ...[
        Positioned.fill(
            child: IgnorePointer(
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        gradient: RadialGradient(
                            center: const Alignment(-.5, .42),
                            radius: .92,
                            colors: [
              wash.withValues(alpha: .19),
              wash.withValues(alpha: 0)
            ]))))),
        Positioned.fill(
            child: IgnorePointer(
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        gradient: RadialGradient(
                            center: const Alignment(.78, -.68),
                            radius: .7,
                            colors: [
              wash2.withValues(alpha: .09),
              wash2.withValues(alpha: 0)
            ]))))),
      ],
      if (showTopChrome)
        Positioned(
            top: Design.px(12),
            right: Design.px(16),
            child: IgnorePointer(
                ignoring: ss > 0.05,
                child: Opacity(
                    opacity: chromeOpacity,
                    child: _PlayerToolbar(
                        controller: controller,
                        onClose: onClose,
                        showCloseButton: showCloseButton)))),
      Padding(
          padding: EdgeInsets.fromLTRB(
              Design.px(64), Design.px(14), Design.px(28), Design.px(10)),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 右上角按钮是叠在这一行之上的，高度留给它们，内容不跟它们挤。
                SizedBox(height: topChromeReserve),
                Expanded(
                    child: LayoutBuilder(builder: (context, constraints) {
                  final contentInset = Design.px(128);
                  final gap = Design.px(48);
                  final metaH = Design.px(148);
                  // 频谱下沿和进度条之间留出一截，别贴着时间轴。
                  final belowLyrics = Design.px(64);
                  final chrome = Design.px(160) + belowLyrics;
                  final lyricH = math.max(
                      Design.px(360), constraints.maxHeight - chrome);
                  final coverSide = (lyricH -
                          metaH -
                          Design.px(16) -
                          Design.px(30))
                      .clamp(Design.px(200), Design.px(420));
                  final inner = math.max(
                      0.0, constraints.maxWidth - contentInset * 2);
                  final textWidth = math.max(0.0, inner - coverSide - gap);
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal: contentInset),
                            child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                      width: coverSide,
                                      height: lyricH,
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            _VinylCover(
                                                media: media,
                                                demo: demo,
                                                tint: tint,
                                                playing: playing,
                                                side: coverSide),
                                            SizedBox(height: Design.px(36)),
                                            Expanded(
                                                child: _trackHeading(context,
                                                    title, artist, album)),
                                          ])),
                                  SizedBox(width: gap),
                                  _LyricStage(
                                      media: media,
                                      height: lyricH,
                                      width: textWidth,
                                      playing: playing,
                                      sideInset: gap),
                                ])),
                        SizedBox(height: belowLyrics),
                        RepaintBoundary(
                            child: MediaProgress(
                                key: const ValueKey('music-player-progress'),
                                media: media,
                                trackHeight: Design.px(4),
                                thumbRadius: Design.px(5),
                                labelSize: Design.px(12.5),
                                onSeek: (value) => controller.command('seek',
                                    value: '$value'))),
                        SizedBox(height: Design.px(18)),
                        SizedBox(
                            height: Design.px(72),
                            child: Stack(
                                alignment: Alignment.center,
                                clipBehavior: Clip.none,
                                children: [
                                  _transport(context, media, demo: demo),
                                  if (showSourceEntry)
                                    Positioned(
                                        right: Design.px(0),
                                        child: IgnorePointer(
                                            ignoring: ss > 0.05,
                                            child: Opacity(
                                                opacity: chromeOpacity,
                                                child: _SourceAppButton(
                                                    controller: controller)))),
                                ])),
                      ]);
                })),
              ])),
    ]);
  }

  /// 歌名、歌手、专辑各一行，在唱盘和频谱下沿之间均匀拉开。
  /// 放得下就居中；超出唱盘宽度则跑马灯。
  Widget _trackHeading(
      BuildContext context, String title, String artist, String album) {
    final s = SurfaceStyle.of(context);
    Widget line(String text, TextStyle style, {Key? key}) => MarqueeText(
        key: key,
        data: text.isEmpty ? '\u00a0' : text,
        textAlign: TextAlign.center,
        style: style);
    return Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          line(
              title,
              TextStyle(
                  fontSize: Design.px(48),
                  height: 1.12,
                  letterSpacing: Design.px(.4),
                  fontWeight: FontWeight.w300,
                  color: s.text.withValues(alpha: .96)),
              key: const ValueKey('music-player-title')),
          line(
              artist,
              TextStyle(fontSize: Design.px(26), height: 1.15, color: s.muted),
              key: const ValueKey('music-player-artist')),
          line(
              album,
              TextStyle(fontSize: Design.px(22), height: 1.15, color: s.muted),
              key: const ValueKey('music-player-album')),
        ]);
  }

  Widget _transport(BuildContext context, Map<String, dynamic> media,
      {required bool demo}) {
    final playing = media['playing'] == true;
    final available = demo || media['available'] == true;
    bool can(String key) => demo || media[key] == true;
    VoidCallback? send(String action, String? gate) =>
        !available || (gate != null && !can(gate))
            ? null
            : () => controller.command(action);
    final caps = media['actionCaps'] is Map
        ? Map<String, dynamic>.from(media['actionCaps'] as Map)
        : const <String, dynamic>{};
    final hasFavorite = caps['favorite'] == true;
    final hasPlayMode = caps['playMode'] == true;
    return Center(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
      if (hasFavorite) ...[
        MusicActionButtons(
            media: media,
            controller: controller,
            iconSize: 30,
            favoriteOnly: true),
        SizedBox(width: Design.px(136)),
      ],
      _RoundButton(
          key: const ValueKey('music-player-previous'),
          icon: Icons.skip_previous_rounded,
          label: l10n('上一首'),
          onTap: send('previous', 'canPrevious')),
      SizedBox(width: Design.px(48)),
      _PlayButton(playing: playing, onTap: send('toggle-play', 'canToggle')),
      SizedBox(width: Design.px(48)),
      _RoundButton(
          key: const ValueKey('music-player-next'),
          icon: Icons.skip_next_rounded,
          label: l10n('下一首'),
          onTap: send('next', 'canNext')),
      if (hasPlayMode) ...[
        SizedBox(width: Design.px(130)),
        MusicActionButtons(
            media: media,
            controller: controller,
            iconSize: 30,
            playModeOnly: true),
      ],
    ]));
  }

  /// 右列：标题 / 副标题 / 音质标签 / 歌词 / 进度 / 控制键。大卡舞台用。
  Widget _side(BuildContext context, Map<String, dynamic> media,
      {required bool demo,
      required String title,
      required String subtitle,
      double? lyricHeight}) {
    final s = SurfaceStyle.of(context);
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 歌名独占整行：收藏 / 播放模式已挪到下面控制键那一行的两端
          // （用户 2026-12-03 给了参考图：心形在左、循环在右，与传输键同排）。
          // 这样长歌名也能多吃掉两颗键让出来的宽度。
          Text(l10n(title),
              key: const ValueKey('music-player-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: Design.px(42),
                  height: 1.1,
                  letterSpacing: Design.px(.5),
                  fontWeight: FontWeight.w300,
                  color: s.text.withValues(alpha: .96))),
          SizedBox(height: Design.px(11)),
          Text(l10n(subtitle),
              key: const ValueKey('music-player-subtitle'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: Design.px(16.5), color: s.muted)),
          SizedBox(height: Design.px(94.5)),
          _LyricsWindow(media: media, height: lyricHeight),
          SizedBox(height: Design.px(26)),
          RepaintBoundary(
              child: MediaProgress(
                  key: const ValueKey('music-player-progress'),
                  media: media,
                  trackHeight: Design.px(4),
                  thumbRadius: Design.px(5),
                  labelSize: Design.px(12.5),
                  onSeek: (value) =>
                      controller.command('seek', value: '$value'))),
          SizedBox(height: Design.px(30)),
          _transport(context, media, demo: demo),
        ]);
  }
}

/// 右侧歌词：整列拉开，频谱排在歌词下面，歌词不画进频谱里。
class _LyricStage extends StatelessWidget {
  final Map<String, dynamic> media;
  final double height;
  final double width;
  final bool playing;

  /// 右边与封面右侧那条空隙同一宽度。左边另留，避免贴上歌词分割线。
  final double sideInset;
  const _LyricStage(
      {required this.media,
      required this.height,
      required this.width,
      required this.playing,
      required this.sideInset});
  @override
  Widget build(BuildContext context) {
    final band = math.min(Design.px(132), height * .30);
    return SizedBox(
        key: const ValueKey('music-player-lyric-stage'),
        width: width,
        height: height,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _LyricsWindow(media: media, expand: true)),
              SizedBox(
                  height: band,
                  child: Padding(
                      padding: EdgeInsets.only(
                          left: Design.px(32), right: sideInset),
                      // 缺权限时这里有「启用频谱」。包进 IgnorePointer 后点击会穿透到
                      // 播放器外层的关闭手势，按钮没反应、弹窗自己关掉。
                      child: _spectrumBand(
                          playing: playing,
                          height: band * Design.artworkWidth / Design.canvasWidth,
                          spread: true,
                          edgeFade: 0,
                          opacity: .58,
                          fadeTop: .48))),
            ]));
  }
}

Widget _spectrumBand(
    {required bool playing,
    required double height,
    bool spread = false,
    double edgeFade = 0.03,
    double opacity = 1,
    double fadeTop = 0}) {
  // 淡出画在频谱自己的 RepaintBoundary 里。外层 ShaderMask / Opacity
  // 会跟着 20Hz 的音柱把整页玻璃重新采样，车上就是闪屏。
  return AudioSpectrum(
      key: const ValueKey('music-player-spectrum'),
      playing: playing,
      height: height,
      spread: spread,
      opacity: opacity,
      fadeTop: fadeTop,
      fadeX: edgeFade);
}

/// 右上角换音源和收起：同一高度、同一圆角、同一层底。
class _PlayerToolbar extends StatelessWidget {
  final LauncherController controller;
  final VoidCallback? onClose;
  final bool showCloseButton;
  const _PlayerToolbar(
      {required this.controller, this.onClose, this.showCloseButton = true});
  @override
  Widget build(BuildContext context) {
    final height = Design.px(52);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      _SourcePill(controller: controller, height: height),
      if (showCloseButton) ...[
        SizedBox(width: Design.px(10)),
        _CollapseButton(
            controller: controller, height: height, onClose: onClose),
      ],
    ]);
  }
}

class _CollapseButton extends StatelessWidget {
  final LauncherController controller;
  final double height;
  final VoidCallback? onClose;
  const _CollapseButton(
      {required this.controller, required this.height, this.onClose});
  @override
  Widget build(BuildContext context) => IconAction(
      key: const ValueKey('card-focus-close'),
      icon: Icons.close,
      label: l10n('关闭播放器'),
      size: height,
      iconSize: Design.px(24),
      soft: true,
      onTap: onClose ?? controller.unfocusCard);
}

class _ToolbarChrome extends StatelessWidget {
  final double height;
  final String label;
  final VoidCallback onTap;
  final Widget child;
  const _ToolbarChrome(
      {super.key,
      required this.height,
      required this.label,
      required this.onTap,
      required this.child});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final radius = BorderRadius.circular(s.controlRadius);
    final ink = Material(
        type: MaterialType.transparency,
        child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: SizedBox(height: height, child: Center(child: child))));
    final surface = s.liquidGlass
        ? LiquidMaterial(radius: radius, shadow: false, child: ink)
        : DecoratedBox(
            decoration: BoxDecoration(
                color: s.nocturne ? s.text.withValues(alpha: .06) : s.soft,
                borderRadius: radius,
                border: Border.all(
                    color: s.nocturne
                        ? s.text.withValues(alpha: .12)
                        : s.edge)),
            child: ink);
    return Semantics(
        label: l10n(label),
        button: true,
        child: LiquidPress(borderRadius: radius, child: surface));
  }
}

/// 铺满播放器左侧：唱片转动，唱针在播放时落在纹路上。
class _VinylCover extends StatefulWidget {
  final Map<String, dynamic> media;
  final bool demo;
  final Color? tint;
  final bool playing;
  final double side;
  const _VinylCover(
      {required this.media,
      required this.demo,
      required this.playing,
      required this.side,
      this.tint});
  @override
  State<_VinylCover> createState() => _VinylCoverState();
}

class _VinylCoverState extends State<_VinylCover>
    with TickerProviderStateMixin {
  late final AnimationController _spin;
  /// 0 压在黑胶上，1 提起到轴心一侧。
  late final AnimationController _arm;
  int _armGen = 0;
  String? _trackToken;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
        vsync: this, duration: const Duration(seconds: 18));
    _arm = AnimationController(
        vsync: this,
        value: widget.playing ? 0 : 1,
        duration: const Duration(milliseconds: 340));
    _trackToken = _trackKey();
  }

  String _trackKey() {
    final art = widget.media['artwork'];
    final artKey = art is String && art.isNotEmpty ? '${art.hashCode}' : '';
    return '${widget.demo}:${widget.media['title']}:${widget.media['artist']}:$artKey';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSpin();
  }

  @override
  void didUpdateWidget(_VinylCover old) {
    super.didUpdateWidget(old);
    _syncSpin();
    final token = _trackKey();
    final changed = token != _trackToken;
    _trackToken = token;
    if (changed) {
      _liftThenDrop();
    } else if (old.playing != widget.playing) {
      _pose(widget.playing ? 0 : 1);
    }
  }

  void _pose(double target) {
    _armGen++;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced || !TickerMode.valuesOf(context).enabled) {
      _arm.value = target;
      return;
    }
    _arm.animateTo(target, curve: Curves.easeOutCubic);
  }

  /// 切歌：先把唱针提起来，再压回黑胶。暂停时停在提起的位置。
  Future<void> _liftThenDrop() async {
    final gen = ++_armGen;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced || !TickerMode.valuesOf(context).enabled) {
      _arm.value = widget.playing ? 0 : 1;
      return;
    }
    try {
      await _arm.animateTo(1,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic);
      if (!mounted || gen != _armGen) return;
      if (!widget.playing) return;
      await Future<void>.delayed(const Duration(milliseconds: 90));
      if (!mounted || gen != _armGen || !widget.playing) return;
      await _arm.animateTo(0,
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeInOutCubic);
    } on TickerCanceled {
      return;
    }
  }

  void _syncSpin() {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final ticking = TickerMode.valuesOf(context).enabled;
    final moving = DesktopMotionScope.movingOf(context);
    if (widget.playing && !reduced && ticking && !moving) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _armGen++;
    _spin.dispose();
    _arm.dispose();
    super.dispose();
  }

  /// 换封面时旧图缩小淡出、新图放大淡入，唱片本身继续转。
  Widget _labelSwap() {
    final token = _trackKey();
    return AnimatedSwitcher(
        duration: const Duration(milliseconds: 480),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (current, previous) => Stack(
            fit: StackFit.expand,
            children: [...previous, if (current != null) current]),
        transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
                scale: Tween<double>(begin: .9, end: 1).animate(animation),
                child: child)),
        child: SizedBox.expand(
            key: ValueKey<String>(token),
            child: MediaArtwork(
                media: widget.media, demo: widget.demo, cacheWidth: 360)));
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final side = widget.side;
    // 封面仍是 0.74。黑胶环是主体，透明环只留窄边，外径不加大。
    final label = side * .74;
    final lift = Design.px(28);
    final glow = widget.tint ?? ArtworkPalette.fallback;
    final halo = s.dark ? 1.0 : .55;
    final arm = s.dark ? const Color(0xFFF3F6FA) : const Color(0xFF243040);
    const discScale = .94;
    final discSide = side * discScale;
    final discInset = (side - discSide) / 2;
    // 轴心钉在左上角。落点在黑胶环上，比正上方偏左，先下落再折向右。
    final pivot = Offset(Design.px(14), Design.px(6));
    final discCenter = Offset(side / 2, lift + side / 2);
    final needleR = side * .432;
    const lean = .50;
    final restNeedle = Offset(
        discCenter.dx - needleR * math.sin(lean),
        discCenter.dy - needleR * math.cos(lean));
    final restBend = Offset(restNeedle.dx - side * .12, restNeedle.dy);
    final glass = s.dark ? Colors.white : const Color(0xFF243040);
    return SizedBox(
        key: const ValueKey('music-player-vinyl'),
        width: side,
        height: side + lift,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: side,
              child: IgnorePointer(
                  child: RepaintBoundary(
                      child: CustomPaint(
                          painter: _ClearVinylRing(
                              inner: discScale, color: glass))))),
          Positioned(
              left: discInset,
              right: discInset,
              bottom: discInset,
              height: discSide,
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                            color: glow.withValues(alpha: .28 * halo),
                            blurRadius: Design.px(28),
                            spreadRadius: -Design.px(6))
                      ]),
                  child: RepaintBoundary(
                      child: RotationTransition(
                          turns: _spin,
                          child: RepaintBoundary(
                              child: DecoratedBox(
                                  decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Color(0xFF12141A)),
                                  child: CustomPaint(
                                      painter: const _VinylGrooves(inner: .80),
                                      child: Center(
                                          child: Container(
                                              width: label,
                                              height: label,
                                              decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                      color: Colors.white
                                                          .withValues(
                                                              alpha: .55),
                                                      width: Design.px(2))),
                                              child: ClipOval(
                                                  child:
                                                      _labelSwap())))))))))),
          Positioned.fill(
              child: IgnorePointer(
                  child: RepaintBoundary(
                      child: CustomPaint(
                          painter: _Tonearm(
                              arm: _arm,
                              color: arm,
                              pivot: pivot,
                              restBend: restBend,
                              restNeedle: restNeedle))))),
        ]));
  }
}

class _Tonearm extends CustomPainter {
  final Animation<double> arm;
  final Color color;
  final Offset pivot;
  final Offset restBend;
  final Offset restNeedle;
  final Paint _fillPaint = Paint();
  final Paint _ringStroke = Paint()..style = PaintingStyle.stroke;
  final Paint _armStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.miter
    ..strokeMiterLimit = 2.5;
  final Path _armPath = Path();

  _Tonearm({
    required this.arm,
    required this.color,
    required this.pivot,
    required this.restBend,
    required this.restNeedle,
  }) : super(repaint: arm);

  Offset _spin(Offset p, double c, double sn) {
    final v = p - pivot;
    return pivot + Offset(v.dx * c - v.dy * sn, v.dx * sn + v.dy * c);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final liftAngle = -.46 * arm.value;
    final c = math.cos(liftAngle);
    final sn = math.sin(liftAngle);
    final bend = _spin(restBend, c, sn);
    final needle = _spin(restNeedle, c, sn);

    final ring = Design.px(18);
    _fillPaint.color = color.withValues(alpha: .18);
    canvas.drawCircle(pivot, ring, _fillPaint);
    _ringStroke
      ..strokeWidth = Design.px(1.8)
      ..color = color.withValues(alpha: .62);
    canvas.drawCircle(pivot, ring, _ringStroke);
    _fillPaint.color = color;
    canvas.drawCircle(pivot, Design.px(5.4), _fillPaint);
    _armPath
      ..reset()
      ..moveTo(pivot.dx, pivot.dy)
      ..lineTo(bend.dx, bend.dy)
      ..lineTo(needle.dx, needle.dy);
    _armStroke
      ..strokeWidth = Design.px(6.6)
      ..color = color;
    canvas.drawPath(_armPath, _armStroke);
    final tangent = needle - bend;
    final ang = math.atan2(tangent.dy, tangent.dx);
    canvas.save();
    canvas.translate(needle.dx, needle.dy);
    canvas.rotate(ang);
    final headW = Design.px(22);
    final headH = Design.px(12);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(-headW, -headH / 2, headW, headH),
            Radius.circular(Design.px(2.2))),
        _fillPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _Tonearm oldDelegate) =>
      oldDelegate.arm != arm ||
      oldDelegate.color != color ||
      oldDelegate.pivot != pivot ||
      oldDelegate.restBend != restBend ||
      oldDelegate.restNeedle != restNeedle;
}

class _VinylGrooves extends CustomPainter {
  final double inner;
  const _VinylGrooves({this.inner = .74});
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    final stroke = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < 8; i++) {
      final t = i / 7;
      stroke
        ..strokeWidth = i.isEven ? 1.1 : .6
        ..color = Colors.white.withValues(alpha: i.isEven ? .08 : .04);
      canvas.drawCircle(center, radius * (inner + t * (0.96 - inner)), stroke);
    }
    canvas.drawCircle(
        center,
        radius - 1.4,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = Colors.white.withValues(alpha: .14));
  }

  @override
  bool shouldRepaint(covariant _VinylGrooves oldDelegate) =>
      oldDelegate.inner != inner;
}

/// 黑盘外面的一圈透明环。环宽来自把黑盘缩小，整张唱片的外径不变。
class _ClearVinylRing extends CustomPainter {
  final double inner;
  final Color color;
  const _ClearVinylRing({required this.inner, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outer = size.shortestSide / 2;
    final innerR = outer * inner;
    final band = outer - innerR;
    if (band <= 0) return;
    canvas.drawCircle(
        center,
        (outer + innerR) / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = band
          ..color = color.withValues(alpha: .16));
    canvas.drawCircle(
        center,
        outer - .8,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = Design.px(1.6)
          ..color = color.withValues(alpha: .42));
    canvas.drawCircle(
        center,
        innerR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = Design.px(1.2)
          ..color = color.withValues(alpha: .28));
  }

  @override
  bool shouldRepaint(covariant _ClearVinylRing oldDelegate) =>
      oldDelegate.inner != inner || oldDelegate.color != color;
}

/// `.pl-cv`：封面 + 圆角 + 跟封面走的外光。
class _Cover extends StatelessWidget {
  final Map<String, dynamic> media;
  final bool demo;

  /// 封面主色；为 null 表示没有封面（示例模式 / 原车没给 artwork）。
  final Color? tint;

  const _Cover({required this.media, required this.demo, this.tint});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final side = Design.px(372);
    final corner = Design.px(30);
    // 稿子 `.pl-cv::before` 是一圈很浓的粉；实车上看着像镶了道红边，换成
    // 封面主色之后再把浓度收掉，只在四周留一层薄光（用户 2026-11-27）。
    final glow = tint ?? ArtworkPalette.fallback;
    final glow2 = ArtworkTintBuilder.shift(glow, 38);
    final halo = s.dark ? 1.0 : .55;
    return SizedBox(
        width: side,
        // 原来这里给底部倒影留了 88：倒影去掉后不能还留着，否则封面和频谱
        // 之间空出一大块。留 30 只是给外圈那点光一点呼吸。
        height: side + Design.px(30),
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(
              left: -Design.px(64),
              top: -Design.px(64),
              child: Container(
                  width: side + Design.px(128),
                  height: side + Design.px(128),
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(colors: [
                        glow.withValues(alpha: .17 * halo),
                        glow2.withValues(alpha: .08 * halo),
                        glow.withValues(alpha: 0)
                      ], stops: const [
                        0,
                        .42,
                        .74
                      ])))),
          Container(
              width: side,
              height: side,
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(corner),
                  boxShadow: [
                    // 四面等宽的一圈薄光：偏移归零、模糊收小、浓度压低。
                    // 原来是 40 下偏移 + 96 模糊，等于在封面底下倒了一滩光，
                    // 既和底部的倒影条叠成硬边，换个色又像一圈红晕。
                    BoxShadow(
                        color: glow.withValues(alpha: .34 * halo),
                        blurRadius: Design.px(34),
                        spreadRadius: -Design.px(10))
                  ]),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(corner),
                  child: MediaArtwork(
                      media: media, demo: demo, cacheWidth: 400))),
        ]));
  }
}

/// `.pl-ctl .c`：54 圆控制键，按当前主题渲染。
class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const _RoundButton(
      {super.key, required this.icon, required this.label, this.onTap});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return DesignCircleButton(
        icon: icon,
        label: l10n(label),
        onTap: onTap,
        size: Design.px(54),
        // 24 → 34：跟下面那排收藏/播放模式的裸图标（45）保持同一档视觉大小，
        // 原来 24 在 54 圆里只剩一小点（用户 2026-12-03 截图指出偏小）。
        iconSize: Design.px(34),
        iconColor: s.nocturne ? s.text.withValues(alpha: .82) : s.text);
  }
}

/// `.pl-ctl .play`：72 圆播放键，按当前主题渲染。
class _PlayButton extends StatelessWidget {
  final bool playing;
  final VoidCallback? onTap;
  const _PlayButton({required this.playing, this.onTap});
  @override
  Widget build(BuildContext context) => DesignPlayButton(
      key: const ValueKey('music-player-toggle'),
      playing: playing,
      onTap: onTap,
      size: Design.px(72),
      iconSize: Design.px(40),
      strongGlow: true,
      tooltip: false);
}

/// `.lyr`：318 高、左侧 2px 渐变竖线、上下渐隐，当前句放大发光。
class _LyricsWindow extends StatelessWidget {
  final Map<String, dynamic> media;
  final double? height;
  final bool expand;
  const _LyricsWindow({
    required this.media,
    this.height,
    this.expand = false,
  });
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final stack = Stack(children: [
          Positioned(
              left: 0,
              top: Design.px(38),
              bottom: Design.px(38),
              child: Container(
                  width: Design.px(2),
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(Design.px(1)),
                      gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            s.accent.withValues(alpha: 0),
                            s.accent.withValues(alpha: .30),
                            s.accent.withValues(alpha: .55),
                            s.accent.withValues(alpha: .30),
                            s.accent.withValues(alpha: 0)
                          ],
                          stops: const [
                            0,
                            .3,
                            .5,
                            .7,
                            1
                          ])))),
          // 左右各留 24：原来只留左边，歌词改成居中对齐后（2026-12-03）
          // 单边留白会让整块往右偏 12 画布，左右对称才是真的居中。
          Padding(
              padding: EdgeInsets.symmetric(horizontal: Design.px(24)),
              child: expand ? _filledLyrics() : _fixedLyrics()),
        ]);
    final boxed = expand
        ? SizedBox.expand(child: stack)
        : SizedBox(height: height ?? Design.px(318), child: stack);
    return RepaintBoundary(child: boxed);
  }

  /// 大卡舞台：固定行数，整窗居中。上下只在边缘渐隐，不按比例切掉顶部。
  Widget _fixedLyrics() {
    return _lyricFade(
        child: Center(child: _playerLyrics(visibleLines: 5)));
  }

  /// 铺满页最多 9 行，行距比卡片再松一档，只吸收不足一行的零头。
  /// 歌词块顶对齐，渐隐画在块的上下边缘，不按整列高度提前切掉顶部。
  Widget _filledLyrics() {
    return LayoutBuilder(builder: (context, constraints) {
      final maxHeight =
          constraints.maxHeight.isFinite ? constraints.maxHeight : 0.0;
      final normalRow = Design.px(52);
      final activeRow = Design.px(88);
      const maxLines = 9;
      final count = maxHeight < activeRow
          ? 1
          : (((maxHeight - activeRow) / normalRow).floor() + 1)
              .clamp(1, maxLines);
      final base = activeRow + normalRow * (count - 1);
      const rowCap = 1.12;
      final rowBoost =
          base <= 0 ? 1.0 : (maxHeight / base).clamp(1.0, rowCap);
      final block = maxHeight > 0
          ? math.min(maxHeight, base * rowBoost)
          : base * rowBoost;
      return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
              width: constraints.maxWidth,
              height: block,
              child: _lyricFade(
                  child: _playerLyrics(
                      visibleLines: count,
                      lineHeight: normalRow * rowBoost,
                      activeLineHeight: activeRow * rowBoost))));
    });
  }

  Widget _playerLyrics(
      {required int visibleLines,
      double? lineHeight,
      double? activeLineHeight}) {
    return LyricsView(
        key: const ValueKey('music-player-lyrics'),
        media: media,
        mini: true,
        // 2026-12-07 当前行对齐卡片 4×4 档（33.8），普通行 21。
        // mini 的字号就是 1600 画布单位，这里的 Design.px 只把稿子尺寸
        // 折回画布，不会再乘一次。
        visibleLines: visibleLines,
        lineHeight: lineHeight ?? Design.px(36),
        fontSize: Design.px(21),
        activeLineHeight: activeLineHeight ?? Design.px(66),
        activeFontSize: 33.8,
        textAlign: TextAlign.center);
  }

  /// 跟音乐卡同一套边缘：固定大约一行的淡出，不按窗口高度的百分比切。
  Widget _lyricFade({required Widget child}) {
    return ShaderMask(
        key: const ValueKey('music-player-lyrics-fade'),
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) {
          final edge = bounds.height > 0
              ? (Design.dz(18) / bounds.height).clamp(0.0, .16)
              : 0.0;
          return LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: const [
              Colors.transparent,
              Colors.white,
              Colors.white,
              Colors.transparent
            ],
            stops: [0, edge, 1 - edge, 1],
          ).createShader(bounds);
        },
        child: child);
  }
}

/// `.v2-src`：右上角音源（圆点 + 应用名 + 下箭头），和收起键同一套底。
class _SourcePill extends StatelessWidget {
  final LauncherController controller;
  final double height;
  const _SourcePill({required this.controller, required this.height});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return NativeSliceBuilder(
        valueListenable: controller.native,
        select: (state) => [
              mediaIsDemo(state),
              mediaSourceLabel(state),
            ],
        builder: (context, state) {
          final demo = mediaIsDemo(state);
          return _ToolbarChrome(
              key: const ValueKey('media-app-picker'),
              height: height,
              label: l10n('选择音乐应用'),
              onTap: () => showMusicPicker(context, controller),
              child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: Design.px(14)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                        width: Design.px(7),
                        height: Design.px(7),
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: demo ? const Color(0xFFFF3A3A) : s.accent,
                            boxShadow: s.nocturne
                                ? [
                                    BoxShadow(
                                        color: (demo
                                                ? const Color(0xFFFF3A3A)
                                                : s.accent)
                                            .withValues(alpha: .55),
                                        blurRadius: Design.px(8))
                                  ]
                                : null)),
                    SizedBox(width: Design.px(9)),
                    Text(l10n(mediaSourceLabel(state)),
                        style: TextStyle(
                            fontSize: Design.px(14.5),
                            color: s.nocturne
                                ? s.text.withValues(alpha: .78)
                                : s.text)),
                    SizedBox(width: Design.px(8)),
                    Icon(Icons.keyboard_arrow_down_rounded,
                        size: Design.px(18), color: s.muted),
                  ])));
        });
  }
}

/// 方案 B：播控栏右侧的来源音乐 App 纯图标入口（无文字、无箭头角标）。
/// 优先打开当前实际播放会话 `media['source']`，原车音源走 `open-native-media-source`。
class _SourceAppButton extends StatelessWidget {
  final LauncherController controller;
  const _SourceAppButton({required this.controller});

  static ({
    String? packageName,
    String? nativeSource,
    Uint8List? iconBytes,
    IconData fallback,
    String label,
  })? _resolve(Map<String, dynamic> state) {
    if (mediaIsDemo(state)) return null;
    final media = mapOf(state['media']);
    final carSource = media['carSourceType'];
    final nativeSource = switch (carSource) {
      1 || 7 => 'usb',
      2 => 'bluetooth',
      3 || 4 => 'radio',
      _ => null,
    };
    if (nativeSource != null) {
      final (fallback, label) = switch (nativeSource) {
        'usb' => (Icons.usb_rounded, 'USB 音乐'),
        'bluetooth' => (Icons.bluetooth_rounded, '蓝牙音乐'),
        _ => (Icons.radio_rounded, '收音机'),
      };
      return (
        packageName: null,
        nativeSource: nativeSource,
        iconBytes: null,
        fallback: fallback,
        label: label,
      );
    }

    final preferred = mapOf(state['integrationPreferences'])['mediaPackage'];
    final rawSource = media['source']?.toString().trim() ?? '';
    final pkg = rawSource.isNotEmpty
        ? rawSource
        : (preferred is String &&
                preferred.trim().isNotEmpty &&
                preferred.trim() != 'auto'
            ? preferred.trim()
            : '');
    if (pkg.isEmpty) return null;

    Uint8List? iconBytes;
    String? appLabel;
    final apps = state['apps'];
    if (apps is List) {
      for (final raw in apps) {
        final app = mapOf(raw);
        if (app['package'] == pkg) {
          final bytes = app['iconBytes'];
          if (bytes is Uint8List) iconBytes = bytes;
          final name = app['label']?.toString().trim();
          if (name != null && name.isNotEmpty) appLabel = name;
          break;
        }
      }
    }
    return (
      packageName: pkg,
      nativeSource: null,
      iconBytes: iconBytes,
      fallback: Icons.music_note_rounded,
      label: appLabel ?? mediaSourceLabel(state),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return NativeSliceBuilder(
        valueListenable: controller.native,
        select: (state) {
          final media = mapOf(state['media']);
          final prefs = mapOf(state['integrationPreferences']);
          return [
            mediaIsDemo(state),
            media['source'],
            media['carSourceType'],
            media['sourceLabel'],
            prefs['mediaPackage'],
            state['apps'],
          ];
        },
        builder: (context, state) {
          final target = _resolve(state);
          if (target == null) return const SizedBox.shrink();

          final visualSize = Design.px(54);
          final hitSize = Design.px(68);
          final iconSide = Design.px(36);
          final radius = s.zeroEdge
              ? BorderRadius.zero
              : BorderRadius.circular(visualSize / 2);
          final iconRadius = s.zeroEdge
              ? BorderRadius.zero
              : BorderRadius.circular(Design.px(10));

          final iconWidget = target.iconBytes != null
              ? ClipRRect(
                  borderRadius: iconRadius,
                  child: Image.memory(
                    target.iconBytes!,
                    width: iconSide,
                    height: iconSide,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => Icon(
                      target.fallback,
                      size: Design.px(26),
                      color: s.nocturne
                          ? s.text.withValues(alpha: .86)
                          : s.text,
                    ),
                  ),
                )
              : Icon(
                  target.fallback,
                  size: Design.px(26),
                  color: s.nocturne ? s.text.withValues(alpha: .86) : s.text,
                );

          final visual = s.liquidGlass
              ? LiquidMaterial(
                  radius: radius,
                  shadow: false,
                  child: SizedBox(
                      width: visualSize,
                      height: visualSize,
                      child: Center(child: iconWidget)))
              : Container(
                  width: visualSize,
                  height: visualSize,
                  decoration: BoxDecoration(
                      color: s.nocturne
                          ? s.text.withValues(alpha: .06)
                          : s.soft,
                      borderRadius: radius,
                      border: Border.all(
                          color: s.nocturne
                              ? s.text.withValues(alpha: .12)
                              : s.edge)),
                  child: Center(child: iconWidget));

          final onTap = target.nativeSource != null
              ? () => controller.command('open-native-media-source',
                  value: target.nativeSource)
              : () => controller.command('launch-app',
                  value: target.packageName);

          return Semantics(
              label: l10n('打开${target.label}'),
              button: true,
              child: LiquidPress(
                  borderRadius: radius,
                  child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                          key: const ValueKey('music-player-source-app'),
                          onTap: onTap,
                          customBorder: s.zeroEdge
                              ? const RoundedRectangleBorder()
                              : const CircleBorder(),
                          child: SizedBox(
                              width: hitSize,
                              height: hitSize,
                              child: Center(child: visual))))));
        });
  }
}
