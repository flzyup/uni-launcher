import 'package:flutter/material.dart';

import '../theme/launcher_theme.dart';
import 'media_artwork.dart';

/// A tiny cover texture gives a soft background with a single image draw.
class ArtworkBackdrop extends StatelessWidget {
  final Map<String, dynamic> media;
  final bool demo;
  final Widget child;

  const ArtworkBackdrop(
      {super.key,
      required this.media,
      required this.demo,
      required this.child});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final shade = s.dark ? Colors.black : Colors.white;
    final raw = demo ? null : media['artwork'];
    final bytes = raw is String ? ArtworkStore.decode(raw) : null;
    final ImageProvider source = bytes == null
        ? const AssetImage('assets/art/cover-default.png')
        : MemoryImage(bytes);
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(
        child: Stack(fit: StackFit.expand, children: [
          ColoredBox(color: s.background),
          Image(
              // Bilinear upsampling softens the cover without a filter layer.
              image: ResizeImage(source,
                  width: 18, height: 18, policy: ResizeImagePolicy.fit),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
              errorBuilder: (_, __, ___) => const SizedBox.expand()),
          ColoredBox(color: shade.withValues(alpha: s.dark ? .58 : .45)),
          DecoratedBox(
              decoration: BoxDecoration(
                  gradient: RadialGradient(radius: .95, colors: [
            shade.withValues(alpha: 0),
            shade.withValues(alpha: s.dark ? .34 : .22),
          ], stops: const [
            .42,
            1
          ]))),
        ]),
      ),
      child,
    ]);
  }
}
