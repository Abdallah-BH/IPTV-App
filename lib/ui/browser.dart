import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/xtream.dart';
import '../data/catalog.dart';
import '../data/library.dart';
import '../data/session.dart';
import '../player/player_model.dart';
import 'common.dart';
import 'details.dart';
import 'theme.dart';

// Shortcuts listed above the provider's own categories.
const _favorites = '#favorites';
const _recent = '#recent';
const _continue = '#continue';
const _all = '#all';

/// One section: categories, search, and its channels or posters.
class Browser extends StatefulWidget {
  const Browser({
    super.key,
    required this.kind,
    required this.session,
    required this.player,
    required this.onPlay,
    required this.searchFocus,
    required this.onLeaveSearch,
    this.sideWidth = 0,
  });

  final Kind kind;
  final Session session;
  final PlayerModel player;
  final void Function(Playable p, List<Playable> queue, {bool fromStart})
  onPlay;
  final FocusNode searchFocus;
  final VoidCallback onLeaveSearch;

  /// Room kept free on the right for the docked player.
  final double sideWidth;

  @override
  State<Browser> createState() => _BrowserState();
}

class _BrowserState extends State<Browser> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _selected;
  Item? _open;

  // The filtered list, kept so that repaints don't search 100k names again.
  (List<Item>, String)? _filterKey;
  List<Item> _filtered = const [];

  Catalog get catalog => widget.session.catalogs[widget.kind]!;
  Library get library => widget.session.library;
  bool get live => widget.kind == Kind.live;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _select(String id) {
    _debounce?.cancel();
    _search.clear();
    setState(() {
      _selected = id;
      _query = '';
      _open = null;
    });
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted) {
        setState(() {
          _query = v.trim();
          _open = null;
        });
      }
    });
  }

  List<Item> _filter(List<Item> source) {
    final last = _filterKey;
    if (last == null || !identical(last.$1, source) || last.$2 != _query) {
      _filterKey = (source, _query);
      _filtered = searchItems(source, _query);
    }
    return _filtered;
  }

  void _activate(Item item, List<Item> list) {
    if (live) {
      library.addRecent(item);
      widget.onPlay(
        Playable.fromItem(item),
        list.map(Playable.fromItem).toList(),
      );
    } else {
      setState(() => _open = item);
    }
  }

  Future<void> _resume(Playable p) async {
    widget.onPlay(p, [p]);
    if (p.kind != PlayKind.episode) return;
    try {
      final d = await widget.session.api.seriesDetails(p.seriesId);
      widget.player.setQueue(d.episodes);
    } on ApiException {
      // Plays all the same, just without next and previous.
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([catalog, library]),
    builder: (context, _) {
      final first = catalog.categories.firstOrNull?.id;
      final selected = _selected ?? first ?? _all;
      final open = _open;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 230, child: _categories(selected)),
          const VerticalDivider(width: 1),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Offstage(
                    offstage: open != null,
                    child: Column(
                      children: [
                        _searchBar(),
                        Expanded(child: _content(selected)),
                      ],
                    ),
                  ),
                ),
                if (open != null)
                  Positioned.fill(
                    child: DetailsView(
                      key: ValueKey(open.id),
                      item: open,
                      session: widget.session,
                      player: widget.player,
                      onBack: () => setState(() => _open = null),
                      onPlay: (p, queue, {fromStart = false}) {
                        library.addRecent(open);
                        widget.onPlay(p, queue, fromStart: fromStart);
                      },
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(width: widget.sideWidth),
        ],
      );
    },
  );

  Widget _searchBar() => Padding(
    padding: const EdgeInsets.all(10),
    child: TextField(
      key: const Key('search'),
      controller: _search,
      focusNode: widget.searchFocus,
      onChanged: _onSearch,
      onTapOutside: (_) => widget.onLeaveSearch(),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search, size: 20),
        hintText: switch (widget.kind) {
          Kind.live => 'Search all channels',
          Kind.movie => 'Search all movies',
          Kind.series => 'Search all series',
        },
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () {
                  _search.clear();
                  setState(() => _query = '');
                },
              ),
      ),
    ),
  );

  Widget _categories(String selected) {
    final special = [
      (_favorites, 'Favorites', Icons.star_rounded),
      if (!live) (_continue, 'Continue watching', Icons.play_circle_outline),
      (_recent, 'Recently watched', Icons.history),
      (_all, 'All', Icons.apps),
    ];
    final cats = catalog.categories;
    return Material(
      color: panel,
      child: Column(
        children: [
          SizedBox(
            height: 2,
            child: catalog.loading ? const LinearProgressIndicator() : null,
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 6),
              itemExtent: 38,
              itemCount: special.length + cats.length,
              itemBuilder: (_, i) {
                final (id, name, icon) = i < special.length
                    ? special[i]
                    : (
                        cats[i - special.length].id,
                        cats[i - special.length].name,
                        null as IconData?,
                      );
                final count = switch (id) {
                  _favorites => library.favorites(widget.kind).length,
                  _continue || _recent => null,
                  _all => catalog.all?.length,
                  _ => catalog.count(id),
                };
                final on = id == selected && _query.isEmpty;
                return InkWell(
                  onTap: () => _select(id),
                  child: Container(
                    color: on ? raised : null,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        if (icon != null) ...[
                          Icon(icon, size: 18, color: on ? accent : muted),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: on ? accent : null),
                          ),
                        ),
                        if (count != null)
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Text(
                              '$count',
                              style: const TextStyle(
                                color: muted,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (catalog.error != null)
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                children: [
                  Text(
                    catalog.error!,
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                  TextButton(
                    onPressed: () => catalog.refresh(force: true),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _content(String selected) {
    if (_query.isNotEmpty) {
      final all = catalog.all;
      if (all == null) {
        return Message(
          catalog.error ?? 'Search is ready once the full list has loaded.',
        );
      }
      return _list(_filter(all), 'Nothing matches “$_query”.');
    }
    switch (selected) {
      case _favorites:
        return _list(
          library.favorites(widget.kind),
          'Star something to keep it here.',
        );
      case _recent:
        return _list(
          library.recents(widget.kind),
          'What you watch shows up here.',
        );
      case _continue:
        return _continueGrid();
      case _all:
        final all = catalog.all;
        if (all != null) return _list(all, 'This section is empty.');
        return catalog.error != null
            ? Message(
                catalog.error!,
                onRetry: () => catalog.refresh(force: true),
              )
            : const Center(child: CircularProgressIndicator());
    }
    // Not through the FutureBuilder: it would show a spinner for a moment when
    // the full list replaces a category that is already on screen.
    final loaded = catalog.loadedCategory(selected);
    if (loaded != null) return _list(loaded, 'This category is empty.');
    return FutureBuilder(
      key: ValueKey(selected),
      future: catalog.category(selected),
      builder: (_, snap) {
        if (snap.hasError) {
          final e = snap.error;
          return Message(
            e is ApiException ? e.message : 'Could not load this category.',
            onRetry: () => setState(() {}),
          );
        }
        final data = snap.data;
        return data == null
            ? const Center(child: CircularProgressIndicator())
            : _list(data, 'This category is empty.');
      },
    );
  }

  Widget _list(List<Item> items, String empty) {
    if (items.isEmpty) return Message(empty);
    final key = PageStorageKey('${widget.kind.name}/$_selected/$_query');
    if (!live) {
      return GridView.builder(
        key: key,
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
        gridDelegate: _grid,
        itemCount: items.length,
        itemBuilder: (_, i) => PosterCard(
          title: items[i].name,
          subtitle: [
            items[i].year,
            if (items[i].rating.isNotEmpty) '★ ${items[i].rating}',
          ].where((s) => s.isNotEmpty).join('  '),
          image: items[i].image,
          favorite: library.isFavorite(items[i]),
          onFavorite: () => library.toggleFavorite(items[i]),
          onTap: () => _activate(items[i], items),
        ),
      );
    }
    return ListenableBuilder(
      listenable: widget.player.listState,
      builder: (_, _) => ListView.builder(
        key: key,
        itemExtent: 52,
        itemCount: items.length,
        itemBuilder: (_, i) => ChannelTile(
          item: items[i],
          notWorking: widget.player.notWorking.contains('live:${items[i].id}'),
          playing: widget.player.current?.key == 'live:${items[i].id}',
          favorite: library.isFavorite(items[i]),
          onFavorite: () => library.toggleFavorite(items[i]),
          onTap: () => _activate(items[i], items),
        ),
      ),
    );
  }

  static const _grid = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 168,
    mainAxisExtent: 276,
    crossAxisSpacing: 12,
    mainAxisSpacing: 12,
  );

  Widget _continueGrid() {
    final list = library.continueWatching(widget.kind);
    if (list.isEmpty) {
      return const Message('Titles you have started show up here.');
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
      gridDelegate: _grid,
      itemCount: list.length,
      itemBuilder: (_, i) {
        final p = list[i].playable;
        return PosterCard(
          title: p.title,
          subtitle: p.subtitle,
          image: p.image,
          progress: list[i].fraction,
          onTap: () => _resume(p),
          onRemove: () => library.removeFromContinue(p),
        );
      },
    );
  }
}

class ChannelTile extends StatelessWidget {
  const ChannelTile({
    super.key,
    required this.item,
    required this.playing,
    this.notWorking = false,
    required this.favorite,
    required this.onFavorite,
    required this.onTap,
  });

  final Item item;
  final bool playing;
  final bool notWorking;
  final bool favorite;
  final VoidCallback onFavorite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: playing ? raised : Colors.transparent,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(left: 12, right: 4),
        child: Row(
          children: [
            SizedBox(
              width: 46,
              height: 34,
              child: Pic(
                item.image,
                width: 46,
                fit: BoxFit.contain,
                icon: Icons.tv,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: playing ? accent : null),
              ),
            ),
            if (notWorking)
              const Tooltip(
                message: 'Did not work last time',
                child: Icon(
                  Icons.error_outline_rounded,
                  size: 18,
                  color: Color(0xFFE5A54B),
                ),
              ),
            IconButton(
              tooltip: favorite ? 'Remove from favorites' : 'Add to favorites',
              icon: Icon(
                favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                size: 20,
                color: favorite ? accent : line,
              ),
              onPressed: onFavorite,
            ),
          ],
        ),
      ),
    ),
  );
}

class PosterCard extends StatelessWidget {
  const PosterCard({
    super.key,
    required this.title,
    required this.image,
    required this.onTap,
    this.subtitle = '',
    this.favorite = false,
    this.onFavorite,
    this.onRemove,
    this.progress,
  });

  final String title;
  final String subtitle;
  final String image;
  final bool favorite;
  final double? progress;
  final VoidCallback onTap;
  final VoidCallback? onFavorite;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => Material(
    color: panel,
    borderRadius: BorderRadius.circular(8),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: raised, child: Pic(image, width: 168)),
                Positioned(
                  top: 4,
                  right: 4,
                  child: IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: favorite ? accent : Colors.white,
                    ),
                    iconSize: 18,
                    tooltip: onRemove != null
                        ? 'Remove from this list'
                        : favorite
                        ? 'Remove from favorites'
                        : 'Add to favorites',
                    icon: Icon(
                      onRemove != null
                          ? Icons.close
                          : favorite
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                    ),
                    onPressed: onRemove ?? onFavorite,
                  ),
                ),
              ],
            ),
          ),
          if (progress != null)
            LinearProgressIndicator(value: progress, minHeight: 3),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
