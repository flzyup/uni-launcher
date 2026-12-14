import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import 'choice_button.dart';
import '../l10n/uni_l10n.dart';

/// An explicit OEM entry; it does not claim to supply the unified card's fields.
class OfficialCardEntry extends StatelessWidget {
  final String type, label;
  final LauncherController controller;
  final Widget child;
  const OfficialCardEntry(
      {super.key,
      required this.type,
      required this.label,
      required this.controller,
      required this.child});

  @override
  Widget build(BuildContext context) {
    if (controller.editing) return child;
    return Column(children: [
      Expanded(child: child),
      Padding(
          padding: EdgeInsets.fromLTRB(
              Design.px(20), 0, Design.px(20), Design.px(12)),
          child: DesignCardActionButton(
              buttonKey: ValueKey('official-entry-$type'),
              height: Design.px(44),
              padding: EdgeInsets.symmetric(horizontal: Design.px(8)),
              textStyle: TextStyle(fontSize: Design.px(18)),
              onPressed: () =>
                  controller.command('official-widget', value: type),
              child: Text(l10n('打开$label'),
                  maxLines: 1, overflow: TextOverflow.ellipsis))),
    ]);
  }
}
