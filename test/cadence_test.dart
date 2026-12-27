import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_app/player/cadence.dart';

void main() {
  /// 50 frames a second on 60 refreshes, frame [late] one refresh late.
  List<int> shown({int? late}) => [
    for (var f = 0; f < 100; f++) ...[
      (f * 6 / 5).ceil() + (f == late ? 1 : 0),
      f,
    ],
  ];

  test('a repeating pattern is even', () {
    expect(cadence(shown()), (frames: 100, uneven: 0, skipped: 0));
    expect(cadence([]).uneven, 0);
  });

  test('a frame that is late breaks the pattern', () {
    expect(cadence(shown(late: 50)).uneven, greaterThan(0));
  });

  test('frames that never reached the screen are counted', () {
    final list = shown()..removeRange(100, 102);
    expect(cadence(list).skipped, 1);
  });
}
