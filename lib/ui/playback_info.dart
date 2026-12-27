import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' hide Playable;

import '../player/player_model.dart';

/// Live numbers that tell apart the possible reasons for a stutter: the
/// stream running dry, frames being dropped, or the app itself pausing.
class PlaybackInfo extends StatefulWidget {
  const PlaybackInfo({super.key, required this.model});
  final PlayerModel model;

  @override
  State<PlaybackInfo> createState() => _PlaybackInfoState();
}

class _PlaybackInfoState extends State<PlaybackInfo> {
  final _clock = Stopwatch()..start();
  late final StreamSubscription<bool> _sub;
  late final Timer _timer;
  late final Timer _freezeTimer;

  // The video's own clock stands still while the picture does, also when the
  // sound plays on.
  static const _freezeMs = 200;
  final _sinceMove = Stopwatch()..start();
  final _sinceFreeze = Stopwatch();
  String _videoTime = '';
  bool _reading = false;
  int _freezes = 0;
  int _longestFreeze = 0;
  Map<String, String> _values = const {};
  int _ranDry = 0;
  int _pauses = 0;
  int _longest = 0;

  @override
  void initState() {
    super.initState();
    _sub = widget.model.player.stream.buffering.listen((b) {
      if (b) _ranDry++;
    });
    SchedulerBinding.instance.addTimingsCallback(_onFrames);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _read());
    _freezeTimer = Timer.periodic(
      const Duration(milliseconds: 40),
      (_) => _watchPicture(),
    );
    unawaited(_read());
  }

  @override
  void dispose() {
    _freezeTimer.cancel();
    _timer.cancel();
    unawaited(_sub.cancel());
    SchedulerBinding.instance.removeTimingsCallback(_onFrames);
    super.dispose();
  }

  void _onFrames(List<FrameTiming> frames) {
    for (final f in frames) {
      final ms = math.max(
        f.buildDuration.inMilliseconds,
        f.rasterDuration.inMilliseconds,
      );
      if (ms >= 20) _pauses++;
      if (ms > _longest) _longest = ms;
    }
  }

  Future<void> _watchPicture() async {
    final native = widget.model.player.platform;
    if (native is! NativePlayer || _reading) return;
    _reading = true;
    final time = await native.getProperty('time-pos');
    _reading = false;
    final s = widget.model.player.state;
    if (time == _videoTime && s.playing && !s.buffering) return;
    final still = _sinceMove.elapsedMilliseconds;
    if (time != _videoTime && _videoTime.isNotEmpty && still > _freezeMs) {
      _freezes++;
      _longestFreeze = math.max(_longestFreeze, still);
      _sinceFreeze
        ..reset()
        ..start();
    }
    _videoTime = time;
    // Paused or waiting for the stream: not a freeze of the picture.
    _sinceMove.reset();
  }

  Future<void> _read() async {
    final native = widget.model.player.platform;
    if (native is! NativePlayer) return;
    final v = <String, String>{};
    for (final name in const [
      'width',
      'height',
      'video-codec',
      'container-fps',
      'estimated-vf-fps',
      'hwdec-current',
      'video-frame-info/interlaced',
      'frame-drop-count',
      'decoder-frame-drop-count',
      'demuxer-cache-duration',
    ]) {
      v[name] = await native.getProperty(name);
    }
    if (mounted) setState(() => _values = v);
  }

  String _num(String name, int digits) =>
      double.tryParse(_values[name] ?? '')?.toStringAsFixed(digits) ?? '–';

  @override
  Widget build(BuildContext context) {
    final hz = View.of(context).display.refreshRate;
    final decoder = _values['hwdec-current'] ?? '';
    final rows = [
      (
        'Picture',
        '${_num('width', 0)}×${_num('height', 0)}'
            '${_values['video-frame-info/interlaced'] == 'yes' ? ' interlaced' : ''}',
      ),
      ('Format', (_values['video-codec'] ?? '').split(' ').first),
      (
        'Frame rate',
        '${_num('container-fps', 3)} (measured ${_num('estimated-vf-fps', 2)})',
      ),
      ('Screen', '${hz.toStringAsFixed(2)} Hz'),
      (
        'Decoded by',
        decoder.isEmpty || decoder == 'no' ? 'processor' : decoder,
      ),
      (
        'Dropped frames',
        '${_num('frame-drop-count', 0)} skipped, '
            '${_num('decoder-frame-drop-count', 0)} not decoded',
      ),
      ('Buffer', '${_num('demuxer-cache-duration', 1)} s, ran dry $_ranDry×'),
      (
        'Picture freezes',
        _freezes == 0
            ? '0'
            : '$_freezes, longest $_longestFreeze ms, '
                  'last ${_sinceFreeze.elapsed.inSeconds} s ago',
      ),
      ('App pauses', '$_pauses, longest $_longest ms'),
      ('Watched for', '${_clock.elapsed.inSeconds} s'),
    ];
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .75),
          borderRadius: BorderRadius.circular(6),
        ),
        child: DefaultTextStyle.merge(
          style: const TextStyle(fontSize: 12, height: 1.6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.model.log case final log?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ListenableBuilder(
                    listenable: Listenable.merge([log, widget.model.settings]),
                    builder: (_, _) => Text(
                      'X  I see a stutter (${log.marks} so far)\n'
                      'V  Steady redraw: ${log.steady ? 'on' : 'off'}\n'
                      'B  Smooth motion: '
                      '${widget.model.settings.smoothMotion ? 'on' : 'off'}\n'
                      'C  Copy the report',
                    ),
                  ),
                ),
              for (final (label, value) in rows)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 110,
                      child: Text(
                        label,
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ),
                    Text(value),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
