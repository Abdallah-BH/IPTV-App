import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'api/xtream.dart';
import 'data/library.dart';
import 'data/session.dart';
import 'player/player_model.dart';
import 'ui/login_page.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

class IptvApp extends StatefulWidget {
  const IptvApp({super.key, required this.root, required this.store});

  /// Folder for the app's own files.
  final Directory root;
  final CredentialStore store;

  @override
  State<IptvApp> createState() => IptvAppState();
}

class IptvAppState extends State<IptvApp> {
  Session? session;
  PlayerModel? player;
  bool _starting = true;
  double _volume = 100;

  File get _settings => File(p.join(widget.root.path, 'settings.json'));

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    try {
      final j = jsonDecode(await _settings.readAsString()) as Map;
      _volume = (j['volume'] as num).toDouble().clamp(0, 100);
    } catch (_) {
      // Defaults are fine.
    }
    final saved = await widget.store.read();
    if (saved != null) {
      final s = Session(XtreamApi(saved), widget.root);
      await _enter(s);
      await s.verify();
      if (session != s) return;
      player?.liveFormats = s.account?.formats ?? const [];
      if (s.problem == null) unawaited(s.refresh());
    }
    if (mounted) setState(() => _starting = false);
  }

  /// Throws [ApiException] when the login does not work.
  Future<void> _signIn(Credentials c, bool remember) async {
    final api = XtreamApi(c);
    final Session s;
    try {
      final account = await api.login();
      s = Session(api, widget.root)..account = account;
    } catch (_) {
      api.close();
      rethrow;
    }
    try {
      await (remember ? widget.store.write(c) : widget.store.clear());
    } catch (_) {
      s.notice =
          'Your login could not be saved on this computer, so you will need '
          'to enter it again next time.';
    }
    await _enter(s);
    unawaited(s.refresh());
  }

  Future<void> _enter(Session s) async {
    await s.open();
    if (!mounted) return s.dispose();
    setState(() {
      session = s;
      player = PlayerModel(api: s.api, library: s.library, volume: _volume)
        ..liveFormats = s.account?.formats ?? const [];
      _starting = false;
    });
  }

  Future<void> _signOut() async {
    await widget.store.clear();
    await _saveAll();
    final s = session, pl = player;
    setState(() {
      session = null;
      player = null;
    });
    // After the frame that removed the widgets listening to them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      pl?.dispose();
      s?.dispose();
    });
  }

  Future<void> _saveAll() async {
    final pl = player;
    if (pl == null) return;
    pl.saveNow();
    _volume = pl.volume;
    await Future.wait([
      session!.library.flush(),
      writeAtomically(_settings, jsonEncode({'volume': _volume})),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final s = session;
    return MaterialApp(
      title: 'IPTV App',
      debugShowCheckedModeBanner: false,
      theme: appTheme(),
      home: s != null
          ? Shell(
              key: ObjectKey(s),
              session: s,
              player: player!,
              onSignOut: _signOut,
              onSave: _saveAll,
            )
          : _starting
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : LoginPage(onSignIn: _signIn),
    );
  }
}
