part of 'card_content.dart';

/// 音乐页的配光色**不再写死**稿子的粉与紫：改成从当前封面取主色
/// （`ArtworkPalette`），取不到才退回设计稿那圈粉。用户 2026-11-27 指出
/// 换成别的封面时，固定粉光像镶了一圈不相干的红边。

/// 音乐卡的**铺满档**（稿子 f5 的版式）。
///
/// 点开卡片时网格把这张卡铺到整块桌面区域（`_CardFocus` 在 desktop.dart 里），
/// 卡片自己按 `w >= 12` 走到这里：左列封面 + 光晕倒影 + 频谱，右列标题 / 标签 /
/// 歌词 / 进度 / 控制键。顶部栏与底栏仍在外面，退出就是收起这张卡。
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
  const _MusicCardFull({required this.controller, this.stageOnly = false});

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
              state['apps'],
              state['appNames'],
              state['integrationPreferences'],
              state['demo'],
              state['mediaDemo'],
            ],
        builder: (context, state) {
          final media = mapOf(state['media']);
          final demo = mediaIsDemo(state);
          // 光色跟封面走：取色算好之前先不出这两层（不闪一下粉），
          // 算不出来（示例模式 / 无封面）才用设计稿的粉。
          final content = ArtworkTintBuilder(
              media: media,
              demo: demo,
              // 卡里复用时长宽由外面的 `FittedBox` 决定，所以这里不能套
              // `CanvasScope`（它会按父级宽度铺满 1600 画布再拉伸）。
              builder: (context, tint) => stageOnly
                  ? _page(context, state, tint)
                  : CanvasScope(child: _page(context, state, tint)));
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
    final s = SurfaceStyle.of(context);
    final media = mapOf(state['media']);
    final demo = mediaIsDemo(state);
    final title = _mediaValue(state, 'title', '午夜立交', '暂无播放');
    final artist = _mediaValue(state, 'artist', '昼夜电台', '等待媒体会话');
    final album = _mediaValue(state, 'collection', '环线', '');
    final subtitle =
        [artist, album].where((value) => value.isNotEmpty).join(' · ');
    // 稿子 `.ovl2` 是固定的粉 + 紫；换成绿/蓝封面时那层粉就是不相干的红光
    // （用户 2026-11-27）。改成跟封面主色走，第二团光取同色相偏 38°。
    final wash = tint ?? ArtworkPalette.fallback;
    final wash2 = ArtworkTintBuilder.shift(wash, 38);
    // 左列：封面 + 频谱。
    //
    // 卡片里复用（stageOnly）时**顶对齐**，两者间距给到 100（画布单位）：
    // 封面与右列标题齐平，频谱落在右列进度条上方，整块的重心明显比原来
    // 「封面贴顶 + 频谱贴到控件底」更靠上（用户 2026-11-28：「封面跟频谱
    // 同步往上挪一点，整体重心要合理」）。间距不再用 spaceBetween 均分——
    // 那样左右两列的拉伸关系会被 IntrinsicHeight 的 intrinsic 高度左右，
    // 大卡里实测频谱只落到一半（8×6 出图确认过），不可控。
    final spectrum = ClipRect(
        child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent
                  ],
                  stops: [0, .06, .94, 1],
                ).createShader(bounds),
            child: AudioSpectrum(
                key: const ValueKey('music-player-spectrum'),
                playing: !demo && media['playing'] == true,
                // 画法跟随设置里的频谱样式，与卡片 / 底栏一致。
                height: 84)));
    final cover = _Cover(media: media, demo: demo, tint: tint);
    // 封面**比右列标题低一档**：齐平看着像被人用尺子对齐过，标题压不住画面
    // （用户 2026-11-28：「不要和大标题齐平」）。大卡档 56 画布。铺满页 65 是
    // 量出来的：48 时频谱下沿比进度条（含 00:17 那排时间数字）底边高 17.3
    // 画布，补上后两者齐平（用户：「频谱的下沿跟右边进度条数字底部对齐」）。
    //
    // 铺满页原来是「左列底边对齐右列底边」——左列（封面 402 + 间距 + 频谱 84）
    // 比右列矮七十来画布，底边一对齐，整块封面连频谱都被压到底部，用户
    // 2026-11-28：「点击卡片后放大的页面，左边封面和频谱也按卡片那个高度调整
    // 一下，现在偏低了一点」。改成和卡片一致：两列都顶对齐，左列给一点顶部
    // 偏移，频谱落到进度条那一带。
    final left = SizedBox(
        width: Design.px(372),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: Design.px(stageOnly ? 56 : 69)),
              cover,
              // 卡里（stageOnly）间距 29：实测 100 时频谱下沿比进度条的时间数字
              // 低 71 画布（6×5 / 10×6 按各自缩放折算都是这个数，舞台内部是
              // 固定 1176×720，所以一个常量就够）。收到 29 之后频谱下沿与
              // 铺满页一样压在时间数字底边上（用户 2026-11-28：「大卡档左边
              // 部分也按铺满页最新的调整」）。
              SizedBox(height: Design.px(stageOnly ? 29 : 16)),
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
                  demo: demo, title: title, subtitle: subtitle)),
        ]);
    return Stack(children: [
      // 稿子 `.ovl2`：左下主光 + 右上副光，暗夜才加（浅色皮肤先不动）。
      //
      // 卡里复用（stageOnly）时不画：这两团光是按整页尺寸调的，缩进卡片后
      // 光斑被舞台边界裁出一个直角罩子（2026-11-28 12×5 实测），卡片自己
      // 的玻璃底已经给了层次。
      // 浅色暗夜也不加：这两团光是对着近黑底调出来的，铺在白雾上只会发脏。
      if (s.nocturne && s.dark && !stageOnly) ...[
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
      // 两列都顶对齐、各自按自然高度排（左列 405、右列 ~542）。不再用
      // IntrinsicHeight 做等高拉伸：大卡里 intrinsic 算出来的高度和实际
      // 渲染对不上，spaceBetween 会把频谱丢在半空（8×6 出图确认过）。
      Center(child: row),
      // `.v2-src`：右上角换音源（卡里不出现，卡片上没有换音源的语义）
      if (!stageOnly)
        Positioned(
            right: Design.px(84),
            top: Design.px(14),
            child: _SourcePill(controller: controller)),
    ]);
  }

  /// 右列：标题 / 副标题 / 音质标签 / 歌词 / 进度 / 控制键。
  Widget _side(BuildContext context, Map<String, dynamic> media,
      {required bool demo, required String title, required String subtitle}) {
    final s = SurfaceStyle.of(context);
    final playing = media['playing'] == true;
    final available = demo || media['available'] == true;
    bool can(String key) => demo || media[key] == true;
    VoidCallback? send(String action, String? gate) =>
        !available || (gate != null && !can(gate))
            ? null
            : () => controller.command(action);
    // 收藏 / 播放模式是「音源自报能力」的：原生 actionCaps 里没有就不画。
    // 这里先判一次是为了让两侧的间距跟着一起消失，不留半截空档；
    // `MusicActionButtons` 内部还会再判一次，两处口径保持一致。
    final caps = media['actionCaps'] is Map
        ? Map<String, dynamic>.from(media['actionCaps'] as Map)
        : const <String, dynamic>{};
    final hasFavorite = caps['favorite'] == true;
    final hasPlayMode = caps['playMode'] == true;
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 歌名独占整行：收藏 / 播放模式已挪到下面控制键那一行的两端
          // （用户 2026-12-03 给了参考图：心形在左、循环在右，与传输键同排）。
          // 这样长歌名也能多吃掉两颗键让出来的宽度。
          Text(title,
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
          Text(subtitle,
              key: const ValueKey('music-player-subtitle'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: Design.px(16.5), color: s.muted)),
          SizedBox(height: Design.px(17)),
          const _MediaTags(scale: 1.1),
          // `.lyr-hd`
          Padding(
              padding: EdgeInsets.only(
                  left: Design.px(24),
                  top: Design.px(30),
                  bottom: Design.px(4)),
              child: Row(children: [
                Text('LYRICS · 逐句',
                    style: TextStyle(
                        fontSize: Design.px(10.5),
                        letterSpacing: Design.px(2.5),
                        color: s.muted)),
                SizedBox(width: Design.px(10)),
                Expanded(
                    child: Container(
                        height: 1,
                        decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [
                          s.text.withValues(alpha: .12),
                          s.text.withValues(alpha: 0)
                        ]))))
              ])),
          _LyricsWindow(media: media),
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
          // 控制键一行五颗：收藏 → 上一首 → 播放 → 下一首 → 播放模式。
          //
          // 收藏与播放模式是**裸图标**（无圆底，用户 2026-12-03 定），跟三颗
          // 传输键并排时靠放大尺寸找平衡：30 × 1.5 = 45 画布，比原来的 36 大一圈。
          // 两侧松、中间紧：与传输键之间 130，三颗传输键内部 48（原来 44 太挤）。
          // 左侧给 136 是因为 `MusicActionButtons` 单键自带 6 的前置间距、且它在
          // 间距**左边**；右侧那颗在间距右边，所以右侧保持 130 才左右对称。
          Center(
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
                label: '上一首',
                onTap: send('previous', 'canPrevious')),
            SizedBox(width: Design.px(48)),
            _PlayButton(
                playing: playing, onTap: send('toggle-play', 'canToggle')),
            SizedBox(width: Design.px(48)),
            _RoundButton(
                key: const ValueKey('music-player-next'),
                icon: Icons.skip_next_rounded,
                label: '下一首',
                onTap: send('next', 'canNext')),
            if (hasPlayMode) ...[
              SizedBox(width: Design.px(130)),
              MusicActionButtons(
                  media: media,
                  controller: controller,
                  iconSize: 30,
                  playModeOnly: true),
            ],
          ])),
        ]);
  }
}

/// `.pl-cv`：372 封面 + 30 圆角 + 跟封面走的外光 + 底部光溢。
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
                  child: MediaArtwork(media: media, demo: demo))),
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
        label: label,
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
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final enabled = onTap != null;
    final radius = BorderRadius.circular(Design.px(36));
    final BoxDecoration deco;
    if (s.nocturne) {
      deco = BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [s.accentHi, s.accentLo]),
          boxShadow: [
            BoxShadow(
                color: s.accent.withValues(alpha: .10),
                spreadRadius: Design.px(5)),
            BoxShadow(
                color: s.accent.withValues(alpha: .45),
                offset: Offset(0, Design.px(16)),
                blurRadius: Design.px(38),
                spreadRadius: -Design.px(12))
          ]);
    } else if (s.liquidGlass) {
      deco = BoxDecoration(
          shape: BoxShape.circle,
          color: s.accent.withValues(alpha: s.dark ? .84 : .92),
          border: Border.all(
              color: Colors.white.withValues(alpha: s.dark ? .28 : .52)));
    } else {
      deco = BoxDecoration(shape: BoxShape.circle, color: s.accent);
    }
    final inner = Container(
        width: Design.px(72),
        height: Design.px(72),
        decoration: deco,
        // 28 → 40：跟两侧的 34 一起放大，72 圆里不再是个小三角
        // （用户 2026-12-03 截图指出偏小）。
        child: Icon(playing ? Icons.pause : Icons.play_arrow,
            size: Design.px(40),
            color: enabled ? s.accentText : s.disabled));
    return LiquidPress(
        enabled: enabled,
        child: Semantics(
            button: true,
            enabled: enabled,
            label: playing ? '暂停' : '播放',
            child: GestureDetector(
                key: const ValueKey('music-player-toggle'),
                onTap: onTap == null
                    ? null
                    : () {
                        tapFeedback();
                        onTap!();
                      },
                child: s.liquidGlass
                    ? LiquidMaterial(
                        radius: radius, shadow: false, child: inner)
                    : inner)));
  }
}

/// `.lyr`：318 高、左侧 2px 渐变竖线、上下渐隐，当前句放大发光。
class _LyricsWindow extends StatelessWidget {
  final Map<String, dynamic> media;
  const _LyricsWindow({required this.media});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return SizedBox(
        height: Design.px(318),
        child: Stack(children: [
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
              child: ShaderMask(
                  key: const ValueKey('music-player-lyrics-fade'),
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.white,
                          Colors.white,
                          Colors.transparent
                        ],
                        stops: [0, .13, .87, 1],
                      ).createShader(bounds),
                  child: Center(
                      child: LyricsView(
                          key: const ValueKey('music-player-lyrics'),
                          media: media,
                          mini: true,
                          // 5 行而不是 7 行（用户 2026-11-15 要求）：窗口少两行，
                          // 省下的高度全给中间那句——高亮行字号 29 → 40（逻辑
                          // 24.2 → 33.3，+38%），行高 46 → 62，普通行也稍微
                          // 松开一点（30 → 32），整块比原来矮 ~30，仍是居中。
                          // 5 行而不是 7 行（用户 2026-11-15 要求）：少两行，省下的
                          // 高度给中间那句。普通 19 → 21，两档一起抬，比例压在
                          // 1.6 倍上下——只放高亮会变成 2 倍，太跳。
                          //
                          // 2026-12-07 用户要求当前行对齐卡片 4×4 档的大小
                          // （dz(28)×1.05×1.15 = 33.8），普通行维持 21 不动。
                          // mini 模式下 fontSize 直接就是 1600 画布单位（`_miniWindow`
                          // 不再乘 px），所以这里写绝对值而不是 Design.px。
                          // 行高同比抬到 55，比值 1.63，与 4×4 档的 1.59 对齐。
                          visibleLines: 5,
                          lineHeight: Design.px(36),
                          fontSize: Design.px(21),
                          activeLineHeight: Design.px(66),
                          activeFontSize: 33.8,
                          // 居中对齐（用户 2026-12-03）：这一列 724 宽，歌句
                          // 通常只占三分之一，左对齐时右边整片空着，看着像
                          // 「歌词挤在左边」。改成每句在窗口内居中，短句长句
                          // 都从中间展开，左右留白自然对称。
                          textAlign: TextAlign.center)))),
        ]));
  }
}

/// `.v2-src`：右上角音源胶囊（圆点 + 应用名 + 下箭头），点开换应用。
class _SourcePill extends StatelessWidget {
  final LauncherController controller;
  const _SourcePill({required this.controller});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return NativeSliceBuilder(
        valueListenable: controller.native,
        select: (state) => [
              state['media'],
              state['apps'],
              state['appNames'],
              state['integrationPreferences'],
              state['demo'],
              state['mediaDemo'],
            ],
        builder: (context, state) {
          final demo = mediaIsDemo(state);
          final radius = BorderRadius.circular(s.controlRadius);
          final content = Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: Design.px(16), vertical: Design.px(10)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                // 稿子那颗 7px 小圆点：示例态粉色，有真实会话时取强调色。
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
                Text(mediaSourceLabel(state),
                    style: TextStyle(
                        fontSize: Design.px(14.5),
                        color: s.nocturne
                            ? s.text.withValues(alpha: .78)
                            : s.text)),
                SizedBox(width: Design.px(8)),
                Icon(Icons.keyboard_arrow_down,
                    size: Design.px(16), color: s.muted),
              ]));
          final ink = Material(
              type: MaterialType.transparency,
              child: InkWell(
                  key: const ValueKey('media-app-picker'),
                  onTap: () => showMusicPicker(context, controller),
                  borderRadius: radius,
                  child: content));
          return LiquidPress(
              child: s.liquidGlass
                  ? LiquidMaterial(radius: radius, shadow: false, child: ink)
                  : DecoratedBox(
                      decoration: BoxDecoration(
                          color: s.nocturne
                              ? s.text.withValues(alpha: .05)
                              : s.soft,
                          borderRadius: radius,
                          border: Border.all(
                              color: s.nocturne
                                  ? s.text.withValues(alpha: .10)
                                  : s.edge)),
                      child: ink));
        });
  }
}
