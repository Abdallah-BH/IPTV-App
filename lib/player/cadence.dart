/// How evenly video frames reached the screen.
///
/// [shown] holds five numbers each time a frame was picked up: the refresh by
/// Flutter's clock, the frame, and the refresh of the real screen in
/// thousandths (-1 if unknown), the refresh for which the player meant it, and
/// when it was drawn. Frames cannot always last equally long, as 50
/// of them do not fit 60 refreshes, but their pattern should repeat.
class Cadence {
  factory Cadence(List<int> shown) {
    final flutter = <int>[]; // At which refresh each new frame appeared.
    final screen = <int>[];
    final meant = <int>[];
    var skipped = 0;
    int? last;
    for (var i = 0; i + 4 < shown.length; i += 5) {
      final frame = shown[i + 1];
      if (frame == last) continue;
      if (last != null && frame > last + 1) skipped += frame - last - 1;
      last = frame;
      flutter.add(shown[i]);
      meant.add(shown[i + 3]);
      if (shown[i + 2] >= 0) screen.add(shown[i + 2]);
    }
    final known = screen.length == flutter.length && screen.length > 1;
    return Cadence._(
      flutter.length,
      skipped,
      _breaks(meant),
      _breaks(flutter),
      known ? _breaks([for (final s in screen) s ~/ 1000]) : const [],
      known
          ? (screen.last - screen.first) / 1000 - (flutter.last - flutter.first)
          : 0,
      known ? [for (final s in screen) s % 1000] : const [],
    );
  }

  const Cadence._(
    this.frames,
    this.skipped,
    this.unevenPlan,
    this.uneven,
    this.unevenOnScreen,
    this.slide,
    this.phases,
  );

  final int frames;

  /// Frames that never reached the screen.
  final int skipped;

  /// The frames that break the pattern already in the plan of the player.
  final List<int> unevenPlan;

  /// The frames that break the pattern, by Flutter's clock.
  final List<int> uneven;

  /// The same by the refreshes of the real screen.
  final List<int> unevenOnScreen;

  /// By how many refreshes the real screen ran ahead of Flutter's clock.
  final double slide;

  /// When in a refresh of the real screen each frame was picked up, 0 to 999.
  final List<int> phases;

  static List<int> _breaks(List<int> refreshes) {
    final frames = refreshes.length;
    if (frames < 30) return const [];
    // The pattern is the shortest run of frames that nearly always takes the
    // same number of refreshes. An average would be off after a few hiccups.
    var best = const <int>[];
    for (var run = 1; run <= 12; run++) {
      final lengths = <int, int>{};
      for (var i = run; i < frames; i++) {
        final length = refreshes[i] - refreshes[i - run];
        lengths[length] = (lengths[length] ?? 0) + 1;
      }
      final usual = lengths.entries.reduce((a, b) => b.value > a.value ? b : a);
      final breaks = [
        for (var i = run; i < frames; i++)
          if (refreshes[i] - refreshes[i - run] != usual.key) i,
      ];
      // A longer run counts every hiccup more often, so it has to be clearly
      // better to be the pattern.
      if (run == 1 || breaks.length < best.length * 0.8) best = breaks;
    }
    return best;
  }

  @override
  String toString() =>
      '$frames frames, skipped $skipped, uneven ${uneven.length} '
      '(planned ${unevenPlan.length}), '
      'on screen ${unevenOnScreen.length}, slide ${slide.toStringAsFixed(2)}';
}
