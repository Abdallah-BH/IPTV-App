import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'library.dart' show writeAtomically;

enum PictureSize { fit, fill, stretch }

/// Choices that apply to every account, remembered between starts.
class Settings extends ChangeNotifier {
  Settings(this._file);

  final File _file;
  Timer? _timer;

  double volume = 100;
  PictureSize picture = PictureSize.fit;
  bool deinterlace = false;
  bool autoNext = true;

  /// Whether the graphics card decodes video, where it can.
  bool graphicsDecoding = true;

  /// Keeps video in step with the screen, on Windows.
  bool smoothMotion = true;

  /// Adds the stutter recorder to the playback info panel.
  bool stutterRecorder = false;

  /// Seconds of live TV to collect before a channel starts.
  int liveBuffer = 0;
  static const liveBufferChoices = [0, 2, 5, 10];

  /// Values that are missing or unreadable keep their default.
  Future<void> load() async {
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      if (j['volume'] case final num v) volume = v.toDouble().clamp(0, 100);
      if (j['deinterlace'] case final bool v) deinterlace = v;
      if (j['autoNext'] case final bool v) autoNext = v;
      if (j['graphicsDecoding'] case final bool v) graphicsDecoding = v;
      if (j['smoothMotion'] case final bool v) smoothMotion = v;
      if (j['stutterRecorder'] case final bool v) stutterRecorder = v;
      if (j['liveBuffer'] case final int v when liveBufferChoices.contains(v)) {
        liveBuffer = v;
      }
      picture = PictureSize.values.asNameMap()[j['picture']] ?? picture;
    } catch (_) {
      // First start, or a damaged file: use the defaults.
    }
  }

  void change(void Function(Settings s) edit) {
    edit(this);
    notifyListeners();
    _timer ??= Timer(const Duration(seconds: 1), flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    return writeAtomically(
      _file,
      jsonEncode({
        'volume': volume,
        'picture': picture.name,
        'deinterlace': deinterlace,
        'autoNext': autoNext,
        'liveBuffer': liveBuffer,
        'stutterRecorder': stutterRecorder,
        'smoothMotion': smoothMotion,
        'graphicsDecoding': graphicsDecoding,
      }),
    );
  }
}
