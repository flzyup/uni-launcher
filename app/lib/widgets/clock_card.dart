import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';

class ClockCard extends StatefulWidget {
  final String title;
  const ClockCard({super.key, required this.title});
  @override
  State<ClockCard> createState() => _ClockCardState();
}

class _ClockCardState extends State<ClockCard> {
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = DateTime.now(), s = SurfaceStyle.of(context);
    // This card explicitly represents system time. OEM calendar dates are handled
    // separately and never fall back to the system clock.
    const weekdays = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
    return Semantics(
        label: '系统时间',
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
                        '${d.month}月${d.day}日 · ${weekdays[d.weekday - 1]}',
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
