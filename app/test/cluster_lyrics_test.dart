import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/cluster_layout.dart';
import 'package:uni_launcher/platform/cluster_lyrics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('xyz.i4o.uni.launcher/platform');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'clusterLyricsDisplays':
          return <Object>[
            <String, Object>{
              'id': 0,
              'name': '内置屏幕',
              'label': '内置屏幕  ·  ID 0',
              'presentation': false,
              'width': 1920,
              'height': 720,
              'densityDpi': 240,
            },
            <String, Object>{
              'id': 2,
              'name': '仪表',
              'label': '仪表  ·  ID 2  ·  1920×720  ·  240 dpi',
              'presentation': true,
              'width': 1920,
              'height': 720,
              'densityDpi': 240,
            },
          ];
        case 'clusterLyricsStatus':
          return <String, Object>{
            'enabled': true,
            'displayId': 2,
            'displayName': '仪表',
            'fontSp': 26.0,
            'solidBackground': true,
            'xRatio': 0.34,
            'yRatio': 0.72,
            'widthRatio': 0.86,
            'rows': 3,
            'accent': 0xFF8CC8FF,
            'style': 'glow', // legacy value should migrate to 'theme'
            'showTrafficLight': true,
            'showLyrics': true,
            'safeMargin': 0.22,
            'lyricYRatio': 0.88,
            'trafficYRatio': 0.10,
            'trafficScale': 'xlarge',
            'navCompact': false,
            'nightDim': true,
            'forceDimSwitch': true,
            'showDesktopBackground': true,
            'dimGateReport': '已请求常开副屏通道',
            'desktopSkin': 'blueGlass',
            'desktopSkinLabel': '液态玻璃',
            'desktopRadius': 24.0,
            'report': '已投射 · 仪表 · ID 2',
            'track': '底牌',
            'artist': '框框',
            'lyricLines': 38,
            'lyricLabel': '网易云音乐',
            'playing': true,
          };
        case 'clusterLyricsApply':
          final args = Map<Object?, Object?>.from(call.arguments as Map);
          return <String, Object>{
            'enabled': args['enabled'] == true,
            'displayId': args['displayId'] as int,
            'displayName': '${args['displayName']}',
            'fontSp': (args['fontSp'] as num).toDouble(),
            'solidBackground': args['solidBackground'] == true,
            'style': '${args['style']}',
            'showTrafficLight': args['showTrafficLight'] == true,
            'showLyrics': args['showLyrics'] == true,
            'safeMargin': (args['safeMargin'] as num).toDouble(),
            'trafficScale': '${args['trafficScale']}',
            'forceDimSwitch': args['forceDimSwitch'] == true,
            'report': '已投射 · 仪表 · ID 2',
          };
      }
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('displays() carries id, name and the presentation flag', () async {
    final rows = await const ClusterLyrics().displays();
    expect(rows, hasLength(2));
    expect(rows.first.id, 0);
    expect(rows.first.presentation, isFalse);
    expect(rows.last.identity, '仪表');
    expect(rows.last.presentation, isTrue);
    expect(rows.last.width, 1920);
  });

  test('status() migrates legacy style and surfaces unified 2-window fields', () async {
    final status = await const ClusterLyrics().status();
    expect(status.enabled, isTrue);
    expect(status.displayId, 2);
    expect(status.style, ClusterLayout.styleTheme);
    expect(status.showTrafficLight, isTrue);
    expect(status.showLyrics, isTrue);
    expect(status.safeMargin, closeTo(0.22, 1e-9));
    expect(status.lyricYRatio, closeTo(0.88, 1e-9));
    expect(status.trafficYRatio, closeTo(0.10, 1e-9));
    expect(status.trafficScale, ClusterLayout.trafficXLarge);
    expect(status.navCompact, isFalse);
    expect(status.nightDim, isTrue);
    expect(status.forceDimSwitch, isTrue);
    expect(status.showDesktopBackground, isTrue);
    expect(status.dimGateReport, contains('已请求'));
    expect(status.desktopSkin, 'blueGlass');
    expect(status.desktopRadius, closeTo(24.0, 1e-9));
    expect(status.lyricSummary, contains('网易云音乐'));
    expect(status.lyricSummary, contains('38'));
  });

  test('apply() carries the full 2-window configuration to the native service', () async {
    const client = ClusterLyrics();
    await client.apply(
      display: const ClusterDisplay(id: 2, name: '仪表', label: '仪表  ·  ID 2'),
      fontSp: 40,
      accent: 0xFFFFC46B,
      style: 'plain',
      solidBackground: false,
      showTrafficLight: true,
      showLyrics: true,
      safeMargin: 0.18,
      lyricYRatio: 0.86,
      trafficYRatio: 0.11,
      trafficScale: 'normal',
      navCompact: true,
      nightDim: false,
      forceDimSwitch: true,
      showDesktopBackground: true,
    );
    final sent = calls.last.arguments as Map;
    expect(sent['fontSp'], 40);
    expect(sent['accent'], 0xFFFFC46B);
    expect(sent['style'], 'plain');
    expect(sent['solidBackground'], isFalse);
    expect(sent['showTrafficLight'], isTrue);
    expect(sent['showLyrics'], isTrue);
    expect(sent['safeMargin'], closeTo(0.18, 1e-9));
    expect(sent['lyricYRatio'], closeTo(0.86, 1e-9));
    expect(sent['trafficYRatio'], closeTo(0.11, 1e-9));
    expect(sent['trafficScale'], 'normal');
    expect(sent['navCompact'], isTrue);
    expect(sent['nightDim'], isFalse);
    expect(sent['forceDimSwitch'], isTrue);
    expect(sent['showDesktopBackground'], isTrue);
  });

  test('apply() turns the cast off with a null display', () async {
    const client = ClusterLyrics();
    final off = await client.apply();
    expect(off.enabled, isFalse);
    expect((calls.last.arguments as Map)['enabled'], isFalse);
    expect((calls.last.arguments as Map)['displayId'], -1);
  });

  test('a missing native handler degrades to empty instead of throwing', () async {
    messenger.setMockMethodCallHandler(channel, null);
    expect(await const ClusterLyrics().displays(), isEmpty);
    expect((await const ClusterLyrics().status()).enabled, isFalse);
  });
}
