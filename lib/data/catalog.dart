import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' hide Category;
import 'package:path/path.dart' as p;

import '../api/models.dart';
import '../api/xtream.dart';
import 'library.dart';

typedef _Snapshot = ({List<Category> categories, List<Item> items});

/// One of Live / Movies / Series.
///
/// Shows the copy saved on disk at once, then refreshes it. With no copy, the
/// category names come first (small and quick) and the full list follows in the
/// background; opening a category before that finishes fetches just that one.
class Catalog extends ChangeNotifier {
  Catalog(this.kind, this._api, Directory dir)
    : _file = File(p.join(dir.path, '${kind.name}.json'));

  static const maxAge = Duration(hours: 12);

  final Kind kind;
  final XtreamApi _api;
  final File _file;

  List<Category> categories = const [];
  List<Item>? all;
  String? error;
  bool loading = false;
  Map<String, List<Item>> _byCategory = {};
  final Map<String, Future<List<Item>>> _single = {};
  bool _disposed = false;

  /// Number of items in a category, once known.
  int? count(String categoryId) =>
      all == null ? null : (_byCategory[categoryId]?.length ?? 0);

  Future<void> loadCached() async {
    try {
      final path = _file.path;
      final snap = await Isolate.run(() => _readSnapshot(path));
      _apply(snap.categories, snap.items);
    } catch (_) {
      // Missing or unreadable: it is only a cache.
    }
  }

  Future<bool> get _fresh async {
    if (all == null) return false;
    try {
      return DateTime.now().difference(await _file.lastModified()) < maxAge;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> refresh({bool force = false}) async {
    if (loading || (!force && await _fresh)) return;
    loading = true;
    error = null;
    _notify();
    try {
      final cats = await _api.categories(kind);
      if (all == null) {
        categories = cats;
        _notify();
      }
      final items = await _api.items(kind);
      _apply(cats, items);
      final path = _file.path;
      final data = await _encode(cats, items);
      await writeAtomically(File(path), data);
    } on ApiException catch (e) {
      error = e.message;
    } finally {
      loading = false;
      _notify();
    }
  }

  /// A category's items without waiting, once the full list is in.
  List<Item>? loadedCategory(String id) =>
      all == null ? null : (_byCategory[id] ?? const []);

  Future<List<Item>> category(String id) {
    final loaded = loadedCategory(id);
    if (loaded != null) return Future.value(loaded);
    return _single[id] ??= _api.items(kind, categoryId: id).onError((
      Object e,
      StackTrace s,
    ) {
      _single.remove(id);
      return Future<List<Item>>.error(e, s);
    });
  }

  void _apply(List<Category> cats, List<Item> items) {
    categories = cats;
    all = items;
    final map = <String, List<Item>>{};
    for (final i in items) {
      for (final c in i.categoryIds) {
        (map[c] ??= []).add(i);
      }
    }
    _byCategory = map;
    _single.clear();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

// Top level, so the isolate closures capture data only and not the Catalog.
_Snapshot _readSnapshot(String path) {
  final j = jsonDecode(File(path).readAsStringSync()) as List;
  return (
    categories: [for (final c in j[0] as List) Category.fromJson(c as List)],
    items: [for (final i in j[1] as List) Item.fromJson(i as List)],
  );
}

Future<String> _encode(List<Category> cats, List<Item> items) =>
    Isolate.run(() => jsonEncode([cats, items]));

/// Items whose name contains every word of [query], in any order.
List<Item> searchItems(List<Item> items, String query) {
  final words = query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return items;
  return items.where((i) {
    final name = i.name.toLowerCase();
    return words.every(name.contains);
  }).toList();
}
