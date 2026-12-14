import 'package:flutter/widgets.dart';

import 'en_table.dart';

/// Desktop copy follows the system language.
///
/// Chinese is the source string used in code and in saved layouts. English is
/// selected when the system language is English; every other language stays
/// Chinese. [l10n] is safe to call with numbers, English, or already translated
/// text: unknown strings are returned unchanged.
class UniL10n {
  static const supported = <Locale>[Locale('zh'), Locale('en')];
  static Locale locale = const Locale('zh');

  static bool get english => locale.languageCode == 'en';

  static Locale normalize(Locale value) =>
      value.languageCode.toLowerCase() == 'en'
          ? const Locale('en')
          : const Locale('zh');

  static void apply(Locale value) => locale = normalize(value);

  static String lookup(String source, [int depth = 0]) {
    if (depth > 4 || !english || source.isEmpty) return source;
    final exact = kEnglish[source];
    if (exact != null) return exact;
    final han = RegExp(r'[\u4e00-\u9fff]');
    if (!han.hasMatch(source)) return source;
    L10nPattern? best;
    RegExpMatch? bestMatch;
    var bestScore = -1;
    for (final rule in kEnglishPatterns) {
      if (rule.literalLength <= 2 && source.length > 40) continue;
      final matched = rule.pattern.firstMatch(source);
      if (matched == null) continue;
      final score = rule.literalLength * 1000 + matched.groupCount;
      if (score > bestScore) {
        bestScore = score;
        best = rule;
        bestMatch = matched;
      }
    }
    if (best == null || bestMatch == null) return source;
    var out = best.english;
    for (var i = 1; i <= bestMatch.groupCount; i++) {
      final piece = bestMatch.group(i) ?? '';
      out = out.replaceAll(
          '{$i}', piece == source ? piece : lookup(piece, depth + 1));
    }
    return out;
  }
}

String l10n(String source) => UniL10n.lookup(source);

/// Rebuilds [child] when the system language changes, so every `l10n` call
/// in that subtree runs again in the new language.
class SystemLocaleScope extends StatefulWidget {
  final Widget child;
  const SystemLocaleScope({super.key, required this.child});

  @override
  State<SystemLocaleScope> createState() => _SystemLocaleScopeState();
}

class _SystemLocaleScopeState extends State<SystemLocaleScope>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    UniL10n.apply(WidgetsBinding.instance.platformDispatcher.locale);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    final next =
        UniL10n.normalize(locales?.first ?? UniL10n.locale);
    if (next == UniL10n.locale) return;
    setState(() => UniL10n.locale = next);
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: ValueKey<String>(UniL10n.locale.languageCode),
      child: widget.child,
    );
  }
}
