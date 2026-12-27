// ignore_for_file: deprecated_member_use
// Plays video that slides past the refreshes of the screen, about once in ten
// seconds. Timed by its own clock it stutters each time; in step with the
// screen it must not. Only Windows can tell what was shown when.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:iptv_app/api/models.dart';
import 'package:iptv_app/api/xtream.dart';
import 'package:iptv_app/data/session.dart';
import 'package:iptv_app/data/settings.dart';
import 'package:iptv_app/player/cadence.dart';
import 'package:iptv_app/player/player_model.dart';
import 'package:iptv_app/ui/shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' hide Playable;
import 'package:window_manager/legacy.dart';

import '../tool/mock_server.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'video keeps in step with the screen',
    (t) async {
      MediaKit.ensureInitialized();
      await windowManager.ensureInitialized();
      // Without a graphics card, drawing has to be cheap to keep up at all.
      await windowManager.setMinimumSize(const Size(400, 300));
      await windowManager.setSize(const Size(640, 400));
      final server = await MockServer.start();
      final root = await Directory.systemTemp.createTemp('iptv_motion');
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
        'MOTION ${(clock.elapsedMilliseconds / 1000).toStringAsFixed(2)} $s',
      );
      const live = Playable(kind: PlayKind.live, id: '1', title: 'Channel');
      final mpv = model.player.platform as NativePlayer;

      // The rate is only known once something plays.
      await model.play(live);
      var rate = 0.0;
      for (var i = 0; rate == 0 && i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        (rate, _) = await model.takeCadence();
      }
      expect(rate, greaterThan(20));
      final uneven = <String, int>{};
      for (final (name, fps, smooth) in [
        ('exact half', rate / 2, true),
        ('near half', rate / 2 + 0.05, false),
        ('near half', rate / 2 + 0.05, true),
        // Like 50 frames on 120 Hz: 2, 2, 3, 2 and 3 refreshes by turns.
        ('near 5/12', rate * 5 / 12 + 0.02, false),
        ('near 5/12', rate * 5 / 12 + 0.02, true),
        // Like 50 frames on 60 Hz.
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
        note('smooth uneven at ${c.uneven.take(60).join(' ')}');
        note(
          'smooth raw (app, frame, screen, planned, drawn) ${[for (var i = shown.length ~/ 10 * 5; i < shown.length && i < shown.length ~/ 10 * 5 + 100; i += 5) '${shown[i] - shown[0]},${shown[i + 1] - shown[1]},${shown[i + 2] - shown[2]},${shown[i + 3] - shown[3]},${shown[i + 4]}'].join(' ')}',
        );
        final gaps = <int, int>{};
        for (var i = 5; i < shown.length; i += 5) {
          gaps.update(shown[i] - shown[i - 5], (n) => n + 1, ifAbsent: () => 1);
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
      for (final name in ['near half', 'near 5/12']) {
        expect(
          uneven['$name true'],
          lessThan(uneven['$name false']! ~/ 2 + 5),
          reason: name,
        );
      }

      await model.stop();
      await t.pumpWidget(const SizedBox());
      await server.stop();
    },
    timeout: const Timeout(Duration(minutes: 5)),
    skip: !Platform.isWindows,
  );
}
