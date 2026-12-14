import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/l10n/uni_l10n.dart';

/// Widget tests keep the Chinese source strings. The head unit follows the
/// system language; the suite pins Chinese so existing `find.text` checks
/// stay stable even though the test binding defaults to English.
Future<void> testExecutable(Future<void> Function() testMain) async {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  binding.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
  binding.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
  UniL10n.apply(const Locale('zh', 'CN'));
  await testMain();
}
