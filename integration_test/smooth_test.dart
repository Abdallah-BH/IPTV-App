// ignore_for_file: deprecated_member_use
// Watches for anything that interrupts the picture while video plays, and
// prints what it measures. Frames are slower here than in a release build, so
// only our own causes are asserted.
import 'dart:io';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:iptv_app/api/models.dart';
import 'package:iptv_app/api/xtream.dart';
import 'package:iptv_app/data/session.dart';
import 'package:iptv_app/data/settings.dart';
import 'package:iptv_app/player/cadence.dart';
import 'package:iptv_app/player/player_model.dart';
import 'package:iptv_app/ui/player_view.dart';
import 'package:iptv_app/ui/shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' hide Playable;
import 'package:window_manager/legacy.dart';

import '../tool/mock_server.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('nothing redraws the lists behind a playing video', (t) async {
    MediaKit.ensureInitialized();
    await windowManager.ensureInitialized();
    final server = await MockServer.start();
    final root = await Directory.systemTemp.createTemp('iptv_smooth');
    final session = Session(
      XtreamApi(Credentials(server.url, 'demo', 'demo')),
      root,
    );
    await session.open();
    await session.refresh();
    final model = PlayerModel(
      api: session.api,
      library: session.library,
      settings: Settings(File('${root.path}/settings.json')),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Shell(
          session: session,
          player: model,
          onSignOut: () async {},
          onSave: () async {},
        ),
      ),
    );

    final clock = Stopwatch()..start();
    void note(String s) => debugPrint(
      'SMOOTH ${(clock.elapsedMilliseconds / 1000).toStringAsFixed(2)} $s',
    );
    var redraws = 0;
    var frames = 0;
    session.library.addListener(() => redraws++);
    model.player.stream.buffering.listen((v) => note('buffering=$v'));
    binding.addTimingsCallback((list) {
      for (final f in list) {
        frames++;
        if (f.buildDuration.inMilliseconds >= 20 ||
            f.rasterDuration.inMilliseconds >= 60) {
          note(
            'slow frame: build ${f.buildDuration.inMilliseconds} ms, '
            'raster ${f.rasterDuration.inMilliseconds} ms',
          );
        }
      }
    });
    GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
      if (e is PointerHoverEvent) note('mouse at ${e.position}');
    });

    final mpv = model.player.platform as NativePlayer;
    Future<double> number(String name) async =>
        double.tryParse(await mpv.getProperty(name)) ?? 0;

    /// Counts how often the video's own clock stands still.
    Future<int> freezes(int seconds) async {
      var last = -1.0, since = 0, count = 0, lowest = double.infinity;
      final w = Stopwatch()..start();
      while (w.elapsed.inSeconds < seconds) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final at = await number('time-pos');
        final buffer = await number('demuxer-cache-duration');
        if (buffer < lowest) lowest = buffer;
        if (at == last) continue;
        final gap = w.elapsedMilliseconds - since;
        if (last >= 0 && gap > 120) {
          count++;
          note('froze for $gap ms, buffer $buffer s');
        }
        last = at;
        since = w.elapsedMilliseconds;
      }
      note('lowest buffer $lowest s');
      return count;
    }

    Future<void> watch(String name, Playable p, ViewMode mode) async {
      await model.play(p);
      t.state<ShellState>(find.byType(Shell)).setMode(mode);
      await Future<void>.delayed(const Duration(seconds: 5));
      note('== $name');
      redraws = frames = 0;
      final dropped = await mpv.getProperty('frame-drop-count');
      final frozen = await freezes(16);
      note(
        'dropped ${await mpv.getProperty('frame-drop-count')} '
        '(from $dropped), froze ${frozen}x',
      );
      note('app frames $frames, list redraws $redraws');
      expect(redraws, 0, reason: name);
    }

    note(
      'display ${PlatformDispatcher.instance.displays.first.refreshRate} Hz',
    );
    const movie = Playable(
      kind: PlayKind.movie,
      id: '1',
      title: 'Movie',
      ext: 'mkv',
    );
    const live = Playable(kind: PlayKind.live, id: '1', title: 'Channel');
    await watch('movie, full screen', movie, ViewMode.fullscreen);
    await watch('live, full screen', live, ViewMode.fullscreen);
    await watch('live, docked', live, ViewMode.docked);

    // A provider that delivers three seconds at a time. It may run dry once
    // while the app learns this, but must not keep doing so.
    server.chunkEvery = const Duration(seconds: 3);
    await model.play(live);
    await Future<void>.delayed(const Duration(seconds: 14));
    note('== live in chunks');
    expect(await freezes(16), lessThan(2), reason: 'live in chunks');

    model.setLiveBuffer(5);
    await Future<void>.delayed(const Duration(seconds: 12));
    note('== live in chunks, 5 s buffer');
    expect(await freezes(12), 0, reason: 'with a buffer');
    expect(await number('demuxer-cache-duration'), greaterThan(2));

    // The info panel has to notice a picture that stops while sound plays on.
    server
      ..chunkEvery = null
      ..pictureGaps = true;
    model.setLiveBuffer(0);
    model.toggleInfo();
    await Future<void>.delayed(const Duration(seconds: 16));
    final shown = t
        .widgetList<Text>(find.textContaining('longest'))
        .map((w) => w.data!)
        .toList();
    note('== picture gaps: $shown');
    expect(shown.any((s) => s.contains('last')), isTrue);
    await model.setGraphicsDecoding(false);
    expect(await mpv.getProperty('hwdec'), 'no');

    // Video that slides past the refreshes of the screen, once in ten seconds.
    // Timed by its own clock it stutters each time; in step it must not.
    if (Platform.isWindows) {
      server.pictureGaps = false;
      await model.takeCadence();
      final (rate, _) = await model.takeCadence();
      final uneven = <String, int>{};
      for (final (name, fps, smooth) in [
        ('exact half', rate / 2, true),
        ('near half', rate / 2 + 0.05, false),
        ('near half', rate / 2 + 0.05, true),
        ('near 5/6', rate * 5 / 6 + 0.016, false),
        ('near 5/6', rate * 5 / 6 + 0.016, true),
      ]) {
        await model.stop();
        server.liveRate = fps;
        await model.setSmoothMotion(smooth);
        await model.play(live);
        // The largest change live TV allows is less than this test needs.
        await mpv.setProperty('video-sync-max-video-change', '0.3');
        await Future<void>.delayed(const Duration(seconds: 6));
        await model.takeCadence();
        await Future<void>.delayed(const Duration(seconds: 21));
        final (_, shown) = await model.takeCadence();
        final c = Cadence(shown);
        note(
          'smooth $smooth, $name ${fps.toStringAsFixed(4)} on $rate Hz: $c, '
          'dropped ${await mpv.getProperty('frame-drop-count')}, '
          'delayed ${await mpv.getProperty('vo-delayed-frame-count')}, '
          'mistimed ${await mpv.getProperty('mistimed-frame-count')}, '
          'vsync ratio ${await mpv.getProperty('vsync-ratio')}, '
          'jitter ${await mpv.getProperty('vsync-jitter')}, '
          'container ${await mpv.getProperty('container-fps')}, '
          'display ${await mpv.getProperty('estimated-display-fps')}',
        );
        note('smooth uneven at ${c.uneven.join(' ')}');
        final gaps = <int, int>{};
        for (var i = 3; i < shown.length; i += 3) {
          gaps.update(shown[i] - shown[i - 3], (n) => n + 1, ifAbsent: () => 1);
        }
        final sorted = [...c.phases]..sort();
        note(
          'smooth refreshes between pick-ups $gaps, phase '
          '${sorted.isEmpty ? '-' : [
                  for (final q in [0, 0.05, 0.5, 0.95]) sorted[(q * sorted.length).floor()],
                ]}',
        );
        expect(c.frames, greaterThan(400));
        uneven['$name $smooth'] = c.uneven.length;
      }
      note('uneven $uneven');
      for (final name in ['near half', 'near 5/6']) {
        expect(
          uneven['$name true'],
          lessThan(uneven['$name false']! ~/ 2 + 5),
          reason: name,
        );
      }
    }

    await model.stop();
    await t.pumpWidget(const SizedBox());
    await server.stop();
  }, timeout: const Timeout(Duration(minutes: 8)));
}
