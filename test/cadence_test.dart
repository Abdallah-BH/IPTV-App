import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_app/player/cadence.dart';

void main() {
  /// 50 frames a second on 60 refreshes, frame [late] one refresh late, on a
  /// screen that gains [drift] thousandths of a refresh with every frame.
  List<int> shown({int? late, int drift = 0}) => [
    for (var f = 0; f < 100; f++) ...[
      (f * 6 / 5).ceil() + (f == late ? 1 : 0),
      f,
      (f * 6 / 5).ceil() * 1000 + f * drift + 500,
      (f * 6 / 5).ceil(),
      0,
    ],
  ];

  test('a repeating pattern is even', () {
    final c = Cadence(shown());
    expect((c.frames, c.skipped, c.uneven.length), (100, 0, 0));
    expect((c.unevenOnScreen.length, c.slide), (0, 0));
    expect(Cadence([]).uneven, isEmpty);
  });

  test('a frame that is late breaks the pattern', () {
    expect(Cadence(shown(late: 50)).uneven, contains(50));
  });

  test('frames that never reached the screen are counted', () {
    final list = shown()..removeRange(250, 255);
    expect(Cadence(list).skipped, 1);
  });

  test('a screen that slides past the clock of Flutter shows', () {
    final c = Cadence(shown(drift: 8));
    expect(c.uneven, isEmpty);
    expect(c.unevenOnScreen, isNotEmpty);
    expect(c.slide, closeTo(0.79, 0.01));
  });

  test('a few hiccups do not hide the pattern', () {
    // Every 200th frame is late for good, as when playback stalls.
    final list = [
      for (var f = 0; f < 1100; f++) ...[
        (f * 6 / 5).ceil() + f ~/ 200 * 2,
        f,
        -1,
        0,
        0,
      ],
    ];
    expect(Cadence(list).uneven.length, 25);
  });
}
