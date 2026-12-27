// The window_manager 0.5 API is marked deprecated but is still the documented
// upgrade path; pubspec.lock pins the version that has it.
// ignore_for_file: deprecated_member_use

import 'package:flutter/painting.dart';

import 'package:window_manager/legacy.dart';

/// Moves the app window between normal, full screen and mini player.
class AppWindow {
  Rect? _bounds;
  bool _maximized = false;

  static const _normalMinimum = Size(940, 600);
  static const _miniMinimum = Size(320, 180);

  Future<void> fullScreen(bool on) => windowManager.setFullScreen(on);

  Future<void> enterMini() async {
    _maximized = await windowManager.isMaximized();
    if (_maximized) await windowManager.unmaximize();
    final from = _bounds = await windowManager.getBounds();
    await windowManager.setMinimumSize(_miniMinimum);
    await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
    // In the window's own bottom right corner, so it stays on that screen.
    await windowManager.setBounds(
      Rect.fromLTWH(from.right - 480, from.bottom - 270, 480, 270),
    );
    await windowManager.setAlwaysOnTop(true);
  }

  Future<void> leaveMini() async {
    await windowManager.setAlwaysOnTop(false);
    await windowManager.setTitleBarStyle(TitleBarStyle.normal);
    final b = _bounds;
    if (b != null) await windowManager.setBounds(b);
    await windowManager.setMinimumSize(_normalMinimum);
    if (_maximized) await windowManager.maximize();
  }
}
