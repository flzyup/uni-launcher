part of 'card_content.dart';

class _BodyCard extends StatelessWidget {
  final LauncherCard card;
  final Map<String, dynamic> native;
  const _BodyCard({required this.card, required this.native});
  @override
  Widget build(BuildContext context) {
    final doors = VehicleDoorSnapshot.fromNative(native);
    final open = [
      doors.frontLeft,
      doors.frontRight,
      doors.rearLeft,
      doors.rearRight,
      doors.tailgate,
      doors.hood
    ].where((value) => value == true).length;
    return _CardCanvas(
        minHeight: 260,
        padded: false,
        child: Stack(children: [
          Positioned.fill(
              child: Padding(
                  padding: EdgeInsets.symmetric(
                      horizontal: Design.px(18), vertical: Design.px(14)),
                  child: VehicleStatusDiagram(native: native))),
          if (open > 0)
            Positioned(
                top: Design.px(14),
                right: Design.px(16),
                child: Container(
                    padding: EdgeInsets.symmetric(
                        horizontal: Design.px(11), vertical: Design.px(4)),
                    decoration: BoxDecoration(
                        color: const Color(0xFFF5A623).withValues(alpha: .16),
                        borderRadius: BorderRadius.circular(Design.px(999)),
                        border: Border.all(
                            color: const Color(0xFFF5A623)
                                .withValues(alpha: .42))),
                    child: Text(l10n('车门未关 · $open 处'),
                        style: TextStyle(
                            fontSize: Design.px(13),
                            fontWeight: FontWeight.w500,
                            color: const Color(0xFFF5A623))))),
        ]));
  }
}

String _gib(num bytes) => (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);

/// 清理卡的大数字：已用运行内存。原生没给读数时保持「—」，不编数字。
String _memoryUsed(Map<String, dynamic> memory) {
  final used = memory['usedBytes'] as num?;
  return used == null ? '—' : _gib(used);
}

/// 大数字下面那行：有总容量就写「已用 / 共 N GB」，否则退回原来的文案。
String _memoryDetail(Map<String, dynamic> memory) {
  final total = memory['totalBytes'] as num?;
  if (memory['usedBytes'] == null || total == null) return l10n('释放运行内存');
  return l10n('已用 / 共 ${_gib(total)} GB');
}

String _calendarDetail(Map<String, dynamic> calendar) {
  if (calendar['authorized'] != true) return l10n('轻触授权读取系统日历');
  if (calendar['eventAvailable'] != true) return l10n('系统日历');
  final location = '${calendar['location'] ?? ''}'.trim();
  final begin = (calendar['beginMs'] as num?)?.toInt();
  if (begin == null) return location.isEmpty ? l10n('系统日历') : location;
  final time = DateTime.fromMillisecondsSinceEpoch(begin);
  final clock = calendar['allDay'] == true
      ? l10n('全天')
      : '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  return location.isEmpty ? clock : '$clock · $location';
}

class _OemCard extends StatelessWidget {
  final LauncherCard card;
  final LauncherController controller;
  final bool demo;
  const _OemCard(
      {required this.card, required this.controller, required this.demo});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context), editing = controller.editing;
    final account =
        mapOf(mapOf(controller.native.value['systemStatus'])['account']);
    final calendar = mapOf(controller.native.value['calendar']);
    // 内存读数：原生 `SystemStatusAdapter` 每 2 秒采一次（桌面切后台降到 30 秒），
    // 最近任务面板底部用的是同一份数据。清理卡以前把大数字写死成「—」，占一整
    // 格却什么都不说（用户 2026-12-05）。
    final memory =
        mapOf(mapOf(controller.native.value['systemStatus'])['memory']);
    return LayoutBuilder(builder: (context, box) {
      // 账号卡按 4×6 排（头像 + 4 行键值 + 主按钮），压到 4×3 时整块等比缩小
      // 会糊成一团，所以它的紧凑档门槛按 4×6 的高度来定：4×3 直接走紧凑版式
      // （头像 + 姓名 + 状态徽章），其余卡片维持原来的 380。
      final compact =
          box.maxHeight < Design.px(card.type == 'member' ? 700 : 380);
      final title =
          card.type == 'member' && card.title == '领克账号' ? l10n('账号') : card.title;
      final content = _CardCanvas(
          // 账号卡是 4×6（502×733 画布单位 = 602×880 源码 px）：版式里有头像、
          // 4 行键值和一个主按钮，按 340 的下限排会被压到溢出。给足设计尺寸，
          // 卡片真被压小的时候由 _CardCanvas 的 FittedBox 等比缩。
          minWidth: card.type == 'member' && !compact ? 602 : 340,
          minHeight: card.type == 'member'
              ? (compact ? 260 : 820)
              : card.type == 'tpms'
                  ? 260
                  : 260,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (card.type == 'cleanup' || card.type == 'ride') ...[
              _Heading(title),
              SizedBox(height: Design.px(10)),
            ],
            if (card.type == 'member') ...[
              Expanded(
                  child: _AccountCardBody(
                      account: account,
                      demo: demo,
                      compact: compact,
                      onOpen: editing
                          ? null
                          : () => showAccountDetails(context, controller))),
            ] else if (card.type == 'cleanup') ...[
              Expanded(
                  child: Row(children: [
                Container(
                    width: Design.px(88),
                    height: Design.px(88),
                    decoration: BoxDecoration(
                        color: s.soft,
                        borderRadius: BorderRadius.circular(s.radius * .8)),
                    child: Center(
                        child: UniIcon('broom',
                            size: Design.px(46),
                            color: s.accent))),
                SizedBox(width: Design.px(24)),
                Expanded(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(l10n(_memoryUsed(memory)),
                                    key: const ValueKey('cleanup-memory-used'),
                                    style: TextStyle(
                                        fontSize: Design.px(66),
                                        height: 1,
                                        fontWeight: FontWeight.w300)),
                                if (memory['usedBytes'] != null) ...[
                                  SizedBox(width: Design.px(8)),
                                  Text('GB',
                                      style: TextStyle(
                                          fontSize: Design.px(20),
                                          color: s.muted)),
                                ],
                              ])),
                      SizedBox(height: Design.px(12)),
                      Text(l10n(_memoryDetail(memory)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: Design.px(19),
                              color: s.muted)),
                    ])),
              ])),
              _OpenCardButton(l10n('打开清理'),
                  compact: false,
                  onTap: () =>
                      controller.command('official-widget', value: 'cleanup')),
            ] else if (card.type == 'calendar') ...[
              Row(children: [
                Text('${demo ? 24 : calendar['day'] ?? '—'}',
                    style: TextStyle(
                        fontSize: Design.px(92),
                        height: 1,
                        fontWeight: FontWeight.w200,
                        color: s.accent)),
                SizedBox(width: Design.px(26)),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(demo ? l10n('星期六') : l10n('${calendar['weekday'] ?? '—'}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              TextStyle(fontSize: Design.px(26), height: 1.2)),
                      SizedBox(height: Design.px(10)),
                      Text(l10n(demo
                              ? l10n('2026 年 10 月')
                              : l10n('${calendar['monthLabel'] ?? l10n('等待日期')}')),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: Design.px(19),
                              height: 1.2,
                              color: s.muted)),
                    ])),
              ]),
              const Spacer(),
              LiquidPress(
                  enabled: !demo && calendar['authorized'] != true,
                  child: Material(
                      type: MaterialType.transparency,
                      borderRadius: BorderRadius.circular(Design.px(12)),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                          key: const ValueKey('calendar-agenda'),
                          borderRadius: BorderRadius.circular(Design.px(12)),
                          highlightColor: s.accent.withValues(alpha: .16),
                          hoverColor: s.accent.withValues(alpha: .06),
                          focusColor: s.accent.withValues(alpha: .10),
                          splashColor: s.accent.withValues(alpha: .12),
                          onTap: !demo && calendar['authorized'] != true
                              ? () => controller.command('calendar-access')
                              : null,
                          child: Container(
                              padding: EdgeInsets.only(top: Design.px(18)),
                              decoration: BoxDecoration(
                                  border:
                                      Border(top: BorderSide(color: s.edge))),
                              child: Row(children: [
                                Container(
                                    width: Design.px(4),
                                    height: Design.px(40),
                                    decoration: BoxDecoration(
                                        color: s.accent,
                                        borderRadius: BorderRadius.circular(
                                            Design.px(3)))),
                                SizedBox(width: Design.px(16)),
                                Expanded(
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                      Text(l10n(demo
                                              ? l10n('10:30  车辆保养预约')
                                              : calendar['eventAvailable'] ==
                                                      true
                                                  ? l10n('${calendar['title'] ?? l10n('未命名日程')}')
                                                  : calendar['authorized'] ==
                                                          true
                                                      ? l10n('暂无日程')
                                                      : l10n('点击授权日历')),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              fontSize: Design.px(22),
                                              height: 1.2)),
                                      SizedBox(height: Design.px(8)),
                                      Text(l10n(demo
                                              ? l10n('领克中心')
                                              : _calendarDetail(calendar)),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              fontSize:
                                                  Design.px(editing ? 16 : 18),
                                              height: 1.2,
                                              color: s.muted)),
                                    ])),
                              ]))))),
            ] else if (card.type == 'tpms') ...[
              Expanded(child: TireDiagram(native: controller.native.value)),
              _StateLine(
                  VehicleField.fromNative(
                              controller.native.value, 'pressureFrontLeft')
                          .valid
                      ? l10n('实时胎压 · bar')
                      : l10n('等待车辆数据'),
                  dot: true),
            ] else ...[
              Expanded(
                  child: Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  UniIcon('ride', size: Design.px(60), color: s.accent),
                  SizedBox(width: Design.px(18)),
                  Text(l10n('出行服务'), style: TextStyle(fontSize: Design.px(30))),
                ]),
              ]))),
              _StateLine(l10n('其他车型配置 · 本车未确认')),
            ],
          ]));
      if (card.type != 'member') return content;
      return Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(s.radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
              key: const ValueKey('member-card-open'),
              borderRadius: BorderRadius.circular(s.radius),
              highlightColor: s.accent.withValues(alpha: .12),
              hoverColor: s.accent.withValues(alpha: .05),
              focusColor: s.accent.withValues(alpha: .08),
              splashColor: s.accent.withValues(alpha: .10),
              onTap: editing
                  ? null
                  : () => showAccountDetails(context, controller),
              child: content));
    });
  }
}

/// 账号卡（稿子 `#f24`，4×6）的正文：头像行 → 渐隐分隔线 → 键值行 → 底部
/// 「进入账号中心」。
///
/// 稿子里那张 4×6 是：120 头像 + 27 号姓名 + 两枚徽章（已登录 / 车主认证）、
/// 一条紫色渐隐线、4 行 72 高键值（账号类型 / 会员等级 / 登录状态 / 信息来源）、
/// 底部描边主按钮。**账号类型与车主认证在原生账号快照里没有字段**，按
/// 2026-11-14 的口径不画；分隔线用主题强调色，换配色时跟整套同步。
class _AccountCardBody extends StatelessWidget {
  final Map<String, dynamic> account;
  final bool demo;
  final bool compact;
  final VoidCallback? onOpen;
  const _AccountCardBody(
      {required this.account,
      required this.demo,
      required this.compact,
      required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final a = AccountSummary(account, demo);
    // 稿子那张 4×6 的键值块是 4 行（账号类型 / 会员等级 / 登录状态 / 信息来源）。
    // 账号类型原生没有字段，改用同源真实数据「账号名称」顶上——不编字段，
    // 也让键值块的节奏跟稿子一致（否则 4×6 的卡下半截会空一大片）。
    final rows = <(String, String)>[
      (l10n('账号名称'), a.name),
      if (a.level.isNotEmpty) (l10n('会员等级'), a.level),
      (l10n('登录状态'), a.status),
      (l10n('信息来源'), a.source),
    ];
    final avatarRow = Row(children: [
      AccountAvatar(
          account: account, name: a.name, size: Design.px(compact ? 96 : 144)),
      SizedBox(width: Design.px(compact ? 20 : 26)),
      Expanded(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(l10n(a.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: Design.px(compact ? 24 : 32),
                    height: 1.2,
                    fontWeight: FontWeight.w500)),
            SizedBox(height: Design.px(compact ? 10 : 16)),
            if (a.known)
              Wrap(spacing: Design.px(9), runSpacing: Design.px(9), children: [
                AccountStatusChip(label: l10n(a.status), active: a.loggedIn)
              ]),
          ])),
    ]);
    if (compact) return Center(child: avatarRow);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(height: Design.px(48)),
      avatarRow,
      SizedBox(height: Design.px(34)),
      // 稿子那条紫色渐隐线；这里跟着强调色走，三套皮肤 / 各配色自动同步。
      Container(
          height: Design.px(1.4) * .7,
          decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
            s.accent.withValues(alpha: .5),
            s.accent.withValues(alpha: 0)
          ]))),
      SizedBox(height: Design.px(24)),
      for (final row in rows)
        AccountInfoRow(
            label: l10n(row.$1),
            value: row.$2,
            height: Design.px(86),
            divider: row != rows.last),
      const Spacer(),
      if (onOpen != null) _OpenCardButton(l10n('进入账号中心'), onTap: onOpen!),
    ]);
  }
}

class _StateLine extends StatelessWidget {
  final String text;
  final bool dot;
  const _StateLine(this.text, {this.dot = false});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return ConstrainedBox(
        constraints: BoxConstraints(minHeight: Design.px(26)),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (dot) ...[
            Container(
                width: Design.px(6),
                height: Design.px(6),
                decoration:
                    BoxDecoration(color: s.muted, shape: BoxShape.circle)),
            SizedBox(width: Design.px(10)),
          ],
          Flexible(
              child: Text(l10n(text),
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: Design.px(18), height: 1.2, color: s.muted))),
        ]));
  }
}

class _WeatherCard extends StatelessWidget {
  final LauncherCard card;
  final LauncherController controller;
  final bool demo, editing;
  final Map<String, dynamic> native;
  const _WeatherCard(
      {required this.card,
      required this.controller,
      required this.demo,
      required this.editing,
      required this.native});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    // The title can also be used as a demo preview city; live weather stays unknown.
    final weather = WeatherSnapshot.fromNative(native);
    final city =
        demo ? (card.title == '天气' ? weather.city : card.title) : weather.city;
    final today = weather.forecasts.isNotEmpty ? weather.forecasts.first : null;
    final rangeText = today != null &&
            today.minimum != null &&
            today.maximum != null
        ? '${today.minimum!.round()}° / ${today.maximum!.round()}°'
        : null;
    final detailBits = <String>[
      if (weather.apparentTemperature != null)
        l10n('体感 ${weather.apparentTemperature!.round()}°'),
      if (weather.humidity != null) l10n('湿度 ${weather.humidity!.round()}%'),
      if (weather.windSpeed != null) l10n('风速 ${weather.windSpeed!.round()} km/h'),
    ];
    final showForecast = card.h >= 3 && weather.forecasts.length >= 2;
    final weekdays = [l10n('周一'), l10n('周二'), l10n('周三'), l10n('周四'), l10n('周五'), l10n('周六'), l10n('周日')];
    String dayLabel(WeatherForecast f, int idx) {
      if (idx == 0) return l10n('今天');
      if (idx == 1) return l10n('明天');
      final dt = f.date;
      return dt == null ? l10n('第${idx + 1}天') : weekdays[dt.weekday - 1];
    }

    return Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(s.radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            key: const ValueKey('weather-card-open'),
            borderRadius: BorderRadius.circular(s.radius),
            highlightColor: s.accent.withValues(alpha: .12),
            hoverColor: s.accent.withValues(alpha: .05),
            focusColor: s.accent.withValues(alpha: .08),
            splashColor: s.accent.withValues(alpha: .10),
            onTap:
                editing ? null : () => showWeatherDetails(context, controller),
            child: _CardCanvas(
                minHeight: showForecast ? 280 : 190,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        UniIcon('pin', size: Design.px(18), color: s.muted),
                        SizedBox(width: Design.px(7)),
                        Expanded(
                            child: Text(l10n(city),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: Design.px(18),
                                    height: 1.2,
                                    color: s.muted))),
                        if (rangeText != null)
                          Text(l10n(rangeText),
                              style: TextStyle(
                                  fontSize: Design.px(17), color: s.muted)),
                      ]),
                      Expanded(
                          child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                            Expanded(
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                  Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Text(
                                            '${weather.temperature ?? '—'}°',
                                            style: TextStyle(
                                                fontSize: Design.px(74),
                                                height: 1,
                                                fontWeight: FontWeight.w200,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures()
                                                ],
                                                letterSpacing: Design.px(-2))),
                                        SizedBox(width: Design.px(14)),
                                        Flexible(
                                            child: Text(l10n(weather.description),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                    fontSize: Design.px(24),
                                                    color: s.text.withValues(
                                                        alpha: .88)))),
                                      ]),
                                  if (detailBits.isNotEmpty) ...[
                                    SizedBox(height: Design.px(8)),
                                    Text(l10n(detailBits.take(2).join(' · ')),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: Design.px(15.5),
                                            color: s.muted)),
                                  ],
                                ])),
                            SizedBox(width: Design.px(16)),
                            WeatherIcon(
                                condition: weather.condition,
                                night: weather.night,
                                size: Design.px(96),
                                color: s.accent),
                          ])),
                      if (showForecast) ...[
                        Container(
                            height: 1, color: s.edge.withValues(alpha: .65)),
                        SizedBox(height: Design.px(14)),
                        Row(children: [
                          for (var i = 0;
                              i < math.min(4, weather.forecasts.length);
                              i++)
                            Expanded(
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                  Text(l10n(dayLabel(weather.forecasts[i], i)),
                                      style: TextStyle(
                                          fontSize: Design.px(13.5),
                                          color: s.muted)),
                                  SizedBox(height: Design.px(6)),
                                  WeatherIcon(
                                      condition: weather.forecasts[i].condition,
                                      size: Design.px(28),
                                      color: s.accent),
                                  SizedBox(height: Design.px(6)),
                                  Text(
                                      '${weather.forecasts[i].minimum?.round() ?? '—'}°/${weather.forecasts[i].maximum?.round() ?? '—'}°',
                                      maxLines: 1,
                                      style: TextStyle(
                                          fontSize: Design.px(13.5),
                                          fontFeatures: const [
                                            FontFeature.tabularFigures()
                                          ],
                                          color:
                                              s.text.withValues(alpha: .82))),
                                ])),
                        ]),
                      ],
                    ]))));
  }
}

class _ShortcutCard extends StatelessWidget {
  final LauncherCard card;
  final LauncherController controller;
  const _ShortcutCard({required this.card, required this.controller});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final available = (controller.native.value['apps'] is List
            ? controller.native.value['apps'] as List
            : const [])
        .whereType<Map>()
        .where((a) => a['enabled'] != false && a['launchable'] != false)
        .map((a) => Map<String, dynamic>.from(a))
        .toList();
    final byId = {
      for (final app in available)
        if (app['id'] is String) app['id'] as String: app
    };
    // 列数跟着卡宽走。4 列是稿子的排法，但快捷应用卡的 minW 是 3
    // （`CardSpec('shortcuts', …, 3, 2)`）——卡片缩到 3 格宽还排 4 列，
    // 每格只剩 ~50 画布宽，图标缩成小色块。容量跟着列数走，否则多出来的
    // 应用在网格里没有位置（取前 capacity 个，剩下的仍然存在，放大卡片会回来）。
    final cols = card.w >= 4 ? 4 : math.max(1, card.w);
    final rows = card.h <= 2
        ? 1
        : card.h == 3
            ? 2
            : 3;
    final capacity = cols * rows;
    final sourceApps = card.shortcutApps.isNotEmpty
        ? card.shortcutApps
        : controller.sharedShortcutApps;
    final selected = sourceApps.take(capacity).toList();
    Future<void> edit() async {
      if (controller.editing) return;
      final result = await showSharedShortcutPicker(
        context,
        controller,
        initial: sourceApps,
      );
      if (result != null) await controller.setShortcutApps(card.id, result);
    }

    /// 一格应用：图标（行数够时带名字），点开启动（编辑态与已卸载应用不可点）。
    ///
    /// 图标尺寸由调用方按格子算出来。原来是写死的 Design.px(36)（=30 画布），
    /// 只占格宽四成，卡片越窄越认不出图标。
    Widget tile(String id, double side, bool showLabel) {
      final app = byId[id];
      final bytes = app?['iconBytes'];
      final name = app == null ? l10n('应用不可用') : controller.appName(app);
      return _MiniAppTile(
          key: ValueKey('shortcut-$id'),
          side: side,
          showLabel: showLabel,
          label: l10n(name),
          icon: bytes is Uint8List
              ? Image.memory(bytes,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, __, ___) =>
                      Icon(Icons.apps, size: side, color: s.muted))
              : Icon(Icons.apps, size: side, color: s.muted),
          onTap: controller.editing || app == null
              ? null
              : () => controller.command('launch-app', value: id));
    }

    // All sizes of shortcuts are headerless: the app icon grid and dashed '+'
    // slot are 100% self-explanatory without a bulky icon/title/hint header.
    const bare = true;

    Widget grid(BoxConstraints box) {
      final hGap = Design.px(cols <= 3 ? 16 : 20);
      final vGap = Design.px(rows >= 3 ? 16 : 18);
      final cellW = (box.maxWidth - hGap * (cols - 1)) / cols;
      final cellH = (box.maxHeight - vGap * (rows - 1)) / rows;
      // 标签块 = 一行字（13.2 × 1.2）+ 与图标的间距。
      final labelBlock = Design.px(13.2) * 1.2 + Design.px(7.5);
      // 只有一行（最小档 3×2 / 4×2 / 4×1）就只显示图标：一行的高度全给图标
      // 更清楚，名字在编辑弹层里能看到。两行以上、且行高放得下
      // 「图标 44 + 标签」时才带名字——4×3 / 4×4 卡被压扁时同样退回图标。
      final showLabel = rows > 1 && cellH >= Design.px(44) + labelBlock;
      final hugHeight = cellH <= cellW;
      // 快捷应用图标尺寸需明显克制于全屏应用抽屉（96 画布），避免图标过大、间距拥挤。
      final maxSide = Design.px(showLabel ? 72 : (bare && hugHeight ? 84 : 78));
      final computedSide = showLabel
          ? math.min(cellW * .62, (cellH - labelBlock) * .78)
          : (bare && hugHeight
              ? math.min(cellW * .66, cellH * .72)
              : math.min(cellW, cellH) * .66);
      final side = math.max(Design.px(20), math.min(maxSide, computedSide));
      // 应用数不足列数时补一颗加号，刚好填满就收掉：4×1 选 3 个 → 3 图标 +
      // 1 加号；选 4 个 → 一行正好，不再补。只补一颗，不把整行摊满——
      // 空位本身也是「还能放」的提示，全塞成加号只是噪点。
      final addCount = selected.length < capacity ? 1 : 0;
      final tiles = <Widget>[
        for (final id in selected) tile(id, side, showLabel),
        for (var i = 0; i < addCount; i++)
          _MiniAppTile(
              key: ValueKey('shortcuts-add-${card.id}'),
              dashed: true,
              side: side,
              showLabel: showLabel,
              label: l10n('添加'),
              icon: Icon(Icons.add,
                  // Material 的 + 字形在 em 框里只占六成，.58 会显得比
                  // 旁边的图标小一圈，这里补到 .8。
                  size: side * .8,
                  color: s.text.withValues(alpha: .5)),
              onTap: controller.editing ? null : edit),
      ];
      // cols 列等分网格，行数按容量算而不是按已有卡片算——只放了三格时，
      // 第四格之后是空行。格子不再撑满行高（原来 stretch 会把图标格
      // 拉成竖长条，圆角框跟着变形），改成整格热区 + 内容居中：
      // 行高富余只是上下留白，图标永远是正方形。
      return Column(children: [
        for (var row = 0; row * cols < capacity; row++) ...[
          if (row > 0) SizedBox(height: vGap),
          Expanded(
              child: Row(children: [
            for (var col = 0; col < cols; col++) ...[
              if (col > 0) SizedBox(width: hGap),
              Expanded(
                  child: row * cols + col < tiles.length
                      ? tiles[row * cols + col]
                      : const SizedBox.shrink()),
            ],
          ])),
        ],
      ]);
    }

    // 入口只有两个，都不在右上角：长按整卡，或点虚线加号格。
    // 这里原来还有一颗铅笔按钮，2026-11-15 按设计意见去掉——稿子里卡头
    // 只写「长按编辑」，多一颗铅笔是第三种入口，视觉上还挤掉了标题宽度。
    // 代价：选满 capacity 个应用后虚线格消失，此时只剩长按一条路。
    final body = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: controller.editing ? null : edit,
        child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: Design.px(card.h <= 1 ? 18 : 24),
                vertical: Design.px(card.h <= 1 ? 6 : 20)),
            child: LayoutBuilder(builder: (_, box) => grid(box))));

    return _CardCanvas(
        minWidth: 0,
        minHeight: 0,
        padded: false,
        child: body);
  }
}

/// 一格应用：正方形图标（放得下时带一行名字），整格都是点击热区。
///
/// 2026-11-15 去掉了原来那层圆角墨底 + 描边：格宽只有 ~74 画布单位，框把
/// 图标压到 30，而卡片一高，被 stretch 撑满的框就拉成竖长条（截图里
/// 四根变形长框）。现在只画图标本身，尺寸按格子算，行高富余只留白。
///
/// [dashed] 是「添加」格：保留虚线框，否则空位看不出可点；它同样按
/// [side] 画成正方形，不跟格子高度走。
class _MiniAppTile extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback? onTap;
  final bool dashed;

  /// 图标边长（正方形，画布单位）。
  final double side;

  /// 是否显示名字。最小档（只有一行）传 false，只留图标。
  final bool showLabel;
  const _MiniAppTile(
      {super.key,
      required this.icon,
      required this.label,
      required this.side,
      required this.showLabel,
      this.onTap,
      this.dashed = false});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final radius = side * .22;
    final mark = SizedBox.square(
        dimension: side,
        child: dashed
            ? CustomPaint(
                painter: DashedBorderPainter(
                    color: s.text.withValues(alpha: .16), radius: radius),
                child: Center(child: icon))
            // contain 而不是 scaleDown：系统图标常常只有 48~96px，
            // 不放大就补不满格子，看起来还是「小图标」。
            : FittedBox(fit: BoxFit.contain, child: icon));
    final tileRadius = BorderRadius.circular(Design.px(16));
    return LiquidPress(
        enabled: onTap != null,
        child: Material(
            type: MaterialType.transparency,
            borderRadius: tileRadius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
                borderRadius: tileRadius,
                highlightColor: s.accent.withValues(alpha: .20),
                hoverColor: s.accent.withValues(alpha: .08),
                focusColor: s.accent.withValues(alpha: .14),
                splashColor: s.accent.withValues(alpha: .16),
                onTap: onTap,
                child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  mark,
                  if (showLabel) ...[
                    SizedBox(height: Design.px(7.5)),
                    Text(l10n(label),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: Design.px(13.2),
                            letterSpacing: Design.px(.53),
                            color: s.muted)),
                  ],
                ])))));
  }
}
