import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../platform/adaptive_quality.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import '../widgets/dock_window_scope.dart';
import '../widgets/native_slice_builder.dart';
import '../widgets/scene_background.dart';
import '../widgets/bottom_dock.dart';
import '../l10n/uni_l10n.dart';

/// This engine owns only the immutable physical bottom strip.
class GlobalDockApp extends StatelessWidget {
  final LauncherController controller;
  const GlobalDockApp({super.key, required this.controller});

  static Future<void> _noopExpand(bool _) async {}

  @override
  Widget build(BuildContext context) {
    return SystemLocaleScope(
        child: AnimatedBuilder(
        animation: Listenable.merge([controller, AdaptiveQuality.shared]),
        builder: (context, _) {
          final dark = controller.native.value['dark'] == true;
          final style = SurfaceStyle.from(controller.appearance, dark,
              adaptToWallpaper: true,
              lowPower: AdaptiveQuality.shared.degraded);
          return MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: launcherTheme(style),
              color: Colors.transparent,
              home: Scaffold(
                  backgroundColor: Colors.transparent,
                  resizeToAvoidBottomInset: false,
                  body: NativeSliceBuilder(
                      valueListenable: controller.native,
                      select: (n) {
                        final gd = n['globalDock'];
                        final gMap = gd is Map ? gd : null;
                        return [
                          gMap?['hostCoversDock'],
                          gMap?['displayWidth'],
                          gMap?['displayHeight'],
                          gMap?['y'],
                          gMap?['height'],
                        ];
                      },
                      builder: (context, native) {
                        final rawGd = native['globalDock'];
                        final gd = rawGd is Map ? rawGd : const {};
                        // 桌面在前台且覆盖到底栏底部时，全局底栏不再重画第二份
                        // 壁纸，直接透出桌面连续背景，避免静态切片与动态壁纸之间
                        // 出现水平分割线；三方应用前台时按实际屏幕比例精确裁切。
                        final hostCoversDock = gd['hostCoversDock'] == true;
                        final displayW =
                            (gd['displayWidth'] as num?)?.toDouble() ?? 1920.0;
                        final displayH =
                            (gd['displayHeight'] as num?)?.toDouble() ?? 1080.0;
                        final fallbackDockH = displayW *
                            controller.appearance.dockHeightPx /
                            1920.0;
                        final rawDockH =
                            (gd['height'] as num?)?.toDouble() ?? fallbackDockH;
                        final rawDockY =
                            (gd['y'] as num?)?.toDouble() ??
                                (displayH - rawDockH);
                        final pxScale = displayW > 0
                            ? Design.canvasWidth / displayW
                            : Design.canvasWidth / Design.artworkWidth;
                        final dockH = rawDockH > 0
                            ? rawDockH * pxScale
                            : Design.px(96);
                        final canvasH = displayH > 0
                            ? (displayH * pxScale).clamp(dockH, 4000.0)
                            : 900.0;
                        final dockTop = (rawDockY * pxScale)
                            .clamp(0.0, (canvasH - dockH).clamp(0.0, canvasH));

                        return SizedBox.expand(
                            child: FittedBox(
                                fit: BoxFit.fill,
                                child: SizedBox(
                                    width: Design.canvasWidth,
                                    height: dockH,
                                    child: ClipRect(
                                        child: OverflowBox(
                                            maxWidth: Design.canvasWidth,
                                            maxHeight: canvasH,
                                            alignment: Alignment.topCenter,
                                            child: Transform.translate(
                                                offset: Offset(0, -dockTop),
                                                child: SizedBox(
                                                    width: Design.canvasWidth,
                                                    height: canvasH,
                                                    child: SceneBackground(
                                                        appearance: controller
                                                            .appearance,
                                                        wallpaperCacheWidth:
                                                            1920,
                                                        animateDynamicWallpaper:
                                                            false,
                                                        animateOptics:
                                                            hostCoversDock &&
                                                                controller
                                                                    .appearance
                                                                    .dockBackground,
                                                        paintBackground:
                                                            !hostCoversDock,
                                                        retainBackground: true,
                                                        // 底栏是透明的，墨色要看自己底下那一条壁纸。
                                                        measureBrightness: true,
                                                        child: Stack(children: [
                                                          Positioned(
                                                              left: 0,
                                                              right: 0,
                                                              top: dockTop,
                                                              height: dockH,
                                                              child: DockWindowScope(
                                                                  expand:
                                                                      _noopExpand,
                                                                  hasBackdrop:
                                                                      !hostCoversDock,
                                                                  child: RepaintBoundary(
                                                                      child: BottomDock(
                                                                          controller:
                                                                              controller)))),
                                                        ])))))))));
                      })));
        }));
  }
}
