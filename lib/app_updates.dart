import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

sealed class AppUpdate {
  const AppUpdate._({
    required this.version,
    required this.downloadUrl,
    required this.size,
    required this.sha256,
  });

  final String version;
  final String downloadUrl;
  final int size;
  final String sha256;
  static const _downloadTimeout = Duration(seconds: 30);

  Future<void> _downloadTo(
    File installer, {
    required void Function(double) onProgress,
  }) async {
    final client = HttpClient()..connectionTimeout = _downloadTimeout;
    try {
      final response = await _download(client);
      await saveVerifiedInstaller(
        response.timeout(_downloadTimeout),
        installer,
        onProgress: onProgress,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<HttpClientResponse> _download(HttpClient client) async {
    var uri = Uri.parse(downloadUrl);
    var lastStatus = 0;
    for (var attempt = 0; attempt < 4; attempt++) {
      final request = await client.getUrl(uri).timeout(_downloadTimeout);
      request.followRedirects = false;
      final response = await request.close().timeout(_downloadTimeout);
      lastStatus = response.statusCode;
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
        await response.drain<void>().timeout(_downloadTimeout);
        throw HttpException(
          'إعادة التوجيه غير موثوقة (${redirect.host}).',
        );
      }
      await response.drain<void>().timeout(_downloadTimeout);
      uri = redirect;
    }
    throw HttpException(
      'Le serveur a refusé le téléchargement (HTTP $lastStatus).',
    );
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
}

final class WindowsUpdate extends AppUpdate {
  const WindowsUpdate._({
    required super.version,
    required super.downloadUrl,
    required super.size,
    required super.sha256,
  }) : super._();

  Future<void> startInstaller({
    required void Function(double) onProgress,
  }) async {
    final temp = await Directory.systemTemp.createTemp('forage-update-');
    final installer = File(path.join(temp.path, 'Forage-Zouhour-Setup.exe'));
    try {
      await _downloadTo(installer, onProgress: onProgress);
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
      try {
        if (await installer.exists()) await installer.delete();
        await temp.delete();
      } on FileSystemException {
        // Keep the cause of the failed update visible.
      }
      rethrow;
    }
  }
}

final class AndroidUpdate extends AppUpdate {
  const AndroidUpdate._({
    required super.version,
    required super.downloadUrl,
    required super.size,
    required super.sha256,
    required this.versionCode,
  }) : super._();

  final int versionCode;
  static const _platform = MethodChannel('forage/android_updates');

  Future<bool> startInstaller({
    required void Function(double) onProgress,
  }) async {
    final allowed = await _platform.invokeMethod<bool>(
      'requestInstallPermission',
    );
    if (allowed != true) return false;
    final destination = await _platform.invokeMethod<String>('prepareUpdate');
    if (destination == null) {
      throw StateError('Dossier de mise à jour indisponible.');
    }
    final apk = File(destination);
    try {
      await _downloadTo(apk, onProgress: onProgress);
      await _platform.invokeMethod<void>('installUpdate', versionCode);
      return true;
    } catch (_) {
      try {
        if (await apk.exists()) await apk.delete();
      } on FileSystemException {
        // Keep the cause of the failed update visible.
      }
      rethrow;
    }
  }
}

abstract final class GitHubUpdates {
  static const _releaseApi =
      'https://api.github.com/repos/youssefobunit/fourage_zouhour/releases';
  static const _windowsVersion = String.fromEnvironment(
    'FORAGE_WINDOWS_VERSION',
    defaultValue: '1.1.0+19',
  );
  static const _windowsTag = 'windows-updates';
  static const _androidTag = 'android-updates';
  static const _timeout = Duration(seconds: 8);
  static final _versionPattern = RegExp(
    r'^\d{1,5}\.\d{1,5}\.\d{1,5}\+\d{1,5}$',
  );
  static final _installerPattern = RegExp(
    r'^Forage-Zouhour-Setup-(\d{1,5}\.\d{1,5}\.\d{1,5})-(\d{1,5})\.exe$',
  );
  static final _apkPattern = RegExp(
    r'^Forage-Zouhour-Android-(\d{1,5}\.\d{1,5}\.\d{1,5})-(\d{1,10})\.apk$',
  );
  static final _sha256Pattern = RegExp(r'^sha256:[a-fA-F0-9]{64}$');

  static Future<AppUpdate?> check() async {
    final windows = Platform.isWindows;
    if (!windows && !Platform.isAndroid) return null;
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final installedCode = windows
          ? null
          : await AndroidUpdate._platform.invokeMethod<int>(
              'installedVersionCode',
            );
      if (!windows && installedCode == null) return null;
      final tag = windows ? _windowsTag : _androidTag;
      final endpoint = '$_releaseApi/tags/$tag';
      final request = await client
          .getUrl(Uri.parse(endpoint))
          .timeout(_timeout);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(
          HttpHeaders.userAgentHeader,
          'FORAGE-ZOUHOUR/${installedCode ?? _windowsVersion}',
        );
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) return null;
      final data = jsonDecode(
        await utf8.decoder.bind(response).join().timeout(_timeout),
      );
      return windows
          ? windowsUpdateFrom(data, _windowsVersion)
          : androidUpdateFrom(data, installedCode!);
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
    if (!_versionPattern.hasMatch(currentVersion)) return null;
    WindowsUpdate? latest;
    for (final asset in _releaseAssets(release, _windowsTag)) {
      final match = _installerPattern.firstMatch(asset.name);
      if (match == null) continue;
      final version = '${match[1]}+${match[2]}';
      if (_isNewer(version, latest?.version ?? currentVersion)) {
        latest = WindowsUpdate._(
          version: version,
          downloadUrl: asset.url,
          size: asset.size,
          sha256: asset.sha256,
        );
      }
    }
    return latest;
  }

  static AndroidUpdate? androidUpdateFrom(Object? release, int installedCode) {
    AndroidUpdate? latest;
    for (final asset in _releaseAssets(release, _androidTag)) {
      final match = _apkPattern.firstMatch(asset.name);
      if (match == null) continue;
      final code = int.parse(match[2]!);
      if (code > (latest?.versionCode ?? installedCode) && code <= 2100000000) {
        latest = AndroidUpdate._(
          version: '${match[1]}+$code',
          versionCode: code,
          downloadUrl: asset.url,
          size: asset.size,
          sha256: asset.sha256,
        );
      }
    }
    return latest;
  }

  static Iterable<({String name, String url, int size, String sha256})>
  _releaseAssets(Object? release, String tag) sync* {
    if (release is! Map ||
        release['tag_name'] != tag ||
        release['draft'] != false ||
        release['prerelease'] != false) {
      return;
    }
    final assets = release['assets'];
    if (assets is! List) return;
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
          !_sha256Pattern.hasMatch(digest) ||
          !_isReleaseAssetUrl(url, tag, name)) {
        continue;
      }
      yield (
        name: name,
        url: url,
        size: size,
        sha256: digest.substring('sha256:'.length).toLowerCase(),
      );
    }
  }

  static bool _isReleaseAssetUrl(String url, String tag, String fileName) {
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
        segments[4] == tag &&
        segments[5] == fileName;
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
