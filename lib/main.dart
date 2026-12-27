// The window_manager 0.5 API is marked deprecated but is still the documented
// upgrade path; pubspec.lock pins the version that has it.
// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/legacy.dart';

import 'app.dart';
import 'data/session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (isDesktop) {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1360, 820),
        minimumSize: Size(940, 600),
        center: true,
        title: 'IPTV App',
        backgroundColor: Color(0xFF0D1015),
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }
  final root = await getApplicationSupportDirectory();
  runApp(IptvApp(root: root, store: SecureCredentialStore()));
}

bool get isDesktop =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;
