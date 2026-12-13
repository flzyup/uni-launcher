import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/widgets/artwork_palette.dart';

/// 造一块 RGBA 像素：三色循环填满 [count] 个像素。
Uint8List rgba(List<List<int>> colors, {int count = 64}) {
  final bytes = Uint8List(count * 4);
  for (var i = 0; i < count; i++) {
    final c = colors[i % colors.length];
    bytes[i * 4] = c[0];
    bytes[i * 4 + 1] = c[1];
    bytes[i * 4 + 2] = c[2];
    bytes[i * 4 + 3] = c.length > 3 ? c[3] : 255;
  }
  return bytes;
}

void main() {
  test('纯绿封面取到绿，不是兜底的粉', () {
    final color = ArtworkPalette.dominantOf(rgba([
      [40, 200, 110]
    ]));
    expect(color, isNotNull);
    final hue = HSVColor.fromColor(color!).hue;
    expect(hue, greaterThan(120));
    expect(hue, lessThan(170));
  });

  test('灰底上的一小块彩色优先，不被大面积灰拖成灰', () {
    final color = ArtworkPalette.dominantOf(rgba([
      [128, 128, 128],
      [128, 128, 128],
      [70, 120, 235],
    ]));
    final hsv = HSVColor.fromColor(color!);
    expect(hsv.hue, greaterThan(200));
    expect(hsv.hue, lessThan(240));
  });

  test('全黑 / 全白封面给中性色，不冒充任何色相', () {
    for (final color in [
      ArtworkPalette.dominantOf(rgba([
        [0, 0, 0]
      ])),
      ArtworkPalette.dominantOf(rgba([
        [255, 255, 255]
      ])),
    ]) {
      expect(color, isNotNull);
      expect(HSVColor.fromColor(color!).saturation, lessThan(.1));
    }
  });

  test('取到的颜色亮度收在能当光用的区间', () {
    final color = ArtworkPalette.dominantOf(rgba([
      [10, 90, 40]
    ]))!;
    final hsv = HSVColor.fromColor(color);
    expect(hsv.value, greaterThanOrEqualTo(.60));
    expect(hsv.value, lessThanOrEqualTo(.80));
    // 淡雅封面也要有最低饱和度，否则光跟背景同色、看不见。
    expect(hsv.saturation, greaterThanOrEqualTo(.38));
  });

  test('黑白封面给中性冷白，不会取到 hue=0 的红', () {
    final color = ArtworkPalette.dominantOf(rgba([
      [40, 40, 40],
      [90, 90, 90],
      [150, 150, 150],
    ]));
    expect(color, isNotNull);
    expect(HSVColor.fromColor(color!).saturation, lessThan(.1));
  });

  test('示例模式与无封面不取色', () {
    expect(ArtworkPalette.tokenFor({'artwork': 'a' * 200}, true), isEmpty);
    expect(ArtworkPalette.tokenFor({'artwork': ''}, false), isEmpty);
    expect(ArtworkPalette.tokenFor({'artwork': 'a' * 200}, false).length, 200);
    expect(ArtworkPalette.cached({'artwork': 'a' * 200}, true), isNull);
  });
}
