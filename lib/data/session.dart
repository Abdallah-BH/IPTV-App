import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

import '../api/models.dart';
import '../api/xtream.dart';
import 'catalog.dart';
import 'library.dart';

/// Where the login is remembered. Replaceable in tests.
abstract class CredentialStore {
  Future<Credentials?> read();
  Future<void> write(Credentials c);
  Future<void> clear();
}

/// Uses the operating system's protected storage.
class SecureCredentialStore implements CredentialStore {
  static const _key = 'xtream_login';
  final _storage = const FlutterSecureStorage();

  @override
  Future<Credentials?> read() async {
    try {
      final s = await _storage.read(key: _key);
      return s == null ? null : Credentials.fromJson(s);
    } catch (_) {
      return null; // Ask for the login again.
    }
  }

  @override
  Future<void> write(Credentials c) =>
      _storage.write(key: _key, value: c.toJson());

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// Everything that belongs to one signed-in account.
class Session extends ChangeNotifier {
  Session(this.api, Directory root) {
    final c = api.credentials;
    final id = sha256
        .convert(utf8.encode('${c.server}\n${c.username}'))
        .toString()
        .substring(0, 16);
    final dir = Directory(p.join(root.path, 'accounts', id));
    library = Library(File(p.join(dir.path, 'library.json')));
    catalogs = {for (final k in Kind.values) k: Catalog(k, api, dir)};
  }

  final XtreamApi api;
  late final Library library;
  late final Map<Kind, Catalog> catalogs;
  Account? account;
  String? problem;

  /// Something to tell the user once; they can dismiss it.
  String? notice;
  bool _disposed = false;

  Future<void> open() async {
    await Future.wait([
      library.load(),
      for (final c in catalogs.values) c.loadCached(),
    ]);
  }

  /// One section at a time, live first: many panels throttle parallel calls.
  Future<void> refresh({bool force = false}) async {
    for (final c in catalogs.values) {
      if (_disposed) return;
      await c.refresh(force: force);
    }
  }

  void dismissNotice() {
    notice = null;
    notifyListeners();
  }

  /// Re-checks a remembered login without holding up the UI.
  Future<void> verify() async {
    try {
      account = await api.login();
      problem = null;
    } on ApiException catch (e) {
      problem = e.message;
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final c in catalogs.values) {
      c.dispose();
    }
    library.dispose();
    api.close();
    super.dispose();
  }
}
