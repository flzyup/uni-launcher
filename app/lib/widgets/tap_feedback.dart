import 'package:flutter/services.dart';

/// 与 `InkWell.enableFeedback` 对齐：点击时播一次系统点击音。
///
/// `InkWell` / `InkResponse` 会自动走 `Feedback.forTap`，而裸 `GestureDetector`
/// 没有任何反馈层，点了静默。可点击的自绘控件在 `onTap` 开头调一次即可。
///
/// 底栏 / 面板跑在 `GlobalDockService` 的独立 engine 上，那里的
/// `flutter/platform` 由 `installPlatformChannel` 接管，已为
/// `SystemSound.play` 补了 `AudioManager.playSoundEffect` 分支。
void tapFeedback() => SystemSound.play(SystemSoundType.click);
