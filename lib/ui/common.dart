import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A remote picture decoded no larger than needed, with an icon fallback:
/// providers' image links are often dead.
class Pic extends StatelessWidget {
  const Pic(
    this.url, {
    super.key,
    required this.width,
    this.fit = BoxFit.cover,
    this.icon = Icons.movie_outlined,
  });

  final String url;
  final double width;
  final BoxFit fit;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final blank = Center(
      child: Icon(icon, color: line, size: (width * .5).clamp(18, 48)),
    );
    if (!url.startsWith('http')) return blank;
    return Image.network(
      url,
      fit: fit,
      cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
      errorBuilder: (_, _, _) => blank,
      frameBuilder: (_, child, frame, sync) =>
          sync || frame != null ? child : blank,
    );
  }
}

class Message extends StatelessWidget {
  const Message(this.text, {super.key, this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: muted),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ],
      ),
    ),
  );
}

String clock(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours;
  final rest = '${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  return h > 0 ? '$h:$rest' : rest;
}
