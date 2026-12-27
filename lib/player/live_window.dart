import 'dart:convert';

/// The part of a live channel that is kept in memory and can be watched again.
class LiveWindow {
  const LiveWindow(this.start, this.position, this.end, {this.behind = false});

  final Duration start;
  final Duration position;

  /// Where "live" is: the newest moment that plays without waiting.
  final Duration end;

  /// Whether the viewer paused or went back, and has not caught up.
  final bool behind;

  Duration get delay => position < end ? end - position : Duration.zero;

  /// Start and end, in seconds, of the stretch around [position] in mpv's
  /// `demuxer-cache-state`, or null when nothing there can be replayed.
  static (double, double)? cached(String cacheState, double position) {
    try {
      final state = jsonDecode(cacheState) as Map<String, dynamic>;
      for (final r in state['seekable-ranges'] as List) {
        final start = (r['start'] as num).toDouble();
        final end = (r['end'] as num).toDouble();
        if (position >= start - 1 && position <= end + 1) return (start, end);
      }
    } catch (_) {
      // No file open, or nothing read yet.
    }
    return null;
  }
}
