/// How evenly video frames reached the screen.
///
/// [shown] holds pairs: a refresh of the screen and the frame it picked up.
/// Frames cannot always last equally long, as 50 of them do not fit 60
/// refreshes, but their pattern should repeat. This counts where it breaks.
({int frames, int uneven, int skipped}) cadence(List<int> shown) {
  final refreshes = <int>[]; // At which refresh each new frame appeared.
  var skipped = 0;
  int? last;
  for (var i = 0; i + 1 < shown.length; i += 2) {
    final frame = shown[i + 1];
    if (frame == last) continue;
    if (last != null && frame > last + 1) skipped += frame - last - 1;
    last = frame;
    refreshes.add(shown[i]);
  }
  final frames = refreshes.length;
  if (frames < 30) return (frames: frames, uneven: 0, skipped: skipped);
  final ratio = (refreshes.last - refreshes.first) / (frames - 1);
  // The shortest run of frames that takes a whole number of refreshes.
  var run = 1;
  while (run < 12 && (run * ratio - (run * ratio).round()).abs() > 0.03) {
    run++;
  }
  final length = (run * ratio).round();
  var uneven = 0;
  for (var i = run; i < frames; i++) {
    if (refreshes[i] - refreshes[i - run] != length) uneven++;
  }
  return (frames: frames, uneven: uneven, skipped: skipped);
}
