import 'package:flutter/widgets.dart';

/// Identifies the independently positioned panel window and its first frame.
class DockWindowScope extends InheritedWidget {
  final Future<void> Function(bool) expand;
  final Future<void> Function()? onPresented;

  /// Whether this window paints a live scene/wallpaper behind floating routes
  /// that [BackdropFilter] can actually sample. Separate Android overlay panel
  /// windows without a captured backdrop return `false` so glass sheets paint
  /// a self-contained frosted material instead of transparent air.
  final bool hasBackdrop;
  const DockWindowScope(
      {super.key,
      required this.expand,
      this.onPresented,
      this.hasBackdrop = true,
      required super.child});
  static DockWindowScope? of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<DockWindowScope>();
  @override
  bool updateShouldNotify(DockWindowScope oldWidget) =>
      hasBackdrop != oldWidget.hasBackdrop;
}
