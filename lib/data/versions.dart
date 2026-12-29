import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../player/player_model.dart';
import 'catalog.dart';

/// What a channel is called apart from its quality, and the prefix, often a
/// country, that it is listed under. Null when nothing is left to compare.
({String name, String prefix})? channelIdentity(String title) {
  var s = String.fromCharCodes(title.runes.map((r) => _raised[r] ?? r))
      .toLowerCase();
  final plain = s.replaceAll(_quality, ' ');
  // "Raw" says how a stream was made, but it can also be the name of a show.
  s = plain == s ? s : plain.replaceAll(_raw, ' ');
  var prefix = '';
  if (_prefix.firstMatch(s) case final m?) {
    prefix = m[1]!;
    s = s.substring(m.end);
  }
  final name = s.replaceAll(_separators, '');
  return name.contains(_letter) ? (name: name, prefix: prefix) : null;
}

final _quality = RegExp(
  r'(?<![\p{L}\p{N}])(?:8k|4k|2k|uhd|qhd|fhd|hd|sd|hq|lq|'
  r'(?:ultra|full)[ -]?hd|(?:4320|3840|2160|1440|1080|720|576|480|360)[pi]?|'
  r'hdr(?:10)?|hevc|avc|[hx][. ]?26[45]|(?:25|30|50|60) ?fps|vip|backup)'
  r'(?![\p{L}\p{N}])',
  unicode: true,
);
final _raw = RegExp(r'\braw\b');
final _prefix = RegExp(
  r'^[\s|:\[(\-]*([a-z]{2,3})\s*(?:[:|\])]|\s-\s)',
  unicode: true,
);
// All but "+", as in Canal+ and Film +1.
final _separators = RegExp(r'[^\p{L}\p{M}\p{N}+]', unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);

/// Raised letters, which many providers use for the quality: ᵁᴴᴰ, ⁴ᴷ.
final _raised = {
  for (final (from, to) in [
    ...[('ᵁ', 'U'), ('ᵘ', 'U'), ('ᶠ', 'F'), ('ꟳ', 'F'), ('ᴴ', 'H')],
    ...[('ʰ', 'H'), ('ᴰ', 'D'), ('ᵈ', 'D'), ('ˢ', 'S'), ('ᴷ', 'K')],
    ...[('ᵏ', 'K'), ('ᴿ', 'R'), ('ᴬ', 'A'), ('ᵂ', 'W'), ('ᴱ', 'E')],
    ...[('ⱽ', 'V'), ('ᶜ', 'C'), ('ᴵ', 'I'), ('ᴾ', 'P'), ('ᵖ', 'P')],
    ...[('⁰', '0'), ('²', '2'), ('⁴', '4'), ('⁵', '5'), ('⁶', '6'), ('⁸', '8')],
  ])
    from.runes.single: to.runes.single,
};

typedef Version = ({Item item, String category});

/// The channels that show the same as the one being watched, itself included.
class Versions extends ChangeNotifier {
  Versions(this._catalog, this._player) {
    _catalog.addListener(_check);
    _player.addListener(_check);
    _check();
  }

  final Catalog _catalog;
  final PlayerModel _player;

  List<Item>? _items;
  String? _key;
  Map<String, List<int>>? _index;
  bool _disposed = false;

  /// Empty when there is nothing to choose between.
  List<Version> list = const [];

  void _check() {
    final now = _player.current;
    final all = _catalog.all;
    // Only worked out once a channel plays, and again for a new list.
    if (now != null && now.isLive && all != null && !identical(all, _items)) {
      _items = all;
      _index = null;
      _key = null;
      unawaited(_build(all));
    }
    if (_index == null || now?.key == _key) return;
    _key = now?.key;
    list = now != null && now.isLive ? _find(now) : const [];
    notifyListeners();
  }

  Future<void> _build(List<Item> items) async {
    // Tens of thousands of names; here it would hold up the picture.
    final names = [for (final i in items) i.name];
    final index = await _indexOf(names);
    if (_disposed || !identical(items, _items)) return;
    _index = index;
    _check();
  }

  // Static, so that the closure takes nothing but the names along.
  static Future<Map<String, List<int>>> _indexOf(List<String> names) =>
      Isolate.run(() {
        final index = <String, List<int>>{};
        for (var i = 0; i < names.length; i++) {
          final id = channelIdentity(names[i]);
          if (id != null) (index[id.name] ??= []).add(i);
        }
        return index;
      });

  List<Version> _find(Playable now) {
    final id = channelIdentity(now.title);
    final found = [for (final i in _index![id?.name] ?? <int>[]) _items![i]];
    if (id == null || !found.any((i) => i.id != now.id)) return const [];
    final categories = {for (final c in _catalog.categories) c.id: c.name};
    Version version(Item i) =>
        (item: i, category: categories[i.categoryIds.firstOrNull] ?? '');
    // The same country first; a namesake from another may be another channel.
    bool same(Item i) => channelIdentity(i.name)!.prefix == id.prefix;
    return [
      for (final i in found)
        if (same(i)) version(i),
      for (final i in found)
        if (!same(i)) version(i),
    ];
  }

  @override
  void dispose() {
    _disposed = true;
    _catalog.removeListener(_check);
    _player.removeListener(_check);
    super.dispose();
  }
}
