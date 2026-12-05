import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as path;

import 'security_config.dart';

class AppUpdate {
  const AppUpdate({required this.version, required this.downloadUrl});

  final String version;
  final String downloadUrl;
}

final class WindowsUpdate extends AppUpdate {
  const WindowsUpdate._({
    required super.version,
    required super.downloadUrl,
    required this.size,
    required this.sha256,
  });

  final int size;
  final String sha256;
  static const _downloadTimeout = Duration(seconds: 30);

  Future<void> startInstaller({
    required void Function(double) onProgress,
  }) async {
    final temp = await Directory.systemTemp.createTemp('forage-update-');
    final installer = File(path.join(temp.path, 'Forage-Zouhour-Setup.exe'));
    final client = HttpClient()..connectionTimeout = _downloadTimeout;
    try {
      final response = await _download(client);
      await saveVerifiedInstaller(
        response.timeout(_downloadTimeout),
        installer,
        onProgress: onProgress,
      );
      await Process.start(installer.path, [
        '/VERYSILENT',
        '/NORESTART',
        '/NORESTARTAPPLICATIONS',
        '/SP-',
        '/FORAGEPID=$pid',
        '/FORAGEEXE=${Platform.resolvedExecutable}',
        '/FORAGECWD=${Directory.current.path}',
      ], mode: ProcessStartMode.detached);
    } catch (_) {
      await _discardInstaller(installer);
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<HttpClientResponse> _download(HttpClient client) async {
    var uri = Uri.parse(downloadUrl);
    for (var attempt = 0; attempt < 4; attempt++) {
      final request = await client.getUrl(uri).timeout(_downloadTimeout);
      request.followRedirects = false;
      final response = await request.close().timeout(_downloadTimeout);
      if (response.statusCode == HttpStatus.ok) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!response.isRedirect || location == null) break;
      final redirect = uri.resolve(location);
      if (redirect.scheme != 'https' ||
          redirect.port != 443 ||
          redirect.userInfo.isNotEmpty ||
          !const {
            'release-assets.githubusercontent.com',
            'objects.githubusercontent.com',
          }.contains(redirect.host)) {
        break;
      }
      await response.drain<void>().timeout(_downloadTimeout);
      uri = redirect;
    }
    throw const HttpException('Téléchargement de la mise à jour indisponible.');
  }

  Future<void> saveVerifiedInstaller(
    Stream<List<int>> bytes,
    File installer, {
    required void Function(double) onProgress,
  }) async {
    final hash = Sha256().toSync().newHashSink();
    var received = 0;
    final file = await installer.open(mode: FileMode.write);
    try {
      await for (final chunk in bytes) {
        received += chunk.length;
        if (received > size) throw const FormatException('Taille incorrecte.');
        hash.add(chunk);
        await file.writeFrom(chunk);
        onProgress(received / size);
      }
      hash.close();
      final digest = (await hash.hash()).bytes
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      if (received != size || digest != sha256) {
        throw const FormatException(
          'Le fichier téléchargé est incomplet ou altéré.',
        );
      }
    } finally {
      await file.close();
    }
  }

  Future<void> _discardInstaller(File installer) async {
    try {
      if (await installer.exists()) await installer.delete();
      await installer.parent.delete();
    } on FileSystemException {
      // Cleanup must not hide the download or installation error.
    }
  }
}

abstract final class GitHubUpdates {
  static const _releaseApi =
      'https://api.github.com/repos/youssefobunit/fourage_zouhour/releases';
  static const _androidVersion = '1.1.0+18';
  static const _windowsVersion = String.fromEnvironment(
    'FORAGE_WINDOWS_VERSION',
    defaultValue: '1.1.0+19',
  );
  static const _windowsTag = 'windows-updates';
  static const _timeout = Duration(seconds: 8);
  static final _versionPattern = RegExp(
    r'^\d{1,5}\.\d{1,5}\.\d{1,5}\+\d{1,5}$',
  );
  static final _installerPattern = RegExp(
    r'^Forage-Zouhour-Setup-(\d{1,5}\.\d{1,5}\.\d{1,5})-(\d{1,5})\.exe$',
  );
  static final _sha256Pattern = RegExp(r'^sha256:[a-fA-F0-9]{64}$');

  static Future<AppUpdate?> check() async {
    final windows = Platform.isWindows;
    if (!windows && !Platform.isAndroid) return null;
    final version = windows ? _windowsVersion : _androidVersion;
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final endpoint = windows
          ? '$_releaseApi/tags/$_windowsTag'
          : '$_releaseApi/latest';
      final request = await client
          .getUrl(Uri.parse(endpoint))
          .timeout(_timeout);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'FORAGE-ZOUHOUR/$version');
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) return null;
      final data = jsonDecode(
        await utf8.decoder.bind(response).join().timeout(_timeout),
      );
      return windows
          ? windowsUpdateFrom(data, version)
          : _androidUpdateFrom(data);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static WindowsUpdate? windowsUpdateFrom(
    Object? release,
    String currentVersion,
  ) {
    if (release is! Map ||
        release['tag_name'] != _windowsTag ||
        release['draft'] != false ||
        release['prerelease'] != false ||
        !_versionPattern.hasMatch(currentVersion)) {
      return null;
    }
    final assets = release['assets'];
    if (assets is! List) return null;
    WindowsUpdate? latest;
    for (final asset in assets.whereType<Map>()) {
      final name = asset['name'];
      final url = asset['browser_download_url'];
      final size = asset['size'];
      final digest = asset['digest'];
      if (name is! String ||
          url is! String ||
          asset['state'] != 'uploaded' ||
          size is! int ||
          size <= 0 ||
          size > 256 * 1024 * 1024 ||
          digest is! String ||
          !_sha256Pattern.hasMatch(digest)) {
        continue;
      }
      final match = _installerPattern.firstMatch(name);
      if (match == null || !_isWindowsInstallerUrl(url, name)) continue;
      final version = '${match[1]}+${match[2]}';
      if (_isNewer(version, latest?.version ?? currentVersion)) {
        latest = WindowsUpdate._(
          version: version,
          downloadUrl: url,
          size: size,
          sha256: digest.substring('sha256:'.length).toLowerCase(),
        );
      }
    }
    return latest;
  }

  static bool _isWindowsInstallerUrl(String url, String fileName) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return false;
    }
    final segments = uri.pathSegments;
    return segments.length == 6 &&
        segments[0] == 'youssefobunit' &&
        segments[1] == 'fourage_zouhour' &&
        segments[2] == 'releases' &&
        segments[3] == 'download' &&
        segments[4] == _windowsTag &&
        segments[5] == fileName;
  }

  static AppUpdate? _androidUpdateFrom(Object? release) {
    if (release is! Map) return null;
    final tag = release['tag_name']?.toString() ?? '';
    final assets = release['assets'];
    if (assets is! List || !_isNewer(tag, _androidVersion)) return null;
    for (final asset in assets.whereType<Map>()) {
      final url = asset['browser_download_url'];
      if (asset['name']?.toString().toLowerCase().endsWith('.apk') == true &&
          url is String &&
          isTrustedUpdateUrl(url)) {
        return AppUpdate(
          version: tag.replaceFirst(RegExp('^[vV]'), ''),
          downloadUrl: url,
        );
      }
    }
    return null;
  }

  static bool _isNewer(String remote, String current) {
    List<int> parts(String value) =>
        RegExp(r'\d+')
            .allMatches(value)
            .map((match) => int.parse(match.group(0)!))
            .toList();
    final a = parts(remote);
    final b = parts(current);
    for (var i = 0; i < max(a.length, b.length); i++) {
      final left = i < a.length ? a[i] : 0;
      final right = i < b.length ? b[i] : 0;
      if (left != right) return left > right;
    }
    return false;
  }
}
