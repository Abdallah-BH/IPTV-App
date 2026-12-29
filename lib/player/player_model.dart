import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:media_kit/media_kit.dart' hide Playable;
import 'package:media_kit_video/media_kit_video.dart';

import '../api/models.dart';
import '../api/xtream.dart';
import '../data/library.dart';
import '../data/settings.dart';
import 'live_window.dart';
import 'stutter_log.dart';

enum PlayerStatus { idle, opening, playing, reconnecting, failed }

/// Owns the single video player and everything that keeps a stream running.
///
/// There is only ever one stream open, since many accounts allow just one
/// connection.
class PlayerModel extends ChangeNotifier {
  PlayerModel({
    required this.api,
    required this.library,
    required this.settings,
  }) {
    video = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        hwdec: _hwdec(settings.graphicsDecoding),
      ),
    );
    _ready = _configure();
    _subs = [
      player.stream.completed.listen((done) {
        if (done) _onEnded();
      }),
      player.stream.error.listen(_onError),
      player.stream.position.listen(_onPosition),
      player.stream.buffering.listen(_onBuffering),
    ];
  }

  static const maxRetries = 5;
  static const _stallLimit = Duration(seconds: 15);
  static const _nextDelay = 8;

  final XtreamApi api;
  final Library library;
  final Settings settings;

  final Player player = Player(
    configuration: const PlayerConfiguration(
      title: 'IPTV App',
      bufferSize: _movieBytes,
      // Lets mpv draw every subtitle type, picture-based ones included.
      libass: true,
    ),
  );
  late final VideoController video;
  late final Future<void> _ready;
  late final List<StreamSubscription<Object?>> _subs;

  /// Set from the account: formats the server allows for live streams.
  List<String> liveFormats = const [];

  Playable? current;
  List<Playable> queue = const [];
  PlayerStatus status = PlayerStatus.idle;

  /// Seconds until the next episode starts, or null when not counting down.
  int? nextIn;

  /// Keys of what failed every attempt; one leaves again once it plays.
  final Set<String> notWorking = {};

  bool showInfo = false;

  /// A debugging tool: runs only while the info panel is open and the recorder
  /// is on in the settings.
  StutterLog? log;

  /// Changes only when a channel list has something new to show, unlike this
  /// model, which also reports things like every volume step.
  final listState = ValueNotifier<(String?, int)>((null, 0));

  @override
  void notifyListeners() {
    listState.value = (current?.key, notWorking.length);
    super.notifyListeners();
  }

  void toggleInfo() {
    showInfo = !showInfo;
    _updateLog();
  }

  void setStutterRecorder(bool on) {
    settings.change((s) => s.stutterRecorder = on);
    _updateLog();
  }

  void _updateLog() {
    final wanted = showInfo && settings.stutterRecorder;
    final old = log;
    if (wanted != (old != null)) {
      log = wanted ? StutterLog(player, takeCadence) : null;
    }
    notifyListeners();
    if (!wanted) old?.dispose();
  }

  /// Which reconnect attempt is under way, from 1 to [maxRetries].
  int get attempt => _retries;

  /// What of the current channel can be watched again; null before it plays
  /// and for movies and episodes.
  final live = ValueNotifier<LiveWindow?>(null);
  Timer? _liveTimer;
  bool _shifted = false;
  bool _readingLive = false;

  /// How far playback runs behind the newest data when it is live.
  double _liveLag = 0;

  // A paused channel keeps loading up to this much, about eight minutes in
  // HD. What was already watched is kept up to the smaller amount.
  static const _movieBytes = 64 * 1024 * 1024;
  static const _liveAhead = 512 * 1024 * 1024;
  static const _liveBehind = 128 * 1024 * 1024;

  bool _muted = false;
  int _retries = 0;
  int _generation = 0;
  Timer? _retryTimer;
  Timer? _stallTimer;
  Timer? _nextTimer;
  Duration _lastPosition = Duration.zero;
  DateTime _lastSaved = DateTime(0);
  bool _disposed = false;

  double get volume => settings.volume;
  bool get muted => _muted;

  int get _index => queue.indexWhere((e) => e.key == current?.key);
  bool get hasNext => _index >= 0 && _index < queue.length - 1;
  bool get hasPrevious => _index > 0;
  Playable? get nextItem => hasNext ? queue[_index + 1] : null;

  Future<void> _configure() async {
    final native = player.platform;
    if (native is NativePlayer) {
      const options = {
        // mpv's disk cache only grows while a stream is open, so hours of
        // live TV would fill the drive. Keep the bounded memory buffer only.
        'cache-on-disk': 'no',
        'network-timeout': '15',
        // Or watched live TV would also fill the space meant for a pause.
        'demuxer-donate-buffer': 'no',
        'demuxer-readahead-secs': '20',
        'stream-lavf-o':
            'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,'
            'reconnect_delay_max=5',
        'user-agent': userAgent,
      };
      final chosen = {
        ...options,
        'deinterlace': settings.deinterlace ? 'yes' : 'no',
        'video-sync': _videoSync,
      };
      for (final e in chosen.entries) {
        await native.setProperty(e.key, e.value);
      }
    }
    await player.setVolume(volume);
  }

  /// Goes from the current channel to another version of it, which takes its
  /// place among the channels that next and previous step through.
  Future<void> switchTo(Playable version) {
    final at = _index;
    return play(
      version,
      queue: at < 0 || queue.any((e) => e.key == version.key)
          ? null
          : ([...queue]..[at] = version),
    );
  }

  /// Plays [item]. [queue] is what next/previous step through.
  Future<void> play(
    Playable item, {
    List<Playable>? queue,
    bool fromStart = false,
  }) async {
    _saveProgress();
    _cancelNext();
    current = item;
    if (queue != null) this.queue = queue;
    if (_index < 0) this.queue = [item];
    _retries = 0;
    final saved = fromStart ? null : library.progressOf(item)?.position;
    _lastPosition = item.isLive ? Duration.zero : (saved ?? Duration.zero);
    status = PlayerStatus.opening;
    notifyListeners();
    await _open();
  }

  Future<void> _open() async {
    final item = current;
    if (item == null) return;
    final gen = ++_generation;
    _retryTimer?.cancel();
    _stallTimer?.cancel();
    await _ready;
    if (gen != _generation || _disposed) return;
    _shifted = false;
    _liveLag = 0;
    live.value = null;
    _liveTimer?.cancel();
    if (item.isLive) {
      _liveTimer = Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _readLive(),
      );
    }
    final buffer = item.isLive ? settings.liveBuffer : 0;
    final native = player.platform;
    if (native is NativePlayer) {
      await native.setProperty(
        'cache-pause-initial',
        buffer > 0 ? 'yes' : 'no',
      );
      // Also how much to collect again after running dry; 1 is mpv's default.
      // By how many percent the speed may change to fit the screen. Speeding
      // 59.94 up to 60 frames is fine for a movie. Live TV would use up its
      // buffer, so there it only makes up for clocks that differ slightly.
      _liveFitted = item.isLive;
      await native.setProperty(
        'video-sync-max-video-change',
        item.isLive ? '0.05' : '1',
      );
      await native.setProperty('cache-pause-wait', '${math.max(buffer, 1)}');
      await native.setProperty(
        'demuxer-max-bytes',
        '${item.isLive ? _liveAhead : _movieBytes}',
      );
      await native.setProperty(
        'demuxer-max-back-bytes',
        '${item.isLive ? _liveBehind : _movieBytes}',
      );
      if (gen != _generation || _disposed) return;
    }
    // A server that is quiet from the start never reports buffering.
    _armStallTimer();
    await player.open(
      Media(
        api.streamUrl(item, liveFormat: _liveFormat()),
        start: _lastPosition > Duration.zero ? _lastPosition : null,
      ),
    );
  }

  /// MPEG-TS starts fastest; every other retry tries HLS if it is allowed.
  String _liveFormat() {
    final ts = liveFormats.isEmpty || liveFormats.contains('ts');
    final hls = liveFormats.isEmpty || liveFormats.contains('m3u8');
    if (ts && hls) return _retries.isOdd ? 'm3u8' : 'ts';
    return hls ? 'm3u8' : 'ts';
  }

  void _onError(String message) {
    // mpv also reports harmless decoder noise here; only a failed open is
    // final. The text holds the stream URL (and so the login): never show it.
    if (message.startsWith('Failed to open') ||
        message.startsWith('Failed to recognize')) {
      _retry();
    }
  }

  void _onEnded() {
    final item = current;
    if (item == null || status == PlayerStatus.reconnecting) return;
    final total = player.state.duration;
    final finished =
        !item.isLive &&
        total > Duration.zero &&
        _lastPosition.inMilliseconds >= total.inMilliseconds * 0.95;
    if (!finished) {
      _retry(); // A live stream has no end, and a movie stopped half way.
      return;
    }
    _stallTimer?.cancel();
    _markFinished(item);
    if (item.kind == PlayKind.episode && hasNext && settings.autoNext) {
      _startCountdown();
    }
  }

  void _markFinished(Playable item) {
    library.clearProgress(item);
    final next = nextItem;
    // Keeps the series in Continue watching, now at the next episode.
    if (item.kind == PlayKind.episode &&
        next != null &&
        library.progressOf(next) == null) {
      library.setProgress(next, Duration.zero, Duration.zero);
    }
  }

  void _retry() {
    if (_disposed || current == null || (_retryTimer?.isActive ?? false)) {
      return;
    }
    _stallTimer?.cancel();
    if (_retries >= maxRetries) {
      status = PlayerStatus.failed;
      notWorking.add(current!.key);
      unawaited(player.stop());
      notifyListeners();
      return;
    }
    status = PlayerStatus.reconnecting;
    notifyListeners();
    final wait = Duration(milliseconds: 500 * math.pow(2, _retries).toInt());
    _retries++;
    _retryTimer = Timer(wait, _open);
  }

  void retryNow() {
    if (current == null) return;
    _retries = 0;
    status = PlayerStatus.opening;
    notifyListeners();
    unawaited(_open());
  }

  void _onPosition(Duration position) {
    final item = current;
    // Zero is what a closing or opening file reports, not progress.
    if (item == null || position == Duration.zero) return;
    if (status == PlayerStatus.opening || status == PlayerStatus.reconnecting) {
      if (_retryTimer?.isActive ?? false) return;
      status = PlayerStatus.playing;
      notWorking.remove(item.key);
      if (!player.state.buffering) _stallTimer?.cancel();
      notifyListeners();
    }
    if (position - _lastPosition > const Duration(seconds: 10)) _retries = 0;
    if (item.isLive) {
      // Seconds of steady playback earn the retry budget back.
      if (position.inSeconds > 10 && _retries > 0) _retries = 0;
      return;
    }
    _lastPosition = position;
    if (DateTime.now().difference(_lastSaved) > const Duration(seconds: 5)) {
      _saveProgress(quiet: true);
    }
  }

  void _onBuffering(bool buffering) {
    if (buffering && current != null) {
      _armStallTimer();
    } else if (status == PlayerStatus.playing) {
      _stallTimer?.cancel();
    }
  }

  void _armStallTimer() {
    _stallTimer?.cancel();
    // Filling the buffer is waiting too, but not a stall.
    final limit = _stallLimit + Duration(seconds: settings.liveBuffer);
    _stallTimer = Timer(limit, () {
      // Paused by the user: reconnecting would start it playing again.
      if (!player.state.playing) return;
      if (status != PlayerStatus.failed) _retry();
    });
  }

  void _saveProgress({bool quiet = false}) {
    final item = current;
    final total = player.state.duration;
    if (item == null || item.isLive || status != PlayerStatus.playing) return;
    if (total == Duration.zero || _lastPosition.inSeconds < 10) return;
    _lastSaved = DateTime.now();
    if (_lastPosition.inMilliseconds < total.inMilliseconds * 0.95) {
      library.setProgress(item, _lastPosition, total, quiet: quiet);
    } else {
      _markFinished(item); // Only the credits are left.
    }
  }

  void _startCountdown() {
    nextIn = _nextDelay;
    notifyListeners();
    _nextTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      nextIn = nextIn! - 1;
      if (nextIn! <= 0) {
        playNext();
      } else {
        notifyListeners();
      }
    });
  }

  void _cancelNext() {
    _nextTimer?.cancel();
    _nextTimer = null;
    nextIn = null;
  }

  void cancelNext() {
    _cancelNext();
    notifyListeners();
  }

  void playNext() {
    final n = nextItem;
    if (n != null) unawaited(play(n));
  }

  void playPrevious() {
    if (hasPrevious) unawaited(play(queue[_index - 1]));
  }

  void setQueue(List<Playable> items) {
    if (!items.any((e) => e.key == current?.key)) return;
    queue = items;
    notifyListeners();
  }

  void togglePause() {
    if (current == null || status == PlayerStatus.failed) return;
    if (current!.isLive && player.state.playing) _shifted = true;
    unawaited(player.playOrPause());
  }

  bool _liveFitted = false;

  Future<void> _readLive() async {
    final native = player.platform;
    final gen = _generation;
    if (native is! NativePlayer || _readingLive) return;
    _readingLive = true;
    final state = await native.getProperty('demuxer-cache-state');
    final at = double.tryParse(await native.getProperty('time-pos'));
    _readingLive = false;
    if (gen != _generation || _disposed || at == null) return;
    if (status != PlayerStatus.playing) return;
    final range = LiveWindow.cached(state, at);
    if (range == null) return;
    final (start, end) = range;
    final lag = end - at;
    if (_liveFitted && lag < 0.2) {
      // Too little left to run ahead of the channel at all.
      _liveFitted = false;
      unawaited(native.setProperty('video-sync-max-video-change', '0'));
    }
    // After a short pause it is as good as live again.
    if (_shifted && player.state.playing && lag <= _liveLag + 2) {
      _shifted = false;
    }
    if (!_shifted) _liveLag = math.max(_liveLag, lag);
    Duration d(double s) => Duration(milliseconds: (s * 1000).round());
    live.value = LiveWindow(
      d(start),
      d(at),
      d(math.max(start, end - _liveLag)),
      behind: _shifted,
    );
  }

  /// Leaves a paused or earlier moment for what is on now.
  void goLive() {
    final window = live.value;
    if (current == null || !current!.isLive || window == null) return;
    if (_shifted) unawaited(player.seek(window.end));
    _shifted = false;
    unawaited(player.play());
  }

  void _seekLive(Duration to) {
    final window = live.value;
    if (window == null) return;
    if (to >= window.end) return goLive();
    _shifted = true;
    unawaited(player.seek(to < window.start ? window.start : to));
  }

  void seekBy(Duration by) => seekTo(player.state.position + by);

  void seekTo(Duration to) {
    if (current?.isLive ?? false) return _seekLive(to);
    final total = player.state.duration;
    if (current == null || total == Duration.zero) return;
    final target = to < Duration.zero
        ? Duration.zero
        : (to > total ? total : to);
    if (nextIn != null) cancelNext();
    _lastPosition = target;
    unawaited(player.seek(target));
  }

  void setVolume(double v) {
    settings.change((s) => s.volume = v.clamp(0, 100));
    _muted = false;
    unawaited(player.setVolume(volume));
    notifyListeners();
  }

  void toggleMute() {
    _muted = !_muted;
    unawaited(player.setVolume(_muted ? 0 : volume));
    notifyListeners();
  }

  /// Starts the current channel again, as the buffer fills only at the start.
  void setLiveBuffer(int seconds) {
    settings.change((s) => s.liveBuffer = seconds);
    if (current?.isLive ?? false) retryNow();
  }

  String get _videoSync => Platform.isWindows && settings.smoothMotion
      ? 'display-resample'
      : 'audio';

  Future<void> setSmoothMotion(bool on) async {
    settings.change((s) => s.smoothMotion = on);
    notifyListeners();
    final native = player.platform;
    if (native is NativePlayer) {
      await native.setProperty('video-sync', _videoSync);
    }
  }

  static const _videoChannel = MethodChannel(
    'com.alexmercerind/media_kit_video',
  );

  /// The refresh rate, and which frame was shown at which refresh since the
  /// last call; see [cadence]. Only known on Windows.
  Future<(double, List<int>)> takeCadence() async {
    if (!Platform.isWindows) return (0.0, const <int>[]);
    final r = await _videoChannel.invokeMapMethod<String, Object?>(
      'VideoOutputManager.TakeCadence',
      {'handle': '${await player.handle}'},
    );
    return (
      (r?['refreshRate'] as double?) ?? 0,
      (r?['shown'] as List?)?.cast<int>() ?? const <int>[],
    );
  }

  static String _hwdec(bool graphicsCard) => graphicsCard ? 'auto' : 'no';

  Future<void> setGraphicsDecoding(bool on) async {
    settings.change((s) => s.graphicsDecoding = on);
    notifyListeners();
    final native = player.platform;
    if (native is NativePlayer) await native.setProperty('hwdec', _hwdec(on));
  }

  Future<void> setDeinterlace(bool on) async {
    settings.change((s) => s.deinterlace = on);
    notifyListeners();
    final native = player.platform;
    if (native is NativePlayer) {
      await native.setProperty('deinterlace', on ? 'yes' : 'no');
    }
  }

  Future<void> stop() async {
    _saveProgress();
    _cancelNext();
    _generation++;
    _retryTimer?.cancel();
    _stallTimer?.cancel();
    _liveTimer?.cancel();
    live.value = null;
    current = null;
    queue = const [];
    status = PlayerStatus.idle;
    notifyListeners();
    await player.stop();
  }

  /// Records the position; call before the app closes.
  void saveNow() => _saveProgress();

  @override
  void dispose() {
    _saveProgress();
    _disposed = true;
    _cancelNext();
    _retryTimer?.cancel();
    _stallTimer?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    log?.dispose();
    unawaited(player.dispose());
    _liveTimer?.cancel();
    live.dispose();
    listState.dispose();
    super.dispose();
  }
}
