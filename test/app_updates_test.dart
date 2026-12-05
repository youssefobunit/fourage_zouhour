import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forage/app_updates.dart';
import 'package:path/path.dart' as path;

const _channel =
    'https://github.com/youssefobunit/fourage_zouhour/releases/download/windows-updates/';
const _digest =
    'sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';

Map<String, Object?> installer(
  String version, {
  String? url,
  bool ready = true,
  int size = 3,
  String? digest = _digest,
}) {
  final name = 'Forage-Zouhour-Setup-$version.exe';
  return {
    'name': name,
    'state': ready ? 'uploaded' : 'starter',
    'browser_download_url': url ?? '$_channel$name',
    'size': size,
    'digest': digest,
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
          installer('1.1.1-108', digest: null),
          installer('1.1.1-109', digest: 'sha256:invalid'),
          installer('1.1.1-110', size: 0),
          {'name': 'app-release.apk'},
        ]),
        '1.1.0+19',
      ),
      isNull,
    );
  });

  test('verifies the complete installer before allowing it to run', () async {
    final dir = await Directory.systemTemp.createTemp('forage-update-test-');
    final file = File(path.join(dir.path, 'setup.exe'));
    addTearDown(() async {
      if (await file.exists()) await file.delete();
      await dir.delete();
    });
    final update = GitHubUpdates.windowsUpdateFrom(
      release([installer('1.1.1-111')]),
      '1.1.0+19',
    )!;
    final progress = <double>[];
    await update.saveVerifiedInstaller(
      Stream.fromIterable([
        [97],
        [98, 99],
      ]),
      file,
      onProgress: progress.add,
    );
    expect(await file.readAsString(), 'abc');
    expect(progress, [1 / 3, 1]);

    for (final invalid in ['ab', 'abd', 'abcd']) {
      await expectLater(
        update.saveVerifiedInstaller(
          Stream.value(invalid.codeUnits),
          file,
          onProgress: (_) {},
        ),
        throwsFormatException,
      );
    }
  });
}
