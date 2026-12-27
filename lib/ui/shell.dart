// The window_manager 0.5 API is marked deprecated but is still the documented
// upgrade path; pubspec.lock pins the version that has it.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart';

import '../api/models.dart';
import '../data/session.dart';
import '../data/updater.dart';
import '../player/player_model.dart';
import 'browser.dart';
import 'player_view.dart';
import 'theme.dart';
import 'window.dart';

/// The signed-in app: section rail, the three browsers, and one player that
/// moves between docked, theatre, full screen and mini without restarting.
class Shell extends StatefulWidget {
  const Shell({
    super.key,
    required this.session,
    required this.player,
    required this.onSignOut,
    required this.onSave,
  });

  final Session session;
  final PlayerModel player;
  final Future<void> Function() onSignOut;
  final Future<void> Function() onSave;

  @override
  State<Shell> createState() => ShellState();
}

class ShellState extends State<Shell> with WindowListener {
  static const _railWidth = 76.0;

  final _focus = FocusNode(debugLabel: 'shell');
  final _playerKey = GlobalKey();
  final _search = {for (final k in Kind.values) k: FocusNode()};
  final _window = AppWindow();
  final _updater = Updater();
  bool _updateLater = false;
  Kind _kind = Kind.live;
  ViewMode mode = ViewMode.docked;
  bool _channelList = false;

  /// Where Esc leads from full screen or mini.
  ViewMode _before = ViewMode.docked;
  Future<void> _windowWork = Future.value();

  PlayerModel get player => widget.player;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(windowManager.setPreventClose(true));
    unawaited(_updater.check());
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    unawaited(windowManager.setPreventClose(false));
    _focus.dispose();
    _updater.dispose();
    for (final f in _search.values) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  void onWindowClose() async {
    // Never let a failed save keep the window open.
    try {
      await widget.onSave().timeout(const Duration(seconds: 3));
    } finally {
      await windowManager.destroy();
    }
  }

  @override
  void onWindowLeaveFullScreen() {
    if (mode == ViewMode.fullscreen) setMode(_before);
  }

  void setMode(ViewMode next) {
    if (next == mode || !mounted) return;
    if (next != ViewMode.docked && player.current == null) return;
    final old = mode;
    const windowed = [ViewMode.docked, ViewMode.theatre];
    if (windowed.contains(old)) _before = old;
    setState(() {
      mode = next;
      if (next == ViewMode.docked || next == ViewMode.mini) {
        _channelList = false;
      }
    });
    _focus.requestFocus();
    // One after another, so quick key presses can't interleave.
    _windowWork = _windowWork.then((_) async {
      try {
        if (old == ViewMode.fullscreen) await _window.fullScreen(false);
        if (old == ViewMode.mini) await _window.leaveMini();
        if (next == ViewMode.fullscreen) await _window.fullScreen(true);
        if (next == ViewMode.mini) await _window.enterMini();
      } on PlatformException catch (e) {
        debugPrint('Window change failed: ${e.message}');
      }
    });
  }

  /// Turns [m] on, or goes back to where it was turned on from.
  void toggleMode(ViewMode m) {
    if (mode != m) return setMode(m);
    setMode(m == ViewMode.theatre ? ViewMode.docked : _before);
  }

  void _play(Playable p, List<Playable> queue, {bool fromStart = false}) {
    unawaited(player.play(p, queue: queue, fromStart: fromStart));
    _focus.requestFocus();
    if (!p.isLive && mode == ViewMode.docked) setMode(ViewMode.theatre);
  }

  void _close() {
    setMode(ViewMode.docked);
    unawaited(player.stop());
  }

  void _back() {
    if (_channelList) {
      setState(() => _channelList = false);
    } else if (mode == ViewMode.theatre) {
      setMode(ViewMode.docked);
    } else if (mode != ViewMode.docked) {
      setMode(_before);
    }
  }

  void _toggleChannelList() {
    if (mode != ViewMode.theatre && mode != ViewMode.fullscreen) return;
    setState(() => _channelList = !_channelList);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final key = e.logicalKey;
    final keys = HardwareKeyboard.instance;

    if (keys.isControlPressed && key == LogicalKeyboardKey.keyF) {
      if (mode == ViewMode.docked) _search[_kind]!.requestFocus();
      return KeyEventResult.handled;
    }
    final typing =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorStateOfType<EditableTextState>() !=
        null;
    if (typing) {
      if (key != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
      _focus.requestFocus();
      return KeyEventResult.handled;
    }
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (player.current == null) return KeyEventResult.ignored;

    // Held keys may repeat volume and seeking, never toggles.
    final repeatable = <LogicalKeyboardKey, VoidCallback>{
      LogicalKeyboardKey.arrowUp: () => player.setVolume(player.volume + 5),
      LogicalKeyboardKey.arrowDown: () => player.setVolume(player.volume - 5),
      LogicalKeyboardKey.arrowLeft: () =>
          player.seekBy(const Duration(seconds: -10)),
      LogicalKeyboardKey.arrowRight: () =>
          player.seekBy(const Duration(seconds: 10)),
    }[key];
    if (repeatable != null) {
      repeatable();
      return KeyEventResult.handled;
    }
    final once = <LogicalKeyboardKey, VoidCallback>{
      LogicalKeyboardKey.space: player.togglePause,
      LogicalKeyboardKey.keyK: player.togglePause,
      LogicalKeyboardKey.keyM: player.toggleMute,
      LogicalKeyboardKey.keyF: () => toggleMode(ViewMode.fullscreen),
      LogicalKeyboardKey.keyT: () => toggleMode(ViewMode.theatre),
      LogicalKeyboardKey.keyI: () => toggleMode(ViewMode.mini),
      LogicalKeyboardKey.keyL: _toggleChannelList,
      LogicalKeyboardKey.pageDown: player.playNext,
      LogicalKeyboardKey.pageUp: player.playPrevious,
      LogicalKeyboardKey.escape: _back,
    }[key];
    if (once == null) return KeyEventResult.ignored;
    if (e is KeyDownEvent) once();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          listenable: player,
          builder: (context, _) => _layout(box.biggest),
        ),
      ),
    ),
  );

  Widget _layout(Size size) {
    final docked = mode == ViewMode.docked;
    final live = _kind == Kind.live;
    final side = math.max(340.0, (size.width - _railWidth - 230) * .56);
    final active = player.current != null;

    final Rect rect;
    if (!docked) {
      rect = Offset.zero & size;
    } else if (live) {
      rect = Rect.fromLTWH(size.width - side, 0, side, side * 9 / 16);
    } else {
      rect = Rect.fromLTWH(size.width - 400, size.height - 232, 384, 216);
    }

    return Stack(
      children: [
        Positioned.fill(
          child: Offstage(
            offstage: !docked,
            child: ExcludeFocus(
              excluding: !docked,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _rail(),
                  Expanded(
                    child: Column(
                      children: [
                        _problemBar(),
                        _updateBar(),
                        Expanded(
                          child: IndexedStack(
                            index: _kind.index,
                            children: [
                              for (final k in Kind.values)
                                Browser(
                                  kind: k,
                                  session: widget.session,
                                  player: player,
                                  onPlay: _play,
                                  searchFocus: _search[k]!,
                                  onLeaveSearch: _focus.requestFocus,
                                  sideWidth: k == Kind.live ? side : 0,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (docked && live)
          Positioned(
            right: 0,
            top: rect.height,
            bottom: 0,
            width: side,
            child: _nowPlaying(),
          ),
        if (docked && live && !active)
          Positioned.fromRect(
            rect: rect,
            child: const ColoredBox(
              color: Colors.black,
              child: Center(
                child: Text(
                  'Pick a channel to start watching',
                  style: TextStyle(color: muted),
                ),
              ),
            ),
          ),
        if (active)
          Positioned.fromRect(
            rect: rect,
            child: PlayerView(
              key: _playerKey,
              player: player,
              mode: mode,
              channelList: _channelList,
              onMode: toggleMode,
              onBack: _back,
              onClose: _close,
              onChannelList: _toggleChannelList,
            ),
          ),
      ],
    );
  }

  Widget _problemBar() => ListenableBuilder(
    listenable: widget.session,
    builder: (_, _) {
      final problem = widget.session.problem;
      final notice = widget.session.notice;
      if (problem == null && notice == null) return const SizedBox.shrink();
      return ColoredBox(
        color: raised,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Row(
            children: [
              const Icon(Icons.info_outline, size: 18, color: accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  problem == null
                      ? notice!
                      : '$problem Showing your saved lists.',
                ),
              ),
              TextButton(
                onPressed: () async {
                  if (problem == null) return widget.session.dismissNotice();
                  await widget.session.verify();
                  if (widget.session.problem == null) {
                    unawaited(widget.session.refresh());
                  }
                },
                child: Text(problem == null ? 'OK' : 'Try again'),
              ),
            ],
          ),
        ),
      );
    },
  );

  Future<void> _update() async {
    if (await _updater.install()) onWindowClose();
  }

  Widget _updateBar() => ListenableBuilder(
    listenable: _updater,
    builder: (_, _) {
      final u = _updater;
      final busy = u.status == UpdateStatus.downloading;
      final failed = u.status == UpdateStatus.failed && u.latest != null;
      if (_updateLater ||
          !(busy || failed || u.status == UpdateStatus.available)) {
        return const SizedBox.shrink();
      }
      return ColoredBox(
        color: raised,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Row(
            children: [
              const Icon(Icons.system_update_alt, size: 18, color: accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  busy
                      ? 'Downloading the update… ${(u.progress * 100).round()}%'
                      : u.error ??
                            'Version ${u.latest} is ready. The app restarts '
                                'to update.',
                ),
              ),
              if (!busy) ...[
                TextButton(
                  onPressed: () => setState(() => _updateLater = true),
                  child: const Text('Later'),
                ),
                TextButton(
                  onPressed: _update,
                  child: Text(failed ? 'Try again' : 'Update now'),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _rail() => Container(
    width: _railWidth,
    color: bg,
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Column(
      children: [
        for (final (k, label, icon) in const [
          (Kind.live, 'Live TV', Icons.live_tv_rounded),
          (Kind.movie, 'Movies', Icons.movie_outlined),
          (Kind.series, 'Series', Icons.video_library_outlined),
        ])
          _railButton(
            label,
            icon,
            selected: k == _kind,
            onTap: () => setState(() => _kind = k),
          ),
        const Spacer(),
        _railButton(
          'Refresh',
          Icons.refresh,
          onTap: () => unawaited(widget.session.refresh(force: true)),
        ),
        _railButton('Account', Icons.person_outline, onTap: _account),
      ],
    ),
  );

  Widget _railButton(
    String label,
    IconData icon, {
    required VoidCallback onTap,
    bool selected = false,
  }) => InkWell(
    onTap: onTap,
    child: SizedBox(
      width: _railWidth,
      height: 62,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: selected ? accent : muted),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(fontSize: 12, color: selected ? accent : muted),
          ),
        ],
      ),
    ),
  );

  Widget _nowPlaying() {
    final now = player.current;
    const keys = [
      ('Space', 'Pause'),
      ('F', 'Full screen'),
      ('T', 'Theatre'),
      ('I', 'Mini player'),
      ('M', 'Mute'),
      ('↑ ↓', 'Volume'),
      ('← →', 'Seek 10 s'),
      ('PgUp PgDn', 'Change channel'),
      ('L', 'Channel list'),
      ('Ctrl F', 'Search'),
    ];
    return ColoredBox(
      color: panel,
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          if (now != null) ...[
            Text(
              now.title,
              style: Theme.of(context).textTheme.titleLarge,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 18),
          ],
          Wrap(
            spacing: 18,
            runSpacing: 10,
            children: [
              for (final (key, what) in keys)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: raised,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(key, style: const TextStyle(fontSize: 12)),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      what,
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _account() async {
    final a = widget.session.account;
    final e = a?.expires;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Account'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Username: ${widget.session.api.credentials.username}'),
            const SizedBox(height: 6),
            Text('Status: ${a?.status ?? 'not checked yet'}'),
            const SizedBox(height: 6),
            Text(
              'Expires: ${e == null ? 'no date given' : '${e.year}-${'${e.month}'.padLeft(2, '0')}-${'${e.day}'.padLeft(2, '0')}'}',
            ),
            if ((a?.maxConnections ?? '').isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Streams at once: ${a!.maxConnections}'),
            ],
            const Divider(height: 28),
            ListenableBuilder(
              listenable: _updater,
              builder: (_, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(switch (_updater.status) {
                    UpdateStatus.current => 'Version $appVersion, up to date',
                    UpdateStatus.available =>
                      'Version ${_updater.latest} is available',
                    UpdateStatus.checking => 'Checking for updates…',
                    UpdateStatus.failed => _updater.error!,
                    _ => 'Version $appVersion',
                  }),
                  if (_updater.enabled) ...[
                    const SizedBox(width: 12),
                    TextButton(
                      onPressed: () {
                        setState(() => _updateLater = false);
                        unawaited(_updater.check());
                      },
                      child: const Text('Check for updates'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (leave ?? false) await widget.onSignOut();
  }
}
