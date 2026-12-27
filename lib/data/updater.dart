import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../api/xtream.dart' show userAgent;

/// Both are filled in by the release build; see .github/workflows.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');
const _updateRepo = String.fromEnvironment('UPDATE_REPO');

enum UpdateStatus { idle, checking, current, available, downloading, failed }

/// Finds, checks and starts new versions published as GitHub releases.
class Updater extends ChangeNotifier {
  Updater({
    this.repo = _updateRepo,
    this.version = appVersion,
    http.Client? client,
    Future<void> Function(String path)? launch,
  }) : _client = client ?? http.Client(),
       _launch = launch ?? _startInstaller;

  static const installerName = 'IPTV-App-Setup.exe';

  final String repo;
  final String version;
  final http.Client _client;
  final Future<void> Function(String path) _launch;

  UpdateStatus status = UpdateStatus.idle;
  String? latest;
  String? error;
  double progress = 0;
  Uri? _url;
  String? _sha256;
  bool _disposed = false;

  /// Off in development builds, which have nowhere to update from.
  bool get enabled => repo.isNotEmpty && version != 'dev';

  Future<void> check() async {
    if (!enabled ||
        status == UpdateStatus.checking ||
        status == UpdateStatus.downloading) {
      return;
    }
    _set(UpdateStatus.checking);
    try {
      final res = await _client
          .get(
            Uri.https('api.github.com', '/repos/$repo/releases/latest'),
            headers: {
              'User-Agent': userAgent,
              'Accept': 'application/vnd.github+json',
            },
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 404) return _set(UpdateStatus.current);
      if (res.statusCode != 200) throw const _UpdateError();
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final tag = (j['tag_name'] as String).replaceFirst(RegExp('^v'), '');
      if (!isNewer(tag, version)) return _set(UpdateStatus.current);
      final asset = (j['assets'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((a) => a['name'] == installerName);
      final digest = asset['digest'] as String;
      if (!digest.startsWith('sha256:')) throw const _UpdateError();
      latest = tag;
      _url = Uri.parse(asset['browser_download_url'] as String);
      _sha256 = digest.substring(7).toLowerCase();
      _set(UpdateStatus.available);
    } catch (_) {
      _fail('Could not check for updates.');
    }
  }

  /// Downloads and starts the installer. True means the app should now close;
  /// the installer replaces it and opens the new version.
  Future<bool> install() async {
    final url = _url;
    if (url == null || status == UpdateStatus.downloading) return false;
    progress = 0;
    _set(UpdateStatus.downloading);
    Directory? dir;
    try {
      if (!url.isScheme('https')) throw const _UpdateError();
      dir = await Directory.systemTemp.createTemp('iptv_update');
      final file = File(p.join(dir.path, installerName));
      final res = await _client
          .send(http.Request('GET', url)..headers['User-Agent'] = userAgent)
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw const _UpdateError();
      final total = res.contentLength ?? 0;
      final out = file.openWrite();
      var got = 0, shown = 0.0;
      try {
        await for (final chunk in res.stream.timeout(
          const Duration(seconds: 30),
        )) {
          out.add(chunk);
          got += chunk.length;
          if (total > 0) progress = got / total;
          if (progress - shown >= .01) {
            shown = progress;
            _set(UpdateStatus.downloading);
          }
        }
      } finally {
        await out.close();
      }
      // Never run a file that differs from what was published.
      final actual = await sha256.bind(file.openRead()).first;
      if (actual.toString() != _sha256) throw const _UpdateError();
      await _launch(file.path);
      return true;
    } catch (_) {
      try {
        await dir?.delete(recursive: true);
      } on FileSystemException {
        // Only a leftover temporary file.
      }
      _fail('The update could not be installed. Please try again.');
      return false;
    }
  }

  void _fail(String message) {
    error = message;
    _set(UpdateStatus.failed);
  }

  void _set(UpdateStatus s) {
    status = s;
    if (s != UpdateStatus.failed) error = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _client.close();
    super.dispose();
  }
}

class _UpdateError implements Exception {
  const _UpdateError();
}

Future<void> _startInstaller(String path) => Process.start(path, const [
  '/SILENT',
  '/SUPPRESSMSGBOXES',
  '/NORESTART',
], mode: ProcessStartMode.detached);

/// Compares versions like 1.0.12 number by number.
bool isNewer(String candidate, String installed) {
  List<int> parts(String v) =>
      v.split('.').map((n) => int.tryParse(n) ?? 0).toList();
  final a = parts(candidate), b = parts(installed);
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}
