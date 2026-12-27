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

  /// Values that are missing or unreadable keep their default.
  Future<void> load() async {
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      if (j['volume'] case final num v) volume = v.toDouble().clamp(0, 100);
      if (j['deinterlace'] case final bool v) deinterlace = v;
      if (j['autoNext'] case final bool v) autoNext = v;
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
      }),
    );
  }
}
