part of 'card_content.dart';

String _mediaValue(
    Map<String, dynamic> state, String key, String demoValue, String waiting) {
  final value = mapOf(state['media'])[key]?.toString().trim() ?? '';
  return value.isNotEmpty
      ? value
      : mediaIsDemo(state)
          ? demoValue
          : waiting;
}

String mediaSourceLabel(Map<String, dynamic> state) {
  if (mediaIsDemo(state)) return '媒体播放示例';
  final media = mapOf(state['media']);
  final preferred = mapOf(state['integrationPreferences'])['mediaPackage'];
  final source = media['source'] ?? (preferred == 'auto' ? null : preferred);
  for (final raw in state['apps'] is List ? state['apps'] as List : const []) {
    final app = mapOf(raw);
    if (app['package'] == source && source != null)
      return '${app['label'] ?? source}';
  }
  final label = media['sourceLabel'];
  if (label is String && label.isNotEmpty) return label;
  return source?.toString() ?? '音乐播放器';
}

class _MediaCover extends StatelessWidget {
  final bool demo;
  final double size;
  final Map<String, dynamic> media;

  /// 圆角；不传沿用卡片圆角的 .93 倍（稿子音乐的封面是 22）。
  final double? radius;
  const _MediaCover(
      {required this.demo, required this.size, required this.media, this.radius});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final corner = radius ?? s.radius * .93;
    // 播放大档那圈外光已经是「跟封面取色的四面薄光」，这里同步：
    // 原来桌面上传的是稿子的固定粉 `cardGlow('music')`，换成彩色封面就是
    // 一圈不相干的红边（用户 2026-11-27）；其余档位用的是中性卡片阴影，
    // 大卡和小卡于是两种观感。现在统一成同一套规则，尺寸按封面边长等比缩，
    // 保证 86 的小封面不会挂一圈 34 的光。
    final halo = s.dark ? 1.0 : .55;
    return ArtworkTintBuilder(
        media: media,
        demo: demo,
        builder: (context, tint) {
          final glow = tint ?? ArtworkPalette.fallback;
          return RepaintBoundary(
              child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(corner),
                      boxShadow: [
                        // 偏移归零、模糊收小、浓度压低：四面等宽的一圈薄光。
                        BoxShadow(
                            color: glow.withValues(alpha: .34 * halo),
                            blurRadius: size * .091,
                            spreadRadius: -size * .027)
                      ]),
                  child: ClipRRect(
                      borderRadius: BorderRadius.circular(corner),
                      child: MediaArtwork(media: media, demo: demo))));
        });
  }
}

/// 稿子 `.mu-tags` 那三颗音质标签：VIP / SQ / Hi-Res。
///
/// **静态装饰**：原车 MediaSession 只给 title/artist/album/artwork/position，没有
/// 音质字段（码率、母带、无损格式都拿不到），这三颗是按稿子配色画出来的样子货，
/// 不代表当前曲目的真实音质。卡片与播放器弹层共用同一份。
class _MediaTags extends StatelessWidget {
  /// 缩放：卡片按可用宽度等比缩，弹层是 1。
  final double scale;
  const _MediaTags({this.scale = 1});

  /// 稿子三色（金 / 薄荷 / 钢蓝）配边线与底色，`.lmini` 那一档的字距也照抄。
  static const _tags = [
    ('VIP', 0xFFD8AE5C, .46, .07, .12),
    ('SQ', 0xFF3BDCC0, .42, .07, .12),
    ('Hi-Res', 0xFFAFC0D2, .34, .05, .06),
  ];

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Wrap(
        spacing: Design.dz(8) * scale,
        runSpacing: Design.dz(6) * scale,
        children: [
          for (final (label, hex, border, background, spacing) in _tags)
            Container(
                key: ValueKey('music-quality-$label'),
                padding: EdgeInsets.symmetric(
                    horizontal: Design.dz(9) * scale,
                    vertical: Design.dz(4) * scale),
                decoration: BoxDecoration(
                    color: _tint(s, hex).withValues(alpha: background),
                    borderRadius: BorderRadius.circular(Design.dz(7) * scale),
                    border: Border.all(
                        color: _tint(s, hex).withValues(alpha: border))),
                child: Text(label,
                    style: TextStyle(
                        fontSize: Design.dz(10.5) * scale,
                        height: 1.2,
                        letterSpacing: Design.dz(10.5 * spacing) * scale,
                        color: _tint(s, hex).withValues(alpha: .95))))
        ]);
  }

  /// 稿子的三色是按暗底调的：浅色皮肤上薄荷与钢蓝会糊，往正文墨色压深一档。
  Color _tint(SurfaceStyle s, int hex) =>
      s.dark ? Color(hex) : Color.lerp(Color(hex), s.text, .35)!;
}

class _MusicMetadata extends StatelessWidget {
  final String title, artist, album;
  final bool compact, centered;
  final Map<String, dynamic> media;
  final LauncherController controller;

  /// 歌名右侧挂不挂「收藏 / 播放模式」两颗键。
  ///
  /// 两行档（4×2）把这两颗键挪到了播放键左边——曲目信息一列本来就窄，
  /// 键留在歌名后面会把歌手/专辑挤成一截省略号；挪到右边反而正好填掉
  /// 播放键左侧那块空白，跟 4×1 的收藏键也落在同一条线上。
  final bool showActions;
  const _MusicMetadata(
      {required this.title,
      required this.artist,
      required this.album,
      required this.media,
      required this.controller,
      this.compact = false,
      this.centered = false,
      this.showActions = true});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Column(
        key: const ValueKey('music-card-metadata'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          // 歌名右侧挂「收藏 / 播放模式」两个按钮（移植自 CarDesk 音乐卡）。
          // 原生侧按当前音源的**实际能力**决定亮不亮：不支持的按钮根本不画。
          Row(
              key: const ValueKey('music-card-title-row'),
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                    child: MarqueeText(
                        key: const ValueKey('music-card-title'),
                        data: title,
                        textAlign:
                            centered ? TextAlign.center : TextAlign.start,
                        style: TextStyle(
                            fontSize: Design.px(compact ? 25 : 30),
                            height: 1.2,
                            fontWeight: FontWeight.w500))),
                if (showActions)
                  MusicActionButtons(
                      media: media,
                      controller: controller,
                      iconSize: compact ? 19 : 22),
              ]),
          SizedBox(height: Design.px(compact ? 6 : 10)),
          MarqueeText(
              key: const ValueKey('music-card-artist'),
              data: artist,
              textAlign: centered ? TextAlign.center : TextAlign.start,
              style: TextStyle(
                  fontSize: Design.px(compact ? 17 : 20), color: s.muted)),
          if (album.isNotEmpty) ...[
            SizedBox(height: Design.px(4)),
            MarqueeText(
                key: const ValueKey('music-card-album'),
                data: album,
                textAlign: centered ? TextAlign.center : TextAlign.start,
                style: TextStyle(
                    fontSize: Design.px(compact ? 16 : 18), color: s.muted)),
          ],
        ]);
  }
}

/// 两行档（`h <= 2`）右侧那颗圆形播放/暂停键。
///
/// 稿子这两行版式只给了封面 + 标题/歌手/专辑，没有可点的传输键——缩到两行时
/// 想暂停得点整张卡进播放器弹层，多一步。这里补一颗 `.mu-act` 那种圆键：
/// 外圈细环 + 实心圆底，跟随皮肤 accent（暗夜薄荷 / 经典墨绿 / 蓝玻璃靛蓝）。
/// 状态取自原生媒体会话的 `playing`，点击走 `toggle-play` 通道，和底栏、弹层一致。
class _CompactPlayButton extends StatelessWidget {
  final bool playing, enabled;
  final VoidCallback onTap;

  /// 直径；不传用 62（稿子 `.mu-act` 是 64，收 2 是为了跟红绿灯环的 60 齐平）。
  /// 一格档按卡高算，传一个更小的值。
  final double? size;
  const _CompactPlayButton(
      {super.key,
      required this.playing,
      required this.enabled,
      required this.onTap,
      this.size});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    // 62 是照着红绿灯那颗环（`.tlg-c` 外径 60）定的：这颗键减掉 5 内衬与
    // 1.6 描边后，实心圆约 51，比环内实心区（60-11=49）略大，两块并排才齐。
    // 原来 4×2 档写的是 px(64)=53.3，实心圆只有 43，比旁边那颗环小一圈。
    final side = size ?? Design.dz(62), ring = Design.px(1.6);
    final fill = enabled ? s.accent : s.soft;
    final icon = enabled ? s.accentText : s.disabled;
    return Tooltip(
        message: playing ? '暂停' : '播放',
        child: Semantics(
            button: true,
            enabled: enabled,
            label: playing ? '暂停' : '播放',
            child: SizedBox(
                width: side,
                height: side,
                child: Material(
                    color: Colors.transparent,
                    shape: const CircleBorder(),
                    child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: enabled ? onTap : null,
                        child: Container(
                            padding: EdgeInsets.all(Design.px(5)),
                            decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: fill.withValues(
                                        alpha: enabled ? .3 : .16),
                                    width: ring)),
                            child: DecoratedBox(
                                decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: fill,
                                    boxShadow: enabled && playing
                                        ? [
                                            BoxShadow(
                                                color: s.accent
                                                    .withValues(alpha: .34),
                                                blurRadius: Design.px(18))
                                          ]
                                        : null),
                                child: Center(
                                    child: Icon(
                                        playing
                                            ? Icons.pause
                                            : Icons.play_arrow,
                                        // 稿子 30 / 64 = .47，按直径走，
                                        // 一格档缩小时图标跟着缩。
                                        size: side * .47,
                                        color: icon)))))))));
  }
}

/// 两行档（`h == 2`）右侧底部的控制行：收藏（若有）+ 上一首 + 播放/暂停 + 下一首。
///
/// 按钮之间留宽一点的水平间距，窄卡（如 3×2 或编辑态）下整体等比缩进右列。
class _CompactControlsRow extends StatelessWidget {
  final Map<String, dynamic> media;
  final LauncherController controller;
  final bool demo;
  final bool canFavorite;

  const _CompactControlsRow(
      {required this.media,
      required this.controller,
      required this.demo,
      required this.canFavorite});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final available = demo || media['available'] == true;
    bool can(String key) => demo || media[key] == true;
    VoidCallback? send(String action, String? gate) =>
        !available || (gate != null && !can(gate))
            ? null
            : () => controller.command(action);
    final side = Design.dz(38), playSize = Design.dz(52);
    Widget round(
        {required String key,
        required IconData icon,
        required String label,
        required VoidCallback? onTap}) {
      final enabled = onTap != null;
      return Semantics(
          button: true,
          enabled: enabled,
          label: label,
          child: GestureDetector(
              key: ValueKey(key),
              onTap: onTap == null
                  ? null
                  : () {
                      tapFeedback();
                      onTap();
                    },
              child: Container(
                  width: side,
                  height: side,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: s.text.withValues(alpha: .055),
                      border:
                          Border.all(color: s.text.withValues(alpha: .09))),
                  child: Icon(icon,
                      size: side * .5,
                      color: enabled
                          ? s.text.withValues(alpha: .82)
                          : s.disabled))));
    }

    return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: canFavorite ? Alignment.centerLeft : Alignment.center,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (canFavorite) ...[
            MusicActionButtons(
                media: media,
                controller: controller,
                iconSize: 19,
                favoriteOnly: true),
            SizedBox(width: Design.dz(26)),
          ],
          round(
              key: 'music-card-transport-previous',
              icon: Icons.skip_previous_rounded,
              label: '上一首',
              onTap: send('previous', 'canPrevious')),
          SizedBox(width: Design.dz(22)),
          _CompactPlayButton(
              key: const ValueKey('music-card-compact-play'),
              size: playSize,
              playing: !demo && media['playing'] == true,
              enabled: available && can('canToggle'),
              onTap: () => controller.command('toggle-play')),
          SizedBox(width: Design.dz(22)),
          round(
              key: 'music-card-transport-next',
              icon: Icons.skip_next_rounded,
              label: '下一首',
              onTap: send('next', 'canNext')),
        ]));
  }
}

/// 「上一首 / 播放 / 下一首」三键。
///
/// 稿子只给了单颗播放键，h ≥ 3 的卡想换曲只能点开弹层。宽度够（w ≥ 5）时
/// 在底部频谱右侧补一排：侧键是细环小圆、中间是强调色实心圆，与底栏和播放页
/// 的层级一致。能力位跟播放页同一套（canPrevious / canToggle / canNext），
/// 原生报不支持就画成灰的——亮一个点了没反应的键比没有更糟。
class _TransportRow extends StatelessWidget {
  final Map<String, dynamic> media;
  final LauncherController controller;
  final bool demo;
  final double scale;

  /// 只画中间那颗播放键：3 行卡的右侧列本来就窄（扣掉封面只剩两百多），
  /// 三颗键会把频谱挤成一条，这里只留最常用的那颗。
  final bool playOnly;

  const _TransportRow(
      {required this.media,
      required this.controller,
      required this.demo,
      this.scale = 1,
      this.playOnly = false});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final available = demo || media['available'] == true;
    bool can(String key) => demo || media[key] == true;
    VoidCallback? send(String action, String? gate) =>
        !available || (gate != null && !can(gate))
            ? null
            : () => controller.command(action);
    final playing = media['playing'] == true;
    // 侧键 36 / 主键 44（稿面单位）：draft 档的频谱是 34k 高，键再大就把
    // 底行撑高、从歌词窗里扣行数。
    final side = Design.dz(36) * scale, main = Design.dz(44) * scale;

    Widget round(
            {required String key,
            required IconData icon,
            required String label,
            required VoidCallback? onTap}) {
      final enabled = onTap != null;
      return Semantics(
          button: true,
          enabled: enabled,
          label: label,
          child: GestureDetector(
              key: ValueKey(key),
              onTap: onTap == null
                  ? null
                  : () {
                      tapFeedback();
                      onTap();
                    },
              child: Container(
                  width: side,
                  height: side,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: s.text.withValues(alpha: .055),
                      border:
                          Border.all(color: s.text.withValues(alpha: .09))),
                  child: Icon(icon,
                      size: side * .5,
                      color: enabled
                          ? s.text.withValues(alpha: .82)
                          : s.disabled))));
    }

    final play = () {
      final onTap = send('toggle-play', 'canToggle');
      final enabled = onTap != null;
      return Semantics(
          button: true,
          enabled: enabled,
          label: playing ? '暂停' : '播放',
          child: GestureDetector(
              key: const ValueKey('music-card-transport-play'),
              onTap: onTap == null
                  ? null
                  : () {
                      tapFeedback();
                      onTap();
                    },
              child: Container(
                  width: main,
                  height: main,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [s.accentHi, s.accentLo]),
                      boxShadow: enabled
                          ? [
                              BoxShadow(
                                  color: s.accent.withValues(alpha: .26),
                                  blurRadius: main * .34,
                                  spreadRadius: -main * .1)
                            ]
                          : null),
                  child: Icon(playing ? Icons.pause : Icons.play_arrow,
                      size: main * .52,
                      color: enabled ? s.accentText : s.disabled))));
    }();

    if (playOnly) return play;
    // 键距跟铺满页同一比例：铺满页侧键 54、键距 44（比值 .815），这里按
    // 侧键尺寸换算。原来写死 dz(10)，三颗键挤成一坨（用户 2026-11-28：
    // 「这三个图标的间距也跟铺满页的图标间距统一一下」）。
    final gap = side * (44 / 54);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      round(
          key: 'music-card-transport-previous',
          icon: Icons.skip_previous_rounded,
          label: '上一首',
          onTap: send('previous', 'canPrevious')),
      SizedBox(width: gap),
      play,
      SizedBox(width: gap),
      round(
          key: 'music-card-transport-next',
          icon: Icons.skip_next_rounded,
          label: '下一首',
          onTap: send('next', 'canNext')),
    ]);
  }
}

/// 两列档底部那一排：收藏贴左、播放模式贴右、传输键居中。
///
/// 用户 2026-11-27 定的版式：两颗动作键从歌名旁边拆开，分别摆在「上一首 /
/// 播放 / 下一首」的左右两端，和上方频谱的两端对齐；传输键靠两侧等宽的空槽
/// 居中，所以中间那组永远是正中对齐，不看图标个数。
/// 窄卡放不下时整排等比缩一档——比出黄黑溢出条好。
class _TwoColumnControls extends StatelessWidget {
  final Map<String, dynamic> media;
  final LauncherController controller;
  final bool demo;

  /// 高度够（h ≥ 5）给三颗传输键，否则只留中间那颗播放键。
  final bool playOnly;

  const _TwoColumnControls(
      {required this.media,
      required this.controller,
      required this.demo,
      required this.playOnly});

  /// 这一排的占高：动作键 38×1.5 的可点区比传输键的 44 还高一线，按它算。
  static double get rowHeight =>
      Design.px(38) * MusicActionButtons.sizeFactor;

  @override
  Widget build(BuildContext context) {
    final caps = mapOf(media['actionCaps']);
    final hasFavorite = caps['favorite'] == true;
    final hasMode = caps['playMode'] == true;
    final actions = (hasFavorite ? 1 : 0) + (hasMode ? 1 : 0);
    // 动作键一颗 = 38×1.5 可点区 + 4×1.5 前留白；传输键 = 36 + 44 + 36 加两道 10。
    final transportWidth = playOnly
        ? Design.dz(44)
        : Design.dz(36) * 2 + Design.dz(44) + Design.dz(10) * 2;
    return LayoutBuilder(builder: (context, box) {
      final need = actions *
              (Design.px(38) + Design.px(4)) *
              MusicActionButtons.sizeFactor +
          transportWidth;
      // 留 4% 余量；下限 .7 是再缩就看不清的最小档。
      final k = need <= 0
          ? 1.0
          : (box.maxWidth * .96 / need).clamp(.7, 1.0).toDouble();
      final transport = _TransportRow(
          media: media,
          controller: controller,
          demo: demo,
          scale: k,
          playOnly: playOnly);
      if (!hasFavorite && !hasMode) return transport;
      // 两侧各一个等宽 Expanded：传输键因此恒在正中，与左边有没有收藏键无关。
      // 右端补一颗前留白的等量右边距，心形与循环图标到两端的距离才一样。
      final inset = Design.px(4) * MusicActionButtons.sizeFactor;
      return Row(
          key: const ValueKey('music-card-controls'),
          children: [
            Expanded(
                child: Align(
                    alignment: Alignment.centerLeft,
                    child: hasFavorite
                        ? MusicActionButtons(
                            media: media,
                            controller: controller,
                            iconSize: 22,
                            scale: k,
                            favoriteOnly: true)
                        : const SizedBox.shrink())),
            transport,
            Expanded(
                child: Align(
                    alignment: Alignment.centerRight,
                    child: hasMode
                        ? Padding(
                            padding: EdgeInsets.only(right: inset),
                            child: MusicActionButtons(
                                media: media,
                                controller: controller,
                                iconSize: 22,
                                scale: k,
                                playModeOnly: true))
                        : const SizedBox.shrink())),
          ]);
    });
  }
}

/// 稿子档底部那一排。
///
/// h ≥ 5：收藏在左、播放模式在右、上一首 / 播放 / 下一首居中，和铺满页同一套
/// 顺序。h = 4 没有传输键，两颗动作键仍然分列两端，贴在频谱上方，不再挂歌名。
/// 窄卡放不下时整排等比缩小。
class _DraftControls extends StatelessWidget {
  final Map<String, dynamic> media;
  final LauncherController controller;
  final bool demo;
  final double cardScale;
  final bool withTransport;
  final bool showPlayMode;

  const _DraftControls(
      {required this.media,
      required this.controller,
      required this.demo,
      required this.cardScale,
      required this.withTransport,
      this.showPlayMode = true});

  @override
  Widget build(BuildContext context) {
    final caps = mapOf(media['actionCaps']);
    final hasFavorite = caps['favorite'] == true;
    final hasMode = showPlayMode && caps['playMode'] == true;
    return LayoutBuilder(builder: (context, box) {
      final transportScale = 1.15 * math.min(cardScale, 1.0);
      final side = Design.dz(36) * transportScale;
      final main = Design.dz(44) * transportScale;
      final gap = side * (44 / 54);
      final transportWidth = side * 2 + main + gap * 2;
      final actionWidth = (Design.px(38) + Design.px(4)) *
          MusicActionButtons.sizeFactor *
          cardScale;
      final actions = (hasFavorite ? 1 : 0) + (hasMode ? 1 : 0);
      final need = (withTransport ? transportWidth : 0) + actionWidth * actions;
      final fit = need <= 0 || box.maxWidth <= 0
          ? 1.0
          : (box.maxWidth * .96 / need).clamp(.7, 1.0).toDouble();
      final buttonScale = cardScale * fit;
      Widget? sideButton({required bool favorite}) {
        final show = favorite ? hasFavorite : hasMode;
        if (!show) return null;
        return MusicActionButtons(
            media: media,
            controller: controller,
            iconSize: 20,
            scale: buttonScale,
            favoriteOnly: favorite,
            playModeOnly: !favorite);
      }

      final heart = sideButton(favorite: true);
      final mode = sideButton(favorite: false);
      if (!withTransport) {
        return Row(key: const ValueKey('music-card-controls'), children: [
          heart ?? const SizedBox.shrink(),
          const Spacer(),
          mode ?? const SizedBox.shrink(),
        ]);
      }
      // 两侧等宽，传输键因此恒在正中，跟左边有没有收藏无关。
      // MusicActionButtons 自带左侧 4×1.5 的留白，右边补同样一截才对称。
      final inset = Design.px(4) * MusicActionButtons.sizeFactor * buttonScale;
      return Row(key: const ValueKey('music-card-controls'), children: [
        Expanded(
            child: Align(
                alignment: Alignment.centerLeft,
                child: heart ?? const SizedBox.shrink())),
        _TransportRow(
            media: media,
            controller: controller,
            demo: demo,
            scale: transportScale * fit),
        Expanded(
            child: Align(
                alignment: Alignment.centerRight,
                child: mode == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: EdgeInsets.only(right: inset),
                        child: mode))),
      ]);
    });
  }
}

class _MusicCard extends StatelessWidget {
  final LauncherCard card;
  final LauncherController controller;
  final Map<String, dynamic> state;
  const _MusicCard(
      {required this.card, required this.controller, required this.state});

  @override
  Widget build(BuildContext context) {
    // 铺满档：网格把这张卡铺到整块桌面区域（desktop.dart 的 _CardFocus 会把它
    // 归一成 12×6），版式换成稿子 f5 那套。
    //
    // 必须同时要求 h ≥ 6：12 格宽只是「够宽」，用户在编辑态可以把一张卡拖成
    // 12×1~12×5，稿子 f5 那套（大封面 + 大歌词 + 大频谱）根本塞不进四五行，
    // 实测分别溢出 309/179/49/70 px。矮的宽卡按普通分档走（12×4 是稿子档、
    // 12×5 是两列档），铺满只有 12×6 才有资格。
    if (card.w >= 12 && card.h >= 6) return _MusicCardFull(controller: controller);
    final demo = mediaIsDemo(state), media = mapOf(state['media']);
    // 版式与全部尺寸参数由 solver 一处决定（model/music_card_spec.dart）。
    // 以前这些判断散在这里：compact = h<=2、bare = h<=1、draft = w==4&&h>=4、
    // large = w==8&&h==6，尺寸常数也各写一份。
    final spec = solveMusicCard(w: card.w, h: card.h);
    // 小卡（4×1 / 4×2）的收藏键：原生按音源实际能力报 actionCaps，不支持就
    // 连这块留白都不占（见 MusicActionButtons 的类注释）。
    final caps = mapOf(media['actionCaps']);
    final canFavorite = caps['favorite'] == true;
    final canPlayMode = caps['playMode'] == true;
    final metadata = _MusicMetadata(
        title: _mediaValue(state, 'title', '午夜立交', '暂无播放'),
        artist: _mediaValue(state, 'artist', '昼夜电台', '等待媒体会话'),
        album: _mediaValue(state, 'collection', '环线', ''),
        // 「收藏 / 播放模式」两个按钮要拿当前音源的能力与状态。
        media: media,
        controller: controller,
        compact: spec.dense,
        centered: false,
        // 两行档把两颗键挪到播放键左边（见 compact 分支），歌名行不再挂。
        // 三行档也不挂：右侧那列扣掉封面只剩一百出头，两颗键能把「午夜立交」
        // 挤成「立交」（实测 3×3 / 5×3），曲目名比收藏键重要。
        // 两列档同样不挂：这两颗键挪到右列底部，和传输键排成一行（见
        // _TwoColumnControls），左列的歌名于是能占满整列宽度。
        showActions: !spec.compact &&
            spec.layout != MusicCardLayout.standard &&
            !spec.twoColumn);
    final spectrum = spec.spectrumHeight <= 0
        ? const SizedBox.shrink(key: ValueKey('music-card-spectrum-disabled'))
        : AudioSpectrum(
            playing: !demo && media['playing'] == true,
            // 卡片宽度从 3 格到 11 格差三倍多，柱数跟着实际宽度走；
            // 底栏与铺满档宽度固定，仍是 24 段（见 spectrum_painter）。
            autoBars: true,
            height: spec.spectrumHeight,
          );
    // 所有音乐卡片都不显示卡片头（包括两行档 / 标准档 / 两列档）。
    // 来源应用在播放器全屏页或底栏查看。
    const lyricRowHeight = 44.0;

    Widget lyricsView(int lines, double fontSize) => Center(
        key: const ValueKey('music-card-lyrics'),
        child: RepaintBoundary(
            child: ShaderMask(
                key: const ValueKey('music-card-lyrics-fade'),
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) {
                  final edge = bounds.height > 0
                      ? (Design.px(24) / bounds.height).clamp(0.0, .2)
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
                child: LyricsView(
                    media: media,
                    visibleLines: lines,
                    lineHeight: lyricRowHeight,
                    fontSize: fontSize,
                    textAlign: TextAlign.center))));

    /// 稿子 `.lmini`：左侧 2px 渐变竖线 + 上下淡出的迷你歌词窗。
    ///
    /// 行数按 [card] 的实际高度算，夹在 1~5 行（上限是用户定的 5 行：
    /// 原来 7 行在实车上一屏过密，也没有余量给底部那一排键）。
    /// 下限不设 3：编辑态内容区被拖动条压矮后窗口只剩七十来画布，
    /// 硬塞 3 行会压出黄黑溢出条（2026-11-27 实测 4×4 / 5×4）。
    Widget miniLyrics(
        BuildContext context, BoxConstraints inner, double k, Size card) {
      final s = SurfaceStyle.of(context);
      final maxHeight = inner.maxHeight;
      // 字号跟歌名（dz(24)k）的比例从原来的 0.73 提到 0.85：3 格宽的卡上
      // 原来的 dz(17.5)k 实测只有歌名一半高，用户 2026-11-28 反馈「缩得太小」。
      //
      // 但**不能再跟着 k 一路涨**：k 在 5 格宽（约 1.46）就被 clamp 到 1.25，
      // 5×4 / 6×4 的当前行算下来 35 画布，比歌名（24k = 30）还大一圈，用户
      // 2026-11-28：「5×4 和 6×4 的歌词太大了」。字号系数单独压在 1.05，
      // 3 格宽（k = .62）不受影响，4~6 格宽统一收到 21 / 29.4。
      final fontK = math.min(k, 1.05);
      // 2026-12-07 用户要求 4 格宽这一族（4×4 / 4×5 / 4×6）的**普通行**字号
      // 对齐铺满页（px(21) = 17.5），当前行维持 dz(28)×1.05×1.15 = 33.8 不动。
      // 实现上只把普通行的两个基础值压下去，后续 fontK / fontBoost / 行数
      // 计算全部沿用，不用另开一条分支：
      //   字号 14.5 × 1.05 × 1.15 = 17.51；行高 21 × 1.05 × 1.25 = 27.56
      // 3 格宽的窄卡不在此列（它的普通行本来就是 17.4，接近目标值）。
      final wide4 = spec.gridWidth == 4;
      final compactH = spec.gridHeight <= 4;
      final normalSize = Design.dz(wide4 ? 14.5 : 20) * fontK,
          activeSize = Design.dz(28) * fontK;
      final normalRow =
              Design.dz(wide4 ? (compactH ? 27 : 30) : (compactH ? 31 : 34)) *
                  fontK,
          activeRow = Design.dz(compactH ? 48 : 52) * fontK;
      // 行数完全按可用高度算，不再写死 3 行 / 5 行上限：
      // 4×5 / 4×6 锁死行数后歌词块下面会空出一大截（用户 2026-12-10）。
      final lines = maxHeight < activeRow
          ? 1
          : (((maxHeight - activeRow) / normalRow).floor() + 1)
              .clamp(1, 15);
      // 行距只用来吸收「不足一行」的零头（最多 1.28 倍），不再往 2 倍拉大，
      // 保证句子之间紧凑自然，同时整个歌词窗刚好撑满可用高度。
      final base = activeRow + normalRow * (lines - 1);
      final rowCap = lines >= 3 ? 1.28 : 1.15;
      final rowBoost = base <= 0
          ? 1.0
          : (maxHeight / base).clamp(1.0, rowCap);
      final fontBoost =
          spec.gridWidth >= 4 ? math.min(rowBoost, 1.15) : rowBoost;
      final height =
          maxHeight > 0 ? maxHeight : math.min(base * rowBoost, maxHeight);
      final textWidth = math.max(1.0, inner.maxWidth);
      return SizedBox(
          height: height,
          child: RepaintBoundary(
              child: Stack(children: [
        Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: Container(
                width: Design.dz(2) * k,
                decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(Design.dz(1) * k),
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          s.accent.withValues(alpha: 0),
                          s.accent.withValues(alpha: .24),
                          s.accent.withValues(alpha: .48),
                          s.accent.withValues(alpha: .24),
                          s.accent.withValues(alpha: 0)
                        ],
                        stops: const [
                          0,
                          .22,
                          .5,
                          .78,
                          1
                        ])))),
        ShaderMask(
            key: const ValueKey('music-card-lyrics-fade'),
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) {
              // 按比例淡出会在撑高的歌词窗上吃掉一整行。固定大约一行的边缘。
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
            // 窗口本身是「行高 × 行数」的定高块，碰上编辑态那种被压到
            // 三十来画布的窄条时仍会顶出去（歌词压到进度条上）。scaleDown
            // 只会缩不会放：高度够时原样 1:1，不够时整块等比缩进去。
            // 顶对齐且水平居中：缩不满时空白留在歌词下面，不拆成上下两截。
            child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.topCenter,
                child: SizedBox(
                    width: textWidth,
                    height: math.max(height, base * rowBoost),
                    child: LyricsView(
                        key: const ValueKey('music-card-lyrics'),
                        media: media,
                        mini: true,
                        visibleLines: lines,
                        lineHeight: normalRow * rowBoost,
                        fontSize: normalSize * fontBoost,
                        activeFontSize: activeSize * fontBoost,
                        activeLineHeight: activeRow * rowBoost,
                        textAlign: TextAlign.center)))),
      ])));
    }

    /// 稿子 f1 的 4×4：封面 150（`.mu-cv`）+ 右侧标题 24 / 副标题 14.5（`mu-info`）
    /// + 迷你歌词（`.lmini`）+ 3px 进度条（`mu-prog`）+ 底部音柱（`.wave`）。
    /// 稿子按 502×482 排，这里按可用宽度等比缩放。
    Widget draftBody(BuildContext context, BoxConstraints box,
        Map<String, dynamic> media, bool demo) {
      final s = SurfaceStyle.of(context);
      final size = Size(box.maxWidth, box.maxHeight);
      final k = spec.scale(size);
      final artist = _mediaValue(state, 'artist', '昼夜电台', '等待媒体会话');
      final album = _mediaValue(state, 'collection', '环线', '');
      final subtitle =
          [artist, album].where((value) => value.isNotEmpty).join(' · ');
      final coverSide = spec.cover(size);
      // 4×4 新增上一首/播放/下一首底部控制行后，正常态与编辑态适当收紧垂直间距以给歌词留足空间。
      final compactH = spec.gridHeight <= 4;
      final squeezedEdit = compactH && size.height < Design.dz(390);
      final sectionGap =
          Design.dz(compactH ? (squeezedEdit ? 8 : 12) : 18) * k;
      final progressGap = math.max(0.0, sectionGap - Design.dz(6) * k);
      final infoActions = !spec.fullTransport && (canFavorite || canPlayMode);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _MediaCover(
              demo: demo,
              size: coverSide,
              media: media,
              radius: spec.radius(s.radius, size)),
          SizedBox(width: Design.dz(16) * k),
          Expanded(
              child: SizedBox(
                  height: coverSide,
                  child: Stack(children: [
                    Padding(
                        padding: EdgeInsets.only(top: Design.dz(8) * k),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                  key: const ValueKey('music-card-title-row'),
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                        child: MarqueeText(
                                            key: const ValueKey(
                                                'music-card-title'),
                                            data: _mediaValue(state, 'title',
                                                '午夜立交', '暂无播放'),
                                            style: TextStyle(
                                                fontSize: Design.dz(24) * k,
                                                height: 1.2,
                                                fontWeight: FontWeight.w500))),
                                  ]),
                              SizedBox(height: Design.dz(7) * k),
                              MarqueeText(
                                  key: const ValueKey('music-card-artist'),
                                  data: subtitle,
                                  style: TextStyle(
                                      fontSize: Design.dz(14.5) * k,
                                      color: s.muted)),
                              SizedBox(height: Design.dz(12) * k),
                              _MediaTags(scale: k),
                            ])),
                    if (infoActions)
                      Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Row(
                              key: const ValueKey('music-card-info-actions'),
                              children: [
                                if (canFavorite)
                                  MusicActionButtons(
                                      media: media,
                                      controller: controller,
                                      iconSize: 19,
                                      scale: k,
                                      favoriteOnly: true),
                                const Spacer(),
                                if (canPlayMode)
                                  MusicActionButtons(
                                      media: media,
                                      controller: controller,
                                      iconSize: 19,
                                      scale: k,
                                      playModeOnly: true),
                              ])),
                  ]))),
        ]),
        SizedBox(height: sectionGap),
        // 歌词窗撑满中间全部剩余高度，同时保持自然行距。
        Expanded(
            child: LayoutBuilder(
                builder: (context, inner) =>
                    miniLyrics(context, inner, k, size))),
        SizedBox(height: sectionGap),
        // 频谱下方先放进度条与时间，再放控制按钮（与 4×4 / 4×5 / 4×6 统一）。
        // AudioSpectrum 的 height 走 1920 稿面单位（内部再乘 1600/1920），
        // 这里要的是卡片按 k 缩放后的逻辑像素，所以再乘回去。
        AudioSpectrum(
            key: const ValueKey('music-card-spectrum'),
            playing: !demo && media['playing'] == true,
            autoBars: true,
            height: spec.spectrumHeight *
                (squeezedEdit ? math.min(k, 1.05) : k) *
                Design.artworkWidth /
                Design.canvasWidth),
        SizedBox(height: progressGap),
        RepaintBoundary(
            child: MediaProgress(
                dense: true,
                media: media,
                onSeek: (v) => controller.command('seek', value: '$v'))),
        if (spec.fullTransport) ...[
          SizedBox(
              height: Design.dz(compactH ? (squeezedEdit ? 6 : 10) : 14) * k),
          _DraftControls(
              media: media,
              controller: controller,
              demo: demo,
              cardScale: squeezedEdit ? math.min(k, .95) : k,
              withTransport: true,
              showPlayMode: spec.showPlayMode),
        ],
      ]);
    }

    Widget body(BoxConstraints box) {
      final avail = Size(box.maxWidth, box.maxHeight);
      // 大卡档：整块复用铺满播放页那套版式（左封面 + 频谱，右标题 / 标签 /
      // 歌词 / 进度 / 控制键）。舞台按 980×620 的设计尺寸排好，再等比缩进
      // 卡片并居中——两列档在 8×6 以上会把封面撑到 400、右侧信息挤成窄栏
      // （用户 2026-11-28 截图），铺满页这套收在中间一条反而更稳。
      // 980×620 是 1600 画布单位（= 稿面 1176×744）；内容实测约 572 高，
      // 留 48 的余量给字体 métrics 的浮动。
      if (spec.stage) {
        // 舞台在卡里**略偏上**（上留白略小于下留白）。纯 Center 是上下均分，
        // 大卡里右列控件压到底、左列封面顶在中间，整块看着有点沉（用户
        // 2026-11-28：「封面跟频谱同步往上挪一点，整体重心要合理」）。
        // y = -.25 相当于把剩余空白按 3:5 分给上下。
        return Align(
            alignment: const Alignment(0, -.25),
            child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                    width: Design.px(1176),
                    height: Design.px(720),
                    child: _MusicCardFull(
                        controller: controller, stageOnly: true))));
      }
      if (spec.bare) {
        // 一格档：所有尺寸按卡高反推，不写死。封面直接吃满可用高度（上下只留
        // 6 画布的内边距），否则 4 格宽的一行里封面会缩成一小块；播放键缩到
        // 封面七成，跟封面重新构成一条水平的东西，而不是一小一大两块。
        final s = SurfaceStyle.of(context);
        final side = spec.cover(avail);
        // 播放键对齐红绿灯那颗环的量级（环外径 60），一格档里两颗圆并排看着
        // 一样大；上限 62 而不是 px(56)=46.7——那个值实心圆只剩 36，比环小一圈。
        // 比例 .78 照旧管着编辑态被压矮时跟着缩，FittedBox 再兜一层。
        final play = math.min(side * .78, Design.dz(62));
        final artist = _mediaValue(state, 'artist', '昼夜电台', '等待媒体会话');
        final album = _mediaValue(state, 'collection', '环线', '');
        final subtitle =
            [artist, album].where((value) => value.isNotEmpty).join(' · ');
        // 标题只放两行：一行档的高度放三行会把字缩到看不清，专辑并进副标题。
        // 下限 20 画布是给编辑态留的——拖动条吃掉一截高度后，字号再往下掉就
        // 只剩一团糊字，FittedBox 会兜住那点溢出。
        final titleSize = (box.maxHeight * .26)
            .clamp(Design.px(20), Design.px(28))
            .toDouble();
        final canToggle = media['canToggle'] == true;
        // 一格档跟 4×2 用同一套「收藏 + 播放模式」，两档的区别只留有没有卡片头。
        // 2026-12-07 用户要求矮卡（4×1 / 4×2）只显示收藏、不显示播放模式：
        // 一行 / 两行高的卡纵向本来就紧，两颗图标并排后曲目列被吃掉一截。
        // 一格档全部只留收藏（3 格宽原本就是这样）。
        final onlyFavorite = canFavorite;
        final actions =
            (canFavorite ? 1 : 0) + (canPlayMode && !onlyFavorite ? 1 : 0);
        // 键的宽度（可点区 38 + 前留白 4，一起乘 sizeFactor 1.5）先从文字宽度里
        // 扣掉，否则 FittedBox 会拿「整卡宽 - 播放键」去排字，字被缩成一团。
        final actionWidth =
            actions > 0 ? Design.px(63) * actions + Design.px(14) : 0.0;
        final textWidth = math.max(
            Design.px(40),
            box.maxWidth -
                side -
                Design.px(16) -
                play -
                actionWidth -
                Design.px(12));
        return Row(children: [
          _MediaCover(demo: demo, size: side, media: media),
          SizedBox(width: Design.px(16)),
          // 文字块外包一层 FittedBox：编辑态卡顶要让出 64 画布给拖动条，
          // 内容区只剩 ~40 px，两行字按卡高算出来的字号仍会顶出 2.6 px。
          // 正常态不缩放（内容本来就比可用高度矮），压缩时才等比缩。
          Expanded(
              child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                      width: textWidth,
                      child: Column(
                          key: const ValueKey('music-card-metadata'),
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            MarqueeText(
                                key: const ValueKey('music-card-title'),
                                data:
                                    _mediaValue(state, 'title', '午夜立交', '暂无播放'),
                                style: TextStyle(
                                    fontSize: titleSize,
                                    height: 1.2,
                                    fontWeight: FontWeight.w500)),
                            SizedBox(height: Design.px(6)),
                            MarqueeText(
                                key: const ValueKey('music-card-artist'),
                                data: subtitle,
                                style: TextStyle(
                                    fontSize: titleSize * .68, color: s.muted)),
                          ])))),
          SizedBox(width: Design.px(12)),
          // 「收藏 / 播放模式」填进播放键左侧那块留白，和 4×2 用同一套键：
          // 这两档的区别只留「有没有卡片头」。3 格宽只画收藏（见 onlyFavorite）。
          if (actions > 0) ...[
            FittedBox(
                fit: BoxFit.scaleDown,
                child: MusicActionButtons(
                    media: media,
                    controller: controller,
                    iconSize: 19,
                    favoriteOnly: onlyFavorite)),
            SizedBox(width: Design.px(14)),
          ],
          // 播放键用 FittedBox 兜一层：卡再被压矮时跟着缩，不会顶出边界。
          FittedBox(
              fit: BoxFit.scaleDown,
              child: _CompactPlayButton(
                  key: const ValueKey('music-card-compact-play'),
                  size: play,
                  playing: !demo && media['playing'] == true,
                  enabled: demo || (media['available'] == true && canToggle),
                  onTap: () => controller.command('toggle-play'))),
        ]);
      }
      Widget coverRightRow(Size rowAvail) {
        final coverSide = spec.cover(rowAvail);
        final minColHeight = Design.px(81) +
            Design.px(8) +
            Design.dz(18) +
            Design.px(8) +
            Design.dz(52);
        final colHeight = math.max(coverSide, minColHeight);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _MediaCover(demo: demo, size: coverSide, media: media),
          SizedBox(width: Design.px(20)),
          Expanded(
              child: LayoutBuilder(
                  builder: (context, colBox) => SizedBox(
                      height: coverSide,
                      child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: SizedBox(
                              width: colBox.maxWidth,
                              height: colHeight,
                              child: Column(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Padding(
                                        padding: EdgeInsets.only(
                                            top: Design.px(4)),
                                        child: metadata),
                                    RepaintBoundary(
                                        child: MediaProgress(
                                            dense: true,
                                            showLabels: false,
                                            media: media,
                                            onSeek: (v) => controller.command(
                                                'seek',
                                                value: '$v'))),
                                    _CompactControlsRow(
                                        media: media,
                                        controller: controller,
                                        demo: demo,
                                        canFavorite: canFavorite),
                                  ])))))),
        ]);
      }

      if (spec.compact) {
        // 取消卡片头后，两行档（4×2）封面撑满垂直可用区，顶部边距与 4×5/4×6 对齐。
        return Align(
            alignment: Alignment.topCenter, child: coverRightRow(avail));
      }
      if (spec.draft) return draftBody(context, box, media, demo);
      if (spec.layout == MusicCardLayout.standard) {
        // 4×3 等标准档与 4×2 一致：封面顶对齐保证垂直边距统一，封面右侧放曲目与操作按钮，
        // 底部留出统一间距接全宽频谱和外层进度条。
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                  child: LayoutBuilder(
                      builder: (context, rowBox) => coverRightRow(
                          Size(rowBox.maxWidth, rowBox.maxHeight)))),
              if (spec.spectrumHeight > 0) ...[
                SizedBox(height: Design.px(18)),
                spectrum,
              ],
            ]);
      }
      return Row(children: [
        Expanded(
            flex: 4,
            child: Center(
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                        width: box.maxWidth * 4 / 9,
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _MediaCover(
                                  demo: demo, size: spec.cover(avail), media: media),
                              SizedBox(height: Design.px(18)),
                              metadata,
                              SizedBox(height: Design.px(12)),
                              // 左列原来到歌手名就结束，封面一放大下半截就空；
                              // 补上稿子那三颗音质标签，两栏的份量才齐。
                              const _MediaTags(),
                            ]))))),
        SizedBox(width: Design.px(26)),
        Expanded(
            flex: 5,
            child: LayoutBuilder(
                builder: (context, inner) => Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 行数按右列实际高度算，夹 1~5；底部那块（18 间隔 +
                      // 频谱 + 18 间隔 + 一排键）先扣掉，否则会算多一行、
                      // 最后一行被 Expansion 之外的空间裁掉。
                      Expanded(
                          child: lyricsView(
                              spec.fullLyricLinesFor(inner.maxHeight -
                                  Design.px(18) -
                                  Design.px(spec.spectrumHeight) -
                                  Design.px(18) -
                                  _TwoColumnControls.rowHeight),
                              spec.lyricFontSize)),
                      SizedBox(height: Design.px(18)),
                      spectrum,
                      // 底部一排：收藏 / 播放模式 + 上一首 / 播放 / 下一首，
                      // 两组键在右列宽度内均分（见 _TwoColumnControls）。
                      // 原来三颗键靠左竖排、动作键挂在歌名旁边，右列右半边整片空。
                      SizedBox(height: Design.px(18)),
                      _TwoColumnControls(
                          media: media,
                          controller: controller,
                          demo: demo,
                          playOnly: !spec.fullTransport),
                    ]))),
      ]);
    }

    return _CardCanvas(
        // 一格档按真实尺寸排版：minHeight 190 是「卡头 + 一行内容」的基准，
        // 卡高只有 ~100 px 时走 FittedBox 会被整体缩到一半，封面和字反而更小。
        // minWidth 同理——这个尺寸的卡不需要等比兜底。
        minWidth: spec.minWidth,
        minHeight: spec.minHeight,
        padded: !spec.bare,
        // 编辑态外层 EditableCard 已经在卡顶让出了 64px 拖动条，内容区不再重复加 28px 顶边距。
        topPadding: controller.editing ? 0.0 : null,
        child: GestureDetector(
            key: const ValueKey('music-card-open-panel'),
            behavior: HitTestBehavior.opaque,
            onTap: controller.editing
                ? null
                : () {
                    // 整卡进铺满页不播音（用户 2026-12-07）：这是页面跳转，
                    // 不是按键，响了反而像误触。
                    showMusicPlayer(context, controller, cardId: card.id);
                  },
            child: spec.bare
                ? Padding(
                    // 一格高的卡只有 ~100 px：28 的上下留白会吃掉一半，
                    // 水平也收到 14，让封面和标题占满整行。
                    padding: EdgeInsets.symmetric(
                        horizontal: Design.px(14), vertical: Design.px(6)),
                    child: LayoutBuilder(builder: (context, box) => body(box)))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                        Expanded(
                            child: LayoutBuilder(
                                builder: (context, box) => body(box))),
                        if (spec.outerProgress) ...[
                          SizedBox(height: Design.px(6)),
                          RepaintBoundary(
                              child: MediaProgress(
                                  media: media,
                                  onSeek: (v) =>
                                      controller.command('seek', value: '$v'))),
                        ],
                      ])));
  }
}

class MediaPanel extends StatelessWidget {
  final LauncherController controller;
  const MediaPanel({super.key, required this.controller});
  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
      valueListenable: controller.native,
      select: (state) => [
            state['demo'],
            state['mediaDemo'],
            state['media'],
            state['apps'],
            state['appNames'],
          ],
      builder: (context, state) {
        final s = SurfaceStyle.of(context), m = mapOf(state['media']);
        final demo = mediaIsDemo(state),
            available = demo || m['available'] == true;
        final artist = _mediaValue(state, 'artist', '昼夜电台', '等待媒体会话');
        final collection = _mediaValue(state, 'collection', '环线', '');
        return SingleChildScrollView(
            key: const ValueKey('media-panel-content'),
            child: Padding(
                padding: EdgeInsets.symmetric(vertical: Design.px(25)),
                child: Column(children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _MediaCover(demo: demo, size: Design.px(260), media: m),
                    SizedBox(width: Design.px(44)),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(_mediaValue(state, 'title', '午夜立交', '暂无播放'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: Design.px(42), height: 1.2)),
                          SizedBox(height: Design.px(18)),
                          Text(
                              [artist, if (collection.isNotEmpty) collection]
                                  .join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: Design.px(22),
                                  height: 1.4,
                                  color: s.muted)),
                          SizedBox(height: Design.px(18)),
                          // 稿子 f5 `.tags` 与卡片同一套静态标签。
                          const _MediaTags(scale: 2),
                          SizedBox(height: Design.px(20)),
                          AudioSpectrum(
                              playing: !demo && m['playing'] == true,
                              height: 48),
                          SizedBox(height: Design.px(16)),
                          LyricsView(media: m),
                          SizedBox(height: Design.px(20)),
                          MediaProgress(
                              media: m,
                              onSeek: (v) =>
                                  controller.command('seek', value: '$v')),
                        ])),
                  ]),
                  SizedBox(height: Design.px(26)),
                  Row(
                      key: const ValueKey('media-transport-controls'),
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final action in [
                          'previous',
                          'toggle-play',
                          'next'
                        ]) ...[
                          if (action != 'previous')
                            SizedBox(width: Design.px(24)),
                          IconAction(
                              icon: action == 'previous'
                                  ? Icons.skip_previous_outlined
                                  : action == 'next'
                                      ? Icons.skip_next_outlined
                                      : m['playing'] == true
                                          ? Icons.pause
                                          : Icons.play_arrow,
                              label: action == 'previous'
                                  ? '上一首'
                                  : action == 'next'
                                      ? '下一首'
                                      : m['playing'] == true
                                          ? '暂停'
                                          : '播放',
                              solid: action == 'toggle-play',
                              size: Design.px(58),
                              iconSize: Design.px(28),
                              onTap: (action == 'toggle-play' && !available)
                                  ? () => controller.command(action)
                                  : available &&
                                          (demo ||
                                              m[action == 'next'
                                                      ? 'canNext'
                                                      : action == 'previous'
                                                          ? 'canPrevious'
                                                          : 'canToggle'] ==
                                                  true)
                                      ? () => controller.command(action)
                                      : null),
                        ],
                      ]),
                ])));
      });
}
