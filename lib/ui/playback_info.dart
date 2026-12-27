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
    unawaited(_read());
  }

  @override
  void dispose() {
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
        '${_num('frame-drop-count', 0)} shown late, '
            '${_num('decoder-frame-drop-count', 0)} not decoded',
      ),
      ('Buffer', '${_num('demuxer-cache-duration', 1)} s, ran dry $_ranDry×'),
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
