import 'dart:math' as math;
import 'dart:ui';

import '../theme/design_tokens.dart';

/// 音乐卡的版式档位。
///
/// 以前这几档是在 `_MusicCard.build` 里用一串 `card.w == 4 && card.h >= 4`
/// 这样的精确相等判断出来的，尺寸常数（86 / 132 / 260 / 150 / 34 / 40 / 58）
/// 又散在各分支里，于是每多一个可拖拽尺寸就得再补一个 `if`。现在集中到
/// [solveMusicCard] 一处决定，渲染层只照着结果摆。
enum MusicCardLayout {
  /// 一格外（h = 1）：不画卡头，封面吃满可用高度，只有「封面 + 曲目 + 播放键」。
  bare,

  /// 两行档（h = 2）：封面 + 曲目 + 收藏/播放模式 + 单播放键，不画频谱。
  compact,

  /// 标准档（h = 3）：封面 + 曲目 + 底部频谱。宽而矮，塞不进歌词窗。
  standard,

  /// 稿子 f1 档（w ≥ 3 且 h ≥ 4）：封面 + 信息 + 迷你歌词 + 细进度 + 频谱。
  draft,

  /// 两列档（w ≥ 5 且 h ≥ 5）：左封面 + 信息，右歌词 + 频谱。
  twoColumn,

  /// 大卡档（w ≥ 8 且 h ≥ 5）：整块复用铺满播放页那套版式
  /// （左封面 + 频谱，右标题 / 标签 / 歌词 / 进度 / 控制键），
  /// 由调用方套 `FittedBox` 等比缩放、在卡内居中。
  ///
  /// 两列档在这么大的卡上会显得松：左列封面能到 400，右边歌词和控件
  /// 却挤在一条窄栏里（用户 2026-11-28 截图）。铺满页的版式本来就是把
  /// 信息收在中间一条 1176 宽的舞台上，放大后反而更稳。
  stage,
}

/// 一张音乐卡在当前网格尺寸下该用的版式与全部尺寸参数。
///
/// **纯数据 + 纯函数**：不碰 context、不读主题，所以可以单测。想调某个尺寸的
/// 观感，改这里的常数，而不是去 `body()` 里改分支。
class MusicCardSpec {
  const MusicCardSpec({
    required this.layout,
    required this.minWidth,
    required this.minHeight,
    required this.heading,
    required this.outerProgress,
    required this.lyrics,
    required this.lyricLines,
    required this.lyricFontSize,
    required this.spectrumHeight,
    required this.transport,
    required this.gridHeight,
    required this.gridWidth,
  });

  final MusicCardLayout layout;

  /// `_CardCanvas` 的兜底尺寸：内容比这小才会整体等比缩。
  final double minWidth;
  final double minHeight;

  /// 是否画卡顶那行音源标识（编辑态、一格档与稿子档都不画）。
  final bool heading;

  /// 是否由外层画进度条（稿子档自己在封面下方画细条）。
  final bool outerProgress;

  /// 是否画歌词（标准档只有迷你歌词以外的信息，不画）。
  final bool lyrics;

  /// 歌词最多几行。稿子档实际行数按可用高度再算，这里只是上限。
  final int lyricLines;

  final double lyricFontSize;

  /// 频谱高度（0 表示这一档不画频谱）。
  final double spectrumHeight;

  /// 是否有资格画「上一首 / 播放 / 下一首」。
  ///
  /// 能不能真的画出来还要看高度有没有富余（见 [transportFits]）：这个位只管
  /// 宽度够不够，三颗键并排至少要 5 格宽，4 格宽放进去会把频谱挤没。
  final bool transport;

  /// 原网格行数：`_MusicCard` 里还有几处按 `h == 3` 走，收在这里免得再传。
  final int gridHeight;

  /// 原网格列数。迷你歌词的「4 格宽只放 3 行」按它判定，不靠 k 反推。
  final int gridWidth;

  /// 迷你歌词窗的行数上限（用户 2026-11-27 定：最多 5 行）。
  static const int maxLyricLines = 5;

  /// 矮卡保底行数：再小的窗也别只露半行。
  static const int minLyricLines = 3;

  bool get bare => layout == MusicCardLayout.bare;
  bool get compact => layout == MusicCardLayout.compact;
  bool get draft => layout == MusicCardLayout.draft;
  bool get twoColumn => layout == MusicCardLayout.twoColumn;

  /// 大卡档：渲染层整块交给 `_MusicCardFull(stageOnly: true)`。
  bool get stage => layout == MusicCardLayout.stage;

  /// 曲目字号是否按「矮卡」收一档（一格外与两行档）。
  bool get dense => gridHeight <= 2;

  /// 封面边长。
  ///
  /// 一格档吃满可用高度；稿子档按可用宽度等比缩；两列档按自身列宽算。
  double cover(Size box) => switch (layout) {
        MusicCardLayout.bare => math.min(box.height, Design.px(120)),
        MusicCardLayout.compact => Design.px(86),
        // 标准档（h = 3）的 body 只有两百来高：封面跟卡高走，别再写死
        // 110——那是 4×3 上下各留 50 的根源。宽度上限 .58 是为了留住右侧
        // 那列曲目信息（3 格宽时这一列本来就窄）。
        MusicCardLayout.standard => math.min(
            math.min(box.height * .82, box.width * .58), Design.px(230)),
        // 左列是 4/9 宽，封面吃满 .42；再按可用高度封顶 .62——下面还要放
        // 歌名 / 歌手 / 三颗标签。原来写死 px(300)=250，8×6 的左列有 437 宽、
        // 12×5 有 677 宽，封面都被卡在 250 上，左列下半截空一大块
        // （用户 2026-11-27 要求「8×6 以上一起调大」）。
        MusicCardLayout.twoColumn =>
          math.min(math.min(box.width * .42, box.height * .62), Design.px(480)),
        // 稿子 f1 的 150。别再乘 132：draft 的 k 在 3~5 格宽的卡上全被
        // clamp 到下限 .62~.7，132 × .62 = 82，比原来的 105 小一圈，
        // 卡一高就显得空（实测 2026-11-27）。
        // 稿子 150 乘缩放，再按可用高度封顶 .45：编辑态内容区被拖动条压掉
        // 五十多画布后，封面还按宽度算就会把歌词窗挤到三十来画布——
        // 卡越宽（k 越大）越严重，5×4 实测歌词直接压到进度条上。
        //
        // 不要改成按卡宽取比例（2026-11-28 试过 .5）：3 格宽的卡上封面能到
        // 156，右侧那列只剩 145，三颗音质标签直接顶出卡外。
        MusicCardLayout.draft =>
          math.min(Design.dz(150) * scale(box), box.height * .45),
        // 大卡档不复用这些常数：整块由铺满页版式按 `FittedBox` 缩放。
        MusicCardLayout.stage => box.height,
      };

  /// 稿子档的整体缩放。稿面按 442 宽排，窄卡最低 .62（再小字就糊），
  /// 宽卡最高 1.25（封面再大就压掉歌词区）。
  double scale(Size box) => layout == MusicCardLayout.draft
      ? (box.width / Design.dz(442)).clamp(.62, 1.25)
      : 1.0;

  /// 封面圆角。稿子档是 22 乘缩放，其余沿用卡片圆角的 .93 倍。
  double radius(double cardRadius, Size box) => layout == MusicCardLayout.draft
      ? Design.dz(22) * scale(box)
      : cardRadius * .93;

  /// 迷你歌词的普通行高（稿面单位乘缩放）。
  double lyricNormalRow(Size box) => Design.dz(29) * scale(box);

  /// 迷你歌词的当前行行高。
  double lyricActiveRow(Size box) => Design.dz(41) * scale(box);

  /// 底部那一排是「上一首 / 播放 / 下一首」三颗，还是只画播放键。
  ///
  /// 高度富余的卡（h ≥ 5）三颗都给；h = 3 / 4 时底部那行只有一条缝，
  /// 三颗键会把频谱挤成一小截，只留最常用的播放键。
  bool get fullTransport => transport && gridHeight >= 5;

  /// 这么高的歌词窗能放几行（含当前行），夹在 1 与 [maxLyricLines] 之间。
  ///
  /// 稿子窗口 154 = 29 + 29 + 41 + 29 再加一点余量，即「当前行 + 上下各一行」；
  /// 这里按同一套行高反推。
  ///
  /// **下限是 1 而不是 3**（2026-11-27）：编辑态要在卡顶压一条 64 画布的拖动条，
  /// 内容区比网格算出来的矮一截，4×4 / 5×4 只剩 74 画布的歌词窗，硬塞 3 行
  /// （约 90~123）就压出黄黑溢出条。窗口有多高就放几行，宁可只露当前句。
  int lyricLinesFor(double height, Size box) {
    if (height <= 0) return 1;
    final normal = lyricNormalRow(box), active = lyricActiveRow(box);
    if (normal <= 0 || active <= 0) return 1;
    if (height < active) return 1;
    final lines = ((height - active) / normal).floor() + 1;
    return lines.clamp(1, maxLyricLines);
  }

  /// 整行歌词（两列档的 `LyricsView`）能放几行，同样夹 1~5。
  ///
  /// 这一档的行高是渲染层写死的 44（`card_content_music` 的 `lyricRowHeight`），
  /// 不像迷你歌词窗那样跟着 k 缩，所以单独给一个入口。
  int fullLyricLinesFor(double height, {double rowHeight = 44}) {
    if (height <= 0 || rowHeight <= 0) return 1;
    return (height / rowHeight).floor().clamp(1, maxLyricLines);
  }
}

/// 按网格尺寸选版式。
///
/// 判定顺序：
/// 一格档 → 两行档 → 大卡档（w ≥ 6 且 h ≥ 5）→ 两列档（很宽的矮卡）
/// → 稿子档（w ≥ 3 且 h ≥ 4）→ 标准档。
///
/// 大卡档门槛是 **6 格宽**：5×5 / 5×6 用户要的是稿子档那套版式（跟 4×5 /
/// 4×6 一致），铺满页版式在 5 格宽上左右两列都挤（2026-11-28 反馈后回调）。
/// 6 格宽以上才换成铺满页那套；两列档只剩「很宽的矮卡」（9 格宽以上的
/// 4 行卡，如 12×4）——那类按舞台版式缩放会缩成中间一小条，两列反而填得满。
///
/// **h = 3 永远走标准档**：实测 4×3 塞歌词窗只剩 1.2 行、文字互相压（4×3 是
/// 「宽而矮」，横向有余、纵向不够，适合频谱而不是多行歌词）。
MusicCardSpec solveMusicCard({required int w, required int h}) {
  // 铺满档（w ≥ 12 且 h ≥ 6）走 `_MusicCardFull`，不进这里。
  assert(w < 12 || h < 6, '铺满档由 _MusicCardFull 处理');
  final layout = h <= 1
      ? MusicCardLayout.bare
      : h <= 2
          ? MusicCardLayout.compact
          : (w >= 6 && h >= 5)
              ? MusicCardLayout.stage
              : (w >= 9 && h >= 4)
                  ? MusicCardLayout.twoColumn
                  : (w >= 3 && h >= 4)
                      ? MusicCardLayout.draft
                      : MusicCardLayout.standard;

  final lyrics = layout == MusicCardLayout.draft ||
      layout == MusicCardLayout.twoColumn;
  final spectrumHeight = switch (layout) {
    MusicCardLayout.compact => 0.0,
    // 6 行档的卡高接近满屏，34 只占卡高 4%，底下那排音柱细得像刻度线
    // （用户 2026-12-07 截图反馈「占比太小」）。6 行档单独放大到 64（≈卡高
    // 8%）；5 行档纵向本来就紧（歌词窗 + 三颗键 + 进度条），维持 34 不动。
    MusicCardLayout.draft => h >= 6 ? 64.0 : 34.0,
    MusicCardLayout.standard => h == 3 ? 40.0 : 34.0,
    MusicCardLayout.twoColumn => 58.0,
    MusicCardLayout.stage => 0.0,
    MusicCardLayout.bare => 0.0,
  };

  return MusicCardSpec(
    layout: layout,
    // 一格档按真实尺寸排版：minHeight 190 是「卡头 + 一行内容」的基准，
    // 卡高只有 ~100 px 时走 FittedBox 会被整体缩到一半，封面和字反而更小。
    minWidth: layout == MusicCardLayout.bare ? 0 : 340,
    minHeight: switch (layout) {
      MusicCardLayout.bare => 0,
      MusicCardLayout.compact => 190,
      MusicCardLayout.standard => h == 3 ? 290.0 : 320.0,
      MusicCardLayout.draft ||
      MusicCardLayout.twoColumn ||
      MusicCardLayout.stage =>
        320,
    },
    // 稿子 f1 这张卡没有卡片头：来源应用在播放器弹层里看。
    heading: layout != MusicCardLayout.bare &&
        layout != MusicCardLayout.draft &&
        layout != MusicCardLayout.stage,
    // 稿子档自己画封面下方那条 3px 细进度，外层不要再画一条。
    outerProgress: layout != MusicCardLayout.bare &&
        layout != MusicCardLayout.compact &&
        layout != MusicCardLayout.draft &&
        layout != MusicCardLayout.stage,
    lyrics: lyrics,
    // 5 行是上限（原 7 行在实车上一屏信息过密，且 5 行排满才有余量给传输键）。
    lyricLines: MusicCardSpec.maxLyricLines,
    lyricFontSize: 26,
    spectrumHeight: spectrumHeight,
    // 标准档 / 两列档的键要和频谱并排，4 格宽塞三颗会把频谱挤成一条，门槛
    // 定 5 格；稿子档（h ≥ 5）的键独占歌词下方一行，3 格宽就够
    // （三颗键合计 136 画布，3 格卡内宽还有 400 出头）——用户 2026-11-28
    // 要求 3×5 / 3×6 / 4×6 也把传输键加上。
    transport: layout == MusicCardLayout.draft
        ? w >= 3 && h >= 5
        : w >= 5 && layout != MusicCardLayout.stage,
    gridHeight: h,
    gridWidth: w,
  );
}
