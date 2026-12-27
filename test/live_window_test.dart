import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_app/player/live_window.dart';

void main() {
  test('finds the stretch of a live channel that is being watched', () {
    const state =
        '{"seekable-ranges":[{"start":0.0,"end":40.5},'
        '{"start":100,"end":130.25}],"eof":false}';
    expect(LiveWindow.cached(state, 20), (0, 40.5));
    expect(LiveWindow.cached(state, 120), (100, 130.25));
    expect(LiveWindow.cached(state, 70), isNull);
    expect(LiveWindow.cached('{"seekable-ranges":[]}', 1), isNull);
    expect(LiveWindow.cached('', 1), isNull);
  });
}
