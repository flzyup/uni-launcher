import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../l10n/uni_l10n.dart';
import '../model/feature_screen.dart';
import '../platform/adaptive_quality.dart';
import '../theme/launcher_theme.dart';
import '../widgets/canvas_scope.dart';
import '../widgets/feature_cluster_stage.dart';
import '../widgets/native_slice_builder.dart';
import '../widgets/screen_saver_overlay.dart';

/// Persistent render surface for the UNI特色屏 virtual display.
/// Supports instant switching between:
/// - [FeatureScreenConfig.modeTwinDial] (双炮筒, default)
/// - [FeatureScreenConfig.modeMegaDial] (大炮筒)
/// - [FeatureScreenConfig.modeScreensaver] (屏保)
class FeatureScreenApp extends StatelessWidget {
  final LauncherController controller;
  const FeatureScreenApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return SystemLocaleScope(
      child: AnimatedBuilder(
        animation: Listenable.merge([controller, AdaptiveQuality.shared]),
        builder: (context, _) {
          final dark = controller.native.value['dark'] == true;
          final style = SurfaceStyle.from(
            controller.appearance,
            dark,
            adaptToWallpaper: true,
            lowPower: AdaptiveQuality.shared.degraded,
          );
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: launcherTheme(style),
            home: NativeSliceBuilder(
              valueListenable: controller.native,
              select: (n) => [n['featureScreen']],
              builder: (context, native) {
                final featureCfg = FeatureScreenConfig.fromNative(native);
                final isScreensaver =
                    featureCfg.mode == FeatureScreenConfig.modeScreensaver;
                final transparent = !isScreensaver &&
                    featureCfg.navFusionMode == FeatureScreenConfig.navBackdrop;
                return Scaffold(
                  backgroundColor:
                      transparent ? Colors.transparent : Colors.black,
                  body: CanvasScope(
                    child: isScreensaver
                        ? ScreenSaverOverlay(
                            controller: controller,
                            config: controller.appearance.screenSaver,
                            paintBackground: true,
                            clusterSafeArea: true,
                            onWake: () {},
                          )
                        : FeatureClusterStage(
                            controller: controller,
                            config: featureCfg,
                          ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
