// The window_manager 0.5 API is marked deprecated but is still the documented
// upgrade path; pubspec.lock pins the version that has it.
// ignore_for_file: deprecated_member_use

// Drives the real app and the real video engine against the mock server.
// Set SHOTS to a folder to also save screenshots (Linux, needs ImageMagick).
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:iptv_app/api/models.dart' show Kind;
import 'package:iptv_app/api/xtream.dart';
import 'package:iptv_app/app.dart';
import 'package:iptv_app/data/session.dart';
import 'package:iptv_app/player/player_model.dart';
import 'package:iptv_app/ui/browser.dart';
import 'package:iptv_app/ui/player_view.dart';
import 'package:iptv_app/ui/shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:window_manager/legacy.dart';

import '../tool/mock_server.dart';

class MemoryStore implements CredentialStore {
  Credentials? value;
  @override
  Future<Credentials?> read() async => value;
  @override
  Future<void> write(Credentials c) async => value = c;
  @override
  Future<void> clear() async => value = null;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late MockServer server;
  late Directory root;
  late MemoryStore store;

  setUpAll(() async {
    MediaKit.ensureInitialized();
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1360, 820));
    server = await MockServer.start();
  });
  tearDownAll(() => server.stop());
  setUp(() async {
    root = await Directory.systemTemp.createTemp('iptv_app_test');
    store = MemoryStore();
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> wait(WidgetTester t, int ms) async {
    final end = DateTime.now().add(Duration(milliseconds: ms));
    while (DateTime.now().isBefore(end)) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    final dir = Platform.environment['SHOTS'];
    if (dir == null) return;
    await wait(t, 500);
    await Process.run('import', ['-window', 'root', '$dir/$name.png']);
  }

  Future<void> until(
    WidgetTester t,
    bool Function() ok,
    String what, {
    int seconds = 20,
  }) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (!ok()) {
      if (DateTime.now().isAfter(end)) {
        await shot(t, 'timeout');
        debugPrint('Last requests: ${server.log.reversed.take(8).toList()}');
        fail('Timed out waiting for $what');
      }
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pump();
  }

  PlayerModel player(WidgetTester t) =>
      t.state<IptvAppState>(find.byType(IptvApp)).player!;
  ShellState shell(WidgetTester t) => t.state<ShellState>(find.byType(Shell));
  bool has(Finder f) => f.evaluate().isNotEmpty;
  bool playing(WidgetTester t) =>
      player(t).status == PlayerStatus.playing &&
      player(t).player.state.position > const Duration(milliseconds: 500);

  Future<void> signIn(WidgetTester t) async {
    await t.pumpWidget(IptvApp(root: root, store: store));
    await until(t, () => has(find.byKey(const Key('url'))), 'login page');
    await t.enterText(find.byKey(const Key('url')), server.url);
    await t.enterText(find.byKey(const Key('user')), 'demo');
    await t.enterText(find.byKey(const Key('pass')), 'demo');
    await t.tap(find.byKey(const Key('signin')));
    await until(t, () => has(find.text('Channels 1')), 'categories');
  }

  /// Removes the app and waits until its stream is closed.
  Future<void> close(WidgetTester t) async {
    await player(t).stop();
    await t.pumpWidget(const SizedBox());
    await until(t, () => server.openStreams == 0, 'stream to close');
  }

  testWidgets('live TV: login, play, view modes, keys, reconnect', (t) async {
    await t.pumpWidget(IptvApp(root: root, store: store));
    await until(t, () => has(find.byKey(const Key('url'))), 'login page');
    await t.enterText(find.byKey(const Key('url')), server.url);
    await t.enterText(find.byKey(const Key('user')), 'demo');
    await t.enterText(find.byKey(const Key('pass')), 'wrong');
    await t.tap(find.byKey(const Key('signin')));
    await until(
      t,
      () => has(find.text('Wrong username or password.')),
      'the error',
    );
    await shot(t, '1-login');
    // enterText can't replace text it entered before; a real keyboard can.
    t.widget<TextField>(find.byKey(const Key('pass'))).controller!.text =
        'demo';
    await t.pump();
    final clock = Stopwatch()..start();
    await t.tap(find.byKey(const Key('signin')));
    await until(t, () => has(find.text('Channel 1')), 'channels');
    debugPrint('MEASURED login to channels: ${clock.elapsedMilliseconds} ms');

    clock.reset();
    await t.tap(find.text('Channel 41'));
    await until(t, () => playing(t), 'live playback');
    debugPrint('MEASURED channel start: ${clock.elapsedMilliseconds} ms');
    expect(player(t).player.state.height, 360);
    await shot(t, '2-live');

    Future<void> key(LogicalKeyboardKey k) async {
      await t.sendKeyEvent(k);
      await wait(t, 700);
    }

    await key(LogicalKeyboardKey.keyT);
    expect(shell(t).mode, ViewMode.theatre);
    await key(LogicalKeyboardKey.keyL);
    await shot(t, '3-theatre');
    await key(LogicalKeyboardKey.escape);
    await key(LogicalKeyboardKey.keyF);
    expect(shell(t).mode, ViewMode.fullscreen);
    expect(await windowManager.isFullScreen(), isTrue);
    await shot(t, '4-fullscreen');
    await key(LogicalKeyboardKey.escape);
    expect(shell(t).mode, ViewMode.theatre);
    expect(await windowManager.isFullScreen(), isFalse);

    final before = await windowManager.getSize();
    final corner = (await windowManager.getBounds()).bottomRight;
    await key(LogicalKeyboardKey.keyI);
    expect(shell(t).mode, ViewMode.mini);
    expect((await windowManager.getSize()).width, lessThan(600));
    expect(await windowManager.isAlwaysOnTop(), isTrue);
    expect(
      ((await windowManager.getBounds()).bottomRight - corner).distance,
      lessThan(60),
    );
    await shot(t, '5-mini');
    await key(LogicalKeyboardKey.keyI);
    expect(await windowManager.getSize(), before);
    expect(await windowManager.isAlwaysOnTop(), isFalse);
    await key(LogicalKeyboardKey.escape);
    expect(shell(t).mode, ViewMode.docked);
    // The stream was never restarted by any of that.
    expect(server.log.where((l) => l.startsWith('/live/')), hasLength(1));

    await key(LogicalKeyboardKey.arrowDown);
    expect(player(t).player.state.volume, 95);
    await key(LogicalKeyboardKey.keyM);
    expect(player(t).player.state.volume, 0);
    await key(LogicalKeyboardKey.keyM);
    expect(player(t).player.state.volume, 95);
    await key(LogicalKeyboardKey.space);
    expect(player(t).player.state.playing, isFalse);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    Future<void> hover() async {
      await mouse.moveTo(t.getCenter(find.byType(PlayerView)));
      await mouse.moveBy(const Offset(5, 5));
      await wait(t, 300);
    }

    // A paused channel stays where it is, and can catch up again.
    final paused = player(t).player.state.position;
    await wait(t, 6000);
    await key(LogicalKeyboardKey.space);
    await wait(t, 1000);
    expect(player(t).live.value!.behind, isTrue);
    expect(player(t).live.value!.delay.inSeconds, greaterThanOrEqualTo(5));
    expect((player(t).live.value!.position - paused).inSeconds, lessThan(4));
    expect(find.text('Go live'), findsOneWidget);
    await hover();
    await shot(t, '15-behind');
    await t.tap(find.byKey(const Key('goLive')));
    await wait(t, 1500);
    expect(player(t).live.value!.behind, isFalse);
    expect((player(t).live.value!.position - paused).inSeconds, greaterThan(5));
    expect(find.text('Live'), findsOneWidget);
    await key(LogicalKeyboardKey.arrowLeft);
    await wait(t, 1000);
    expect(player(t).live.value!.delay.inSeconds, greaterThanOrEqualTo(6));
    await hover();
    final bar = t.getRect(find.byKey(const Key('liveSeek')));
    await t.tapAt(bar.centerRight - const Offset(2, 0));
    await wait(t, 1500);
    expect(player(t).live.value!.behind, isFalse);
    await key(LogicalKeyboardKey.arrowLeft);
    await key(LogicalKeyboardKey.end);
    await wait(t, 1500);
    expect(player(t).live.value!.behind, isFalse);
    // All of it from memory: the channel was never opened again.
    expect(server.log.where((l) => l.startsWith('/live/')), hasLength(1));

    // Another version of the channel, picked from the picture.
    await hover();
    await t.tap(find.byKey(const Key('versions')));
    await wait(t, 400);
    await shot(t, '16-versions');
    final fourK = find.textContaining('UK: Channel 41 ⁴ᴷ');
    expect(fourK, findsOneWidget);
    await t.tap(find.textContaining('Channel 41 FHD'));
    await until(
      t,
      () => player(t).current!.title == 'Channel 41 FHD',
      'the other version',
    );
    await until(t, () => playing(t), 'the other version to play');
    expect(server.log.where((l) => l.startsWith('/live/')), hasLength(2));
    expect(fourK, findsNothing);

    // Next still goes on from where the channel was in its category.
    server.dropOnce.add('81');
    await key(LogicalKeyboardKey.pageDown);
    expect(player(t).current!.id, '81');
    int opens() => server.log.where((l) => l.startsWith('/live/')).length;
    await until(t, () => opens() >= 4, 'a reconnect');
    await until(t, () => playing(t), 'playback after the drop');
    expect(server.openStreams, 1);

    await t.tap(find.text('Settings'));
    await wait(t, 400);
    await t.tap(find.byKey(const Key('autoNext')));
    await shot(t, '12-settings');
    expect(player(t).settings.autoNext, isFalse);
    await t.tap(find.text('Done'));
    await wait(t, 400);

    // The channel list in full screen closes with the mouse alone.
    await key(LogicalKeyboardKey.keyF);
    final list = find.byKey(const Key('channelList'));
    Future<void> openList() async {
      await mouse.moveTo(t.getCenter(find.byType(PlayerView)));
      await mouse.moveBy(const Offset(5, 5));
      await wait(t, 300);
      await t.tap(find.byTooltip('Channel list (L)'));
      await wait(t, 300);
      expect(list, findsOneWidget);
    }

    await key(LogicalKeyboardKey.keyS);
    await wait(t, 1500);
    expect(find.text('Dropped frames'), findsOneWidget);
    // The recorder is a debugging tool, off unless chosen in the settings.
    expect(find.textContaining('I see a stutter'), findsNothing);
    player(t).setStutterRecorder(true);
    await wait(t, 300);
    expect(find.textContaining('I see a stutter'), findsOneWidget);
    await key(LogicalKeyboardKey.keyX);
    await key(LogicalKeyboardKey.keyV);
    await key(LogicalKeyboardKey.keyB);
    expect(player(t).settings.smoothMotion, isFalse);
    await key(LogicalKeyboardKey.keyB);
    expect(player(t).settings.smoothMotion, isTrue);
    await wait(t, 2500);
    await shot(t, '14-info');
    await key(LogicalKeyboardKey.keyC);
    final copied = (await Clipboard.getData('text/plain'))!.text!;
    expect(copied, contains('STUTTER SEEN'));
    expect(copied, contains('blocked'));
    expect(copied, isNot(contains('demo')));
    expect(copied, isNot(contains('://')));
    await key(LogicalKeyboardKey.keyS);
    expect(find.text('Dropped frames'), findsNothing);
    await openList();
    await shot(t, '13-list');
    await t.tapAt(const Offset(300, 400));
    await wait(t, 500);
    expect(list, findsNothing, reason: 'clicking outside');
    expect(player(t).player.state.playing, isTrue);
    await openList();
    await t.tap(find.byTooltip('Close list'));
    await wait(t, 300);
    expect(list, findsNothing, reason: 'the close button');
    await openList();
    await t.tap(find.descendant(of: list, matching: find.text('Channel 121')));
    await wait(t, 300);
    expect(list, findsNothing, reason: 'choosing a channel');
    expect(player(t).current!.id, '121');
    expect(shell(t).mode, ViewMode.fullscreen);
    await until(t, () => playing(t), 'the chosen channel');
    await mouse.removePointer();
    await key(LogicalKeyboardKey.escape);
    expect(shell(t).mode, ViewMode.docked);

    // Typing must not trigger shortcuts.
    await until(
      t,
      () => shell(t).widget.session.catalogs.values.every((c) => c.all != null),
      'all lists',
    );
    await t.enterText(find.byKey(const Key('search')), 'channel 4999');
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await until(t, () => has(find.text('Channel 4999')), 'search result');
    expect(shell(t).mode, ViewMode.docked);
    await close(t);
  });

  testWidgets('movies: details, tracks, seek, resume after restart', (t) async {
    server.fullListDelay = const Duration(seconds: 2);
    addTearDown(() => server.fullListDelay = Duration.zero);
    await signIn(t);
    await t.tap(find.text('Movies'));
    await until(t, () => has(find.text('Movie 1')), 'movies');
    // The full list arriving must not blank what is already on screen.
    final movies = shell(t).widget.session.catalogs[Kind.movie]!;
    expect(movies.all, isNull);
    for (var after = 0; after < 10; after += movies.all == null ? 0 : 1) {
      expect(find.text('Movie 1'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 10));
    }
    await shot(t, '6-movies');
    await t.tap(find.text('Movie 1'));
    await until(t, () => has(find.textContaining('placeholder')), 'details');
    await t.tap(find.text('Play'));
    await until(t, () => playing(t), 'movie playback');
    expect(shell(t).mode, ViewMode.theatre);
    final tracks = player(t).player.state.tracks.audio;
    expect(tracks.map((a) => a.language), containsAll(['eng', 'fra']));
    await shot(t, '7-movie');

    player(t).seekTo(const Duration(seconds: 60));
    await until(
      t,
      () => player(t).player.state.position.inSeconds >= 61,
      'seek',
    );
    await player(t).stop();
    await wait(t, 300);
    await t.pumpWidget(const SizedBox());
    await wait(t, 2500);

    // A new start: signs in from the stored login, resumes where it stopped.
    await t.pumpWidget(IptvApp(key: UniqueKey(), root: root, store: store));
    await until(t, () => has(find.byType(Shell)), 'automatic sign-in');
    await t.tap(find.text('Movies'));
    await t.pump();
    await t.tap(find.text('Continue watching').hitTestable());
    await until(t, () => has(find.byType(PosterCard).hitTestable()), 'entry');
    await t.tap(find.byType(PosterCard).hitTestable().first);
    await until(t, () => playing(t), 'resume');
    expect(player(t).player.state.position.inSeconds, inInclusiveRange(58, 70));
    await player(t).stop();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('series: next episode plays by itself', (t) async {
    await signIn(t);
    await t.tap(find.text('Series'));
    await until(t, () => has(find.text('Show 1')), 'series');
    await t.tap(find.text('Show 1'));
    await until(t, () => has(find.text('S01E02 · Part 2')), 'episodes');
    await shot(t, '8-series');
    await t.tap(find.text('S01E01 · Part 1'));
    await until(t, () => playing(t), 'episode playback');
    player(t).seekTo(const Duration(seconds: 117));
    await until(t, () => player(t).nextIn != null, 'countdown');
    await shot(t, '9-next');
    await until(
      t,
      () => player(t).current!.id == '112' && playing(t),
      'episode 2',
    );
    // Stopping in the credits counts as watched: the series moves on.
    player(t).seekTo(const Duration(seconds: 116));
    await until(
      t,
      () => player(t).player.state.position.inSeconds >= 116,
      'seek to the credits',
    );
    final library = shell(t).widget.session.library;
    await player(t).stop();
    expect(library.continueWatching(Kind.series).single.playable.id, '113');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a dead channel ends in a message, not an endless spinner', (
    t,
  ) async {
    server.dead.add('1');
    await signIn(t);
    await until(t, () => has(find.text('Channel 1')), 'channels');
    await t.tap(find.text('Channel 1'));
    await until(
      t,
      () => has(find.textContaining('Reconnecting… try 2 of 5')),
      'the attempt count',
    );
    await shot(t, '10-reconnecting');
    await until(
      t,
      () => has(find.text('Channel 1 is not working right now.')),
      'the message',
      seconds: 60,
    );
    expect(find.byTooltip('Did not work last time'), findsOneWidget);
    await shot(t, '11-not-working');
    server.dead.clear();
    await t.tap(find.text('Try again'));
    await until(t, () => playing(t), 'playback after retry');
    expect(find.byTooltip('Did not work last time'), findsNothing);
    await close(t);
  });
}
