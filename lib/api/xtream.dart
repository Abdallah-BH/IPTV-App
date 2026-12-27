import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';

const userAgent = 'IPTVApp/1.0';

/// An error whose message is safe to show: it never contains a request URL,
/// because Xtream URLs carry the username and password.
class ApiException implements Exception {
  const ApiException(this.message, {this.rejected = false});
  final String message;

  /// True when the server answered and refused the login itself.
  final bool rejected;
  @override
  String toString() => message;
}

class Credentials {
  const Credentials(this.server, this.username, this.password);

  /// Accepts what people actually paste: a bare `host:port`, a trailing slash
  /// or `player_api.php`, or a whole `get.php?username=..&password=..` link,
  /// in which case the link's own login fills any blank field.
  factory Credentials.parse(String url, String username, String password) {
    var text = url.trim();
    if (text.isEmpty) throw const ApiException('Enter the server URL.');
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        uri.host.isEmpty ||
        !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const ApiException('That server URL is not valid.');
    }
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty && segments.last.endsWith('.php')) {
      segments.removeLast();
    }
    var user = username.trim();
    var pass = password.trim();
    if (user.isEmpty) user = uri.queryParameters['username'] ?? '';
    if (pass.isEmpty) pass = uri.queryParameters['password'] ?? '';
    if (user.isEmpty || pass.isEmpty) {
      throw const ApiException('Enter your username and password.');
    }
    final base = Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      pathSegments: segments.isEmpty ? null : segments,
    );
    return Credentials(base.toString(), user, pass);
  }

  final String server;
  final String username;
  final String password;

  String toJson() => jsonEncode([server, username, password]);
  static Credentials fromJson(String s) {
    final j = jsonDecode(s) as List;
    return Credentials(j[0] as String, j[1] as String, j[2] as String);
  }
}

class XtreamApi {
  XtreamApi(this.credentials, {http.Client? client})
    : _client = client ?? http.Client();

  final Credentials credentials;
  final http.Client _client;

  void close() => _client.close();

  Future<Account> login() =>
      _get({}, parseAccount, timeout: const Duration(seconds: 20));

  Future<List<Category>> categories(Kind kind) => _get({
    'action': switch (kind) {
      Kind.live => 'get_live_categories',
      Kind.movie => 'get_vod_categories',
      Kind.series => 'get_series_categories',
    },
  }, parseCategories);

  /// All items of [kind], or only those in [categoryId].
  Future<List<Item>> items(Kind kind, {String? categoryId}) => _get(
    {
      'action': switch (kind) {
        Kind.live => 'get_live_streams',
        Kind.movie => 'get_vod_streams',
        Kind.series => 'get_series',
      },
      'category_id': ?categoryId,
    },
    switch (kind) {
      Kind.live => parseLive,
      Kind.movie => parseMovies,
      Kind.series => parseSeries,
    },
    timeout: const Duration(minutes: 3),
  );

  Future<Details> details(Item item) => item.kind == Kind.series
      ? seriesDetails(item.id)
      : _get({'action': 'get_vod_info', 'vod_id': item.id}, parseMovieInfo);

  Future<Details> seriesDetails(String id) =>
      _get({'action': 'get_series_info', 'series_id': id}, _seriesParser(id));

  /// Static so the closure sent to the parsing isolate holds only [id].
  static Details Function(Object?) _seriesParser(String id) =>
      (j) => parseSeriesInfo(j, id);

  String streamUrl(Playable p, {String liveFormat = 'ts'}) {
    final folder = switch (p.kind) {
      PlayKind.live => 'live',
      PlayKind.movie => 'movie',
      PlayKind.episode => 'series',
    };
    final ext = p.isLive ? liveFormat : (p.ext.isEmpty ? 'mp4' : p.ext);
    final user = Uri.encodeComponent(credentials.username);
    final pass = Uri.encodeComponent(credentials.password);
    return '${credentials.server}/$folder/$user/$pass/${p.id}.$ext';
  }

  Future<T> _get<T>(
    Map<String, String> query,
    T Function(Object?) parse, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final uri = Uri.parse('${credentials.server}/player_api.php').replace(
      queryParameters: {
        'username': credentials.username,
        'password': credentials.password,
        ...query,
      },
    );
    final http.Response res;
    try {
      res = await _client
          .get(uri, headers: {'User-Agent': userAgent})
          .timeout(timeout);
    } on TimeoutException {
      throw const ApiException('The server took too long to answer.');
    } on HandshakeException {
      throw const ApiException(
        'Secure connection failed. Try http:// instead of https://.',
      );
    } on Exception {
      throw const ApiException(
        'Could not reach the server. Check the URL and your connection.',
      );
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const ApiException(
        'The server refused this login.',
        rejected: true,
      );
    }
    if (res.statusCode != 200) {
      throw ApiException('The server answered with error ${res.statusCode}.');
    }
    return decodeInBackground(res.bodyBytes, parse);
  }
}

/// Catalogs can be tens of megabytes, so JSON never touches the UI thread.
Future<T> decodeInBackground<T>(
  Uint8List bytes,
  T Function(Object?) parse,
) async {
  try {
    return await Isolate.run(
      () => parse(jsonDecode(utf8.decode(bytes, allowMalformed: true))),
    );
  } on FormatException {
    throw const ApiException(
      'The server sent an unexpected answer. Check the URL.',
    );
  }
}

// Panels disagree on types: ids come as int or string, empty objects as [],
// missing values as null. Every read goes through these helpers.
String _s(Object? v) => v == null ? '' : v.toString().trim();
Map<String, dynamic> _m(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const {};
Iterable<Map<String, dynamic>> _rows(Object? v) =>
    (v is List ? v : (v is Map ? v.values : const []))
        .whereType<Map<dynamic, dynamic>>()
        .map((e) => e.cast<String, dynamic>());

List<String> _cats(Map<String, dynamic> r) {
  final ids = <String>{_s(r['category_id'])};
  final more = r['category_ids'];
  if (more is List) ids.addAll(more.map(_s));
  ids.remove('');
  return ids.toList();
}

Account parseAccount(Object? json) {
  final info = _m(_m(json)['user_info']);
  if (info.isEmpty) {
    throw const ApiException(
      'This does not look like an Xtream server. Check the URL.',
    );
  }
  if (_s(info['auth']) != '1') {
    throw const ApiException('Wrong username or password.', rejected: true);
  }
  final status = _s(info['status']);
  if (const ['expired', 'banned', 'disabled'].contains(status.toLowerCase())) {
    throw ApiException(
      'This account is ${status.toLowerCase()}. Contact your provider.',
      rejected: true,
    );
  }
  final exp = int.tryParse(_s(info['exp_date']));
  final formats = info['allowed_output_formats'];
  return Account(
    status: status,
    expires: exp == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(exp * 1000),
    maxConnections: _s(info['max_connections']),
    formats: formats is List ? formats.map(_s).toList() : const [],
  );
}

List<Category> parseCategories(Object? json) => [
  for (final r in _rows(json))
    if (_s(r['category_id']).isNotEmpty)
      Category(_s(r['category_id']), _s(r['category_name'])),
];

List<Item> parseLive(Object? json) => [
  for (final r in _rows(json))
    if (_s(r['stream_id']).isNotEmpty)
      Item(
        kind: Kind.live,
        id: _s(r['stream_id']),
        name: _s(r['name']),
        image: _s(r['stream_icon']),
        categoryIds: _cats(r),
      ),
];

List<Item> parseMovies(Object? json) => [
  for (final r in _rows(json))
    if (_s(r['stream_id']).isNotEmpty)
      Item(
        kind: Kind.movie,
        id: _s(r['stream_id']),
        name: _s(r['name']),
        image: _s(r['stream_icon']),
        categoryIds: _cats(r),
        ext: _s(r['container_extension']),
        rating: _rating(r['rating']),
        year: _year(r['year']),
      ),
];

List<Item> parseSeries(Object? json) => [
  for (final r in _rows(json))
    if (_s(r['series_id']).isNotEmpty)
      Item(
        kind: Kind.series,
        id: _s(r['series_id']),
        name: _s(r['name']),
        image: _s(r['cover']),
        categoryIds: _cats(r),
        rating: _rating(r['rating']),
        year: _year(r['releaseDate'] ?? r['release_date'] ?? r['year']),
      ),
];

String _rating(Object? v) {
  final n = double.tryParse(_s(v));
  return n == null || n <= 0 ? '' : n.toStringAsFixed(1);
}

String _year(Object? v) => RegExp(r'(19|20)\d\d').stringMatch(_s(v)) ?? '';

String _backdrop(Map<String, dynamic> info) {
  final b = info['backdrop_path'];
  return b is List ? (b.isEmpty ? '' : _s(b.first)) : _s(b);
}

Details parseMovieInfo(Object? json) {
  final info = _m(_m(json)['info']);
  return Details(
    plot: _s(info['plot'] ?? info['description']),
    genre: _s(info['genre']),
    cast: _s(info['cast'] ?? info['actors']),
    director: _s(info['director']),
    duration: _s(info['duration']),
    image: _backdrop(info),
  );
}

Details parseSeriesInfo(Object? json, String seriesId) {
  final root = _m(json);
  final info = _m(root['info']);
  final series = _s(info['name']);
  final cover = _s(info['cover']);
  final raw = root['episodes'];

  // Usually {"1": [...], "2": [...]}; some panels send [[...], [...]].
  final rows = <Map<String, dynamic>>[];
  final seasonOf = <int>[];
  void add(Object? list, int fallback) {
    for (final e in _rows(list)) {
      rows.add(e);
      seasonOf.add(int.tryParse(_s(e['season'])) ?? fallback);
    }
  }

  if (raw is Map) {
    raw.forEach((k, v) => add(v, int.tryParse(_s(k)) ?? 0));
  } else if (raw is List) {
    for (var i = 0; i < raw.length; i++) {
      add(raw[i], i + 1);
    }
  }

  final seasons = <int, List<(int, Playable)>>{};
  for (var i = 0; i < rows.length; i++) {
    final e = rows[i];
    final id = _s(e['id']);
    if (id.isEmpty) continue;
    final s = seasonOf[i];
    final n = int.tryParse(_s(e['episode_num'])) ?? 0;
    final code =
        'S${s.toString().padLeft(2, '0')}E${n.toString().padLeft(2, '0')}';
    final title = _s(e['title']);
    final still = _s(_m(e['info'])['movie_image']);
    (seasons[s] ??= []).add((
      n,
      Playable(
        kind: PlayKind.episode,
        id: id,
        title: series.isEmpty ? title : series,
        subtitle: title.isEmpty || title == series ? code : '$code · $title',
        image: still.isEmpty ? cover : still,
        ext: _s(e['container_extension']),
        seriesId: seriesId,
      ),
    ));
  }
  final numbers = seasons.keys.toList()..sort();
  return Details(
    plot: _s(info['plot']),
    genre: _s(info['genre']),
    cast: _s(info['cast']),
    director: _s(info['director']),
    image: _backdrop(info),
    seasons: [
      for (final n in numbers)
        Season(n, [
          for (final (_, p)
              in seasons[n]!..sort((a, b) => a.$1.compareTo(b.$1)))
            p,
        ]),
    ],
  );
}
