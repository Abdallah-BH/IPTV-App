import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' hide Playable;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/legacy.dart';

import '../api/models.dart';
import '../data/settings.dart';
import '../data/versions.dart';
import '../player/player_model.dart';
import 'common.dart';
import 'playback_info.dart';
import 'settings_dialog.dart';
import 'theme.dart';

enum ViewMode { docked, theatre, fullscreen, mini }

class PlayerView extends StatefulWidget {
  const PlayerView({
    super.key,
    required this.player,
    required this.versions,
    required this.onVersion,
    required this.mode,
    required this.channelList,
    required this.onMode,
    required this.onBack,
    required this.onClose,
    required this.onChannelList,
  });

  final PlayerModel player;
  final Versions versions;
  final ValueChanged<Item> onVersion;
  final ViewMode mode;
  final bool channelList;
  final ValueChanged<ViewMode> onMode;
  final VoidCallback onBack;
  final VoidCallback onClose;
  final VoidCallback onChannelList;

  @override
  State<PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<PlayerView> {
  bool _visible = true;
  bool _menuOpen = false;
  Timer? _hide;
  Offset? _pointer;
  double? _dragging;

  PlayerModel get model => widget.player;
  Player get player => widget.player.player;

  @override
  void initState() {
    super.initState();
    _wake();
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _wake() {
    if (!_visible) setState(() => _visible = true);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && !_menuOpen && _dragging == null && player.state.playing) {
        setState(() => _visible = false);
      }
    });
  }

  void _menu(bool open) {
    _menuOpen = open;
    _wake();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([model, model.settings, widget.versions]),
    builder: (context, _) =>
        LayoutBuilder(builder: (context, box) => _build(context, box.maxWidth)),
  );

  Widget _build(BuildContext context, double width) {
    final mini = widget.mode == ViewMode.mini;
    final full = widget.mode == ViewMode.fullscreen;
    final large = full || widget.mode == ViewMode.theatre;
    final show = _visible || model.nextIn != null;

    Widget surface = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: model.togglePause,
      onDoubleTap: () =>
          widget.onMode(mini ? ViewMode.mini : ViewMode.fullscreen),
      child: const SizedBox.expand(),
    );
    if (mini) surface = DragToMoveArea(child: const SizedBox.expand());

    return Listener(
      onPointerSignal: (e) {
        // Over the channel list the wheel scrolls the list.
        if (e is PointerScrollEvent && !widget.channelList) {
          model.setVolume(model.volume + (e.scrollDelta.dy < 0 ? 5 : -5));
          _wake();
        }
      },
      child: MouseRegion(
        cursor: show || widget.channelList
            ? MouseCursor.defer
            : SystemMouseCursors.none,
        onHover: (e) {
          // Windows can report a mouse that did not move, for example when the
          // pointer is hidden; that must not bring the controls back.
          if (e.position == _pointer) return;
          _pointer = e.position;
          _wake();
        },
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Video(
                controller: model.video,
                controls: NoVideoControls,
                fit: switch (model.settings.picture) {
                  PictureSize.fit => BoxFit.contain,
                  PictureSize.fill => BoxFit.cover,
                  PictureSize.stretch => BoxFit.fill,
                },
                // mpv draws the subtitles itself.
                subtitleViewConfiguration: const SubtitleViewConfiguration(
                  visible: false,
                ),
              ),
              surface,
              _statusLayer(),
              IgnorePointer(
                ignoring: !show,
                child: AnimatedOpacity(
                  opacity: show ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: Column(
                    children: [
                      _top(large, mini),
                      const Spacer(),
                      _bottom(width, mini),
                    ],
                  ),
                ),
              ),
              if (model.showInfo && !mini)
                Positioned(
                  left: 14,
                  top: 64,
                  child: PlaybackInfo(
                    key: ValueKey(model.current!.key),
                    model: model,
                  ),
                ),
              if (model.nextIn != null) _upNext(),
              if (widget.channelList)
                _ChannelList(model: model, onClose: widget.onChannelList),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusLayer() {
    if (model.status == PlayerStatus.failed) {
      return Message(
        '${model.current!.title} is not working right now.',
        onRetry: model.retryNow,
      );
    }
    return IgnorePointer(
      child: StreamBuilder(
        stream: player.stream.buffering,
        initialData: player.state.buffering,
        builder: (_, snap) {
          final busy = model.status != PlayerStatus.playing || snap.data!;
          if (!busy) return const SizedBox.shrink();
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                if (model.status == PlayerStatus.reconnecting)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      'Reconnecting… try ${model.attempt} of '
                      '${PlayerModel.maxRetries}',
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _top(bool large, bool mini) {
    final now = model.current!;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 18),
      child: Row(
        children: [
          if (large)
            IconButton(
              tooltip: 'Back (Esc)',
              icon: const Icon(Icons.arrow_back),
              onPressed: widget.onBack,
            ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  now.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: large ? 18 : 14),
                ),
                if (now.subtitle.isNotEmpty && !mini)
                  Text(
                    now.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
              ],
            ),
          ),
          if (now.isLive && !mini) _versions(now),
          if (large && now.isLive)
            IconButton(
              tooltip: 'Channel list (L)',
              icon: const Icon(Icons.list),
              onPressed: widget.onChannelList,
            ),
          IconButton(
            tooltip: 'Stop',
            icon: const Icon(Icons.close),
            onPressed: widget.onClose,
          ),
        ],
      ),
    );
  }

  Widget _versions(Playable now) {
    final list = widget.versions.list;
    return MenuAnchor(
      onOpen: () => _menu(true),
      onClose: () => _menu(false),
      builder: (_, controller, _) => IconButton(
        key: const Key('versions'),
        tooltip: list.isEmpty
            ? 'No other versions of this channel'
            : 'Other versions of this channel',
        icon: const Icon(Icons.swap_horiz_rounded),
        onPressed: list.isEmpty
            ? null
            : () => controller.isOpen ? controller.close() : controller.open(),
      ),
      menuChildren: [
        for (final v in list)
          MenuItemButton(
            leadingIcon: Icon(
              Icons.check,
              size: 16,
              color: v.item.id == now.id ? accent : Colors.transparent,
            ),
            onPressed: () {
              if (v.item.id != now.id) widget.onVersion(v.item);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text.rich(
                TextSpan(
                  text: v.item.name,
                  children: [
                    if (v.category.isNotEmpty)
                      TextSpan(
                        text: '   ${v.category}',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    );
  }

  Widget _bottom(double width, bool mini) {
    final now = model.current!;
    final live = now.isLive;
    final roomy = width >= 640;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(8, 18, 8, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          live ? _liveBar() : _seekBar(),
          Row(
            children: [
              if (model.hasPrevious && !mini)
                IconButton(
                  tooltip: live ? 'Previous channel' : 'Previous episode',
                  icon: const Icon(Icons.skip_previous_rounded),
                  onPressed: model.playPrevious,
                ),
              StreamBuilder(
                stream: player.stream.playing,
                initialData: player.state.playing,
                builder: (_, s) => IconButton(
                  tooltip: s.data! ? 'Pause (Space)' : 'Play (Space)',
                  icon: Icon(
                    s.data! ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                  onPressed: model.togglePause,
                ),
              ),
              if (model.hasNext && !mini)
                IconButton(
                  tooltip: live ? 'Next channel' : 'Next episode',
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: model.playNext,
                ),
              IconButton(
                tooltip: 'Mute (M)',
                icon: Icon(
                  model.muted || model.volume == 0
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                ),
                onPressed: model.toggleMute,
              ),
              if (width >= 420)
                SizedBox(
                  width: roomy ? 110 : 80,
                  child: Slider(
                    key: const Key('volume'),
                    max: 100,
                    value: model.muted ? 0 : model.volume,
                    onChanged: (v) {
                      model.setVolume(v);
                      _wake();
                    },
                  ),
                ),
              if (live && roomy) _resolution(),
              const Spacer(),
              if (!mini) _settings(live),
              IconButton(
                tooltip: mini ? 'Leave mini player (I)' : 'Mini player (I)',
                icon: Icon(
                  mini
                      ? Icons.open_in_full_rounded
                      : Icons.picture_in_picture_alt_rounded,
                ),
                onPressed: () => widget.onMode(ViewMode.mini),
              ),
              if (!mini) ...[
                IconButton(
                  tooltip: 'Theatre mode (T)',
                  icon: Icon(
                    widget.mode == ViewMode.theatre
                        ? Icons.crop_7_5_rounded
                        : Icons.crop_16_9_rounded,
                  ),
                  onPressed: () => widget.onMode(ViewMode.theatre),
                ),
                IconButton(
                  tooltip: 'Full screen (F)',
                  icon: Icon(
                    widget.mode == ViewMode.fullscreen
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                  ),
                  onPressed: () => widget.onMode(ViewMode.fullscreen),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _resolution() => Padding(
    padding: const EdgeInsets.only(left: 10),
    child: StreamBuilder(
      stream: player.stream.height,
      initialData: player.state.height,
      builder: (_, s) => Text(
        s.data == null ? '' : '${s.data}p',
        style: const TextStyle(color: Colors.white70, fontSize: 12),
      ),
    ),
  );

  /// Runs from the oldest moment still kept to live, at the right end.
  Widget _liveBar() => ValueListenableBuilder(
    valueListenable: model.live,
    builder: (_, window, _) {
      final from = window?.start.inMilliseconds.toDouble() ?? 0;
      final to = window?.end.inMilliseconds.toDouble() ?? 0;
      final usable = window != null && to > from;
      final behind = window?.behind ?? false;
      final now = behind ? window!.position.inMilliseconds.toDouble() : to;
      final value = (_dragging ?? now).clamp(from, usable ? to : from);
      final delay = Duration(milliseconds: (to - value).round());
      return Row(
        children: [
          const SizedBox(width: 10),
          SizedBox(
            width: 62,
            child: Text(delay.inSeconds < 1 ? '' : '-${clock(delay)}'),
          ),
          Expanded(
            child: Slider(
              key: const Key('liveSeek'),
              min: usable ? from : 0,
              max: usable ? to : 1,
              value: usable ? value.toDouble() : 1,
              onChanged: usable ? (v) => setState(() => _dragging = v) : null,
              onChangeEnd: (v) {
                model.seekTo(Duration(milliseconds: v.round()));
                setState(() => _dragging = null);
                _wake();
              },
            ),
          ),
          TextButton.icon(
            key: const Key('goLive'),
            onPressed: behind ? model.goLive : null,
            icon: Icon(
              Icons.circle,
              size: 9,
              color: behind ? Colors.white54 : const Color(0xFFFF5D5D),
            ),
            label: Text(
              behind ? 'Go live' : 'Live',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      );
    },
  );

  Widget _seekBar() => StreamBuilder(
    stream: player.stream.position,
    builder: (_, _) {
      final total = player.state.duration;
      final max = total.inMilliseconds.toDouble();
      final now = player.state.position.inMilliseconds.toDouble();
      final value = (_dragging ?? now).clamp(0, max).toDouble();
      return Row(
        children: [
          const SizedBox(width: 10),
          Text(clock(Duration(milliseconds: value.round()))),
          Expanded(
            child: Slider(
              key: const Key('seek'),
              max: max == 0 ? 1 : max,
              value: value,
              secondaryTrackValue: player.state.buffer.inMilliseconds
                  .clamp(0, max == 0 ? 1 : max)
                  .toDouble(),
              onChanged: max == 0 ? null : (v) => setState(() => _dragging = v),
              onChangeEnd: (v) {
                model.seekTo(Duration(milliseconds: v.round()));
                setState(() => _dragging = null);
                _wake();
              },
            ),
          ),
          Text(clock(total)),
          const SizedBox(width: 10),
        ],
      );
    },
  );

  Widget _settings(bool live) => MenuAnchor(
    onOpen: () => _menu(true),
    onClose: () => _menu(false),
    builder: (_, controller, _) => IconButton(
      key: const Key('settings'),
      tooltip: 'Audio, subtitles and picture',
      icon: const Icon(Icons.tune_rounded),
      onPressed: () =>
          controller.isOpen ? controller.close() : controller.open(),
    ),
    menuChildren: [
      SubmenuButton(
        menuChildren: [
          for (final t in player.state.tracks.audio)
            if (t.id != 'auto' && t.id != 'no')
              _choice(
                _trackName(t.title, t.language, t.id),
                player.state.track.audio.id == t.id,
                () => player.setAudioTrack(t),
              ),
        ],
        child: const Text('Audio'),
      ),
      SubmenuButton(
        menuChildren: [
          for (final t in player.state.tracks.subtitle)
            if (t.id != 'auto')
              _choice(
                t.id == 'no' ? 'Off' : _trackName(t.title, t.language, t.id),
                player.state.track.subtitle.id == t.id,
                () => player.setSubtitleTrack(t),
              ),
        ],
        child: const Text('Subtitles'),
      ),
      SubmenuButton(
        menuChildren: [
          for (final e in pictureNames.entries)
            _choice(
              e.value,
              model.settings.picture == e.key,
              () => model.settings.change((s) => s.picture = e.key),
            ),
        ],
        child: const Text('Picture size'),
      ),
      if (!live)
        SubmenuButton(
          menuChildren: [
            for (final r in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
              _choice('$r×', player.state.rate == r, () => player.setRate(r)),
          ],
          child: const Text('Speed'),
        ),
      _choice('Playback info (S)', model.showInfo, model.toggleInfo),
      _choice(
        'Remove jagged motion lines',
        model.settings.deinterlace,
        () => model.setDeinterlace(!model.settings.deinterlace),
      ),
    ],
  );

  Widget _choice(String label, bool on, VoidCallback pick) => MenuItemButton(
    leadingIcon: Icon(
      Icons.check,
      size: 16,
      color: on ? accent : Colors.transparent,
    ),
    onPressed: pick,
    child: Text(label),
  );

  String _trackName(String? title, String? language, String id) {
    final parts = [title, language].whereType<String>().where((s) => s != '');
    return parts.isEmpty ? 'Track $id' : parts.join(' · ');
  }

  Widget _upNext() => Positioned(
    right: 16,
    bottom: 110,
    child: Card(
      color: raised,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Next episode in ${model.nextIn} s'),
            const SizedBox(height: 4),
            Text(
              model.nextItem?.subtitle ?? '',
              style: const TextStyle(color: muted),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                FilledButton(
                  onPressed: model.playNext,
                  child: const Text('Play now'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: model.cancelNext,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// The channels of the current category, over the picture. Clicking anywhere
/// outside it, or picking a channel, closes it.
class _ChannelList extends StatefulWidget {
  const _ChannelList({required this.model, required this.onClose});

  final PlayerModel model;
  final VoidCallback onClose;

  @override
  State<_ChannelList> createState() => _ChannelListState();
}

class _ChannelListState extends State<_ChannelList> {
  static const _rowHeight = 48.0;

  int get _index =>
      widget.model.queue.indexWhere((e) => e.key == widget.model.current?.key);

  // Opens with the current channel in view.
  late final _scroll = ScrollController(
    initialScrollOffset: ((_index - 4) * _rowHeight).clamp(0, double.infinity),
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onClose,
        ),
      ),
      Material(
        key: const Key('channelList'),
        color: panel.withValues(alpha: .94),
        child: SizedBox(
          width: 320,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                child: Row(
                  children: [
                    const Expanded(child: Text('Channels')),
                    IconButton(
                      tooltip: 'Close list',
                      icon: const Icon(Icons.close),
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  controller: _scroll,
                  itemExtent: _rowHeight,
                  itemCount: widget.model.queue.length,
                  itemBuilder: (_, i) => _row(i),
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _row(int i) {
    final p = widget.model.queue[i];
    final on = i == _index;
    return InkWell(
      onTap: () {
        widget.onClose();
        if (!on) widget.model.play(p);
      },
      child: Container(
        color: on ? raised : null,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            SizedBox(
              width: 40,
              height: 30,
              child: Pic(
                p.image,
                width: 40,
                fit: BoxFit.contain,
                icon: Icons.tv,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                p.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: on ? accent : null),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
