import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

abstract interface class BiometricLogin {
  Future<bool> isAvailable();
  Future<String?> lastIdentifier();
  Future<bool> wasAsked(String identifier);
  Future<bool> isEnabled(String identifier);
  Future<void> remember(String identifier);
  Future<void> decline(String identifier);
  Future<void> enroll(String identifier, String credential);
  Future<String?> unlock(String identifier);
  Future<void> forget(String identifier);
}

class DeviceBiometricLogin implements BiometricLogin {
  DeviceBiometricLogin();

  static const _preferences = FlutterSecureStorage();
  static const _lastIdentifierKey = 'forage.biometric.last.v1';
  static const _protected = FlutterSecureStorage(
    aOptions: AndroidOptions.biometric(
      storageNamespace: 'forage_biometric_v1',
      enforceBiometrics: true,
      requireBiometricsPerOperation: true,
      biometricType: AndroidBiometricType.strongBiometricOnly,
      resetOnError: false,
      migrateOnAlgorithmChange: false,
      biometricPromptTitle: 'Connexion à Forage',
      biometricPromptSubtitle: 'Confirmez votre identité',
      biometricPromptNegativeButton: 'Annuler',
    ),
    iOptions: IOSOptions(
      accountName: 'forage.biometric.v1',
      accessibility: KeychainAccessibility.unlocked_this_device,
      accessControlFlags: [AccessControlFlag.biometryCurrentSet],
    ),
  );
  final _auth = LocalAuthentication();

  String _normalize(String identifier) => identifier.trim().toLowerCase();

  Future<String> _suffix(String identifier) async {
    final digest = await Sha256().hash(utf8.encode(_normalize(identifier)));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  @override
  Future<bool> isAvailable() async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return false;
    try {
      if (Platform.isAndroid &&
          (await DeviceInfoPlugin().androidInfo).version.sdkInt < 28) {
        return false;
      }
      if (!await _auth.canCheckBiometrics) return false;
      final biometrics = await _auth.getAvailableBiometrics();
      return biometrics.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> lastIdentifier() =>
      _preferences.read(key: _lastIdentifierKey);

  @override
  Future<bool> wasAsked(String identifier) async =>
      await _preferences.read(
        key: 'forage.biometric.decision.${await _suffix(identifier)}',
      ) !=
      null;

  @override
  Future<bool> isEnabled(String identifier) async =>
      await _preferences.read(
        key: 'forage.biometric.decision.${await _suffix(identifier)}',
      ) ==
      'enabled';

  @override
  Future<void> remember(String identifier) async {
    if (await isEnabled(identifier)) {
      await _preferences.write(
        key: _lastIdentifierKey,
        value: _normalize(identifier),
      );
    }
  }

  @override
  Future<void> decline(String identifier) async {
    await _preferences.write(
      key: 'forage.biometric.decision.${await _suffix(identifier)}',
      value: 'declined',
    );
  }

  @override
  Future<void> enroll(String identifier, String credential) async {
    final normalized = _normalize(identifier);
    final suffix = await _suffix(normalized);
    // Android authenticates each protected write. Confirm on iOS before
    // creating the Keychain item, which prompts when read.
    if (Platform.isIOS &&
        !await _auth.authenticate(
          localizedReason: 'Confirmez la connexion biométrique à Forage.',
          biometricOnly: true,
        )) {
      throw StateError('Activation annulée.');
    }
    await _protected.write(key: 'credential.$suffix', value: credential);
    try {
      await _preferences.write(
        key: 'forage.biometric.decision.$suffix',
        value: 'enabled',
      );
      await _preferences.write(key: _lastIdentifierKey, value: normalized);
    } catch (_) {
      await forget(normalized);
      rethrow;
    }
  }

  @override
  Future<String?> unlock(String identifier) async {
    if (!await isEnabled(identifier)) return null;
    return _protected.read(key: 'credential.${await _suffix(identifier)}');
  }

  @override
  Future<void> forget(String identifier) async {
    final suffix = await _suffix(identifier);
    await _protected.delete(key: 'credential.$suffix');
    await _preferences.delete(key: 'forage.biometric.decision.$suffix');
    if (await lastIdentifier() == _normalize(identifier)) {
      await _preferences.delete(key: _lastIdentifierKey);
    }
  }
}
