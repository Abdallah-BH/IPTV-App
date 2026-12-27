import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv_app/data/updater.dart';

void main() {
  final setup = utf8.encode('installer');
  final launched = <String>[];
  setUp(launched.clear);

  Updater make({String tag = 'v1.0.10', String? digest, int status = 200}) =>
      Updater(
        repo: 'someone/app',
        version: '1.0.9',
        launch: (path) async => launched.add(path),
        client: MockClient(
          (r) async => r.url.host == 'api.github.com'
              ? http.Response(
                  jsonEncode({
                    'tag_name': tag,
                    'assets': [
                      {
                        'name': Updater.installerName,
                        'browser_download_url': 'https://dl.example/s.exe',
                        'digest': digest ?? 'sha256:${sha256.convert(setup)}',
                      },
                    ],
                  }),
                  status,
                )
              : http.Response.bytes(setup, 200),
        ),
      );

  test('versions compare as numbers', () {
    expect(isNewer('1.0.10', '1.0.9'), isTrue);
    expect(isNewer('1.0.9', '1.0.10'), isFalse);
    expect(isNewer('1.0', '1.0.0'), isFalse);
    expect(isNewer('2.0', '1.9.9'), isTrue);
  });

  test('finds, downloads and starts a newer version', () async {
    final u = make();
    await u.check();
    expect((u.status, u.latest), (UpdateStatus.available, '1.0.10'));
    expect(await u.install(), isTrue);
    expect(launched.single, endsWith(Updater.installerName));
  });

  test('does nothing for the same or an older version', () async {
    final u = make(tag: 'v1.0.9');
    await u.check();
    expect(u.status, UpdateStatus.current);
    expect(await u.install(), isFalse);
  });

  test('never runs a download that does not match', () async {
    final u = make(digest: 'sha256:${'0' * 64}');
    await u.check();
    expect(await u.install(), isFalse);
    expect(u.status, UpdateStatus.failed);
    expect(launched, isEmpty);
  });

  test('a server error is reported, not thrown', () async {
    final u = make(status: 500);
    await u.check();
    expect(u.error, isNotNull);
  });

  test(
    'is off in development builds',
    () => expect(Updater().enabled, isFalse),
  );
}
