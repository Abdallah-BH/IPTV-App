import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv_app/api/models.dart';
import 'package:iptv_app/api/xtream.dart';

void main() {
  group('Credentials.parse', () {
    test('adds a scheme and drops trailing parts', () {
      for (final url in [
        'tv.example:8080',
        'http://tv.example:8080/',
        ' http://tv.example:8080/player_api.php ',
      ]) {
        expect(
          Credentials.parse(url, 'u', 'p').server,
          'http://tv.example:8080',
        );
      }
    });

    test('keeps https and a sub-path', () {
      expect(
        Credentials.parse('https://tv.example/panel/', 'u', 'p').server,
        'https://tv.example/panel',
      );
    });

    test('reads the login from a playlist link', () {
      final c = Credentials.parse(
        'http://tv.example/get.php?username=ann&password=s3&type=m3u',
        '',
        '',
      );
      expect(
        (c.server, c.username, c.password),
        ('http://tv.example', 'ann', 's3'),
      );
    });

    test('rejects missing or invalid input', () {
      expect(
        () => Credentials.parse('', 'u', 'p'),
        throwsA(isA<ApiException>()),
      );
      expect(
        () => Credentials.parse('ftp://x', 'u', 'p'),
        throwsA(isA<ApiException>()),
      );
      expect(
        () => Credentials.parse('tv.example', 'u', ''),
        throwsA(isA<ApiException>()),
      );
    });
  });

  test('stream URLs escape the login and pick the right folder', () {
    final api = XtreamApi(const Credentials('http://h:1', 'a b', 'p/w'));
    const live = Playable(kind: PlayKind.live, id: '7', title: '');
    const ep = Playable(kind: PlayKind.episode, id: '9', title: '', ext: 'mkv');
    expect(api.streamUrl(live), 'http://h:1/live/a%20b/p%2Fw/7.ts');
    expect(api.streamUrl(ep), 'http://h:1/series/a%20b/p%2Fw/9.mkv');
  });

  test('accepts mixed types and skips broken rows', () {
    final items = parseLive([
      {'stream_id': 5, 'name': 'One', 'category_id': 3},
      {
        'stream_id': '6',
        'name': null,
        'category_id': '3',
        'category_ids': [3, 4],
      },
      {'name': 'no id'},
      'junk',
    ]);
    expect(items.map((i) => i.id), ['5', '6']);
    expect(items[1].categoryIds, ['3', '4']);
    expect(parseCategories(null), isEmpty);
    expect(parseMovieInfo({'info': <Object>[]}).plot, '');
  });

  test('episodes parse from both shapes, in order', () {
    Map<String, Object> ep(int id, int n, int s) => {
      'id': id,
      'episode_num': n,
      'season': s,
      'title': 'T$n',
    };
    final asMap = parseSeriesInfo({
      'info': {'name': 'Show'},
      'episodes': {
        '2': [ep(3, 1, 2)],
        '1': [ep(2, 2, 1), ep(1, 1, 1)],
      },
    }, '42');
    final asList = parseSeriesInfo({
      'info': {'name': 'Show'},
      'episodes': [
        [ep(1, 1, 1), ep(2, 2, 1)],
        [ep(3, 1, 2)],
      ],
    }, '42');
    for (final d in [asMap, asList]) {
      expect(d.episodes.map((e) => e.id), ['1', '2', '3']);
      expect(d.episodes.first.subtitle, 'S01E01 · T1');
      expect(d.episodes.first.seriesId, '42');
    }
  });

  group('login', () {
    Future<Account> login(int code, Object body) => XtreamApi(
      const Credentials('http://h', 'secretuser', 'secretpass'),
      client: MockClient(
        (_) async =>
            http.Response(body is String ? body : jsonEncode(body), code),
      ),
    ).login();

    test('works', () async {
      final a = await login(200, {
        'user_info': {'auth': 1, 'status': 'Active', 'exp_date': '1893456000'},
      });
      expect(a.status, 'Active');
      expect(a.expires!.toUtc().year, 2030);
    });

    test('explains failures without leaking the login', () async {
      for (final (code, body) in <(int, Object)>[
        (403, ''),
        (500, ''),
        (200, '<html>'),
        (200, <Object>[]),
        (
          200,
          {
            'user_info': {'auth': 0},
          },
        ),
        (
          200,
          {
            'user_info': {'auth': 1, 'status': 'Expired'},
          },
        ),
      ]) {
        await expectLater(
          login(code, body),
          throwsA(
            isA<ApiException>().having(
              (e) => e.message,
              'message',
              isNot(contains('secret')),
            ),
          ),
        );
      }
    });
  });
}
