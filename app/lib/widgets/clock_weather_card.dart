import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../model/card_layout.dart';
import '../model/weather_condition.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'uni_icon.dart';
import 'weather_icon.dart';
import '../l10n/uni_l10n.dart';

class ClockWeatherLayoutOption {
  final String id, label;
  const ClockWeatherLayoutOption(this.id, this.label);
}

const clockWeatherLayouts = <ClockWeatherLayoutOption>[
  ClockWeatherLayoutOption('combined', '左右组合'),
  ClockWeatherLayoutOption('stacked', '上下组合'),
  ClockWeatherLayoutOption('clock', '纯时钟'),
  ClockWeatherLayoutOption('weather', '纯天气'),
];

String clockWeatherLayoutId(String value) =>
    clockWeatherLayouts.any((option) => option.id == value)
        ? value
        : 'combined';

class ClockWeatherCard extends StatefulWidget {
  final LauncherCard card;
  final Map<String, dynamic> native;
  final bool editing;
  const ClockWeatherCard(
      {super.key,
      required this.card,
      required this.native,
      required this.editing});

  @override
  State<ClockWeatherCard> createState() => _ClockWeatherCardState();
}

class _ClockWeatherCardState extends State<ClockWeatherCard>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _tickersEnabled = true;
  bool _foreground = true;
  int _lastMinuteKey = -1;

  bool get _needsClock => clockWeatherLayoutId(widget.card.layout) != 'weather';

  @override
  void initState() {
    super.initState();
    _foreground = isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (_tickersEnabled != enabled || (_needsClock && _timer == null)) {
      _tickersEnabled = enabled;
      _syncTimer();
    }
  }

  @override
  void didUpdateWidget(ClockWeatherCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (clockWeatherLayoutId(oldWidget.card.layout) !=
        clockWeatherLayoutId(widget.card.layout)) {
      _syncTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = isLifecycleVisible(state);
    if (_foreground == visible) return;
    _foreground = visible;
    _syncTimer();
    if (_foreground && _tickersEnabled && _needsClock && mounted) _checkMinute();
  }

  void _checkMinute() {
    final now = DateTime.now();
    final key = now.hour * 60 + now.minute;
    if (key != _lastMinuteKey) {
      setState(() => _lastMinuteKey = key);
    }
  }

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    if (!_tickersEnabled || !_foreground || !_needsClock) return;
    final now = DateTime.now();
    _lastMinuteKey = now.hour * 60 + now.minute;
    final msUntilNextMinute =
        (60 - now.second) * 1000 - now.millisecond + 50;
    _timer = Timer(Duration(milliseconds: msUntilNextMinute.clamp(50, 60100)),
        () {
      if (!mounted) return;
      _checkMinute();
      _syncTimer();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = clockWeatherLayoutId(widget.card.layout);
    return Semantics(
        label:
            l10n('时钟与天气·${clockWeatherLayouts.firstWhere((e) => e.id == id).label}'),
        child: LayoutBuilder(builder: (context, box) {
          final width = math.max(box.maxWidth, Design.px(320));
          final height = math.max(box.maxHeight, Design.px(180));
          final padX = Design.px(box.maxHeight < Design.px(230) ? 24 : 28);
          final padY = Design.px(box.maxHeight < Design.px(230) ? 18 : 24);
          final body = Padding(
              padding: EdgeInsets.symmetric(horizontal: padX, vertical: padY),
              child: switch (id) {
                'stacked' => _stacked(context),
                'clock' => _clockOnly(context),
                'weather' => _weatherOnly(context),
                _ => _combined(context),
              });
          if (width == box.maxWidth && height == box.maxHeight) return body;
          return FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(width: width, height: height, child: body));
        }));
  }

  /// Headerless dual-focus Clock + Weather card:
  /// - Removes redundant 52px clock glyph and "时间天气" title.
  /// - Elevates weather icon & temperature to a prominent co-primary focal point
  ///   beside the clock, with city/date & today's range/humidity cleanly anchored.
  Widget _combined(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final weather = WeatherSnapshot.fromNative(widget.native);
    final d = DateTime.now();
    final weekdays = [l10n('星期一'), l10n('星期二'), l10n('星期三'), l10n('星期四'), l10n('星期五'), l10n('星期六'), l10n('星期日')];
    final dateText = l10n('${d.month}月${d.day}日  ${weekdays[d.weekday - 1]}');
    final today = weather.forecasts.isNotEmpty ? weather.forecasts.first : null;
    final rangeText = today != null &&
            today.minimum != null &&
            today.maximum != null
        ? '${today.minimum!.round()}° / ${today.maximum!.round()}°'
        : null;
    final metrics = <String>[
      if (rangeText != null) rangeText,
      if (weather.apparentTemperature != null)
        l10n('体感 ${weather.apparentTemperature!.round()}°'),
      if (weather.humidity != null) l10n('湿度 ${weather.humidity!.round()}%'),
    ];

    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final h = box.maxHeight;
      final short = h < Design.px(220);
      final clockSize = short
          ? math.min(h * .48, w * .22)
          : math.min(h * .34, w * .23);
      final tempSize = short
          ? math.min(h * .34, w * .14)
          : math.min(h * .23, w * .15);
      final iconSize = short
          ? math.min(h * .36, w * .14)
          : math.min(h * .24, w * .16);

      final timeWidget = Text.rich(
          TextSpan(children: [
            TextSpan(text: d.hour.toString().padLeft(2, '0')),
            TextSpan(text: ':', style: TextStyle(color: s.accent)),
            TextSpan(text: d.minute.toString().padLeft(2, '0')),
          ]),
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
              fontSize: clockSize,
              height: .95,
              fontWeight: FontWeight.w200,
              letterSpacing: -clockSize * .02,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: s.text.withValues(alpha: .96)));

      final weatherBlock = Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            WeatherIcon(
                condition: weather.condition,
                night: weather.night,
                size: iconSize,
                color: s.accent),
            SizedBox(width: Design.px(short ? 12 : 16)),
            Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${weather.temperature ?? '—'}°',
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: tempSize,
                          height: .95,
                          fontWeight: FontWeight.w300,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: s.text.withValues(alpha: .95))),
                  SizedBox(height: Design.px(short ? 4 : 6)),
                  Text(l10n(weather.description),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: Design.px(short ? 15 : 17),
                          height: 1.15,
                          color: s.muted)),
                ]),
          ]);

      if (short) {
        return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
              flex: 5,
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: timeWidget),
                    SizedBox(height: Design.px(8)),
                    Text(l10n(dateText),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: Design.px(15), color: s.muted)),
                  ])),
          SizedBox(width: Design.px(16)),
          Flexible(
              flex: 4,
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    FittedBox(fit: BoxFit.scaleDown, child: weatherBlock),
                    SizedBox(height: Design.px(6)),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      UniIcon('pin', size: Design.px(14), color: s.muted),
                      SizedBox(width: Design.px(4)),
                      Flexible(
                          child: Text(l10n(weather.city),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: Design.px(14), color: s.muted))),
                    ]),
                  ])),
        ]);
      }

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Subtle single-line meta bar: Date on left, City pin on right
        Row(children: [
          Expanded(
              child: Text(l10n(dateText),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: Design.px(16),
                      letterSpacing: Design.px(.6),
                      color: s.muted))),
          SizedBox(width: Design.px(12)),
          Row(mainAxisSize: MainAxisSize.min, children: [
            UniIcon('pin', size: Design.px(16), color: s.muted),
            SizedBox(width: Design.px(5)),
            ConstrainedBox(
                constraints: BoxConstraints(maxWidth: w * .45),
                child: Text(l10n(weather.city),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: Design.px(16), color: s.muted))),
          ]),
        ]),
        Expanded(
            child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                      flex: 11,
                      child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: timeWidget))),
                  SizedBox(width: Design.px(18)),
                  Flexible(
                      flex: 9,
                      child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: weatherBlock))),
                ])),
        if (metrics.isNotEmpty) ...[
          Container(height: 1, color: s.edge.withValues(alpha: .65)),
          SizedBox(height: Design.px(12)),
          Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final item in metrics)
                  Flexible(
                      child: Text(l10n(item),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: Design.px(15.5),
                              color: s.text.withValues(alpha: .74)))),
              ]),
        ],
      ]);
    });
  }

  Widget _stacked(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Column(children: [
      const Expanded(child: _ClockFace(horizontal: true)),
      Container(height: 1, color: s.edge.withValues(alpha: .7)),
      Expanded(
          child: _WeatherFace(
              weather: WeatherSnapshot.fromNative(widget.native),
              horizontal: true)),
    ]);
  }

  Widget _clockOnly(BuildContext context) => const _ClockFace(large: true);

  Widget _weatherOnly(BuildContext context) => _WeatherFace(
      weather: WeatherSnapshot.fromNative(widget.native), large: true);
}

class _ClockFace extends StatelessWidget {
  final bool horizontal, large;
  const _ClockFace({this.horizontal = false, this.large = false});

  @override
  Widget build(BuildContext context) {
    final d = DateTime.now(), s = SurfaceStyle.of(context);
    final weekdays = [l10n('星期一'), l10n('星期二'), l10n('星期三'), l10n('星期四'), l10n('星期五'), l10n('星期六'), l10n('星期日')];
    final date = Text(l10n('${d.month}月${d.day}日 · ${weekdays[d.weekday - 1]}'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: Design.px(18), color: s.muted));
    return LayoutBuilder(builder: (context, box) {
      final size = large
          ? math.min(box.maxHeight * .54, box.maxWidth * .30)
          : math.min(box.maxHeight * .62, Design.px(66));
      final time = Text.rich(
          TextSpan(children: [
            TextSpan(text: d.hour.toString().padLeft(2, '0')),
            TextSpan(text: ':', style: TextStyle(color: s.accent)),
            TextSpan(text: d.minute.toString().padLeft(2, '0')),
          ]),
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
              fontSize: size,
              height: 1,
              fontWeight: FontWeight.w200,
              fontFeatures: const [FontFeature.tabularFigures()],
              letterSpacing: Design.px(2)));
      if (horizontal) {
        return Row(children: [
          FittedBox(fit: BoxFit.scaleDown, child: time),
          SizedBox(width: Design.px(24)),
          Expanded(
              child: Align(alignment: Alignment.centerRight, child: date)),
        ]);
      }
      return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: time),
            SizedBox(height: Design.px(12)),
            date,
          ]);
    });
  }
}

class _WeatherFace extends StatelessWidget {
  final WeatherSnapshot weather;
  final bool horizontal, large;
  const _WeatherFace({
    required this.weather,
    this.horizontal = false,
    this.large = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final today = weather.forecasts.isNotEmpty ? weather.forecasts.first : null;
    final rangeText = today != null &&
            today.minimum != null &&
            today.maximum != null
        ? '${today.minimum!.round()}° / ${today.maximum!.round()}°'
        : null;
    final icon = WeatherIcon(
        condition: weather.condition,
        night: weather.night,
        size: Design.px(large ? 108 : 66),
        color: s.accent);
    final temp = Text('${weather.temperature ?? '—'}°',
        maxLines: 1,
        style: TextStyle(
            fontSize: Design.px(large ? 76 : 44),
            height: 1,
            fontWeight: FontWeight.w200,
            fontFeatures: const [FontFeature.tabularFigures()]));
    if (horizontal) {
      return Row(children: [
        icon,
        SizedBox(width: Design.px(18)),
        temp,
        SizedBox(width: Design.px(18)),
        Expanded(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
              Text(l10n(weather.description),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: Design.px(19), color: s.text)),
              SizedBox(height: Design.px(4)),
              Text(rangeText != null
                      ? '${l10n(weather.city)} · ${l10n(rangeText)}'
                      : l10n(weather.city),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: Design.px(15), color: s.muted)),
            ])),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        UniIcon('pin', size: Design.px(16), color: s.muted),
        SizedBox(width: Design.px(6)),
        Expanded(
            child: Text(l10n(weather.city),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: Design.px(17), color: s.muted))),
        if (rangeText != null)
          Text(l10n(rangeText),
              style: TextStyle(fontSize: Design.px(16), color: s.muted)),
      ]),
      Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: temp),
              SizedBox(height: Design.px(8)),
              Text(l10n(weather.description),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: Design.px(20), color: s.muted)),
            ])),
        SizedBox(width: Design.px(16)),
        icon,
      ])),
    ]);
  }
}
