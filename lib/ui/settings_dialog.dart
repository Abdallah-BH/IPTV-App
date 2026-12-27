import 'dart:io' show Platform;
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/session.dart';
import '../data/settings.dart';
import '../data/updater.dart';
import '../player/player_model.dart';
import 'theme.dart';

const pictureNames = {
  PictureSize.fit: 'Fit',
  PictureSize.fill: 'Fill and crop',
  PictureSize.stretch: 'Stretch',
};

/// Returns true when the user chose to sign out.
class SettingsDialog extends StatelessWidget {
  const SettingsDialog({
    super.key,
    required this.session,
    required this.player,
    required this.updater,
    required this.onUpdate,
  });

  final Session session;
  final PlayerModel player;
  final Updater updater;
  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Settings'),
    content: SizedBox(
      width: 480,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          session,
          player,
          player.settings,
          updater,
        ]),
        builder: (context, _) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _heading('Playback'),
              _row(
                'Volume',
                SizedBox(
                  width: 200,
                  child: Slider(
                    max: 100,
                    value: player.volume,
                    onChanged: player.setVolume,
                  ),
                ),
              ),
              _row(
                'Live TV buffer',
                DropdownButton<int>(
                  key: const Key('liveBuffer'),
                  value: player.settings.liveBuffer,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final s in Settings.liveBufferChoices)
                      DropdownMenuItem(
                        value: s,
                        child: Text(s == 0 ? 'Fastest start' : '$s seconds'),
                      ),
                  ],
                  onChanged: (v) => player.setLiveBuffer(v ?? 0),
                ),
                help:
                    'More helps with an uneven stream, but channels take '
                    'longer to start.',
              ),
              _row(
                'Picture size',
                DropdownButton<PictureSize>(
                  value: player.settings.picture,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final e in pictureNames.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) =>
                      player.settings.change((s) => s.picture = v ?? s.picture),
                ),
              ),
              _row(
                'Play the next episode automatically',
                Switch(
                  key: const Key('autoNext'),
                  value: player.settings.autoNext,
                  onChanged: (v) =>
                      player.settings.change((s) => s.autoNext = v),
                ),
              ),
              _row(
                'Remove jagged motion lines',
                Switch(
                  value: player.settings.deinterlace,
                  onChanged: player.setDeinterlace,
                ),
                help:
                    'For TV channels where fast movement shows comb-like '
                    'lines. Leave off otherwise.',
              ),
              if (Platform.isWindows)
                _row(
                  'Smooth motion',
                  Switch(
                    key: const Key('smoothMotion'),
                    value: player.settings.smoothMotion,
                    onChanged: player.setSmoothMotion,
                  ),
                  help: 'Shows video in step with the screen.',
                ),
              _row(
                'Decode video on the graphics card',
                Switch(
                  key: const Key('graphicsDecoding'),
                  value: player.settings.graphicsDecoding,
                  onChanged: player.setGraphicsDecoding,
                ),
                help:
                    'Normally best on. Turn off if the picture freezes while '
                    'the sound keeps playing.',
              ),
              _heading('App'),
              _row(
                'Stutter recorder (debugging)',
                Switch(
                  key: const Key('stutterRecorder'),
                  value: player.settings.stutterRecorder,
                  onChanged: player.setStutterRecorder,
                ),
                help:
                    'Adds keys to the playback info panel (S) to record what '
                    'happens around a stutter.',
              ),
              _row(
                switch (updater.status) {
                  UpdateStatus.current => 'Version $appVersion, up to date',
                  UpdateStatus.available =>
                    'Version ${updater.latest} is available',
                  UpdateStatus.checking => 'Checking for updates…',
                  UpdateStatus.downloading =>
                    'Downloading… ${(updater.progress * 100).round()}%',
                  UpdateStatus.failed => updater.error!,
                  UpdateStatus.idle => 'Version $appVersion',
                },
                switch (updater.status) {
                  _ when !updater.enabled => const SizedBox.shrink(),
                  UpdateStatus.checking ||
                  UpdateStatus.downloading => const SizedBox.shrink(),
                  UpdateStatus.available => FilledButton(
                    onPressed: onUpdate,
                    child: const Text('Update now'),
                  ),
                  _ => TextButton(
                    onPressed: () => unawaited(updater.check()),
                    child: const Text('Check for updates'),
                  ),
                },
              ),
              _heading('Account'),
              _row(
                session.api.credentials.username,
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Sign out'),
                ),
                help: _accountInfo(),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );

  String _accountInfo() {
    final a = session.account;
    if (a == null) return 'Not checked with the server yet';
    final e = a.expires;
    String two(int n) => n.toString().padLeft(2, '0');
    return [
      a.status,
      if (e != null) 'expires ${e.year}-${two(e.month)}-${two(e.day)}',
      if (a.maxConnections.isNotEmpty) 'streams at once: ${a.maxConnections}',
    ].where((s) => s.isNotEmpty).join('  ·  ');
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 4),
    child: Text(text, style: const TextStyle(color: accent)),
  );

  Widget _row(String label, Widget control, {String? help}) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 46),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label),
              if (help != null)
                Text(help, style: const TextStyle(color: muted, fontSize: 12)),
            ],
          ),
        ),
        const SizedBox(width: 12),
        control,
      ],
    ),
  );
}
