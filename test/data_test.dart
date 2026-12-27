import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv_app/api/models.dart';
import 'package:iptv_app/api/xtream.dart';
import 'package:iptv_app/data/catalog.dart';
import 'package:iptv_app/data/library.dart';
import 'package:iptv_app/data/settings.dart';

Playable episode(String id, String series) =>
    Playable(kind: PlayKind.episode, id: id, title: 'Show', seriesId: series);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('iptv_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('Library', () {
    test('survives a restart', () async {
      final file = File('${dir.path}/a/library.json');
      const channel = Item(kind: Kind.live, id: '1', name: 'One');
      final a = Library(file);
      await a.load();
      a
        ..toggleFavorite(channel)
        ..addRecent(channel)
        ..setProgress(
          episode('5', '9'),
          const Duration(minutes: 3),
          const Duration(minutes: 30),
        );
      await a.flush();

      final b = Library(file);
      await b.load();
      expect(b.isFavorite(channel), isTrue);
      expect(b.recents(Kind.live).single.name, 'One');
      expect(
        b.progressOf(episode('5', '9'))!.position,
        const Duration(minutes: 3),
      );
    });

    test('keeps an unreadable file aside', () async {
      final file = File('${dir.path}/library.json')..writeAsStringSync('{oops');
      await Library(file).load();
      expect(File('${file.path}.bad').readAsStringSync(), '{oops');
    });

    test('continue watching lists a series once, at its latest episode', () {
      final l = Library(File('${dir.path}/library.json'));
      const m = Duration(minutes: 1), h = Duration(hours: 1);
      l.setProgress(episode('1', 'a'), m, h);
      sleep(const Duration(milliseconds: 3));
      l.setProgress(episode('2', 'a'), m, h);
      expect(l.continueWatching(Kind.series).single.playable.id, '2');
      l.removeFromContinue(episode('2', 'a'));
      expect(l.continueWatching(Kind.series), isEmpty);
    });
  });

  test('Settings survive a restart, and a damaged file', () async {
    final file = File('${dir.path}/settings.json');
    final a = Settings(file)
      ..change((s) {
        s.volume = 40;
        s.picture = PictureSize.fill;
        s.autoNext = false;
        s.liveBuffer = 5;
        s.graphicsDecoding = false;
        s.stutterRecorder = true;
        s.smoothMotion = false;
      });
    await a.flush();
    final b = Settings(file);
    await b.load();
    expect(
      (
        b.volume,
        b.picture,
        b.autoNext,
        b.liveBuffer,
        b.graphicsDecoding,
        b.stutterRecorder,
        b.smoothMotion,
      ),
      (40, PictureSize.fill, false, 5, false, true, false),
    );
    file.writeAsStringSync('{"volume": "loud", "picture": 3');
    final c = Settings(file);
    await c.load();
    expect((c.volume, c.picture), (100, PictureSize.fit));
  });

  group('Catalog', () {
    var online = true;
    var calls = <String?>[];
    Catalog make() => Catalog(
      Kind.live,
      XtreamApi(
        const Credentials('http://h', 'u', 'p'),
        client: MockClient((r) async {
          final q = r.url.queryParameters;
          calls.add('${q['action']}/${q['category_id']}');
          if (!online) return http.Response('', 500);
          return http.Response(
            jsonEncode(
              q['action'] == 'get_live_categories'
                  ? [
                      {'category_id': 1, 'category_name': 'News'},
                    ]
                  : [
                      {
                        'stream_id': 1,
                        'name': 'City News HD',
                        'category_id': 1,
                      },
                    ],
            ),
            200,
          );
        }),
      ),
      dir,
    );
    setUp(() {
      online = true;
      calls = [];
    });

    test('starts from disk and does not reload while fresh', () async {
      await make().refresh();
      calls.clear();
      online = false;
      final c = make();
      await c.loadCached();
      await c.refresh();
      expect(c.all!.single.name, 'City News HD');
      expect(c.count('1'), 1);
      expect(calls, isEmpty);
    });

    test('keeps the old list when a refresh fails', () async {
      final c = make();
      await c.refresh();
      online = false;
      await c.refresh(force: true);
      expect(c.all, hasLength(1));
      expect(c.error, contains('500'));
      expect(c.loading, isFalse);
    });

    test('a category opens before the full list, and can be retried', () async {
      final c = make();
      online = false;
      await expectLater(c.category('1'), throwsA(isA<ApiException>()));
      online = true;
      expect(await c.category('1'), hasLength(1));
      expect(calls.last, 'get_live_streams/1');
    });
  });

  test('search matches all words in any order', () {
    const items = [
      Item(kind: Kind.live, id: '1', name: 'City News HD'),
      Item(kind: Kind.live, id: '2', name: 'City Sport'),
    ];
    expect(searchItems(items, 'news city').single.id, '1');
    expect(searchItems(items, 'city'), hasLength(2));
    expect(searchItems(items, 'x'), isEmpty);
  });
}
