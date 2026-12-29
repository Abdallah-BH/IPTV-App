// A stand-in Xtream server for development and tests. Needs ffmpeg.
//   dart run tool/mock_server.dart [port]      login: demo / demo
import 'dart:async';
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:typed_data';

/// Set before the first request to imitate a bigger provider.
var channelCount = 5000;
var movieCount = 20000;
var seriesCount = 3000;

class MockServer {
  MockServer._(this._http, this._media);

  final HttpServer _http;
  final Directory _media;
  final _encoders = <Process>{};
  final log = <String>[];

  /// Channel ids whose stream is cut after about two seconds, once each.
  final dropOnce = <String>{};

  /// Channel ids that always answer 404.
  final dead = <String>{};
  int openStreams = 0;

  /// Live video in which the picture stops for half a second now and then
  /// while the sound continues.
  bool pictureGaps = false;

  /// When set, live video has this many frames a second.
  double? liveRate;

  /// When set, live video arrives in chunks this far apart, as it does from
  /// providers that relay a segmented source.
  Duration? chunkEvery;

  /// How long the big, all-categories lists take.
  Duration fullListDelay = Duration.zero;

  int get port => _http.port;
  String get url => 'http://127.0.0.1:$port';

  static Future<MockServer> start({int port = 0}) async {
    final media = await Directory.systemTemp.createTemp('iptv_mock');
    Future<void> make(List<String> args) async {
      final r = await Process.run('ffmpeg', ['-v', 'error', '-y', ...args]);
      if (r.exitCode != 0) throw StateError('ffmpeg: ${r.stderr}');
    }

    await Future.wait([
      make([
        ...['-f', 'lavfi', '-i', 'testsrc2=s=640x360:r=25:d=10'],
        ...['-f', 'lavfi', '-i', 'sine=440:d=10'],
        ...['-c:v', 'libx264', '-preset', 'ultrafast', '-g', '25'],
        ...['-pix_fmt', 'yuv420p', '-c:a', 'ac3', '${media.path}/live.ts'],
      ]),
      make([
        ...['-f', 'lavfi', '-i', 'testsrc2=s=640x360:r=25:d=10'],
        ...['-f', 'lavfi', '-i', 'sine=440:d=10'],
        ...['-vf', "select='gte(mod(t,5),0.5)+lt(t,1)'", '-fps_mode', 'vfr'],
        ...['-c:v', 'libx264', '-preset', 'ultrafast', '-g', '25'],
        ...['-pix_fmt', 'yuv420p', '-c:a', 'ac3', '${media.path}/gaps.ts'],
      ]),
      make([
        ...['-f', 'lavfi', '-i', 'testsrc=s=640x360:r=24:d=120'],
        ...['-f', 'lavfi', '-i', 'sine=330:d=120'],
        ...['-f', 'lavfi', '-i', 'sine=550:d=120'],
        ...['-map', '0', '-map', '1', '-map', '2'],
        ...['-metadata:s:a:0', 'language=eng'],
        ...['-metadata:s:a:1', 'language=fra'],
        ...['-c:v', 'libx264', '-preset', 'ultrafast', '-g', '24'],
        ...['-pix_fmt', 'yuv420p', '-c:a', 'aac', '${media.path}/movie.mkv'],
      ]),
      for (var i = 0; i < 6; i++)
        make([
          ...['-f', 'lavfi', '-i'],
          'color=c=${['0x27566b', '0x7a4b2a', '0x4b3b78', '0x2f6b46', '0x7a2f45', '0x55606b'][i]}:s=200x300',
          ...['-frames:v', '1', '${media.path}/$i.png'],
        ]),
    ]);
    final server = MockServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, port),
      media,
    );
    server._http.autoCompress = true;
    server._http.listen((r) => unawaited(server._handle(r)));
    return server;
  }

  Future<void> stop() async {
    for (final p in _encoders.toList()) {
      p.kill();
    }
    await _http.close(force: true);
    await _media.delete(recursive: true);
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      final path = req.uri.pathSegments;
      log.add('${req.uri.path}?${req.uri.queryParameters['action'] ?? ''}');
      if (path.first == 'player_api.php') {
        final q = req.uri.queryParameters;
        if (q['category_id'] == null &&
            const [
              'get_live_streams',
              'get_vod_streams',
              'get_series',
            ].contains(q['action'])) {
          await Future<void>.delayed(fullListDelay);
        }
        _api(req);
      } else if (path.first == 'img') {
        final file = File('${_media.path}/${path.last}');
        req.response.headers.contentType = ContentType('image', 'png');
        await req.response.addStream(file.openRead());
      } else if (path.length == 4 && path[1] == 'demo' && path[2] == 'demo') {
        await (path.first == 'live' ? _live(req) : _file(req));
        return;
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    } on Exception {
      // The player hung up.
    }
  }

  Future<void> _live(HttpRequest req) async {
    final id = req.uri.pathSegments.last.split('.').first;
    if (dead.contains(id)) {
      req.response.statusCode = 404;
      return req.response.close();
    }
    final res = req.response
      ..bufferOutput = false
      ..headers.contentType = ContentType('video', 'mp2t');
    final p = await Process.start('ffmpeg', [
      ...['-v', 'quiet', '-re'],
      if (liveRate case final rate?) ...[
        ...['-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=$rate'],
        ...['-c:v', 'libx264', '-preset', 'ultrafast', '-tune', 'zerolatency'],
        ...['-g', '30', '-pix_fmt', 'yuv420p'],
      ] else ...[
        ...['-stream_loop', '-1'],
        ...['-i', '${_media.path}/${pictureGaps ? 'gaps' : 'live'}.ts'],
        ...['-c', 'copy'],
      ],
      ...['-f', 'mpegts', '-'],
    ]);
    _encoders.add(p);
    openStreams++;
    if (dropOnce.remove(id)) Timer(const Duration(seconds: 2), p.kill);
    unawaited(res.done.then((_) => p.kill(), onError: (_) => p.kill()));
    try {
      final every = chunkEvery;
      await res.addStream(every == null ? p.stdout : _chunks(p.stdout, every));
      await res.close();
    } finally {
      p.kill();
      _encoders.remove(p);
      openStreams--;
    }
  }

  static Stream<List<int>> _chunks(Stream<List<int>> source, Duration every) {
    final out = StreamController<List<int>>();
    final held = BytesBuilder(copy: false);
    // By turns a little early and a little late, like a real network.
    final jitter = every ~/ 8;
    late Timer timer;
    void next(int n) =>
        timer = Timer(every + (n.isEven ? -jitter : jitter), () {
          out.add(held.takeBytes());
          next(n + 1);
        });
    next(0);
    final sub = source.listen(
      held.add,
      onDone: () {
        timer.cancel();
        out
          ..add(held.takeBytes())
          ..close();
      },
    );
    out.onCancel = () {
      timer.cancel();
      return sub.cancel();
    };
    return out.stream;
  }

  Future<void> _file(HttpRequest req) async {
    final file = File('${_media.path}/movie.mkv');
    final size = await file.length();
    final m = RegExp(r'bytes=(\d+)-(\d*)')
        .firstMatch(req.headers.value('range') ?? '');
    final from = m == null ? 0 : int.parse(m[1]!);
    final to = m == null || m[2]!.isEmpty ? size - 1 : int.parse(m[2]!);
    final res = req.response;
    res.headers
      ..set('accept-ranges', 'bytes')
      ..contentType = ContentType('video', 'x-matroska')
      ..contentLength = to - from + 1;
    if (m != null) {
      res.statusCode = 206;
      res.headers.set('content-range', 'bytes $from-$to/$size');
    }
    await res.addStream(file.openRead(from, to + 1));
    await res.close();
  }

  void _api(HttpRequest req) {
    final q = req.uri.queryParameters;
    final ok = q['username'] == 'demo' && q['password'] == 'demo';
    final cat = q['category_id'];
    List<Map<String, Object?>> only(Iterable<Map<String, Object?>> rows) =>
        rows.where((r) => cat == null || r['category_id'] == cat).toList();
    List<Map<String, String>> cats(String name, int n) => [
      for (var i = 0; i < n; i++)
        {'category_id': '${i + 1}', 'category_name': '$name ${i + 1}'},
    ];
    final Object body = !ok
        ? {
            'user_info': {'auth': 0},
          }
        : switch (q['action']) {
            null => {
              'user_info': {
                'auth': 1,
                'status': 'Active',
                'exp_date': '1893456000',
                'max_connections': '1',
                'allowed_output_formats': ['ts'],
              },
            },
            'get_live_categories' => cats('Channels', 40),
            'get_vod_categories' => cats('Movies', 30),
            'get_series_categories' => cats('Shows', 20),
            'get_live_streams' => only([
              for (var i = 1; i <= channelCount; i++)
                {
                  'stream_id': i,
                  'name': 'Channel $i',
                  'stream_icon': '$url/img/${i % 6}.png',
                  'category_id': '${(i - 1) % 40 + 1}',
                },
              for (final (i, name) in [
                'Channel 41 FHD',
                'UK: Channel 41 ⁴ᴷ',
              ].indexed)
                {
                  'stream_id': 900001 + i,
                  'name': name,
                  'stream_icon': '',
                  'category_id': '${i + 2}',
                },
            ]),
            'get_vod_streams' => only([
              for (var i = 1; i <= movieCount; i++)
                {
                  'stream_id': i,
                  'name': 'Movie $i',
                  'stream_icon': '$url/img/${i % 6}.png',
                  'category_id': '${(i - 1) % 30 + 1}',
                  'container_extension': 'mkv',
                  'rating': i % 10,
                  'year': '${1990 + i % 35}',
                },
            ]),
            'get_series' => only([
              for (var i = 1; i <= seriesCount; i++)
                {
                  'series_id': i,
                  'name': 'Show $i',
                  'cover': '$url/img/${i % 6}.png',
                  'category_id': '${(i - 1) % 20 + 1}',
                  'rating': '${i % 10}',
                },
            ]),
            'get_vod_info' => {
              'info': {
                'plot': 'A placeholder description for testing the layout.',
                'genre': 'Drama',
                'duration': '00:02:00',
              },
            },
            'get_series_info' => {
              'info': {
                'name': 'Show ${q['series_id']}',
                'cover': '$url/img/1.png',
                'plot': 'A placeholder description for testing the layout.',
              },
              'episodes': {
                for (var s = 1; s <= 2; s++)
                  '$s': [
                    for (var e = 1; e <= 6; e++)
                      {
                        'id': '${q['series_id']}$s$e',
                        'episode_num': e,
                        'season': s,
                        'title': 'Part $e',
                        'container_extension': 'mkv',
                      },
                  ],
              },
            },
            _ => <Object>[],
          };
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
  }
}

Future<void> main(List<String> args) async {
  final server = await MockServer.start(
    port: args.isEmpty ? 8899 : int.parse(args.first),
  );
  stdout.writeln('Mock server on ${server.url}  (demo / demo)');
}
