import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../api/models.dart';

class Progress {
  const Progress(this.playable, this.position, this.duration, this.updated);
  final Playable playable;
  final Duration position;
  final Duration duration;
  final DateTime updated;

  double get fraction => duration == Duration.zero
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1);
}

/// Favorites, recents and watch progress of one account, kept in one file.
class Library extends ChangeNotifier {
  Library(this._file);

  final File _file;
  static const _maxRecents = 60;

  final Map<Kind, Map<String, Item>> _favorites = {
    for (final k in Kind.values) k: {},
  };
  final Map<Kind, List<Item>> _recents = {for (final k in Kind.values) k: []};
  final Map<String, Progress> _progress = {};
  Timer? _timer;
  Future<void> _writing = Future.value();

  Future<void> load() async {
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      for (final k in Kind.values) {
        for (final i in (j['favorites'] as Map)[k.name] as List) {
          final item = Item.fromJson(i as List);
          _favorites[k]![item.id] = item;
        }
        _recents[k]!.addAll([
          for (final i in (j['recents'] as Map)[k.name] as List)
            Item.fromJson(i as List),
        ]);
      }
      for (final e in j['progress'] as List) {
        final m = e as Map<String, dynamic>;
        final play = Playable.fromJson(m['item'] as Map<String, dynamic>);
        _progress[play.key] = Progress(
          play,
          Duration(seconds: m['pos'] as int),
          Duration(seconds: m['dur'] as int),
          DateTime.fromMillisecondsSinceEpoch(m['at'] as int),
        );
      }
    } on PathNotFoundException {
      // First run for this account.
    } catch (_) {
      // Unreadable: keep a copy instead of silently overwriting it.
      try {
        await _file.rename('${_file.path}.bad');
      } on FileSystemException {
        // Nothing more to save.
      }
    }
    notifyListeners();
  }

  List<Item> favorites(Kind k) => _favorites[k]!.values.toList();
  bool isFavorite(Item i) => _favorites[i.kind]!.containsKey(i.id);

  void toggleFavorite(Item i) {
    final map = _favorites[i.kind]!;
    if (map.remove(i.id) == null) map[i.id] = i;
    _changed();
  }

  List<Item> recents(Kind k) => List.of(_recents[k]!);

  void addRecent(Item i) {
    final list = _recents[i.kind]!..removeWhere((e) => e.id == i.id);
    list.insert(0, i);
    if (list.length > _maxRecents) list.removeLast();
    _changed();
  }

  Progress? progressOf(Playable p) => _progress[p.key];

  /// With [quiet], saves without redrawing any list. Used while a video plays,
  /// where a redraw every few seconds shows up as a stutter.
  void setProgress(
    Playable p,
    Duration position,
    Duration duration, {
    bool quiet = false,
  }) {
    _progress[p.key] = Progress(p, position, duration, DateTime.now());
    if (quiet) {
      _saveSoon();
    } else {
      _changed();
    }
  }

  /// Redraws the lists with what was saved quietly.
  void showLatest() => notifyListeners();

  void clearProgress(Playable p) {
    if (_progress.remove(p.key) != null) _changed();
  }

  /// Unfinished titles, newest first; a series shows only its latest episode.
  List<Progress> continueWatching(Kind kind) {
    final want = kind == Kind.series ? PlayKind.episode : PlayKind.movie;
    final list = _progress.values.where((e) => e.playable.kind == want).toList()
      ..sort((a, b) => b.updated.compareTo(a.updated));
    if (kind != Kind.series) return list;
    final seen = <String>{};
    return list.where((e) => seen.add(e.playable.seriesId)).toList();
  }

  void removeFromContinue(Playable p) {
    _progress.removeWhere(
      (_, e) => p.kind == PlayKind.episode
          ? e.playable.seriesId == p.seriesId
          : e.playable.key == p.key,
    );
    _changed();
  }

  void _changed() {
    notifyListeners();
    _saveSoon();
  }

  void _saveSoon() {
    _timer ??= Timer(const Duration(seconds: 2), flush);
  }

  /// Writes pending changes now. Safe to call at any time.
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    final data = jsonEncode({
      'favorites': {
        for (final k in Kind.values) k.name: _favorites[k]!.values.toList(),
      },
      'recents': {for (final k in Kind.values) k.name: _recents[k]},
      'progress': [
        for (final e in _progress.values)
          {
            'item': e.playable,
            'pos': e.position.inSeconds,
            'dur': e.duration.inSeconds,
            'at': e.updated.millisecondsSinceEpoch,
          },
      ],
    });
    return _writing = _writing.then((_) => writeAtomically(_file, data));
  }

  @override
  void dispose() {
    unawaited(flush());
    super.dispose();
  }
}

/// Replaces [file] in one step, so a crash can't leave half a file behind.
Future<void> writeAtomically(File file, String data) async {
  try {
    await Directory(p.dirname(file.path)).create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(data, flush: true);
    await tmp.rename(file.path);
  } on FileSystemException catch (e) {
    debugPrint('Could not save ${p.basename(file.path)}: ${e.osError}');
  }
}
