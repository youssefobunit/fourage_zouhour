import 'package:flutter_test/flutter_test.dart';
import 'package:forage/app_updates.dart';

const _channel =
    'https://github.com/youssefobunit/fourage_zouhour/releases/download/windows-updates/';

Map<String, Object?> installer(
  String version, {
  String? url,
  bool ready = true,
}) {
  final name = 'Forage-Zouhour-Setup-$version.exe';
  return {
    'name': name,
    'state': ready ? 'uploaded' : 'starter',
    'browser_download_url': url ?? '$_channel$name',
  };
}

Map<String, Object?> release(List<Object?> assets) => {
  'tag_name': 'windows-updates',
  'draft': false,
  'prerelease': false,
  'assets': assets,
};

void main() {
  test('selects the highest available Windows version regardless of order', () {
    final update = GitHubUpdates.windowsUpdateFrom(
      release([
        installer('1.1.1-111'),
        installer('1.1.0-112'),
        installer('1.1.1-110'),
      ]),
      '1.1.0+19',
    );
    expect(update?.version, '1.1.1+111');
    expect(
      update?.downloadUrl,
      '${_channel}Forage-Zouhour-Setup-1.1.1-111.exe',
    );
  });

  test('ignores current, older, incomplete, and untrusted installers', () {
    expect(
      GitHubUpdates.windowsUpdateFrom(
        release([
          installer('1.1.0-19'),
          installer('1.0.9-900'),
          installer('1.1.1-105', ready: false),
          installer('1.1.1-106', url: 'https://other.example/setup.exe'),
          installer('1.1.1-107', url: '${_channel}setup.exe'),
          {'name': 'app-release.apk'},
        ]),
        '1.1.0+19',
      ),
      isNull,
    );
  });
}
