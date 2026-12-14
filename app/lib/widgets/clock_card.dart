import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import '../l10n/uni_l10n.dart';

class ClockCard extends StatefulWidget {
  final String title;
  const ClockCard({super.key, required this.title});
  @override
  State<ClockCard> createState() => _ClockCardState();
}

class _ClockCardState extends State<ClockCard> with WidgetsBindingObserver {
  Timer? timer;
  bool _tickersEnabled = true;
  bool _foreground = true;
  int _lastMinuteKey = -1;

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
    if (_tickersEnabled != enabled || timer == null) {
      _tickersEnabled = enabled;
      _syncTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = isLifecycleVisible(state);
    if (_foreground == visible) return;
    _foreground = visible;
    _syncTimer();
    if (_foreground && _tickersEnabled && mounted) _checkMinute();
  }

  void _checkMinute() {
    final now = DateTime.now();
    final key = now.hour * 60 + now.minute;
    if (key != _lastMinuteKey) {
      setState(() => _lastMinuteKey = key);
    }
  }

  void _syncTimer() {
    timer?.cancel();
    timer = null;
    if (!_tickersEnabled || !_foreground) return;
    final now = DateTime.now();
    _lastMinuteKey = now.hour * 60 + now.minute;
    final msUntilNextMinute =
        (60 - now.second) * 1000 - now.millisecond + 50;
    timer = Timer(Duration(milliseconds: msUntilNextMinute.clamp(50, 60100)),
        () {
      if (!mounted) return;
      _checkMinute();
      _syncTimer();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = DateTime.now(), s = SurfaceStyle.of(context);
    _lastMinuteKey = d.hour * 60 + d.minute;
    // This card explicitly represents system time. OEM calendar dates are handled
    // separately and never fall back to the system clock.
    final weekdays = [l10n('星期一'), l10n('星期二'), l10n('星期三'), l10n('星期四'), l10n('星期五'), l10n('星期六'), l10n('星期日')];
    return Semantics(
        label: l10n('系统时间'),
        child: LayoutBuilder(builder: (context, box) {
          final width = math.max(box.maxWidth, Design.px(280));
          final height = math.max(box.maxHeight, Design.px(160));
          final timeSize = math.min(height * .48, width * .29);
          final dateSize = math.max(Design.px(16), math.min(height * .11, Design.px(24)));
          final content = Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: Design.px(28), vertical: Design.px(22)),
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text.rich(
                            TextSpan(children: [
                              TextSpan(
                                  text: d.hour.toString().padLeft(2, '0')),
                              TextSpan(
                                  text: ':',
                                  style: TextStyle(color: s.accent)),
                              TextSpan(
                                  text: d.minute.toString().padLeft(2, '0')),
                            ]),
                            style: TextStyle(
                                fontSize: timeSize,
                                height: .96,
                                fontWeight: FontWeight.w200,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                                letterSpacing: Design.px(3)),
                            maxLines: 1,
                            softWrap: false)),
                    SizedBox(height: Design.px(10)),
                    Text(
                        l10n('${d.month}月${d.day}日 · ${weekdays[d.weekday - 1]}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: dateSize,
                            height: 1.2,
                            color: s.muted)),
                  ]));
          if (width == box.maxWidth && height == box.maxHeight) return content;
          return FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(width: width, height: height, child: content));
        }));
  }
}
