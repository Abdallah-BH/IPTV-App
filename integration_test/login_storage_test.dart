// Checks the operating system's protected storage for real (runs on Windows CI).
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:iptv_app/api/xtream.dart';
import 'package:iptv_app/data/session.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the login is saved, read back and cleared', (_) async {
    // Never touch a real login on a developer's own computer.
    if (await SecureCredentialStore().read() != null) {
      markTestSkipped('A login is already stored here.');
      return;
    }
    await SecureCredentialStore().write(
      const Credentials('http://tv.example:8080', 'ann', 'p/w ü'),
    );
    final c = await SecureCredentialStore().read();
    expect(
      (c?.server, c?.username, c?.password),
      ('http://tv.example:8080', 'ann', 'p/w ü'),
    );
    await SecureCredentialStore().clear();
    expect(await SecureCredentialStore().read(), isNull);
  });
}
