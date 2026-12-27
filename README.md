# IPTV App

A Windows desktop player for Xtream IPTV accounts: live TV, movies and series.
Built with Flutter; video runs on mpv, which ships inside the app.

## Get the Windows app

Every push builds it. On GitHub open **Actions → Windows app → latest run**,
download **IPTV-App-Windows**, unzip it and run `IPTV-App-Setup.exe`.
It installs for the current user, without needing an administrator.
The app is not code-signed, so Windows may show a SmartScreen warning.

## Development

```bash
flutter pub get
flutter run -d windows
flutter test                                              # logic
flutter test integration_test/app_test.dart -d windows    # real app and video
dart run tool/mock_server.dart                            # fake provider, login demo / demo
```

The integration test and the mock server need `ffmpeg` on the PATH. Linux works
for development too; it needs `libmpv-dev`, `libsecret-1-dev` and a running
keyring service.

## Layout

| Path | What |
| --- | --- |
| `lib/api` | Xtream client and data types |
| `lib/data` | Cached lists, favorites, progress, saved login |
| `lib/player` | Playback, reconnecting, next episode |
| `lib/ui` | Screens and window modes |

The login is kept in the operating system's protected storage. Stream URLs
contain it, so never log or display them.
