import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/xtream.dart';
import '../data/session.dart';
import '../player/player_model.dart';
import 'common.dart';
import 'theme.dart';

class DetailsView extends StatefulWidget {
  const DetailsView({
    super.key,
    required this.item,
    required this.session,
    required this.player,
    required this.onBack,
    required this.onPlay,
  });

  final Item item;
  final Session session;
  final PlayerModel player;
  final VoidCallback onBack;
  final void Function(Playable p, List<Playable> queue, {bool fromStart})
  onPlay;

  @override
  State<DetailsView> createState() => _DetailsViewState();
}

class _DetailsViewState extends State<DetailsView> {
  late Future<Details> _future = widget.session.api.details(widget.item);
  int? _season;

  bool get _isSeries => widget.item.kind == Kind.series;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _future,
    builder: (context, snap) => ListenableBuilder(
      listenable: Listenable.merge([widget.session.library, widget.player]),
      builder: (context, _) => _page(context, snap),
    ),
  );

  Widget _page(BuildContext context, AsyncSnapshot<Details> snap) {
    final item = widget.item;
    final d = snap.data ?? const Details();
    final library = widget.session.library;
    final fav = library.isFavorite(item);
    final seasons = d.seasons;
    final started = library
        .continueWatching(Kind.series)
        .where((e) => e.playable.seriesId == item.id)
        .firstOrNull;
    // Open on the season being watched.
    final season = seasons.isEmpty
        ? null
        : seasons.firstWhere(
            (s) => _season != null
                ? s.number == _season
                : s.episodes.any((e) => e.key == started?.playable.key),
            orElse: () => seasons.first,
          );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.onBack,
            icon: const Icon(Icons.arrow_back, size: 18),
            label: const Text('Back'),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: 180,
                height: 270,
                color: raised,
                child: Pic(item.image, width: 180),
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    [
                      item.year,
                      if (item.rating.isNotEmpty) '★ ${item.rating}',
                      d.duration,
                      d.genre,
                    ].where((s) => s.isNotEmpty).join('  ·  '),
                    style: const TextStyle(color: muted),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ..._playButtons(d, started?.playable),
                      OutlinedButton.icon(
                        onPressed: () => library.toggleFavorite(item),
                        icon: Icon(
                          fav ? Icons.star_rounded : Icons.star_outline_rounded,
                          size: 18,
                        ),
                        label: Text(fav ? 'In favorites' : 'Add to favorites'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (snap.connectionState != ConnectionState.done)
                    const LinearProgressIndicator()
                  else if (snap.hasError) ...[
                    Text(
                      snap.error is ApiException
                          ? '${snap.error}'
                          : 'Could not load the details.',
                      style: const TextStyle(color: muted),
                    ),
                    TextButton(
                      onPressed: () => setState(
                        () => _future = widget.session.api.details(item),
                      ),
                      child: const Text('Try again'),
                    ),
                  ],
                  if (d.plot.isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Text(d.plot, style: const TextStyle(height: 1.5)),
                    ),
                  for (final (label, value) in [
                    ('Director', d.director),
                    ('Cast', d.cast),
                  ])
                    if (value.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '$label: $value',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted),
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
        if (season != null) ...[
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in seasons)
                ChoiceChip(
                  label: Text(
                    s.number == 0 ? 'Specials' : 'Season ${s.number}',
                  ),
                  selected: s.number == season.number,
                  onSelected: (_) => setState(() => _season = s.number),
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (final e in season.episodes) _episode(e, d.episodes),
        ] else if (_isSeries && snap.hasData)
          const Message('No episodes are available yet.'),
      ],
    );
  }

  List<Widget> _playButtons(Details d, Playable? started) {
    if (_isSeries) {
      final eps = d.episodes;
      if (eps.isEmpty) return const [];
      final target =
          eps.where((e) => e.key == started?.key).firstOrNull ?? eps.first;
      final code = target.subtitle.split(' · ').first;
      return [
        FilledButton.icon(
          onPressed: () => widget.onPlay(target, eps),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(started == null ? 'Play $code' : 'Continue $code'),
        ),
      ];
    }
    final p = Playable.fromItem(widget.item);
    final at = widget.session.library.progressOf(p)?.position;
    return [
      FilledButton.icon(
        onPressed: () => widget.onPlay(p, [p]),
        icon: const Icon(Icons.play_arrow_rounded),
        label: Text(at == null ? 'Play' : 'Resume at ${clock(at)}'),
      ),
      if (at != null)
        OutlinedButton.icon(
          onPressed: () => widget.onPlay(p, [p], fromStart: true),
          icon: const Icon(Icons.replay, size: 18),
          label: const Text('Start over'),
        ),
    ];
  }

  Widget _episode(Playable e, List<Playable> all) {
    final progress = widget.session.library.progressOf(e);
    final playing = widget.player.current?.key == e.key;
    return Material(
      color: playing ? raised : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => widget.onPlay(e, all),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Row(
            children: [
              Icon(
                Icons.play_arrow_rounded,
                size: 20,
                color: playing ? accent : muted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  e.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: playing ? accent : null),
                ),
              ),
              if (progress != null && progress.fraction > 0)
                SizedBox(
                  width: 90,
                  child: LinearProgressIndicator(value: progress.fraction),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
