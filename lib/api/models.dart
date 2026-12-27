/// The three kinds of content an Xtream account offers.
enum Kind { live, movie, series }

class Category {
  const Category(this.id, this.name);
  final String id;
  final String name;

  List<Object?> toJson() => [id, name];
  static Category fromJson(List<dynamic> j) =>
      Category(j[0] as String, j[1] as String);
}

/// A channel, movie or series as it appears in a catalog list.
class Item {
  const Item({
    required this.kind,
    required this.id,
    required this.name,
    this.image = '',
    this.categoryIds = const [],
    this.ext = '',
    this.rating = '',
    this.year = '',
  });

  final Kind kind;
  final String id;
  final String name;
  final String image;
  final List<String> categoryIds;

  /// Container extension, movies only.
  final String ext;
  final String rating;
  final String year;

  // Positional, because catalogs can hold 100k+ entries.
  List<Object?> toJson() => [
    kind.index,
    id,
    name,
    image,
    categoryIds,
    ext,
    rating,
    year,
  ];

  static Item fromJson(List<dynamic> j) => Item(
    kind: Kind.values[j[0] as int],
    id: j[1] as String,
    name: j[2] as String,
    image: j[3] as String,
    categoryIds: (j[4] as List).cast<String>(),
    ext: j[5] as String,
    rating: j[6] as String,
    year: j[7] as String,
  );
}

enum PlayKind { live, movie, episode }

/// Something the player can open.
class Playable {
  const Playable({
    required this.kind,
    required this.id,
    required this.title,
    this.subtitle = '',
    this.image = '',
    this.ext = '',
    this.seriesId = '',
  });

  factory Playable.fromItem(Item i) {
    assert(i.kind != Kind.series, 'play an episode, not a series');
    return Playable(
      kind: i.kind == Kind.live ? PlayKind.live : PlayKind.movie,
      id: i.id,
      title: i.name,
      image: i.image,
      ext: i.ext,
    );
  }

  final PlayKind kind;
  final String id;
  final String title;
  final String subtitle;
  final String image;
  final String ext;
  final String seriesId;

  bool get isLive => kind == PlayKind.live;
  String get key => '${kind.name}:$id';

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'image': image,
    'ext': ext,
    'seriesId': seriesId,
  };

  static Playable fromJson(Map<String, dynamic> j) => Playable(
    kind: PlayKind.values.byName(j['kind'] as String),
    id: j['id'] as String,
    title: j['title'] as String,
    subtitle: j['subtitle'] as String,
    image: j['image'] as String,
    ext: j['ext'] as String,
    seriesId: j['seriesId'] as String,
  );
}

class Season {
  const Season(this.number, this.episodes);
  final int number;
  final List<Playable> episodes;
}

/// Details page content for a movie or series.
class Details {
  const Details({
    this.plot = '',
    this.genre = '',
    this.cast = '',
    this.director = '',
    this.duration = '',
    this.image = '',
    this.seasons = const [],
  });

  final String plot;
  final String genre;
  final String cast;
  final String director;
  final String duration;
  final String image;
  final List<Season> seasons;

  List<Playable> get episodes => [for (final s in seasons) ...s.episodes];
}

class Account {
  const Account({
    this.status = '',
    this.expires,
    this.maxConnections = '',
    this.formats = const [],
  });

  final String status;
  final DateTime? expires;
  final String maxConnections;

  /// Live output formats the server allows, e.g. `ts`, `m3u8`.
  final List<String> formats;
}
