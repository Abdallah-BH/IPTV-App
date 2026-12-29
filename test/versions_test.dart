import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_app/data/versions.dart';

void main() {
  test('versions of a channel share a name', () {
    for (final title in [
      'beIN Sports 1',
      'BEIN SPORTS 1 UHD 8K',
      'beIN Sports 1 FHD',
      'beIN SPORTS 1 ᵁᴴᴰ',
      'beIN Sports 1 ᴴᴰ ᴿᴬᵂ',
      'AR: beIN Sports 1 HD',
      'AR| beIN Sports 1 [1080p] HEVC',
      '|AR| beIN-Sports 1 (Backup)',
      '4K| beIN Sports1 60fps',
      'AR - beIN Sports 1 Full HD',
    ]) {
      expect(channelIdentity(title)?.name, 'beinsports1', reason: title);
    }
    expect(channelIdentity('AR| beIN Sports 1 HD')!.prefix, 'ar');
    expect(channelIdentity('4K| beIN Sports 1')!.prefix, '');
  });

  test('different channels do not', () {
    final names = [
      for (final t in [
        ...['beIN Sports 1 HD', 'beIN Sports 2 HD', 'beIN Sports 11 HD'],
        ...['Film +1 HD', 'Film 1 HD', 'Canal+', 'Canal', 'WWE Raw', 'WWE'],
        ...['HDNet', 'Net', 'الجزيرة HD', 'العربية HD'],
      ])
        channelIdentity(t)!.name,
    ];
    expect(names.toSet(), hasLength(names.length));
  });

  test('a name without any letters matches nothing', () {
    expect(channelIdentity('4K'), isNull);
    expect(channelIdentity('#### 1080p ####'), isNull);
  });
}
