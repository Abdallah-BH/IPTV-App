import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FramePhase;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart' hide Playable;

import 'cadence.dart';

/// Writes down, second by second, everything that could interrupt the picture,
/// so that a stutter the viewer marks can be matched to its cause. The report
/// holds measurements only: no titles, addresses or account details.
class StutterLog extends ChangeNotifier {
  StutterLog(this._player, this._takeCadence) {
    SchedulerBinding.instance.addTimingsCallback(_onFrames);
    _beat = Timer.periodic(const Duration(milliseconds: 5), (_) => _onBeat());
    _second = Timer.periodic(const Duration(seconds: 1), (_) => _write());
  }

  static const _keep = 600;
  static const _counters = {
    'frame-drop-count': 'late',
    'decoder-frame-drop-count': 'undecoded',
    'vo-delayed-frame-count': 'delayed',
    'mistimed-frame-count': 'mistimed',
    'avsync': 'avsync',
    'total-avsync-change': 'avfix',
    'estimated-vf-fps': 'fps',
    'demuxer-cache-duration': 'buffer',
  };
  static const _facts = [
    'width',
    'height',
    'video-codec',
    'container-fps',
    'hwdec-current',
    'current-ao',
    'audio-codec',
    'audio-params/samplerate',
    'audio-out-params/samplerate',
    'audio-out-params/format',
    'video-sync',
  ];

  final Player _player;
  final Future<(double, List<int>)> Function() _takeCadence;

  // The last ten seconds of what the screen showed.
  final _shown = <List<int>>[];
  double _refreshRate = 0;
  final _clock = Stopwatch()..start();
  late final Timer _beat;
  late final Timer _second;
  final _lines = <String>[];
  final _factLines = <String>[];
  bool _disposed = false;

  int marks = 0;

  /// Redraws at every screen refresh instead of only when the video changes.
  bool get steady => _steady;
  bool _steady = false;

  int _lastBeat = 0;
  int _blocked = 0;
  int _frames = 0;
  int _build = 0;
  int _raster = 0;
  int _vsyncGap = 0;
  int _lastVsync = 0;
  int _beats = 0;
  double? _offset;
  double _shiftLow = 0;
  double _shiftHigh = 0;

  String get _now => (_clock.elapsedMilliseconds / 1000).toStringAsFixed(1);

  void mark() {
    marks++;
    _add('$_now <<<<<< STUTTER SEEN');
    notifyListeners();
  }

  void toggleSteady() {
    _steady = !_steady;
    _add('$_now steady redraw ${_steady ? 'on' : 'off'}');
    if (_steady) _nextFrame();
    notifyListeners();
  }

  /// Notes something the viewer switched.
  void note(String what) => _add('$_now $what');

  void _nextFrame() {
    if (!_steady || _disposed) return;
    SchedulerBinding.instance.scheduleFrameCallback((_) => _nextFrame());
  }

  void _onFrames(List<FrameTiming> frames) {
    for (final f in frames) {
      final vsync = f.timestampInMicroseconds(FramePhase.vsyncStart) ~/ 1000;
      if (_steady && _lastVsync > 0) {
        _vsyncGap = math.max(_vsyncGap, vsync - _lastVsync);
      }
      _lastVsync = vsync;
      _frames++;
      _build = math.max(_build, f.buildDuration.inMilliseconds);
      _raster = math.max(_raster, f.rasterDuration.inMilliseconds);
    }
  }

  void _onBeat() {
    final now = _clock.elapsedMilliseconds;
    _blocked = math.max(_blocked, now - _lastBeat);
    _lastBeat = now;
    if (++_beats % 4 == 0) unawaited(_followVideo());
  }

  /// Compares the video's clock with the wall clock: a difference that grows
  /// means the picture fell behind, one that shrinks that it hurried.
  Future<void> _followVideo() async {
    final native = _player.platform;
    if (native is! NativePlayer || !_player.state.playing) return;
    final at = double.tryParse(await native.getProperty('time-pos'));
    if (at == null) return;
    final offset = at - _clock.elapsedMicroseconds / 1e6;
    final shift = offset - (_offset ??= offset);
    if (shift.abs() > 1.5) {
      _offset = offset; // A seek or another channel.
      return;
    }
    _shiftLow = math.min(_shiftLow, shift);
    _shiftHigh = math.max(_shiftHigh, shift);
  }

  Future<void> _write() async {
    final line = StringBuffer(
      '$_now blocked $_blocked, frames $_frames, build $_build, '
      'raster $_raster, vsync gap $_vsyncGap, '
      'clock ${(_shiftLow * 1000).round()}..${(_shiftHigh * 1000).round()}',
    );
    _blocked = _frames = _build = _raster = _vsyncGap = 0;
    _offset = null;
    _shiftLow = _shiftHigh = 0;
    final native = _player.platform;
    if (native is NativePlayer) {
      for (final e in _counters.entries) {
        final value = await native.getProperty(e.key);
        final n = double.tryParse(value);
        final short = n == null || n == n.roundToDouble()
            ? '${n?.round() ?? '-'}'
            : n.toStringAsFixed(3);
        line.write(', ${e.value} $short');
      }
      if (_factLines.isEmpty && _player.state.width != null) {
        for (final name in _facts) {
          _factLines.add('$name: ${await native.getProperty(name)}');
        }
      }
    }
    final (rate, shown) = await _takeCadence();
    _refreshRate = rate;
    _shown.add(shown);
    if (_shown.length > 10) _shown.removeAt(0);
    final now = Cadence(shown);
    final recent = Cadence([for (final s in _shown) ...s]);
    line.write(
      ', shown ${now.frames}, uneven ${recent.uneven.length}'
      '/${recent.unevenOnScreen.length}, skipped ${recent.skipped}, '
      'slide ${recent.slide.toStringAsFixed(2)}, '
      'phase ${now.phases.isEmpty ? '-' : (now.phases..sort()).first}'
      '..${now.phases.isEmpty ? '-' : now.phases.last}',
    );
    line.write(', memory ${ProcessInfo.currentRss ~/ (1024 * 1024)}');
    if (_player.state.buffering) line.write(', BUFFERING');
    if (!_disposed) _add('$line');
  }

  void _add(String line) {
    _lines.add(line);
    if (_lines.length > _keep) _lines.removeAt(0);
  }

  String report(String version) {
    final display = PlatformDispatcher.instance.displays.firstOrNull;
    return [
      'IPTV App $version stutter report',
      '${Platform.operatingSystemVersion}, '
          '${Platform.numberOfProcessors} processors',
      'screen ${display?.refreshRate} Hz (${_refreshRate.toStringAsFixed(4)})',
      ..._factLines,
      'times in ms, memory in MB, uneven (app/screen), skipped and slide over the last 10 s',
      ..._lines,
    ].join('\n');
  }

  @override
  void dispose() {
    _disposed = true;
    _beat.cancel();
    _second.cancel();
    SchedulerBinding.instance.removeTimingsCallback(_onFrames);
    super.dispose();
  }
}
