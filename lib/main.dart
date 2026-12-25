// this relase is v1.1.82
// hello world
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:camera_platform_interface/camera_platform_interface.dart'
    as camera;
import 'package:flutter/foundation.dart'
    show ValueListenable, compute, listEquals, setEquals;
import 'package:flutter/gestures.dart' show EagerGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image/image.dart' as image;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path/path.dart' show join;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:printing/printing.dart';
import 'package:qr/qr.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:cryptography/cryptography.dart';
import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:file_saver/file_saver.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_updates.dart';
import 'biometric_login.dart';
import 'cloud_sync_client.dart';
import 'device_identity.dart';
import 'session_storage.dart';
import 'security_config.dart';
import 'security_activity_page.dart';
import 'workspace_assistant_client.dart';

part 'catalog_and_filters.dart';
part 'atelier_glass.dart';
part 'atelier_dashboard.dart';
part 'atelier_dashboard_inventory.dart';
part 'atelier_forms.dart';
part 'atelier_liquid.dart';
part 'stock_partners.dart';
part 'stock_consumption.dart';
part 'production_orders.dart';
part 'production_ticket.dart';
part 'validation_editing.dart';
part 'workshop_sync.dart';
part 'workshop_notifications.dart';
part 'workshop_photo.dart';
part 'phone_photo.dart';
part 'operation_capture.dart';
part 'purchase_receipt.dart';
part 'accounting_payments.dart';
part 'tube_montage.dart';
part 'tube_production.dart';
part 'workspace_search.dart';
part 'workspace_assistant.dart';
part 'atelier_settings.dart';

late final DeviceIdentity appDevice;

/// The hosted project remains the safe fallback.  A self-hosted test or
/// production server is selected only by passing SUPABASE_URL and
/// SUPABASE_PUBLISHABLE_KEY when building/running the application.
const _supabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: 'https://jomxwvuackengasnteeq.supabase.co',
);
const _supabasePublishableKey = String.fromEnvironment(
  'SUPABASE_PUBLISHABLE_KEY',
  defaultValue: 'sb_publishable_Yo7doKg9rULQ4Cd6JH_qhA_wQxELhnL',
);
// Detailed server/database errors are opt-in for development only.
const _showStartupDiagnostics = bool.fromEnvironment(
  'FORAGE_DIAGNOSTICS',
  defaultValue: false,
);
const _localDatabaseName = String.fromEnvironment(
  'FORAGE_DATABASE_NAME',
  // Keep this name stable across releases so an in-place update reuses its database.
  // v2 avoids opening an older on-device database containing an oversized
  // photo that Android cannot read. The cloud workspace is restored on launch.
  defaultValue: 'forage-v2.db',
);
// This identity is also verified by Supabase in the owner migration.
const _legacyCategoryId = 'legacy-category';
const _maintenanceOwnerEmail = 'owner@younes.com';

// Android CursorWindow cannot read a database row containing multi-megabyte
// photos. Keep every stored image small enough for a row with several photos.
Uint8List compactImageForStorage(Uint8List bytes) {
  const maximumBytes = 120 * 1024;
  if (bytes.lengthInBytes <= maximumBytes) return bytes;
  final decoded = image.decodeImage(bytes);
  if (decoded == null) return bytes;
  Uint8List? last;
  for (final setting in const [
    (800, 70),
    (640, 60),
    (512, 55),
    (400, 48),
    (320, 42),
  ]) {
    final maxSide = setting.$1;
    final scale = decoded.width > decoded.height
        ? maxSide / decoded.width
        : maxSide / decoded.height;

    final resized = scale < 1
        ? image.copyResize(
            decoded,
            width: (decoded.width * scale).round(),
            height: (decoded.height * scale).round(),
          )
        : decoded;
    last = Uint8List.fromList(image.encodeJpg(resized, quality: setting.$2));
    if (last.lengthInBytes <= maximumBytes) return last;
  }
  return last ?? bytes;
}

String compactImageListJson(String value) {
  try {
    final images = (jsonDecode(value) as List)
        .whereType<String>()
        .map((item) => base64Encode(compactImageForStorage(base64Decode(item))))
        .toList();
    return jsonEncode(images);
  } catch (_) {
    return value;
  }
}

Future<String> passwordFromPattern(String email, List<int> pattern) async {
  final digest = await Sha256().hash(
    utf8.encode(
      'forage-pattern-v1:${email.trim().toLowerCase()}:${pattern.join()}',
    ),
  );
  return 'Fz1!${base64UrlEncode(digest.bytes).replaceAll('=', '')}a';
}

/// Refuses new oversized photos before they reach SQLite or Supabase.
Future<Uint8List?> readAcceptedImage(
  XFile file, {
  required int maximumBytes,
}) async {
  final bytes = await file.readAsBytes();
  return bytes.lengthInBytes <= maximumBytes ? bytes : null;
}

abstract final class SupabaseAccounts {
  static SupabaseClient get _client => Supabase.instance.client;
  static String? _loginNonce;

  static String _newLoginNonce() =>
      '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';

  static void _beginDeviceLogin() {
    _loginNonce = _newLoginNonce();
    _client.headers = {
      ..._client.headers,
      'x-forage-device-id': appDevice.id,
      'x-forage-login-nonce': _loginNonce!,
    };
  }

  static Future<List<AppUser>> loadUsers() async {
    final rows = await _client
        .from('profiles')
        .select()
        .order('full_name', ascending: true);
    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(_fromProfile)
        .toList();
  }

  static Future<AppUser?> currentUser() async {
    final authUser = _client.auth.currentUser;
    if (authUser == null) return null;
    final row = await _client
        .from('profiles')
        .select()
        .eq('id', authUser.id)
        .maybeSingle();
    return row == null ? null : _fromProfile(row);
  }

  static Future<bool> verifyBiometricCredential(
    AppUser account,
    String credential,
  ) async {
    final email = account.email.trim().toLowerCase();
    bool isCurrentAccount() {
      final current = _client.auth.currentUser;
      return current != null &&
          current.id == account.id &&
          current.email?.trim().toLowerCase() == email;
    }

    if (email.isEmpty || !isCurrentAccount()) return false;
    // Check the entered password or pattern without replacing the workshop
    // session or opening another device approval request.
    final verifier = SupabaseClient(
      _supabaseUrl,
      _supabasePublishableKey,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      headers: {'x-forage-device-id': appDevice.id},
    );
    try {
      final response = await verifier.auth.signInWithPassword(
        email: email,
        password: credential,
      );
      return response.user?.id == account.id && isCurrentAccount();
    } on AuthException catch (error) {
      if (error.code == 'invalid_credentials') return false;
      rethrow;
    } finally {
      try {
        if (verifier.auth.currentSession != null) {
          await verifier.auth.signOut(scope: SignOutScope.local);
        }
      } finally {
        await verifier.dispose();
      }
    }
  }

  static Future<LoginResult> signIn(String email, String password) async {
    try {
      if (email.length > 254 || password.isEmpty || password.length > 128) {
        return const LoginResult.failure(LoginFailure.invalidCredentials);
      }
      final response = await _client.auth.signInWithPassword(
        email: email.trim().toLowerCase(),
        password: password,
      );
      if (response.user == null) {
        return const LoginResult.failure(LoginFailure.invalidCredentials);
      }
      _beginDeviceLogin();
      final user = await currentUser();
      if (user == null || !user.canLogIn) {
        await _client.auth.signOut();
        return const LoginResult.failure(LoginFailure.inactiveAccount);
      }
      final access = await _requestDeviceAccess();
      final status = access is Map ? access['status']?.toString() : null;
      switch (status) {
        case 'approved':
          await _recordDeviceLogin();
          return LoginResult.success(user);
        case 'outside_schedule':
          await _client.auth.signOut();
          return const LoginResult.failure(LoginFailure.outsideSchedule);
        case 'rejected':
          await _client.auth.signOut();
          return const LoginResult.failure(LoginFailure.deviceRejected);
        default:
          // Keep this short-lived authentication session while the request is
          // pending, so this screen can poll for the administrator's decision.
          return const LoginResult.failure(LoginFailure.devicePending);
      }
    } on AuthException catch (error) {
      await _clearFailedLogin();
      if (error.statusCode == '429') {
        return const LoginResult.failure(LoginFailure.temporarilyLocked);
      }
      return const LoginResult.failure(LoginFailure.invalidCredentials);
    } on PostgrestException catch (error) {
      await _clearFailedLogin();
      if (error.code == 'PGRST202') {
        return const LoginResult.failure(LoginFailure.serverSetupRequired);
      }
      return const LoginResult.failure(LoginFailure.serviceUnavailable);
    } catch (_) {
      await _clearFailedLogin();
      // A missing database function, a profile not yet created, or a network
      // outage must be reported in the login form instead of silently
      // returning the button to its idle state.
      return const LoginResult.failure(LoginFailure.serviceUnavailable);
    }
  }

  static Future<LoginResult> checkPendingDeviceLogin() async {
    final authUser = _client.auth.currentUser;
    if (authUser == null) {
      return const LoginResult.failure(LoginFailure.invalidCredentials);
    }
    if (_loginNonce == null) _beginDeviceLogin();
    final access = await _requestDeviceAccess();
    final status = access is Map ? access['status']?.toString() : null;
    if (status == 'approved') {
      final user = await currentUser();
      await _recordDeviceLogin();
      return user == null
          ? const LoginResult.failure(LoginFailure.invalidCredentials)
          : LoginResult.success(user);
    }
    if (status == 'rejected') {
      await _client.auth.signOut();
      return const LoginResult.failure(LoginFailure.deviceRejected);
    }
    if (status == 'outside_schedule') {
      await _client.auth.signOut();
      return const LoginResult.failure(LoginFailure.outsideSchedule);
    }
    return const LoginResult.failure(LoginFailure.devicePending);
  }

  static Future<void> _clearFailedLogin() async {
    _loginNonce = null;
    try {
      await _client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {
      // The original sign-in failure still needs to be reported offline.
    }
  }

  static Future<LoginResult> resumeCurrentSession() async {
    if (_client.auth.currentUser == null) {
      return const LoginResult.failure(LoginFailure.invalidCredentials);
    }
    _beginDeviceLogin();
    final user = await currentUser();
    if (user == null || !user.canLogIn) {
      await _client.auth.signOut();
      return const LoginResult.failure(LoginFailure.inactiveAccount);
    }
    final access = await _requestDeviceAccess();
    final status = access is Map ? access['status']?.toString() : null;
    if (status == 'approved') {
      await _recordDeviceLogin();
      return LoginResult.success(user);
    }
    if (status == 'outside_schedule') {
      await _client.auth.signOut();
      return const LoginResult.failure(LoginFailure.outsideSchedule);
    }
    if (status == 'rejected') {
      await _client.auth.signOut();
      return const LoginResult.failure(LoginFailure.deviceRejected);
    }
    return const LoginResult.failure(LoginFailure.devicePending);
  }

  static Future<dynamic> _requestDeviceAccess() => _client.rpc(
    'request_device_access',
    params: {
      'p_device_id': appDevice.id,
      'p_device_label': appDevice.label,
      'p_login_nonce': _loginNonce,
    },
  );

  static Future<void> signOut() async {
    try {
      await _client.rpc('record_forage_device_logout');
    } catch (_) {}
    _loginNonce = null;
    await _client.auth.signOut();
  }

  static Future<void> _recordDeviceLogin() => _client.rpc(
    'record_forage_device_login',
    params: {'p_label': appDevice.label, 'p_nonce': _loginNonce ?? ''},
  );

  static Future<bool> heartbeatDevice() async =>
      await _client.rpc('heartbeat_forage_device') == true;

  static Future<List<DevicePresence>> devicePresence() async {
    final rows = await _client.rpc('list_forage_device_presence') as List;
    return [
      for (final row in rows.cast<Map<String, dynamic>>())
        (
          deviceId: row['device_id'] as String,
          userId: row['user_id'] as String,
          online: row['online'] == true,
        ),
    ];
  }

  static Future<void> updateUser(AppUser user) async {
    if (user.password.isNotEmpty) {
      await _resetUserPassword(user.id, user.password);
    }
    await _client
        .from('profiles')
        .update({
          'full_name': user.fullName,
          'username': user.username,
          'role': user.effectiveRole.name,
          'status': switch (user.status) {
            UserStatus.active => 'active',
            UserStatus.onLeave => 'on_leave',
            UserStatus.dismissed => 'dismissed',
          },
          'allowed_pages': user.allowedPages.map((page) => page.name).toList(),
          'writable_pages': user.writablePages
              .map((page) => page.name)
              .toList(),
          'can_export': user.canExport,
          'login_start_time': user.loginStartTime,
          'login_end_time': user.loginEndTime,
        })
        .eq('id', user.id);
  }

  static Future<void> _resetUserPassword(String userId, String password) async {
    final token = _client.auth.currentSession?.accessToken;
    if (token == null) {
      throw StateError('La session administrateur a expiré.');
    }
    final request = await HttpClient().postUrl(
      Uri.parse('$_supabaseUrl/functions/v1/admin-reset-user-password'),
    );
    request.headers
      ..contentType = ContentType.json
      ..set('apikey', _supabasePublishableKey)
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
      ..set('x-forage-device-id', appDevice.id)
      ..set('x-forage-login-nonce', _loginNonce ?? '');
    request.add(
      utf8.encode(jsonEncode({'userId': userId, 'password': password})),
    );
    final response = await request.close();
    final raw = await utf8.decoder.bind(response).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final payload = raw.isEmpty ? null : jsonDecode(raw);
      final reason = payload is Map ? payload['error']?.toString() : null;
      throw StateError(reason ?? 'Impossible de modifier le mot de passe.');
    }
  }

  /// The service role key stays in the Edge Function. The mobile application
  /// sends only the new member details with the administrator's normal
  /// session token.
  static Future<AppUser> createUser(AppUser draft) async {
    try {
      final token = _client.auth.currentSession?.accessToken;
      if (token == null) {
        throw StateError('La session administrateur a expiré.');
      }
      final request = await HttpClient().postUrl(
        Uri.parse('$_supabaseUrl/functions/v1/admin-create-user'),
      );
      request.headers
        ..contentType = ContentType.json
        ..set('apikey', _supabasePublishableKey)
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set('x-forage-device-id', appDevice.id)
        ..set('x-forage-login-nonce', _loginNonce ?? '');
      request.add(
        utf8.encode(
          jsonEncode({
            'fullName': draft.fullName,
            'email': draft.email,
            'username': draft.username,
            'password': draft.password,
            'role': draft.effectiveRole.name,
            'allowedPages': draft.allowedPages
                .map((page) => page.name)
                .toList(),
            'writablePages': draft.writablePages
                .map((page) => page.name)
                .toList(),
          }),
        ),
      );
      final response = await request.close();
      final raw = await utf8.decoder.bind(response).join();
      final data = raw.isEmpty ? null : jsonDecode(raw);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final reason = data is Map ? data['error']?.toString() : null;
        throw StateError(reason ?? 'Erreur serveur (${response.statusCode}).');
      }
      if (data is! Map || data['profile'] is! Map) {
        throw const FormatException('Réponse serveur invalide.');
      }
      return _fromProfile(Map<String, dynamic>.from(data['profile'] as Map));
    } on StateError {
      rethrow;
    } catch (error) {
      throw StateError('Impossible de créer cet utilisateur : $error');
    }
  }

  static Future<List<DeviceAccessRequest>> pendingDeviceRequests() async {
    final rows = await _client
        .from('device_access_requests')
        .select('id, user_id, device_id, device_label, requested_at')
        .eq('status', 'pending')
        .order('requested_at', ascending: true);
    return (rows as List).cast<Map<String, dynamic>>().map((row) {
      return DeviceAccessRequest(
        id: row['id'] as String,
        userId: row['user_id'] as String,
        userLabel: row['user_id'] as String,
        deviceId: row['device_id'] as String,
        deviceLabel: row['device_label'] as String? ?? 'Appareil inconnu',
        requestedAt: DateTime.parse(row['requested_at'] as String).toLocal(),
      );
    }).toList();
  }

  static Future<void> decideDeviceRequest(
    DeviceAccessRequest request, {
    required bool approve,
    bool makePrimary = false,
  }) async {
    await _client.rpc(
      'decide_device_access_request',
      params: {
        'p_request_id': request.id,
        'p_approve': approve,
        'p_make_primary': makePrimary,
      },
    );
  }

  static Future<List<TrustedDevice>> trustedDevices() async {
    final rows = await _client.rpc('list_forage_device_activity');
    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(TrustedDevice.fromRow)
        .toList();
  }

  static Future<void> setDeviceStatus(String id, String status) => _client.rpc(
    'set_forage_device_status',
    params: {'p_device_id': id, 'p_status': status},
  );

  static AppUser _fromProfile(Map<String, dynamic> row) {
    final email = (row['email'] as String? ?? '').trim();
    final username = (row['username'] as String?)?.trim();
    final roleName = row['role'] as String? ?? UserRole.visitor.name;
    final role =
        UserRole.values.where((value) => value.name == roleName).firstOrNull ??
        UserRole.visitor;
    final allowedPages = _pages(row['allowed_pages']);
    final writablePages = _pages(row['writable_pages']);
    final status = switch (row['status'] as String?) {
      'on_leave' => UserStatus.onLeave,
      'dismissed' => UserStatus.dismissed,
      _ => UserStatus.active,
    };
    return AppUser(
      id: row['id'] as String,
      username: username?.isNotEmpty == true
          ? username!
          : (email.isEmpty ? 'utilisateur' : email.split('@').first),
      password: '',
      email: email,
      fullName: (row['full_name'] as String?)?.trim().isNotEmpty == true
          ? (row['full_name'] as String).trim()
          : email,
      admin: role == UserRole.admin,
      role: role,
      roles: {role},
      allowedPages: row['allowed_pages'] == null ? null : allowedPages,
      writablePages: row['writable_pages'] == null ? null : writablePages,
      status: status,
      canExport: row['can_export'] == true,
      loginStartTime: row['login_start_time'] as String?,
      loginEndTime: row['login_end_time'] as String?,
      developerAccess: row['developer_access'] == true,
      isPrivateOwner:
          email.toLowerCase() == _maintenanceOwnerEmail &&
          role == UserRole.admin &&
          status == UserStatus.active,
    );
  }

  static Set<AppPage> _pages(Object? raw) {
    if (raw is! List) return {};
    return raw
        .map((value) => value.toString())
        .map(
          (name) =>
              AppPage.values.where((page) => page.name == name).firstOrNull,
        )
        .whereType<AppPage>()
        .toSet();
  }
}

class DeviceAccessRequest {
  const DeviceAccessRequest({
    required this.id,
    required this.userId,
    required this.userLabel,
    required this.deviceId,
    required this.deviceLabel,
    required this.requestedAt,
  });

  final String id;
  final String userId;
  final String userLabel;
  final String deviceId;
  final String deviceLabel;
  final DateTime requestedAt;
}

typedef DevicePresence = ({String deviceId, String userId, bool online});

class TrustedDevice {
  const TrustedDevice({
    required this.id,
    required this.userId,
    required this.label,
    required this.primary,
    required this.status,
    required this.email,
    this.lastLoginAt,
    this.lastLogoutAt,
  });
  factory TrustedDevice.fromRow(Map<String, dynamic> row) => TrustedDevice(
    id: row['id'] as String,
    userId: row['user_id'] as String,
    label: row['device_label'] as String? ?? 'Appareil inconnu',
    primary: row['is_primary'] == true,
    status: row['access_status'] as String? ?? 'active',
    email: row['email'] as String? ?? '',
    lastLoginAt: row['last_login_at'] == null
        ? null
        : DateTime.parse(row['last_login_at'] as String).toLocal(),
    lastLogoutAt: row['last_logout_at'] == null
        ? null
        : DateTime.parse(row['last_logout_at'] as String).toLocal(),
  );
  final String id;
  final String userId;
  final String label;
  final bool primary;
  final String status;
  final String email;
  final DateTime? lastLoginAt;
  final DateTime? lastLogoutAt;
}

abstract final class AppPalette {
  static const primary = Color(0xFF167CE3);
  static const primaryDark = Color(0xFF075DBA);
  static const secondary = Color(0xFF4B91F2);
  static const soft = Color(0xFFF0F8FF);
  static const background = Color(0xFFE4F3FF);
  static const text = Color(0xFF102A52);
  static const muted = Color(0xFF47688F);
  static const coral = Color(0xFFE26C8C);
  static const mint = Color(0xFF12BFA0);
  static const amber = Color(0xFFE39A32);
  static const lilac = Color(0xFF7778F4);
  static const surface = Color(0xFFF5FBFF);
  static const surfaceRaised = Color(0xFFDCEEFF);
  static const line = Color(0xFF9BC9F3);
  static const desktopRail = Color(0xFFEAF6FF);
  static const desktopCanvas = Color(0xFFDFF1FF);
  static const desktopAccent = primary;
  static const desktopAccentSoft = Color(0xFFCDE7FF);
}

/// The workshop opens in light blue by default.  Dark mode is opt-in and is
/// stored locally for the current device, so one person's choice doesn't
/// change the appearance for everyone else in the workshop.
enum ForageAppearance { light, dark }

class ForageAppearanceScope extends InheritedWidget {
  const ForageAppearanceScope({
    super.key,
    required this.appearance,
    required this.onChanged,
    required super.child,
  });

  final ForageAppearance appearance;
  final ValueChanged<ForageAppearance> onChanged;

  bool get isDark => appearance == ForageAppearance.dark;

  static ForageAppearanceScope of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<ForageAppearanceScope>();
    assert(
      scope != null,
      'ForageAppearanceScope is missing from the widget tree.',
    );
    return scope!;
  }

  void setDark(bool enabled) =>
      onChanged(enabled ? ForageAppearance.dark : ForageAppearance.light);

  void toggle() => setDark(!isDark);

  @override
  bool updateShouldNotify(covariant ForageAppearanceScope oldWidget) =>
      appearance != oldWidget.appearance || onChanged != oldWidget.onChanged;
}

/// The night presentation has its own scene and components.  It deliberately
/// does not recolour the light interface: a global colour filter makes glass
/// opaque and also damages product imagery.
class _DarkLiquidAppearance extends StatelessWidget {
  const _DarkLiquidAppearance({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class _AppearanceCanvas extends StatelessWidget {
  const _AppearanceCanvas({required this.dark, required this.child});

  final bool dark;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      dark ? _DarkLiquidAppearance(child: child) : child;
}

/// Colours for shared components that are used outside Material controls.
/// Several catalogue pages use small reusable labels with an explicit colour;
/// deriving them here stops the dark workspace from inheriting navy text from
/// the original light palette.
Color _atelierForeground(BuildContext context) =>
    Theme.of(context).colorScheme.onSurface;

Color _atelierMuted(BuildContext context) =>
    Theme.of(context).colorScheme.onSurfaceVariant;

Color _atelierSuccess(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF9BE8CE)
    : const Color(0xFF166B58);

Color _atelierWarning(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFFFCC98)
    : const Color(0xFF92400E);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  validatePublicBackendConfig(_supabaseUrl, _supabasePublishableKey);
  // A secure-storage or device-info plugin must never prevent the UI from
  // opening. A temporary id merely requires a new approval once storage is
  // available again.
  appDevice = await DeviceIdentity.load().timeout(
    const Duration(seconds: 5),
    onTimeout: () => DeviceIdentity(
      id: 'temporary-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}',
      label: 'Appareil temporaire',
    ),
  );
  await Supabase.initialize(
    url: _supabaseUrl,
    publishableKey: _supabasePublishableKey,
    debug: false,
    authOptions: FlutterAuthClientOptions(
      localStorage: SecureSessionStorage(_supabaseUrl),
      detectSessionInUri: false,
    ),
    headers: {'x-forage-device-id': appDevice.id},
  );
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  } else {
    // Android and iOS use sqflite's native database implementation. Without
    // this assignment, the FFI factory is the only configured backend and the
    // workshop cannot open after a mobile login.
    databaseFactory = sqflite.databaseFactory;
  }
  await AppNotifications.initialize();
  runApp(const ForageApp());
}

abstract final class AppNotifications {
  static final _notifications = FlutterLocalNotificationsPlugin();

  static Future<void> initialize() async {
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        windows: WindowsInitializationSettings(
          appName: 'Forage Zouhour',
          appUserModelId: 'ForageZouhour.Workshop',
          guid: 'f1f9bb1d-42ad-4c44-9d7d-7a8e0d07f1c8',
        ),
      );
      await _notifications.initialize(settings);
      await _notifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    } catch (_) {
      // Notifications are optional on desktop platforms and must never block
      // the workshop from opening.
    }
  }

  static Future<void> show({
    required String title,
    required String body,
  }) async {
    try {
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'workshop_events',
          'Événements de l’atelier',
          channelDescription: 'Alertes de stock, opérations et contrôles',
          importance: Importance.high,
          priority: Priority.high,
        ),
        windows: WindowsNotificationDetails(
          duration: WindowsNotificationDuration.long,
        ),
      );
      await _notifications.show(
        DateTime.now().microsecondsSinceEpoch.remainder(1 << 31),
        title,
        body,
        details,
      );
    } catch (_) {
      // A missing platform capability should not interrupt the business flow.
    }
  }

  static Future<void> cancelAll() async {
    try {
      await _notifications.cancelAll();
    } catch (_) {
      // Some desktop installations do not expose a notification history.
    }
  }
}

enum UserRole {
  admin,
  operator,
  visitor,
  validation,
  machineManager,
  accountant,
}

/// Pages are granted independently from roles. Roles remain useful shortcuts,
/// while this list lets an administrator give a person only the screens needed.
enum AppPage {
  dashboard,
  products,
  stock,
  machines,
  team,
  validation,
  analytics,
}

extension AppPageLabel on AppPage {
  String get label => switch (this) {
    AppPage.dashboard => 'Accueil',
    AppPage.products => 'Produits',
    AppPage.stock => 'Stock',
    AppPage.machines => 'Machines',
    AppPage.team => 'Équipe',
    AppPage.validation => 'Validations',
    AppPage.analytics => 'Analyses',
  };
}

enum UserStatus { active, onLeave, dismissed }

enum LoginFailure {
  invalidCredentials,
  temporarilyLocked,
  inactiveAccount,
  devicePending,
  deviceRejected,
  outsideSchedule,
  serverSetupRequired,
  serviceUnavailable,
}

class LoginResult {
  const LoginResult.success(this.user) : failure = null;
  const LoginResult.failure(this.failure) : user = null;
  final AppUser? user;
  final LoginFailure? failure;
  bool get succeeded => user != null;
}

extension UserStatusLabel on UserStatus {
  String get label => switch (this) {
    UserStatus.active => 'Actif',
    UserStatus.onLeave => 'En congé',
    UserStatus.dismissed => 'Licencié définitivement',
  };
}

extension UserRoleLabel on UserRole {
  String get label => switch (this) {
    UserRole.admin => 'Administrateur',
    UserRole.operator => 'Opérateur',
    UserRole.visitor => 'Visiteur',
    UserRole.validation => 'Validation',
    UserRole.machineManager => 'Responsable machine',
    UserRole.accountant => 'Comptable',
  };
}

class AppUser {
  AppUser({
    required this.id,
    required this.username,
    required this.password,
    required this.fullName,
    this.email = '',
    this.admin = false,
    this.role = UserRole.operator,
    Set<UserRole>? roles,
    Set<AppPage>? allowedPages,
    Set<AppPage>? writablePages,
    this.status = UserStatus.active,
    this.leaveUntil,
    this.isPrivateOwner = false,
    this.developerAccess = false,
    this.canExport = false,
    this.loginStartTime,
    this.loginEndTime,
  }) : roles = roles ?? {if (admin) UserRole.admin else role},
       allowedPages =
           allowedPages ??
           _defaultPages(roles ?? {if (admin) UserRole.admin else role}),
       writablePages =
           writablePages ??
           _defaultWritablePages(
             roles ?? {if (admin) UserRole.admin else role},
           );
  final String id;
  final String username;
  final String password;
  final String fullName;
  final String email;
  final bool admin;

  /// Kept for compatibility with old backups. New records use [roles].
  final UserRole role;
  final Set<UserRole> roles;
  final Set<AppPage> allowedPages;
  final Set<AppPage> writablePages;
  final UserStatus status;
  final DateTime? leaveUntil;
  final bool canExport;

  /// A null pair means no daily time limit. Stored as HH:mm:ss in Supabase.
  final String? loginStartTime;
  final String? loginEndTime;

  /// Maintenance access is assigned by the server to selected administrators.
  final bool developerAccess;

  /// The private owner account is intentionally excluded from the team list.
  /// It remains a maintenance account for existing local installations.
  final bool isPrivateOwner;

  static Set<AppPage> _defaultPages(Set<UserRole> values) {
    if (values.contains(UserRole.admin)) return AppPage.values.toSet();
    if (values.contains(UserRole.accountant)) return {};
    final pages = <AppPage>{AppPage.dashboard};
    if (values.contains(UserRole.operator) ||
        values.contains(UserRole.machineManager)) {
      pages.add(AppPage.machines);
    }
    if (values.contains(UserRole.validation)) pages.add(AppPage.validation);
    if (values.contains(UserRole.visitor)) {
      pages.addAll({
        AppPage.dashboard,
        AppPage.products,
        AppPage.stock,
        AppPage.machines,
      });
    }
    return pages;
  }

  static Set<AppPage> _defaultWritablePages(Set<UserRole> values) {
    if (values.contains(UserRole.admin)) return AppPage.values.toSet();
    if (values.contains(UserRole.accountant)) return {};
    if (values.contains(UserRole.operator) ||
        values.contains(UserRole.machineManager)) {
      return {AppPage.machines};
    }
    if (values.contains(UserRole.validation)) return {AppPage.validation};
    return {};
  }

  bool get isAdmin => admin || roles.contains(UserRole.admin);
  UserRole get effectiveRole {
    if (isAdmin) return UserRole.admin;
    if (roles.contains(UserRole.accountant)) return UserRole.accountant;
    if (roles.contains(UserRole.machineManager)) return UserRole.machineManager;
    return roles.first;
  }

  bool get isOperator => roles.contains(UserRole.operator);
  bool get isAccountant => effectiveRole == UserRole.accountant;
  bool get isVisitor => roles.contains(UserRole.visitor);
  bool get isMachineManager => effectiveRole == UserRole.machineManager;
  bool get canManageProductionOrders =>
      canLogIn &&
      isMachineManager &&
      canAccess(AppPage.machines) &&
      canWritePage(AppPage.machines);
  bool get canValidate => isAdmin || roles.contains(UserRole.validation);
  bool get isDeveloper =>
      isAdmin && canLogIn && (isPrivateOwner || developerAccess);

  /// Leave and dismissal block access until an administrator explicitly
  /// reactivates the account. A leave end date is informational only.
  bool get canLogIn => status == UserStatus.active;
  bool canAccess(AppPage page) {
    if (isAccountant) return false;
    if (page == AppPage.team) return isAdmin;
    return isAdmin || allowedPages.contains(page);
  }

  bool canWritePage(AppPage page) =>
      !isAccountant && (isAdmin || writablePages.contains(page));

  AppUser copyWith({
    String? password,
    String? fullName,
    Set<UserRole>? roles,
    Set<AppPage>? allowedPages,
    Set<AppPage>? writablePages,
    UserStatus? status,
    DateTime? leaveUntil,
    bool clearLeaveUntil = false,
    bool? isPrivateOwner,
    bool? developerAccess,
    bool? canExport,
    String? loginStartTime,
    String? loginEndTime,
    bool clearLoginSchedule = false,
  }) => AppUser(
    id: id,
    username: username,
    password: password ?? this.password,
    fullName: fullName ?? this.fullName,
    email: email,
    admin: (roles ?? this.roles).contains(UserRole.admin),
    role: (roles ?? this.roles).first,
    roles: roles ?? this.roles,
    allowedPages: allowedPages ?? this.allowedPages,
    writablePages: writablePages ?? this.writablePages,
    status: status ?? this.status,
    leaveUntil: clearLeaveUntil ? null : (leaveUntil ?? this.leaveUntil),
    isPrivateOwner: isPrivateOwner ?? this.isPrivateOwner,
    developerAccess: developerAccess ?? this.developerAccess,
    canExport: canExport ?? this.canExport,
    loginStartTime: clearLoginSchedule
        ? null
        : (loginStartTime ?? this.loginStartTime),
    loginEndTime: clearLoginSchedule
        ? null
        : (loginEndTime ?? this.loginEndTime),
  );
}

class UserSession {
  const UserSession({
    required this.id,
    required this.userId,
    required this.loggedInAt,
    this.loggedOutAt,
  });
  final String id;
  final String userId;
  final DateTime loggedInAt;
  final DateTime? loggedOutAt;
}

/// Encryption helpers used only for backup files.
abstract final class PasswordSecurity {
  static const _iterations = 310000;
  static final _algorithm = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _iterations,
    bits: 256,
  );

  static Future<Map<String, String>> encryptBackup(
    Uint8List plaintext,
    String passphrase,
  ) async {
    final salt = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final nonce = List<int>.generate(12, (_) => Random.secure().nextInt(256));
    final key = await _algorithm.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: salt,
    );
    final box = await AesGcm.with256bits().encrypt(
      plaintext,
      secretKey: key,
      nonce: nonce,
    );
    return {
      'salt': base64UrlEncode(salt),
      'nonce': base64UrlEncode(nonce),
      'ciphertext': base64UrlEncode(box.cipherText),
      'mac': base64UrlEncode(box.mac.bytes),
    };
  }

  static Future<Uint8List> decryptBackup(
    Map<dynamic, dynamic> envelope,
    String passphrase,
  ) async {
    try {
      final salt = base64Url.decode(envelope['salt'] as String);
      final key = await _algorithm.deriveKey(
        secretKey: SecretKey(utf8.encode(passphrase)),
        nonce: salt,
      );
      final box = SecretBox(
        base64Url.decode(envelope['ciphertext'] as String),
        nonce: base64Url.decode(envelope['nonce'] as String),
        mac: Mac(base64Url.decode(envelope['mac'] as String)),
      );
      return Uint8List.fromList(
        await AesGcm.with256bits().decrypt(box, secretKey: key),
      );
    } catch (_) {
      throw const FormatException(
        'Mot de passe incorrect ou sauvegarde altérée.',
      );
    }
  }
}

/// Passwords are stored as a slow, salted one-way derivation.  This is kept
/// separate from backup encryption: a password verifier must never be usable
/// to recover the original password.
abstract final class CredentialSecurity {
  static const _prefix = r'$pbkdf2-sha256$v1$';
  static const _iterations = 600000;

  static bool isHash(String value) => value.startsWith(_prefix);

  /// Native builds run this deliberately expensive operation off the UI
  /// isolate, so a secure login never freezes the form.
  static Future<String> hash(String password) => compute(
    _hashCredentialPassword,
    password,
    debugLabel: 'Password hashing',
  );

  static Future<bool> verify(String password, String encoded) => compute(
    _verifyCredentialPassword,
    {'password': password, 'encoded': encoded},
    debugLabel: 'Password verification',
  );

  static bool _constantTimeEquals(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    var difference = 0;
    for (var index = 0; index < left.length; index++) {
      difference |= left[index] ^ right[index];
    }
    return difference == 0;
  }
}

Future<String> _hashCredentialPassword(String password) async {
  final salt = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  final algorithm = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: CredentialSecurity._iterations,
    bits: 256,
  );
  final key = await algorithm.deriveKey(
    secretKey: SecretKey(utf8.encode(password)),
    nonce: salt,
  );
  final bytes = await key.extractBytes();
  return '${CredentialSecurity._prefix}${base64UrlEncode(salt)}\$${base64UrlEncode(bytes)}';
}

Future<bool> _verifyCredentialPassword(Map<String, String> input) async {
  final encoded = input['encoded'];
  final password = input['password'];
  if (encoded == null ||
      password == null ||
      !CredentialSecurity.isHash(encoded)) {
    return false;
  }
  final parts = encoded
      .substring(CredentialSecurity._prefix.length)
      .split(r'$');
  if (parts.length != 2) return false;
  try {
    final salt = base64Url.decode(parts[0]);
    final expected = base64Url.decode(parts[1]);
    if (salt.length != 16 || expected.length != 32) return false;
    final algorithm = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: CredentialSecurity._iterations,
      bits: 256,
    );
    final key = await algorithm.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    return CredentialSecurity._constantTimeEquals(
      await key.extractBytes(),
      expected,
    );
  } catch (_) {
    return false;
  }
}

class Product {
  const Product({
    required this.id,
    required this.name,
    required this.width,
    required this.lengthMeters,
    required this.lengthUnit,
    required this.thickness,
    required this.kind,
    required this.initialStock,
    required this.initialDepotId,
    required this.material,
    this.hoseUnit = HoseUnit.piece,
    this.metersPerPiece,
    this.diameter,
    this.diameterIsExternal = true,
    this.diameterCalculatedFromDimensions = false,
    this.reference = '',
    this.image,
    this.parentProductId,
    this.productionInput,
    this.productionOutput,
    this.catalogType,
    this.note,
    this.stockUnit = InventoryUnit.piece,
  });
  final String id;
  final String name;

  /// Width is stored in metres and thickness in millimetres.
  final double width;

  /// The canonical value used in all calculations.
  final double lengthMeters;
  final LengthUnit lengthUnit;
  final double thickness;
  final ProductKind kind;

  /// Quantity available when the product is first created.
  final int initialStock;
  final String initialDepotId;
  final MaterialType material;
  final HoseUnit hoseUnit;

  /// Used only for pipes managed by piece: their length in metres.
  final double? metersPerPiece;

  /// Manually entered diameter in millimetres for diameter-based items.
  final double? diameter;

  /// Whether [diameter] is the outside diameter. The other diameter is
  /// calculated with the wall thickness (outside = inside + 2 × thickness).
  final bool diameterIsExternal;

  /// New diameter products use the entered length, width and thickness to
  /// calculate both diameters. Older records keep their manually entered
  /// diameter so existing data remains unchanged.
  final bool diameterCalculatedFromDimensions;
  final String reference;
  final Uint8List? image;

  /// A manufactured variant points to its dimensionless production template.
  /// Templates have no parent; each produced size gets its own product row.
  final String? parentProductId;
  final bool? productionInput;
  final bool? productionOutput;
  final CatalogProductType? catalogType;
  final String? note;

  /// Unit used to count stock for products entered as "Autre".
  /// Older products default to pieces for backwards compatibility.
  final InventoryUnit stockUnit;

  double get lengthInChosenUnit => lengthMeters / lengthUnit.metres;
  bool get manufactured => kind == ProductKind.manufactured;
  bool get isManufacturedTemplate =>
      parentProductId == null && (productionOutput ?? manufactured);
  bool get hasFixedProductionOutput => productionOutput == true;
  bool get hasEnteredProductionDiameter =>
      manufactured && hasFixedProductionOutput;
  bool get isDiameterOnly =>
      isDiameterBased && !diameterCalculatedFromDimensions && thickness == 0;
  bool get isManufacturedVariant => manufactured && parentProductId != null;
  bool get isTubeMontage =>
      parentProductId != null && id.startsWith('$parentProductId-montage-');
  bool get isHose => kind == ProductKind.hose;
  bool get hoseManagedByMeter => isHose && hoseUnit == HoseUnit.meter;
  bool get isDiameterBased => kind == ProductKind.diameter;
  bool get isOther => catalogType == CatalogProductType.other;
  bool get canBeUsedInMachine =>
      !isOther && (productionInput ?? kind == ProductKind.standard);
  bool get canBePurchased => !manufactured || canBeUsedInMachine;
  String get displayReference => reference.isEmpty ? name : reference;
  String get typeLabel => catalogType?.label ?? kind.label;

  bool get hasCalculatedDiameters =>
      (kind == ProductKind.standard && !isOther) ||
      (isDiameterBased && diameterCalculatedFromDimensions);

  /// The outside diameter is the displayed largeur divided by π. The inside
  /// diameter is the outside diameter minus twice the thickness. Every term
  /// is converted to centimetres before calculation.
  double? get outsideDiameter => hasCalculatedDiameters
      ? lengthMeters * 100 / 3.14
      : !(isDiameterBased || hasEnteredProductionDiameter) || diameter == null
      ? null
      : diameterIsExternal
      ? diameter! / 10
      : (diameter! + (2 * thickness)) / 10;
  double? get insideDiameter => hasCalculatedDiameters
      ? (outsideDiameter ?? 0) - (2 * (thickness / 10))
      : !isDiameterBased || isDiameterOnly || diameter == null
      ? null
      : diameterIsExternal
      ? (diameter! - (2 * thickness)) / 10
      : diameter! / 10;
  double? get displayedDiameter => outsideDiameter;
  String get displayedDiameterUnit => 'cm';
  double get kilogramsPerPiece => kilogramsForDimensions(
    widthMeters: width,
    lengthMeters: lengthMeters,
    thicknessMillimetres: thickness,
    densityKilogramsPerCubicMeter: material.density,
  );
}

/// Result returned by the product form. Categories retain their product lists,
/// so the selected category is saved alongside a new raw product.
class ProductCreation {
  const ProductCreation({
    required this.product,
    required this.categoryId,
    required this.modelId,
    this.montages = const [],
  });

  final Product product;
  final String categoryId;
  final String? modelId;
  final List<Product> montages;
}

class Depot {
  const Depot({
    required this.id,
    required this.name,
    this.image,
    this.note,
    this.type,
  });
  static const noteMaxLength = 60;

  final String id;
  final String name;
  final Uint8List? image;
  final String? note;
  final DepotType? type;
}

enum DepotType {
  stock('Dépôt de stock'),
  production('Dépôt de production');

  const DepotType(this.label);
  final String label;
}

enum MaterialType { steel, pvc, trs }

enum HoseUnit { piece, meter }

extension HoseUnitLabel on HoseUnit {
  String get label => switch (this) {
    HoseUnit.piece => 'Par pièce',
    HoseUnit.meter => 'Par mètre',
  };
}

enum ProductKind { standard, hose, manufactured, diameter }

enum CatalogProductType {
  sheet,
  perforatedSheet,
  trsTube,
  pvcTube,
  drillBit,
  other;

  String get label => switch (this) {
    sheet => 'Tôles',
    perforatedSheet => 'Tôles crépinées',
    trsTube => 'Tube TRS',
    pvcTube => 'Tube PVC',
    drillBit => 'Foret',
    other => 'Autre',
  };

  ProductKind get kind => switch (this) {
    sheet || perforatedSheet || other => ProductKind.standard,
    trsTube || pvcTube => ProductKind.manufactured,
    drillBit => ProductKind.diameter,
  };

  MaterialType? get fixedMaterial => switch (this) {
    trsTube => MaterialType.trs,
    pvcTube => MaterialType.pvc,
    _ => null,
  };

  bool get supportsMontages => this == trsTube || this == pvcTube;
}

extension ProductKindLabel on ProductKind {
  String get label => switch (this) {
    ProductKind.standard => 'Produit standard',
    ProductKind.hose => 'Tuyau',
    ProductKind.manufactured => 'Produit fabriqué en usine',
    ProductKind.diameter => 'Foret / produit par diamètre',
  };
}

enum InventoryUnit { piece, meter, centimeter, kilogram, litre, tonne }

extension InventoryUnitLabel on InventoryUnit {
  String get label => switch (this) {
    InventoryUnit.piece => 'Pièce',
    InventoryUnit.meter => 'Mètre',
    InventoryUnit.centimeter => 'Centimètre',
    InventoryUnit.kilogram => 'Kilogramme',
    InventoryUnit.litre => 'litre',
    InventoryUnit.tonne => 'Tonne',
  };

  String get shortLabel => switch (this) {
    InventoryUnit.piece => 'pièce(s)',
    InventoryUnit.meter => 'm',
    InventoryUnit.centimeter => 'cm',
    InventoryUnit.kilogram => 'kg',
    InventoryUnit.litre => 'L',
    InventoryUnit.tonne => 't',
  };
}

String formatQuantity(double value, InventoryUnit unit) {
  if (unit == InventoryUnit.kilogram && value.abs() >= 1000) {
    return '${formatNumber(value / 1000)} t';
  }
  return '${formatNumber(value)} ${unit.shortLabel}';
}

int piecesForQuantity(Product product, double quantity, InventoryUnit unit) {
  // For an "Autre" product the selected unit is the inventory unit itself,
  // not a dimension used to convert a physical piece. Keep the existing
  // integer stock representation while preserving the unit in movements.
  if (product.isOther) {
    return quantity <= 0 ? 0 : quantity.ceil();
  }
  final perPiece = switch (unit) {
    InventoryUnit.piece => 1.0,
    InventoryUnit.meter => product.lengthMeters,
    InventoryUnit.centimeter => product.lengthMeters * 100,
    InventoryUnit.kilogram => product.kilogramsPerPiece,
    // A litre is a direct inventory unit when selected for an "Autre"
    // product. Keep a safe one-to-one fallback for legacy product types.
    InventoryUnit.litre => 1.0,
    InventoryUnit.tonne => 1.0,
  };
  if (quantity <= 0 || perPiece <= 0) return 0;
  return (quantity / perPiece).ceil();
}

class Supplier {
  const Supplier({
    required this.id,
    required this.name,
    required this.company,
    required this.contact,
    required this.images,
    this.fax = '',
    this.ice = '',
  });
  final String id;
  final String name;
  final String company;
  final String contact;
  final List<Uint8List> images;
  final String fax;
  final String ice;
}

class Client {
  const Client({
    required this.id,
    required this.name,
    required this.company,
    required this.phone,
    required this.ice,
    required this.images,
  });
  final String id;
  final String name;
  final String company;
  final String phone;
  final String ice;
  final List<Uint8List> images;
}

/// Indicates who bears the delivery cost for a purchase or a sale.
enum TransportCharge { client, company, shared, none }

extension TransportChargeLabel on TransportCharge {
  String get label => switch (this) {
    TransportCharge.client => 'À la charge du client',
    TransportCharge.company => 'À la charge de la société',
    TransportCharge.shared => 'À la charge de la société et du client',
    TransportCharge.none => 'Aucune',
  };
}

class Competitor {
  const Competitor({required this.id, required this.name});
  final String id;
  final String name;
}

enum PaymentSource { forageZouhour, sousseUrban, competitor }

extension PaymentSourceLabel on PaymentSource {
  String get label => switch (this) {
    PaymentSource.forageZouhour => 'Forage Zouhour',
    PaymentSource.sousseUrban => 'Sousse Urban',
    PaymentSource.competitor => 'Compétiteur',
  };
}

/// A payment line is intentionally independent so an operation can be paid
/// by several company accounts and/or several competitors.
class PaymentAllocation {
  const PaymentAllocation({
    required this.source,
    required this.mode,
    required this.amount,
    this.competitorId,
  });
  final PaymentSource source;
  final String? competitorId;
  final String mode;
  final double amount;
}

/// Persisted payment line linked to one purchase or one sale.
class TransactionPayment {
  const TransactionPayment({
    required this.id,
    required this.source,
    required this.mode,
    required this.amount,
    required this.createdAt,
    this.saleId,
    this.stockAdditionId,
    this.competitorId,
  });
  final String id;
  final String? saleId;
  final int? stockAdditionId;
  final PaymentSource source;
  final String? competitorId;
  final String mode;
  final double amount;
  final DateTime createdAt;
}

class PaymentEntryResult {
  const PaymentEntryResult({
    required this.allocations,
    required this.newCompetitors,
  });
  bool get paid => allocations.isNotEmpty;
  final List<PaymentAllocation> allocations;
  final List<Competitor> newCompetitors;
}

class Sale {
  const Sale({
    required this.id,
    required this.productId,
    required this.depotId,
    required this.clientId,
    required this.pieces,
    required this.quantity,
    required this.unit,
    required this.images,
    required this.createdAt,
    this.operationDate,
    this.draft = true,
    this.transportCharge = TransportCharge.none,
    this.payments = const [],
  });
  final String id;
  final String productId;
  final String depotId;
  final String clientId;
  final int pieces;
  final double quantity;
  final InventoryUnit unit;
  final List<Uint8List> images;
  final DateTime createdAt;
  final DateTime? operationDate;
  final bool draft;
  final TransportCharge transportCharge;
  final List<PaymentAllocation> payments;
}

/// A depot-to-depot movement has no effect on stock until it is approved.
class StockTransfer {
  const StockTransfer({
    required this.id,
    required this.productId,
    required this.sourceDepotId,
    required this.destinationDepotId,
    required this.pieces,
    required this.createdAt,
    this.draft = true,
  });
  final String id;
  final String productId;
  final String sourceDepotId;
  final String destinationDepotId;
  final int pieces;
  final DateTime createdAt;
  final bool draft;
}

/// A return is kept separately from its sale so the original invoice remains
/// auditable; it becomes available in its depot only once approved.
class SaleReturn {
  const SaleReturn({
    required this.id,
    required this.saleId,
    required this.productId,
    required this.depotId,
    required this.pieces,
    required this.createdAt,
    this.status = ReturnValidationStatus.pending,
  });
  final String id;
  final String saleId;
  final String productId;
  final String depotId;
  final int pieces;
  final DateTime createdAt;
  final ReturnValidationStatus status;
}

/// A return changes stock only after it is accepted by a validator.
enum ReturnValidationStatus { pending, approved, rejected }

extension ReturnValidationStatusLabel on ReturnValidationStatus {
  String get label => switch (this) {
    ReturnValidationStatus.pending => 'En attente de validation',
    ReturnValidationStatus.approved => 'Validé',
    ReturnValidationStatus.rejected => 'Refusé',
  };
}

extension MaterialTypeLabel on MaterialType {
  String get label => switch (this) {
    MaterialType.steel => 'Fer / acier',
    MaterialType.pvc => 'PVC',
    MaterialType.trs => 'TRS',
  };
  double get density => switch (this) {
    MaterialType.steel => 7850,
    MaterialType.pvc => 1400,
    MaterialType.trs => 0,
  };
  String get formulaLabel =>
      'largeur × longueur × épaisseur × ${density.toStringAsFixed(0)} kg/m³';
}

/// A model groups products within one category.
class ProductModel {
  const ProductModel({
    required this.id,
    required this.name,
    this.productIds = const [],
    this.image,
  });

  final String id;
  final String name;
  final List<String> productIds;
  final Uint8List? image;

  factory ProductModel.fromJson(Map<String, dynamic> json) => ProductModel(
    id: json['id'] as String,
    name: json['name'] as String,
    productIds: List<String>.from(json['product_ids'] as List),
    image: switch (json['image']) {
      final String encoded => base64Decode(encoded),
      _ => null,
    },
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'product_ids': productIds,
    'image': image == null ? null : base64Encode(image!),
  };

  ProductModel withProducts(Iterable<String> ids) =>
      ProductModel(id: id, name: name, productIds: ids.toList(), image: image);
}

typedef ProductFamily = ProductModel;

class ProductCategory {
  const ProductCategory({
    required this.id,
    required this.name,
    required this.productIds,
    required this.image,
    List<ProductModel> models = const [],
    List<ProductModel>? families,
  }) : models = families ?? models;
  final String id;
  final String name;
  final List<String> productIds;
  final Uint8List image;
  final List<ProductModel> models;

  List<ProductModel> get families => models;

  ProductCategory copyWith({
    String? name,
    List<String>? productIds,
    List<ProductModel>? models,
  }) => ProductCategory(
    id: id,
    name: name ?? this.name,
    productIds: productIds ?? this.productIds,
    image: image,
    models: models ?? this.models,
  );

  ProductCategory withProductInModel(String productId, String? modelId) {
    final destination = models
        .where((model) => model.id == modelId)
        .firstOrNull;
    final updated = copyWith(productIds: {...productIds, productId}.toList());
    if (destination != null) {
      return updated.withModel(
        destination.withProducts({...destination.productIds, productId}),
      );
    }
    return updated.copyWith(
      models: [
        for (final model in models)
          model.withProducts(model.productIds.where((id) => id != productId)),
      ],
    );
  }

  ProductCategory withModel(ProductModel model) {
    final assigned = productIds.toSet().intersection(model.productIds.toSet());
    final replacement = model.withProducts(assigned);
    return copyWith(
      models: [
        for (final existing in models)
          if (existing.id == model.id)
            replacement
          else
            existing.withProducts(
              existing.productIds.where((id) => !assigned.contains(id)),
            ),
        if (!models.any((existing) => existing.id == model.id)) replacement,
      ],
    );
  }
}

abstract final class PdfReports {
  static const _brand = 'FORAGE ZOUHOUR';

  static Future<void> printAllProducts({
    required List<Product> products,
    required List<Depot> depots,
    required int Function(String productId, String depotId) depotStock,
  }) async {
    final document = pw.Document();
    final rows = products.map((product) {
      final total = depots.fold<int>(
        0,
        (runningTotal, depot) =>
            runningTotal + depotStock(product.id, depot.id),
      );
      final stockByDepot = depots
          .map(
            (depot) => MapEntry(depot.name, depotStock(product.id, depot.id)),
          )
          .where((entry) => entry.value != 0)
          .map(
            (entry) =>
                '${entry.key}: ${productQuantityLabel(product, entry.value)}',
          )
          .join('\n');
      return [
        product.displayReference,
        productQuantityLabel(product, product.initialStock),
        productQuantityLabel(product, total),
        stockByDepot.isEmpty ? '—' : stockByDepot,
      ];
    }).toList();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (_) => pw.Text(
          '$_brand - Liste des produits',
          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
        ),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('Page ${context.pageNumber} / ${context.pagesCount}'),
        ),
        build: (_) => [
          pw.SizedBox(height: 6),
          pw.Text(
            'État des stocks imprimé le ${_dateLabel(DateTime.now())}',
            style: const pw.TextStyle(color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headers: const [
              'Produit',
              'Stock initial',
              'Stock actuel',
              'Dépôts non vides',
            ],
            data: rows,
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFF3D2BC7),
            ),
            columnWidths: const {
              0: pw.FlexColumnWidth(2),
              1: pw.FlexColumnWidth(1),
              2: pw.FlexColumnWidth(1),
              3: pw.FlexColumnWidth(3),
            },
            cellAlignment: pw.Alignment.centerLeft,
            cellPadding: const pw.EdgeInsets.all(7),
          ),
        ],
      ),
    );
    await Printing.layoutPdf(onLayout: (_) => document.save());
  }

  static Future<void> printProductDetails({
    required Product product,
    required List<ProductCategory> categories,
    required List<Depot> depots,
    required int Function(String productId, String depotId) depotStock,
  }) async {
    final document = pw.Document();
    final categoryNames = categories
        .where((category) => category.productIds.contains(product.id))
        .map((category) => category.name)
        .join(', ');
    final total = depots.fold<int>(
      0,
      (runningTotal, depot) => runningTotal + depotStock(product.id, depot.id),
    );
    final details = [
      ['Nom', product.name],
      if (product.reference.isNotEmpty) ['Référence', product.reference],
      ['Type', product.typeLabel],
      ['Catégorie', categoryNames.isEmpty ? 'Aucune' : categoryNames],
      if (product.isOther)
        ['Note', product.note ?? '']
      else if (product.isDiameterOnly)
        ['Diamètre', 'Ø ${formatNumber(product.diameter ?? 0)} mm']
      else if (product.hasEnteredProductionDiameter) ...[
        ['Matière', product.material.label],
        ['Longueur', '${formatNumber(product.width)} m'],
        [
          'Largeur',
          '${formatNumber(product.lengthInChosenUnit)} ${product.lengthUnit.label}',
        ],
        ['Diamètre', 'Ø ${formatNumber(product.diameter ?? 0)} mm'],
      ] else if (product.isDiameterBased) ...[
        [
          product.diameterIsExternal
              ? 'Diamètre extérieur saisi'
              : 'Diamètre intérieur saisi',
          'Ø ${formatNumber(product.displayedDiameter ?? 0)} ${product.displayedDiameterUnit}',
        ],
        [
          'Diamètre extérieur',
          'Ø ${formatNumber(product.outsideDiameter ?? 0)} cm',
        ],
        [
          'Diamètre intérieur',
          'Ø ${formatNumber(product.insideDiameter ?? 0)} cm',
        ],
        ['Épaisseur', '${formatNumber(product.thickness)} mm'],
      ] else if (product.isHose)
        ['Unité de vente', 'Mètre']
      else ...[
        [
          'Matière',
          '${product.material.label} - ${formatNumber(product.material.density)} kg/m³',
        ],
        [
          'Largeur',
          '${formatNumber(product.lengthInChosenUnit)} ${product.lengthUnit.label} (${formatNumber(product.lengthMeters)} m)',
        ],
        [
          'Diamètre intérieur calculé',
          'Ø ${formatNumber(product.insideDiameter ?? 0)} cm',
        ],
        [
          'Diamètre extérieur calculé',
          'Ø ${formatNumber(product.outsideDiameter ?? 0)} cm',
        ],
        ['Longueur', '${formatNumber(product.width)} m'],
        ['Épaisseur', '${formatNumber(product.thickness)} mm'],
        ['Poids estimé par pièce', formatWeight(product.kilogramsPerPiece)],
      ],
      ['Stock total', productQuantityLabel(product, total)],
      if (!product.isDiameterBased && !product.isOther)
        [
          'Longueur totale en stock',
          '${formatNumber(total * product.lengthMeters)} m',
        ],
      if (!product.isHose && !product.isDiameterBased)
        [
          'Poids total en stock',
          formatWeight(total * product.kilogramsPerPiece),
        ],
    ];
    final stockRows = depots
        .map(
          (depot) => [
            depot.name,
            productQuantityLabel(product, depotStock(product.id, depot.id)),
          ],
        )
        .where((row) => row[1] != productQuantityLabel(product, 0))
        .toList();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (_) => pw.Text(
          '$_brand - Fiche produit',
          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
        ),
        build: (_) => [
          pw.Text(
            product.name,
            style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 14),
          pw.TableHelper.fromTextArray(
            headers: const ['Information', 'Valeur'],
            data: details,
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFF3D2BC7),
            ),
            cellPadding: const pw.EdgeInsets.all(7),
          ),
          pw.SizedBox(height: 20),
          pw.Text(
            'Répartition par dépôt',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          if (stockRows.isEmpty)
            pw.Text('Aucun dépôt ne contient actuellement ce produit.')
          else
            pw.TableHelper.fromTextArray(
              headers: const ['Dépôt', 'Quantité'],
              data: stockRows,
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(
                color: PdfColor.fromInt(0xFF3D2BC7),
              ),
              cellPadding: const pw.EdgeInsets.all(7),
            ),
        ],
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            '$_brand · Page ${context.pageNumber} / ${context.pagesCount}',
          ),
        ),
      ),
    );
    await Printing.layoutPdf(onLayout: (_) => document.save());
  }

  static String _dateLabel(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';
}

class ExcelSheetData {
  const ExcelSheetData({
    required this.name,
    required this.headers,
    required this.rows,
  });

  final String name;
  final List<String> headers;
  final List<List<Object?>> rows;
}

/// Produces a real .xlsx workbook. Values retain their Excel types so dates
/// sort correctly and quantities can be used in formulas after export.
abstract final class ExcelReports {
  static Future<void> save(List<ExcelSheetData> sheets) async {
    if (sheets.isEmpty) {
      throw const FormatException('Sélectionnez au moins une page à exporter.');
    }
    final workbook = xlsx.Excel.createExcel();
    for (final sheetData in sheets) {
      final sheet = workbook[sheetData.name];
      sheet.appendRow(sheetData.headers.map(xlsx.TextCellValue.new).toList());
      for (final row in sheetData.rows) {
        sheet.appendRow(row.map(_cell).toList());
      }
      for (var column = 0; column < sheetData.headers.length; column++) {
        sheet.setColumnWidth(column, 20);
      }
    }
    workbook.delete('Sheet1');
    final bytes = workbook.save();
    if (bytes == null) {
      throw const FormatException('Le fichier Excel est vide.');
    }
    final stamp = DateTime.now().toIso8601String().replaceAll(
      RegExp('[:.]'),
      '-',
    );
    await FileSaver.instance.saveAs(
      name: 'forage-zouhour-export-$stamp',
      bytes: Uint8List.fromList(bytes),
      fileExtension: 'xlsx',
      mimeType: MimeType.microsoftExcel,
    );
  }

  static xlsx.CellValue _cell(Object? value) => switch (value) {
    null => xlsx.TextCellValue(''),
    int value => xlsx.IntCellValue(value),
    double value => xlsx.DoubleCellValue(value),
    DateTime value => xlsx.DateTimeCellValue.fromDateTime(value),
    _ => xlsx.TextCellValue(value.toString()),
  };
}

enum LengthUnit { meter, kilometer, centimeter, millimeter }

extension LengthUnitLabel on LengthUnit {
  String get label => switch (this) {
    LengthUnit.meter => 'm',
    LengthUnit.kilometer => 'km',
    LengthUnit.centimeter => 'cm',
    LengthUnit.millimeter => 'mm',
  };

  double get metres => switch (this) {
    LengthUnit.meter => 1,
    LengthUnit.kilometer => 1000,
    LengthUnit.centimeter => .01,
    LengthUnit.millimeter => .001,
  };
}

/// Thickness is stored in millimetres, but the form may receive centimetres
/// or metres. Keeping this conversion separate from [LengthUnit] avoids
/// accidentally treating a thickness as a length in metres.
enum ThicknessUnit { millimeter, centimeter, meter }

extension ThicknessUnitLabel on ThicknessUnit {
  String get label => switch (this) {
    ThicknessUnit.millimeter => 'mm',
    ThicknessUnit.centimeter => 'cm',
    ThicknessUnit.meter => 'm',
  };

  double get millimetres => switch (this) {
    ThicknessUnit.millimeter => 1,
    ThicknessUnit.centimeter => 10,
    ThicknessUnit.meter => 1000,
  };
}

/// Dimensions are normalised to metres and millimetres before calculating a
/// mass. The resulting value is always kilograms.
double kilogramsForDimensions({
  required double widthMeters,
  required double lengthMeters,
  required double thicknessMillimetres,
  required double densityKilogramsPerCubicMeter,
}) =>
    widthMeters *
    lengthMeters *
    (thicknessMillimetres / 1000) *
    densityKilogramsPerCubicMeter;

enum MachineType { standard, roulage }

class FactoryMachine {
  const FactoryMachine({
    required this.id,
    required this.name,
    required this.type,
    required this.categoryId,
    required this.outputId,
    required this.units,
    required this.operatorIds,
    this.image,
    this.temporary = false,
    this.deadline,
    this.plannedPieces,
    this.hopperPieces,
    this.temporaryInputProductId,
    this.temporarySourceDepotId,
    this.temporaryInputPieces,
  });
  final String id;
  final String name;
  final MachineType type;
  final String categoryId;
  final String outputId;
  final List<MachineUnit> units;
  final List<String> operatorIds;

  /// Old installations have one machine picture. New machines store the
  /// picture on every [MachineUnit], while this stays as a safe fallback.
  final Uint8List? image;
  final bool temporary;
  final DateTime? deadline;
  final int? plannedPieces;

  /// Number of sheets in one hopper for a temporary rolling job.
  final int? hopperPieces;

  /// Material sent to an external temporary workshop.
  final String? temporaryInputProductId;
  final String? temporarySourceDepotId;
  final int? temporaryInputPieces;
  int get copies => units.length;
  int get usableCopies => units.where((unit) => unit.usable).length;
}

enum MachineUnitState { ready, temporarilyUnavailable, retired }

class MachineUnit {
  const MachineUnit({
    required this.number,
    this.image,
    this.state = MachineUnitState.ready,
    this.unavailableUntil,
  });
  final int number;
  final Uint8List? image;
  final MachineUnitState state;
  final DateTime? unavailableUntil;
  bool get usable =>
      state == MachineUnitState.ready ||
      (state == MachineUnitState.temporarilyUnavailable &&
          unavailableUntil != null &&
          unavailableUntil!.isBefore(DateTime.now()));
}

class Operation {
  static const hopperSheetLengthMeters = 1.5;

  Operation({
    required this.id,
    required this.machineId,
    required this.operatorId,
    required this.pieces,
    required this.productId,
    required this.sourceDepotId,
    required this.machineUnitNumber,
    required this.startedAt,
    this.hopperPieces,
    this.finishedAt,
    this.outputPieces,
    this.finalImage,
    this.remainderImage,
    this.scrapImage,
    this.outputDepotId,
    this.remainderDepotId,
    this.scrapDepotId,
    this.scrapProductId,
    this.remainderPieces = 0,
    this.needsReview = false,
    this.scrapPieces = 0,
    this.completionDraft = false,
    this.validatedAt,
    this.outputProductId,
    this.externalProduction = false,
  });
  final String id;
  final String machineId;
  final String operatorId;
  final int pieces;
  final String productId;
  final String sourceDepotId;
  final int machineUnitNumber;
  final int? hopperPieces;
  final DateTime startedAt;
  DateTime? finishedAt;
  int? outputPieces;
  Uint8List? finalImage;
  Uint8List? remainderImage;
  Uint8List? scrapImage;
  String? outputDepotId;
  String? remainderDepotId;
  String? scrapDepotId;
  String? scrapProductId;
  int remainderPieces;
  bool needsReview;
  int scrapPieces;
  bool completionDraft;
  DateTime? validatedAt;
  String? outputProductId;

  /// Work entrusted to an external workshop. It reaches stock only after
  /// validation and never belongs to an operator's payroll.
  final bool externalProduction;
  bool get active => finishedAt == null;
  double? get hopperLengthMeters =>
      hopperPieces == null ? null : hopperPieces! * hopperSheetLengthMeters;
}

class OperatorPayment {
  const OperatorPayment({
    required this.id,
    required this.operatorId,
    required this.amount,
    required this.paidAt,
  });
  final String id;
  final String operatorId;
  final double amount;
  final DateTime paidAt;
}

class WorkshopData {
  const WorkshopData({
    required this.products,
    required this.depots,
    required this.categories,
    required this.catalogFamilies,
    required this.machines,
    required this.operations,
    required this.stockAdditions,
    required this.suppliers,
    required this.clients,
    required this.competitors,
    required this.transactionPayments,
    required this.sales,
    required this.stockTransfers,
    this.stockConsumptions = const [],
    required this.saleReturns,
    required this.payments,
    required this.received,
  });

  final List<Product> products;
  final List<Depot> depots;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final List<FactoryMachine> machines;
  final List<Operation> operations;
  final List<StockAddition> stockAdditions;
  final List<Supplier> suppliers;
  final List<Client> clients;
  final List<Competitor> competitors;
  final List<TransactionPayment> transactionPayments;
  final List<Sale> sales;
  final List<StockTransfer> stockTransfers;
  final List<StockConsumption> stockConsumptions;
  final List<SaleReturn> saleReturns;
  final List<OperatorPayment> payments;
  final Map<String, int> received;
}

class AppDatabase {
  AppDatabase({this._databasePath, this.cloudSync});

  static const _databaseName = _localDatabaseName;
  static const _generalDepotId = 'general-depot';
  static const _backupFormat = 'forage-zouhour-backup';
  static const _encryptedBackupFormat = 'forage-zouhour-encrypted-backup';
  static const _backupVersion = 9;
  static const _maximumFailedLogins = 5;
  static const _lockoutDuration = Duration(minutes: 15);
  // Explicit unpaid confirmations stay local. Cloud accounting uses a
  // separate ledger and must never be replaced by a workshop sync.
  static const _backupTables = [..._syncTables, 'unpaid_operations'];
  static const _syncTables = [
    'products',
    'categories',
    'catalog_families',
    'machines',
    'operations',
    'stock_additions',
    'suppliers',
    'clients',
    'sales',
    'competitors',
    'transaction_payments',
    'stock_transfers',
    'sale_returns',
    _consumptionTable,
    'operator_payments',
    'depots',
  ];
  static const _binaryBackupColumns = {
    'products': {'image'},
    'categories': {'image'},
    'machines': {'image'},
    'operations': {'final_image', 'remainder_image', 'scrap_image'},
    'depots': {'image'},
  };
  final String? _databasePath;
  final CloudSyncClient? cloudSync;
  late final Future<Database> _database = _open();
  Future<bool>? _activeSync;

  Future<Database> _open() async {
    final database = await openDatabase(
      _databasePath ?? join(await getDatabasesPath(), _databaseName),
      version: 49,
      onCreate: (database, version) async {
        await database.execute(
          "CREATE TABLE users (id TEXT PRIMARY KEY, username TEXT NOT NULL UNIQUE, password TEXT NOT NULL, full_name TEXT NOT NULL, admin INTEGER NOT NULL, role TEXT NOT NULL DEFAULT 'accountant', roles TEXT NOT NULL DEFAULT '[\"accountant\"]', allowed_pages TEXT NOT NULL DEFAULT '[]', writable_pages TEXT NOT NULL DEFAULT '[]', status TEXT NOT NULL DEFAULT 'active', leave_until INTEGER, failed_attempts INTEGER NOT NULL DEFAULT 0, locked_until INTEGER, is_private_owner INTEGER NOT NULL DEFAULT 0)",
        );
        await database.execute(
          'CREATE TABLE user_sessions (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, logged_in_at INTEGER NOT NULL, logged_out_at INTEGER)',
        );
        await database.execute(
          'CREATE TABLE products (id TEXT PRIMARY KEY, name TEXT NOT NULL, reference TEXT NOT NULL DEFAULT \'\', width REAL NOT NULL, length_meters REAL NOT NULL, length_unit TEXT NOT NULL, thickness REAL NOT NULL, manufactured INTEGER NOT NULL, kind TEXT NOT NULL DEFAULT \'standard\', diameter REAL, diameter_is_external INTEGER NOT NULL DEFAULT 1, diameter_calculated_from_dimensions INTEGER NOT NULL DEFAULT 0, hose_unit TEXT NOT NULL DEFAULT \'piece\', meters_per_piece REAL, initial_stock INTEGER NOT NULL, initial_depot_id TEXT NOT NULL DEFAULT \'general-depot\', material_type TEXT NOT NULL DEFAULT \'steel\', image BLOB, parent_product_id TEXT, stock_unit TEXT NOT NULL DEFAULT \'piece\')',
        );
        await database.execute(
          "CREATE TABLE categories (id TEXT PRIMARY KEY, name TEXT NOT NULL, product_ids TEXT NOT NULL, image BLOB NOT NULL, families TEXT NOT NULL DEFAULT '[]')",
        );
        await _createCatalogFamiliesTable(database);
        await database.execute(
          'CREATE TABLE machines (id TEXT PRIMARY KEY, name TEXT NOT NULL, copies INTEGER NOT NULL, type TEXT NOT NULL, inputs TEXT NOT NULL, output TEXT NOT NULL, operator_ids TEXT NOT NULL, image BLOB, category_id TEXT, units TEXT NOT NULL DEFAULT \'[]\', temporary INTEGER NOT NULL DEFAULT 0, deadline INTEGER, planned_pieces INTEGER, hopper_pieces INTEGER, temporary_input_product_id TEXT, temporary_source_depot_id TEXT, temporary_input_pieces INTEGER)',
        );
        await database.execute(
          'CREATE TABLE operations (id TEXT PRIMARY KEY, machine_id TEXT NOT NULL, operator_id TEXT NOT NULL, pieces INTEGER NOT NULL, hopper_pieces INTEGER, started_at INTEGER NOT NULL, finished_at INTEGER, output_pieces INTEGER, final_image BLOB, product_id TEXT NOT NULL, source_depot_id TEXT NOT NULL DEFAULT \'general-depot\', output_depot_id TEXT, remainder_depot_id TEXT, machine_unit_number INTEGER NOT NULL, remainder_image BLOB, needs_review INTEGER NOT NULL DEFAULT 0, scrap_pieces INTEGER NOT NULL DEFAULT 0, completion_draft INTEGER NOT NULL DEFAULT 0, validated_at INTEGER, output_product_id TEXT, external_production INTEGER NOT NULL DEFAULT 0, remainder_pieces INTEGER NOT NULL DEFAULT 0, scrap_depot_id TEXT, scrap_product_id TEXT, scrap_image BLOB)',
        );
        await database.execute(
          'CREATE TABLE stock_additions (id INTEGER PRIMARY KEY AUTOINCREMENT, product_id TEXT NOT NULL, depot_id TEXT NOT NULL DEFAULT \'general-depot\', pieces INTEGER NOT NULL, receipt_number TEXT NOT NULL, supplier_id TEXT, return_purchase_id INTEGER, quantity REAL, unit TEXT, images TEXT NOT NULL DEFAULT \'[]\', transport_charge TEXT NOT NULL DEFAULT \'none\', created_at INTEGER NOT NULL, operation_date TEXT, draft INTEGER NOT NULL DEFAULT 1)',
        );
        await database.execute(
          "CREATE TABLE depots (id TEXT PRIMARY KEY, name TEXT NOT NULL, image BLOB, note TEXT, depot_type TEXT CHECK (depot_type IN ('stock', 'production')))",
        );
        await database.execute(
          'CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
        );
        await _createStockPartnersTables(database);
        await _addProductionRoles(database);
        await _addCatalogProductMetadata(database);
        await _createPaymentTables(database);
        await _createUnpaidTable(database);
        await _createStockTransfersTable(database);
        await _createSaleReturnsTable(database);
        await _createStockConsumptions(database);
        await _createPayrollTable(database);
      },
      onUpgrade: (database, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await database.execute(
            'ALTER TABLE stock_additions ADD COLUMN created_at INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 3) {
          await database.execute(
            "ALTER TABLE products ADD COLUMN material_type TEXT NOT NULL DEFAULT 'steel'",
          );
          await database.execute(
            'CREATE TABLE categories (id TEXT PRIMARY KEY, name TEXT NOT NULL, product_ids TEXT NOT NULL, image BLOB)',
          );
        }
        if (oldVersion < 4) {
          await database.execute(
            'ALTER TABLE machines ADD COLUMN category_id TEXT',
          );
          await database.execute(
            "ALTER TABLE machines ADD COLUMN units TEXT NOT NULL DEFAULT '[]'",
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN product_id TEXT',
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN machine_unit_number INTEGER',
          );
        }
        if (oldVersion < 5) {
          await database.execute(
            'ALTER TABLE operations ADD COLUMN remainder_image BLOB',
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN needs_review INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 6) {
          // Version 3 already created this column in some distributed builds.
          // A database interrupted during upgrade may still report an older
          // schema version, so never add the same column twice.
          await _addColumnIfMissing(
            database,
            table: 'categories',
            column: 'image',
            definition: 'image BLOB',
          );
        }
        if (oldVersion < 8) {
          await database.execute(
            'CREATE TABLE depots (id TEXT PRIMARY KEY, name TEXT NOT NULL, image BLOB)',
          );
          await database.execute(
            "ALTER TABLE products ADD COLUMN initial_depot_id TEXT NOT NULL DEFAULT 'general-depot'",
          );
          await database.execute(
            "ALTER TABLE stock_additions ADD COLUMN depot_id TEXT NOT NULL DEFAULT 'general-depot'",
          );
        }
        if (oldVersion < 9) {
          await database.execute(
            "ALTER TABLE operations ADD COLUMN source_depot_id TEXT NOT NULL DEFAULT 'general-depot'",
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN output_depot_id TEXT',
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN remainder_depot_id TEXT',
          );
        }
        if (oldVersion < 10) {
          await database.execute(
            "ALTER TABLE stock_additions ADD COLUMN receipt_number TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 11) {
          await database.execute(
            'CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
        }
        if (oldVersion < 12) {
          await database.execute(
            'ALTER TABLE stock_additions ADD COLUMN supplier_id TEXT',
          );
          await database.execute(
            'ALTER TABLE stock_additions ADD COLUMN quantity REAL',
          );
          await database.execute(
            'ALTER TABLE stock_additions ADD COLUMN unit TEXT',
          );
          await database.execute(
            "ALTER TABLE stock_additions ADD COLUMN images TEXT NOT NULL DEFAULT '[]'",
          );
          await _createStockPartnersTables(database);
        }
        if (oldVersion < 13) {
          await database.execute(
            "ALTER TABLE products ADD COLUMN reference TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 14) {
          await database.execute(
            "ALTER TABLE products ADD COLUMN kind TEXT NOT NULL DEFAULT 'standard'",
          );
          await database.execute(
            "UPDATE products SET kind = 'manufactured' WHERE manufactured = 1",
          );
        }
        if (oldVersion < 15) {
          await database.execute(
            'ALTER TABLE products ADD COLUMN diameter REAL',
          );
        }
        if (oldVersion < 16) {
          await database.execute(
            "ALTER TABLE products ADD COLUMN hose_unit TEXT NOT NULL DEFAULT 'piece'",
          );
          await database.execute(
            'ALTER TABLE products ADD COLUMN meters_per_piece REAL',
          );
          await database.execute('UPDATE products SET width = 1.5');
        }
        if (oldVersion < 17) {
          // Version 16 accidentally reversed the two pipe modes. Preserve
          // existing data while aligning it with the intended meaning.
          await database.execute(
            "UPDATE products SET hose_unit = 'meter' WHERE kind = 'hose' AND meters_per_piece IS NULL",
          );
          await database.execute(
            "UPDATE products SET hose_unit = 'piece' WHERE kind = 'hose' AND meters_per_piece IS NOT NULL",
          );
        }
        if (oldVersion < 18) {
          await database.execute(
            "ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT 'operator'",
          );
          await database.execute(
            "UPDATE users SET role = 'admin' WHERE admin = 1",
          );
        }
        if (oldVersion < 19) {
          await database.execute(
            'ALTER TABLE stock_additions ADD COLUMN draft INTEGER NOT NULL DEFAULT 1',
          );
          await database.execute(
            'ALTER TABLE sales ADD COLUMN draft INTEGER NOT NULL DEFAULT 1',
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN scrap_pieces INTEGER NOT NULL DEFAULT 0',
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN completion_draft INTEGER NOT NULL DEFAULT 0',
          );
          await database.execute('UPDATE stock_additions SET draft = 0');
          await database.execute('UPDATE sales SET draft = 0');
        }
        if (oldVersion < 20) {
          await database.execute(
            'ALTER TABLE operations ADD COLUMN validated_at INTEGER',
          );
          await _createPayrollTable(database);
          await database.execute(
            'UPDATE operations SET validated_at = finished_at WHERE finished_at IS NOT NULL AND completion_draft = 0',
          );
        }
        if (oldVersion < 21) {
          await database.execute(
            "ALTER TABLE users ADD COLUMN roles TEXT NOT NULL DEFAULT '[\"operator\"]'",
          );
          await database.execute(
            "ALTER TABLE users ADD COLUMN allowed_pages TEXT NOT NULL DEFAULT '[]'",
          );
          await database.execute(
            "ALTER TABLE users ADD COLUMN writable_pages TEXT NOT NULL DEFAULT '[]'",
          );
          await database.execute(
            "ALTER TABLE users ADD COLUMN status TEXT NOT NULL DEFAULT 'active'",
          );
          await database.execute(
            'ALTER TABLE users ADD COLUMN leave_until INTEGER',
          );
          await database.execute(
            'CREATE TABLE user_sessions (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, logged_in_at INTEGER NOT NULL, logged_out_at INTEGER)',
          );
          final legacyUsers = await database.query('users');
          for (final user in legacyUsers) {
            final legacyRole = user['role'] as String? ?? 'operator';
            final isAdmin = user['admin'] == 1;
            final roles = isAdmin
                ? {UserRole.admin}
                : {UserRole.values.byName(legacyRole)};
            final model = AppUser(
              id: user['id'] as String,
              username: user['username'] as String,
              password: user['password'] as String,
              fullName: user['full_name'] as String,
              admin: isAdmin,
              role: roles.first,
              roles: roles,
            );
            await database.update(
              'users',
              {
                'roles': jsonEncode(
                  model.roles.map((role) => role.name).toList(),
                ),
                'allowed_pages': jsonEncode(
                  model.allowedPages.map((page) => page.name).toList(),
                ),
                'writable_pages': jsonEncode(
                  model.writablePages.map((page) => page.name).toList(),
                ),
              },
              where: 'id = ?',
              whereArgs: [model.id],
            );
          }
        }
        if (oldVersion < 22) {
          await database.execute(
            'ALTER TABLE users ADD COLUMN failed_attempts INTEGER NOT NULL DEFAULT 0',
          );
          await database.execute(
            'ALTER TABLE users ADD COLUMN locked_until INTEGER',
          );
        }
        if (oldVersion < 23) {
          await database.execute(
            'ALTER TABLE products ADD COLUMN parent_product_id TEXT',
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN output_product_id TEXT',
          );
        }
        if (oldVersion < 24) {
          await _createSaleReturnsTable(database);
        }
        if (oldVersion < 25) {
          await database.execute(
            'ALTER TABLE machines ADD COLUMN temporary INTEGER NOT NULL DEFAULT 0',
          );
          await database.execute(
            'ALTER TABLE machines ADD COLUMN deadline INTEGER',
          );
          await database.execute(
            'ALTER TABLE machines ADD COLUMN planned_pieces INTEGER',
          );
          await database.execute(
            'ALTER TABLE machines ADD COLUMN hopper_pieces INTEGER',
          );
        }
        if (oldVersion < 26) {
          await database.execute(
            'ALTER TABLE operations ADD COLUMN external_production INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 27) {
          await database.execute(
            'ALTER TABLE machines ADD COLUMN temporary_input_product_id TEXT',
          );
          await database.execute(
            'ALTER TABLE machines ADD COLUMN temporary_source_depot_id TEXT',
          );
          await database.execute(
            'ALTER TABLE machines ADD COLUMN temporary_input_pieces INTEGER',
          );
        }
        if (oldVersion < 28) {
          // Existing returns had already affected stock before this workflow.
          await database.execute(
            "ALTER TABLE sale_returns ADD COLUMN status TEXT NOT NULL DEFAULT 'approved'",
          );
        }
        if (oldVersion < 29) {
          await database.execute(
            'ALTER TABLE users ADD COLUMN is_private_owner INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 30) {
          await _createStockTransfersTable(database);
        }
        if (oldVersion < 31) {
          await database.execute(
            'ALTER TABLE operations ADD COLUMN remainder_pieces INTEGER NOT NULL DEFAULT 0',
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN scrap_depot_id TEXT',
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN scrap_product_id TEXT',
          );
          await database.execute(
            'ALTER TABLE operations ADD COLUMN scrap_image BLOB',
          );
        }
        if (oldVersion < 32) {
          await database.execute(
            'ALTER TABLE products ADD COLUMN diameter_is_external INTEGER NOT NULL DEFAULT 1',
          );
        }
        if (oldVersion < 33) {
          await database.execute(
            'ALTER TABLE stock_additions ADD COLUMN return_purchase_id INTEGER',
          );
        }
        if (oldVersion < 34) {
          await database.execute(
            'ALTER TABLE products ADD COLUMN diameter_calculated_from_dimensions INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 35) {
          await database.execute(
            "ALTER TABLE stock_additions ADD COLUMN transport_charge TEXT NOT NULL DEFAULT 'none'",
          );
          await database.execute(
            "ALTER TABLE sales ADD COLUMN transport_charge TEXT NOT NULL DEFAULT 'none'",
          );
          await _createPaymentTables(database);
        }
        if (oldVersion < 36) {
          await database.execute(
            "ALTER TABLE categories ADD COLUMN families TEXT NOT NULL DEFAULT '[]'",
          );
        }
        if (oldVersion < 37) await _createCatalogFamiliesTable(database);
        if (oldVersion < 38) await _addProductionRoles(database);
        if (oldVersion < 39) await _addCatalogProductMetadata(database);
        if (oldVersion < 40) await _createStockConsumptions(database);
        if (oldVersion < 41) {
          await _makeStockConsumptionMachineOptional(database);
        }
        if (oldVersion < 42) {
          await _addColumnIfMissing(
            database,
            table: 'products',
            column: 'stock_unit',
            definition: "stock_unit TEXT NOT NULL DEFAULT 'piece'",
          );
        }
        if (oldVersion < 43) {
          await _addColumnIfMissing(
            database,
            table: 'depots',
            column: 'note',
            definition: 'note TEXT',
          );
        }
        if (oldVersion < 44) {
          await _addColumnIfMissing(
            database,
            table: _consumptionTable,
            column: 'beneficiary',
            definition: 'beneficiary TEXT',
          );
        }
        if (oldVersion < 45) {
          await _addColumnIfMissing(
            database,
            table: 'depots',
            column: 'depot_type',
            definition:
                "depot_type TEXT CHECK (depot_type IN ('stock', 'production'))",
          );
          await _setWorkshopSyncSetting(database, 'cloud_sync_revision', null);
        }
        if (oldVersion < 46) {
          for (final table in ['sales', 'stock_additions', _consumptionTable]) {
            await _addColumnIfMissing(
              database,
              table: table,
              column: 'operation_date',
              definition: 'operation_date TEXT',
            );
          }
          await _setWorkshopSyncSetting(database, 'cloud_sync_revision', null);
        }
        if (oldVersion < 47) {
          await database.update(
            'users',
            {
              'role': UserRole.accountant.name,
              'roles': jsonEncode([UserRole.accountant.name]),
              'allowed_pages': '[]',
              'writable_pages': '[]',
            },
            where: 'role = ? AND admin = 0',
            whereArgs: [UserRole.operator.name],
          );
        }
        if (oldVersion < 48) await _createUnpaidTable(database);
        if (oldVersion >= 41 && oldVersion < 49) {
          await _expandStockConsumptionPhotoLimit(database);
        }
        if (oldVersion < 49) {
          await _setWorkshopSyncSetting(database, 'cloud_sync_revision', null);
        }
      },
    );
    await database.insert('depots', const {
      'id': _generalDepotId,
      'name': 'Stock général',
      'image': null,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await _migrateLegacyRecords(database);
    await _ensurePrivateOwner(database);
    await _configureSyncTriggers(database);
    return database;
  }

  Future<void> _addProductionRoles(Database database) async {
    await database.execute(
      'ALTER TABLE products ADD COLUMN production_input INTEGER',
    );
    await database.execute(
      'ALTER TABLE products ADD COLUMN production_output INTEGER',
    );
  }

  Future<void> _addCatalogProductMetadata(Database database) async {
    await database.execute('ALTER TABLE products ADD COLUMN catalog_type TEXT');
    await database.execute('ALTER TABLE products ADD COLUMN note TEXT');
  }

  Future<void> _configureSyncTriggers(Database database) async {
    final batch = database.batch();
    for (final table in _syncTables) {
      for (final action in const ['INSERT', 'UPDATE', 'DELETE']) {
        batch.execute('''
          CREATE TRIGGER IF NOT EXISTS sync_generation_${table}_$action
          AFTER $action ON $table
          BEGIN
            INSERT OR REPLACE INTO app_settings (key, value)
            VALUES ('cloud_sync_dirty', 'true');
            INSERT INTO app_settings (key, value)
            VALUES ('cloud_sync_generation', '1')
            ON CONFLICT(key) DO UPDATE SET value = cast(value as integer) + 1;
          END
        ''');
        batch.execute('DROP TRIGGER IF EXISTS sync_dirty_${table}_$action');
      }
    }
    await batch.commit(noResult: true);
  }

  Future<void> _createCatalogFamiliesTable(DatabaseExecutor database) =>
      database.execute(
        "CREATE TABLE catalog_families (id TEXT PRIMARY KEY, name TEXT NOT NULL, category_ids TEXT NOT NULL DEFAULT '[]')",
      );

  Future<void> _addColumnIfMissing(
    DatabaseExecutor database, {
    required String table,
    required String column,
    required String definition,
  }) async {
    final columns = await database.rawQuery('PRAGMA table_info($table)');
    if (columns.any((item) => item['name'] == column)) return;
    await database.execute('ALTER TABLE $table ADD COLUMN $definition');
  }

  Future<bool> synchronizeWithCloud({bool importLegacy = false}) {
    if (cloudSync == null) return Future.value(false);
    final active = _activeSync;
    if (active != null) {
      return importLegacy
          ? active.then((_) => synchronizeWithCloud(importLegacy: true))
          : active;
    }
    return _activeSync = _syncWorkshop(importLegacy: importLegacy)
        .whenComplete(() => _activeSync = null);
  }

  /// Rebuilds this device's local mirror from Supabase without ever uploading
  /// the local data. Used only after a damaged or outdated local database
  /// prevents the Windows app from starting.
  Future<bool> restoreLocalMirrorFromCloud() async {
    final client = cloudSync;
    final account = client?.accountId;
    if (client == null || account == null || _activeSync != null) return false;
    final state = await _workshopSyncState(await _database);
    if (state.dirty) throw const _LegacySyncRequired();
    final remote = await client.read(account);
    if (remote.snapshot == null) return false;
    return _adoptSyncedWorkshop(account, state, remote);
  }

  Future<void> close() async {
    await (await _database).close();
  }

  /// Removes all locally stored application data, including account
  /// credentials. This must only be invoked from an authenticated recovery
  /// flow; it never creates a replacement account or password.
  Future<void> resetApplication() async {
    await (await _database).transaction((transaction) async {
      await transaction.delete('user_sessions');
      for (final table in _backupTables.reversed) {
        await transaction.delete(table);
      }
      await transaction.delete('app_settings');
      await transaction.delete('users');
      await transaction.insert('depots', const {
        'id': _generalDepotId,
        'name': 'Stock général',
        'image': null,
      });
    });
  }

  Future<List<AppUser>> loadUsers() async {
    final database = await _database;
    final rows = await database.query(
      'users',
      orderBy: 'admin DESC, full_name',
    );
    return rows.map(_userFromRow).toList();
  }

  Future<void> _createStockPartnersTables(DatabaseExecutor database) async {
    await database.execute(
      'CREATE TABLE suppliers (id TEXT PRIMARY KEY, name TEXT NOT NULL, company TEXT NOT NULL DEFAULT \'\', contact TEXT NOT NULL DEFAULT \'\', images TEXT NOT NULL DEFAULT \'[]\')',
    );
    await database.execute(
      'CREATE TABLE clients (id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT \'\', company TEXT NOT NULL DEFAULT \'\', phone TEXT NOT NULL DEFAULT \'\', ice TEXT NOT NULL DEFAULT \'\', images TEXT NOT NULL DEFAULT \'[]\')',
    );
    await database.execute(
      'CREATE TABLE sales (id TEXT PRIMARY KEY, product_id TEXT NOT NULL, depot_id TEXT NOT NULL, client_id TEXT NOT NULL, pieces INTEGER NOT NULL, quantity REAL NOT NULL, unit TEXT NOT NULL, images TEXT NOT NULL DEFAULT \'[]\', transport_charge TEXT NOT NULL DEFAULT \'none\', created_at INTEGER NOT NULL, operation_date TEXT, draft INTEGER NOT NULL DEFAULT 1)',
    );
  }

  // Unpaid confirmations are local only when there is no Supabase account.
  Future<void> _createUnpaidTable(
    DatabaseExecutor database,
  ) => database.execute(
    'CREATE TABLE IF NOT EXISTS unpaid_operations (kind TEXT NOT NULL, operation_id TEXT NOT NULL, '
    'created_at INTEGER NOT NULL, PRIMARY KEY(kind, operation_id, created_at))',
  );

  Future<void> _createPaymentTables(DatabaseExecutor database) async {
    await database.execute(
      'CREATE TABLE competitors (id TEXT PRIMARY KEY, name TEXT NOT NULL)',
    );
    await database.execute(
      'CREATE TABLE transaction_payments (id TEXT PRIMARY KEY, sale_id TEXT, stock_addition_id INTEGER, source TEXT NOT NULL, competitor_id TEXT, payment_mode TEXT NOT NULL, amount REAL NOT NULL, created_at INTEGER NOT NULL)',
    );
  }

  Future<void> _createStockTransfersTable(DatabaseExecutor database) async {
    await database.execute(
      'CREATE TABLE stock_transfers (id TEXT PRIMARY KEY, product_id TEXT NOT NULL, source_depot_id TEXT NOT NULL, destination_depot_id TEXT NOT NULL, pieces INTEGER NOT NULL, created_at INTEGER NOT NULL, draft INTEGER NOT NULL DEFAULT 1)',
    );
  }

  /// Keep exactly one private owner: the first administrator created. Older
  /// builds may have accidentally marked more than one user as private, which
  /// would hide all of them from the team page.
  Future<void> _ensurePrivateOwner(DatabaseExecutor database) async {
    final admins = await database.query(
      'users',
      columns: ['id'],
      where: 'admin = 1',
      orderBy: 'rowid ASC',
      limit: 1,
    );
    final ownerId = admins.isEmpty ? null : admins.single['id'] as String;
    if (ownerId == null) {
      await database.update('users', {
        'is_private_owner': 0,
      }, where: 'is_private_owner != 0');
      return;
    }
    await database.update(
      'users',
      {'is_private_owner': 0},
      where: 'id != ? AND is_private_owner != 0',
      whereArgs: [ownerId],
    );
    await database.update(
      'users',
      {'is_private_owner': 1},
      where: 'id = ? AND is_private_owner != 1',
      whereArgs: [ownerId],
    );
  }

  Future<void> _createSaleReturnsTable(DatabaseExecutor database) async {
    await database.execute(
      "CREATE TABLE sale_returns (id TEXT PRIMARY KEY, sale_id TEXT NOT NULL, product_id TEXT NOT NULL, depot_id TEXT NOT NULL, pieces INTEGER NOT NULL, created_at INTEGER NOT NULL, status TEXT NOT NULL DEFAULT 'approved')",
    );
  }

  Future<void> _createPayrollTable(DatabaseExecutor database) async {
    await database.execute(
      'CREATE TABLE operator_payments (id TEXT PRIMARY KEY, operator_id TEXT NOT NULL, amount REAL NOT NULL, paid_at INTEGER NOT NULL)',
    );
  }

  Future<WorkshopData> loadWorkshop() async => _loadWorkshop(await _database);

  Future<WorkshopData> _loadWorkshop(DatabaseExecutor database) async {
    final stockConsumptions = (await database.query(
      _consumptionTable,
      orderBy: 'created_at DESC, id DESC',
    )).map(StockConsumption.fromRow).toList();
    final products = (await database.query(
      'products',
      orderBy: 'name',
    )).map(_productFromRow).toList();
    final depots = (await database.query(
      'depots',
      orderBy: 'name',
    )).map(_depotFromRow).toList();
    final categories = (await database.query(
      'categories',
      orderBy: 'name',
    )).map(_categoryFromRow).toList();
    final catalogFamilies = (await database.query(
      'catalog_families',
      orderBy: 'name COLLATE NOCASE, id',
    )).map(CatalogFamily.fromRow).toList();
    final machines = (await database.query(
      'machines',
      orderBy: 'name',
    )).map(_machineFromRow).toList();
    final operations = (await database.query(
      'operations',
      orderBy: 'started_at',
    )).map(_operationFromRow).toList();
    final stockAdditions = (await database.query(
      'stock_additions',
      orderBy: 'created_at DESC, id DESC',
    )).map(_stockAdditionFromRow).toList();
    final suppliers = (await database.query(
      'suppliers',
      orderBy: 'name',
    )).map(_supplierFromRow).toList();
    final clients = (await database.query(
      'clients',
      orderBy: 'name, company',
    )).map(_clientFromRow).toList();
    final competitors = (await database.query(
      'competitors',
      orderBy: 'name',
    )).map(_competitorFromRow).toList();
    final transactionPayments = (await database.query(
      'transaction_payments',
      orderBy: 'created_at DESC',
    )).map(_transactionPaymentFromRow).toList();
    final sales = (await database.query(
      'sales',
      orderBy: 'created_at DESC',
    )).map(_saleFromRow).toList();
    final stockTransfers = (await database.query(
      'stock_transfers',
      orderBy: 'created_at DESC',
    )).map(_stockTransferFromRow).toList();
    final saleReturns = (await database.query(
      'sale_returns',
      orderBy: 'created_at DESC',
    )).map(_saleReturnFromRow).toList();
    final payments = (await database.query(
      'operator_payments',
      orderBy: 'paid_at DESC',
    )).map(_paymentFromRow).toList();
    final stockRows = await database.rawQuery(
      'SELECT product_id, SUM(pieces) AS pieces FROM stock_additions WHERE draft = 0 GROUP BY product_id',
    );
    final received = <String, int>{
      for (final row in stockRows)
        row['product_id'] as String: (row['pieces'] as num).toInt(),
    };
    return WorkshopData(
      products: products,
      depots: depots,
      categories: categories,
      catalogFamilies: catalogFamilies,
      machines: machines,
      operations: operations,
      stockAdditions: stockAdditions,
      suppliers: suppliers,
      clients: clients,
      competitors: competitors,
      transactionPayments: transactionPayments,
      sales: sales,
      stockTransfers: stockTransfers,
      stockConsumptions: stockConsumptions,
      saleReturns: saleReturns,
      payments: payments,
      received: received,
    );
  }

  Future<DateTime?> lastBackupAt() async {
    final rows = await (await _database).query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: const ['last_backup_at'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final timestamp = int.tryParse(rows.single['value'] as String);
    return timestamp == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(timestamp);
  }

  Future<void> recordSuccessfulBackup(DateTime time) async {
    await (await _database).insert('app_settings', {
      'key': 'last_backup_at',
      'value': time.millisecondsSinceEpoch.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<bool> automaticBackupsEnabled() async {
    final rows = await (await _database).query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: const ['automatic_backups_enabled'],
      limit: 1,
    );
    return rows.isNotEmpty && rows.single['value'] == 'true';
  }

  Future<void> setAutomaticBackupsEnabled(bool enabled) async {
    await (await _database).insert('app_settings', {
      'key': 'automatic_backups_enabled',
      'value': enabled.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<double> meterRate() async {
    final rows = await (await _database).query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: const ['operator_meter_rate'],
      limit: 1,
    );
    return rows.isEmpty ? 7 : number(rows.single['value'] as String? ?? '7');
  }

  Future<void> setMeterRate(double rate) async {
    await (await _database).insert('app_settings', {
      'key': 'operator_meter_rate',
      'value': rate.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<DateTime?> tubeLowStockAlertAt(String productId) async {
    final rows = await (await _database).query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['tube_low_stock_alert_$productId'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final timestamp = int.tryParse(rows.single['value'] as String);
    return timestamp == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(timestamp);
  }

  Future<void> recordTubeLowStockAlert(String productId, DateTime time) async {
    await (await _database).insert('app_settings', {
      'key': 'tube_low_stock_alert_$productId',
      'value': time.millisecondsSinceEpoch.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> clearTubeLowStockAlert(String productId) async {
    await (await _database).delete(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['tube_low_stock_alert_$productId'],
    );
  }

  Future<Uint8List> createBackup(String passphrase) async {
    final database = await _database;
    final tables = <String, Object?>{};
    for (final table in _backupTables) {
      final rows = await database.query(table);
      tables[table] = _encodeBackupRows(table, rows);
    }
    final raw = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': _backupFormat,
          'version': _backupVersion,
          'created_at': DateTime.now().toIso8601String(),
          'tables': tables,
        }),
      ),
    );
    final envelope = await PasswordSecurity.encryptBackup(raw, passphrase);
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': _encryptedBackupFormat,
          'version': 1,
          ...envelope,
        }),
      ),
    );
  }

  Future<void> restoreBackup(Uint8List bytes, String passphrase) async {
    final envelope = jsonDecode(utf8.decode(bytes));
    if (envelope is! Map ||
        envelope['format'] != _encryptedBackupFormat ||
        envelope['version'] != 1) {
      throw const FormatException(
        'Cette sauvegarde n’est pas chiffrée ou est invalide.',
      );
    }
    final decoded = jsonDecode(
      utf8.decode(await PasswordSecurity.decryptBackup(envelope, passphrase)),
    );
    final backupVersion = decoded is Map ? decoded['version'] : null;
    if (decoded is! Map ||
        decoded['format'] != _backupFormat ||
        backupVersion is! int ||
        backupVersion < 1 ||
        backupVersion > _backupVersion ||
        decoded['tables'] is! Map) {
      throw const FormatException(
        'Fichier de sauvegarde FORAGE ZOUHOUR invalide.',
      );
    }
    final rawTables = decoded['tables'] as Map;
    final restoredTables = <String, List<Map<String, Object?>>>{};
    for (final table in _backupTables) {
      final rawRows = rawTables[table];
      if (rawRows == null &&
          const {
            'suppliers',
            'clients',
            'sales',
            'competitors',
            'transaction_payments',
            'unpaid_operations',
            'stock_transfers',
            'sale_returns',
            _consumptionTable,
            'operator_payments',
            'catalog_families',
          }.contains(table)) {
        restoredTables[table] = const [];
        continue;
      }
      if (rawRows is! List) {
        throw const FormatException('La sauvegarde est incomplète.');
      }
      restoredTables[table] = _decodeBackupRows(table, rawRows);
    }

    await (await _database).transaction((transaction) async {
      for (final table in _backupTables.reversed) {
        await transaction.delete(table);
      }
      for (final table in _backupTables) {
        for (final row in restoredTables[table]!) {
          await transaction.insert(table, row);
        }
      }
      await transaction.insert('depots', const {
        'id': _generalDepotId,
        'name': 'Stock général',
        'image': null,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
  }

  Future<void> clearWorkshopData() async {
    await (await _database).transaction((transaction) async {
      for (final table in _backupTables.reversed) {
        if (table == 'users') continue;
        await transaction.delete(table);
      }
      await transaction.insert('depots', const {
        'id': _generalDepotId,
        'name': 'Stock général',
        'image': null,
      });
    });
  }

  Future<SyncSnapshot> exportSyncSnapshot() async => compute(
    _encodeWorkshopSnapshot,
    await _readWorkshopRows(await _database),
  );

  /// Replaces the local mirror after a signed-in owner downloads their
  /// workspace from a trusted sync provider. It is transactional so a partial download can
  /// never leave the workshop in an inconsistent state.
  Future<void> replaceFromSyncSnapshot(
    Map<String, List<Map<String, Object?>>> cloudData,
  ) async {
    final rows = await compute(_decodeWorkshopSnapshot, cloudData);
    await (await _database).transaction(
      (transaction) => _replaceWorkshopRows(transaction, rows),
    );
  }

  static Map<String, Object?> _cloudRowForDatabase(
    String table,
    Map<String, Object?> row,
  ) {
    final result = Map<String, Object?>.from(row);
    final binaryColumns = _binaryBackupColumns[table] ?? const <String>{};
    for (final column in binaryColumns) {
      final value = result[column];
      if (value is String) {
        // Images were compacted before being uploaded. Re-compressing every
        // photograph while restoring a mirror can block the UI for seconds.
        result[column] = base64Decode(value);
      }
    }
    // `images` is already a compact Base64 JSON list in the snapshot.

    // These defaults preserve compatibility with snapshots produced before
    // photos were synchronized.
    if (table == 'categories' && !result.containsKey('image')) {
      result['image'] = Uint8List(0);
    }
    if (table == 'products' || table == 'depots' || table == 'machines') {
      if (!result.containsKey('image')) result['image'] = null;
    }
    if (table == 'operations') {
      for (final column in const [
        'final_image',
        'remainder_image',
        'scrap_image',
      ]) {
        if (!result.containsKey(column)) result[column] = null;
      }
    }
    return result;
  }

  List<Map<String, Object?>> _encodeBackupRows(
    String table,
    List<Map<String, Object?>> rows,
  ) {
    final binaryColumns = _binaryBackupColumns[table] ?? const <String>{};
    return rows
        .map(
          (row) => row.map(
            (key, value) => MapEntry(
              key,
              binaryColumns.contains(key) && value != null
                  ? base64Encode(value as Uint8List)
                  : value,
            ),
          ),
        )
        .toList();
  }

  List<Map<String, Object?>> _decodeBackupRows(
    String table,
    List<dynamic> rows,
  ) {
    final binaryColumns = _binaryBackupColumns[table] ?? const <String>{};
    return rows.map((rawRow) {
      if (rawRow is! Map) {
        throw const FormatException(
          'La sauvegarde contient une ligne invalide.',
        );
      }
      final row = <String, Object?>{};
      for (final entry in rawRow.entries) {
        final key = entry.key.toString();
        final value = entry.value;
        if (binaryColumns.contains(key) && value != null) {
          if (value is! String) {
            throw const FormatException(
              'Une image de sauvegarde est invalide.',
            );
          }
          row[key] = base64Decode(value);
        } else if (value is String ||
            value is num ||
            value is bool ||
            value == null) {
          row[key] = value;
        } else {
          throw const FormatException(
            'La sauvegarde contient une valeur invalide.',
          );
        }
      }
      return row;
    }).toList();
  }

  /// A category contains only the raw products a machine can consume. This
  /// also cleans category data created by older versions of the application.
  Future<AppUser> insertUser(AppUser user) async {
    final protected = user.copyWith(
      password: await _passwordForStorage(user.password),
    );
    await (await _database).insert('users', _userToRow(protected));
    return protected;
  }

  Future<AppUser> updateUser(AppUser user) async {
    final database = await _database;
    final protected = user.copyWith(
      password: await _passwordForStorage(user.password),
    );
    if (!protected.isAdmin) {
      final admins = await database.query(
        'users',
        columns: ['id'],
        where: 'admin = 1 AND id != ?',
        whereArgs: [protected.id],
        limit: 1,
      );
      final current = await database.query(
        'users',
        columns: ['admin'],
        where: 'id = ?',
        whereArgs: [protected.id],
        limit: 1,
      );
      if (current.isNotEmpty &&
          current.single['admin'] == 1 &&
          admins.isEmpty) {
        throw StateError(
          'Le dernier administrateur ne peut pas perdre ses droits.',
        );
      }
    }
    await database.update(
      'users',
      _userToRow(protected),
      where: 'id = ?',
      whereArgs: [protected.id],
    );
    return protected;
  }

  Future<LoginResult> authenticate(String username, String password) async {
    final database = await _database;
    final rows = await database.query(
      'users',
      where: 'LOWER(username) = ?',
      whereArgs: [username.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) {
      return const LoginResult.failure(LoginFailure.invalidCredentials);
    }
    final row = rows.single;
    final user = _userFromRow(row);
    final now = DateTime.now();
    final lockedUntil = row['locked_until'] as int?;
    if (lockedUntil != null && lockedUntil > now.millisecondsSinceEpoch) {
      return const LoginResult.failure(LoginFailure.temporarilyLocked);
    }
    final storedPassword = row['password'] as String;
    // Users created before the security upgrade have a legacy plain-text
    // value. It is accepted once and immediately replaced with a hash.
    final verified = CredentialSecurity.isHash(storedPassword)
        ? await CredentialSecurity.verify(password, storedPassword)
        : _legacyConstantTimeEquals(password, storedPassword);
    if (!verified) {
      final attempts = (row['failed_attempts'] as int? ?? 0) + 1;
      final lockUntil = attempts >= _maximumFailedLogins
          ? now.add(_lockoutDuration).millisecondsSinceEpoch
          : null;
      await database.update(
        'users',
        {'failed_attempts': attempts, 'locked_until': lockUntil},
        where: 'id = ?',
        whereArgs: [user.id],
      );
      if (lockUntil != null) {
        return const LoginResult.failure(LoginFailure.temporarilyLocked);
      }
      return const LoginResult.failure(LoginFailure.invalidCredentials);
    }
    if (!user.canLogIn) {
      return const LoginResult.failure(LoginFailure.inactiveAccount);
    }
    final protected = CredentialSecurity.isHash(storedPassword)
        ? user
        : user.copyWith(password: await CredentialSecurity.hash(password));
    await database.update(
      'users',
      {
        'password': protected.password,
        'failed_attempts': 0,
        'locked_until': null,
      },
      where: 'id = ?',
      whereArgs: [user.id],
    );
    await recordLogin(user.id);
    return LoginResult.success(protected);
  }

  Future<String> _passwordForStorage(String value) =>
      CredentialSecurity.isHash(value)
      ? Future.value(value)
      : CredentialSecurity.hash(value);

  bool _legacyConstantTimeEquals(String left, String right) {
    final leftBytes = utf8.encode(left);
    final rightBytes = utf8.encode(right);
    if (leftBytes.length != rightBytes.length) return false;
    var difference = 0;
    for (var index = 0; index < leftBytes.length; index++) {
      difference |= leftBytes[index] ^ rightBytes[index];
    }
    return difference == 0;
  }

  Future<void> recordLogin(String userId) async {
    final database = await _database;
    final now = DateTime.now();
    // A previous application shutdown may not have emitted logout. Close that
    // stale session before starting a new, auditable one.
    await database.update(
      'user_sessions',
      {'logged_out_at': now.millisecondsSinceEpoch},
      where: 'user_id = ? AND logged_out_at IS NULL',
      whereArgs: [userId],
    );
    await database.insert('user_sessions', {
      'id': now.microsecondsSinceEpoch.toString(),
      'user_id': userId,
      'logged_in_at': now.millisecondsSinceEpoch,
    });
  }

  Future<void> recordLogout(String userId) async {
    final database = await _database;
    final sessions = await database.query(
      'user_sessions',
      where: 'user_id = ? AND logged_out_at IS NULL',
      whereArgs: [userId],
      orderBy: 'logged_in_at DESC',
      limit: 1,
    );
    if (sessions.isNotEmpty) {
      await database.update(
        'user_sessions',
        {'logged_out_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [sessions.first['id']],
      );
    }
  }

  Future<List<UserSession>> loadUserSessions(String userId) async =>
      (await _database)
          .query(
            'user_sessions',
            where: 'user_id = ?',
            whereArgs: [userId],
            orderBy: 'logged_in_at DESC',
          )
          .then(
            (rows) => rows
                .map(
                  (row) => UserSession(
                    id: row['id'] as String,
                    userId: row['user_id'] as String,
                    loggedInAt: DateTime.fromMillisecondsSinceEpoch(
                      row['logged_in_at'] as int,
                    ),
                    loggedOutAt: row['logged_out_at'] == null
                        ? null
                        : DateTime.fromMillisecondsSinceEpoch(
                            row['logged_out_at'] as int,
                          ),
                  ),
                )
                .toList(),
          );
  Future<void> insertProduct(Product product) async =>
      (await _database).insert('products', _productToRow(product));

  Future<ProductCategory> insertCatalogProduct(
    Product product,
    String categoryId,
    String? modelId, {
    List<Product> montages = const [],
  }) async {
    return (await _database).transaction((transaction) async {
      final rows = await transaction.query(
        'categories',
        where: 'id = ?',
        whereArgs: [categoryId],
      );
      if (rows.isEmpty) throw StateError('Catégorie introuvable.');
      final category = _categoryFromRow(rows.single);
      if (modelId != null &&
          !category.models.any((model) => model.id == modelId)) {
        throw StateError('Modèle introuvable.');
      }
      await transaction.insert('products', _productToRow(product));
      for (final montage in montages) {
        await transaction.insert('products', _productToRow(montage));
      }
      final updated = category.withProductInModel(product.id, modelId);
      await transaction.update(
        'categories',
        _categoryToRow(updated),
        where: 'id = ?',
        whereArgs: [categoryId],
      );
      return updated;
    });
  }

  Future<void> updateCatalogProduct(ProductCreation result) async {
    await (await _database).transaction((transaction) async {
      final categories = (await transaction.query('categories'))
          .map(_categoryFromRow)
          .toList();
      final destination = categories
          .where((category) => category.id == result.categoryId)
          .firstOrNull;
      if (destination == null ||
          (result.modelId != null &&
              !destination.models.any((model) => model.id == result.modelId))) {
        throw StateError(
          'La catégorie ou le modèle a changé. Rouvrez le produit.',
        );
      }
      final product = result.product;
      final changed = await transaction.update(
        'products',
        _productToRow(product),
        where: 'id = ?',
        whereArgs: [product.id],
      );
      if (changed != 1) throw StateError('Ce produit n’existe plus.');
      final existingMontages = (await transaction.query(
        'products',
        where: 'parent_product_id = ?',
        whereArgs: [product.id],
      )).map(_productFromRow).where((item) => item.isTubeMontage);
      for (final montage in existingMontages) {
        final refreshed = _tubeMontageProduct(
          product,
          (montage.width * 1000).round(),
          montage.initialStock,
          montage.initialDepotId,
          existing: montage,
        );
        await transaction.update(
          'products',
          _productToRow(refreshed),
          where: 'id = ?',
          whereArgs: [montage.id],
        );
      }
      for (final montage in result.montages) {
        await transaction.insert('products', _productToRow(montage));
      }
      final id = _catalogMembershipId(product);
      for (final category in categories) {
        final ProductCategory updated;
        if (category.id == destination.id) {
          updated = category.withProductInModel(id, result.modelId);
        } else {
          final hasMembership =
              category.productIds.contains(id) ||
              category.models.any((model) => model.productIds.contains(id));
          if (!hasMembership) continue;
          updated = category.copyWith(
            productIds: category.productIds
                .where((value) => value != id)
                .toList(),
            models: [
              for (final model in category.models)
                model.withProducts(
                  model.productIds.where((value) => value != id),
                ),
            ],
          );
        }
        await transaction.update(
          'categories',
          {
            'product_ids': jsonEncode(updated.productIds),
            'families': jsonEncode(updated.models),
          },
          where: 'id = ?',
          whereArgs: [category.id],
        );
      }
    });
  }

  Future<ProductCategory> saveCatalogModel(
    String categoryId,
    ProductModel model,
  ) async {
    final name = model.name.trim();
    if (name.isEmpty ||
        name.runes.length > 120 ||
        name.contains(RegExp(r'[<>\x00-\x1F\x7F]'))) {
      throw StateError('Indiquez un nom de modèle valide.');
    }
    return (await _database).transaction((transaction) async {
      final rows = await transaction.query(
        'categories',
        where: 'id = ?',
        whereArgs: [categoryId],
      );
      if (rows.isEmpty) throw StateError('Catégorie introuvable.');
      final category = _categoryFromRow(rows.single);
      if (category.models.any(
        (item) =>
            item.id != model.id && _searchKey(item.name) == _searchKey(name),
      )) {
        throw StateError('Ce nom de modèle existe déjà dans la catégorie.');
      }
      if (!category.productIds.toSet().containsAll(model.productIds)) {
        throw StateError('Un produit ne fait plus partie de cette catégorie.');
      }
      final updated = category.withModel(
        ProductModel(
          id: model.id,
          name: name,
          productIds: model.productIds,
          image: model.image,
        ),
      );
      await transaction.update(
        'categories',
        {'families': jsonEncode(updated.models)},
        where: 'id = ?',
        whereArgs: [categoryId],
      );
      return updated;
    });
  }

  Future<void> deleteCatalogModel(String categoryId, String modelId) async {
    await (await _database).transaction((transaction) async {
      final rows = await transaction.query(
        'categories',
        where: 'id = ?',
        whereArgs: [categoryId],
      );
      if (rows.isEmpty) throw StateError('Catégorie introuvable.');
      final category = _categoryFromRow(rows.single);
      await transaction.update(
        'categories',
        {
          'families': jsonEncode(
            category.models.where((model) => model.id != modelId).toList(),
          ),
        },
        where: 'id = ?',
        whereArgs: [categoryId],
      );
    });
  }

  Future<void> updateProduct(Product product) async => (await _database).update(
    'products',
    _productToRow(product),
    where: 'id = ?',
    whereArgs: [product.id],
  );
  Future<void> insertDepot(Depot depot) async =>
      (await _database).insert('depots', _depotToRow(depot));
  Future<void> insertCategory(ProductCategory category) async =>
      (await _database).insert('categories', _categoryToRow(category));

  Future<void> saveCatalogFamily(CatalogFamily family) async {
    final database = await _database;
    await database.transaction((transaction) async {
      final uniqueName = (await transaction.query('catalog_families')).every(
        (row) =>
            row['id'] == family.id ||
            (row['name'] as String).toLowerCase() != family.name.toLowerCase(),
      );
      if (!uniqueName) throw StateError('Ce nom de famille existe déjà.');
      final assigned = family.categoryIds.toSet();
      final valid = (await transaction.query(
        'categories',
        columns: ['id'],
      )).map((row) => row['id'] as String).toSet();
      if (!valid.containsAll(assigned)) {
        throw StateError('Une catégorie sélectionnée est introuvable.');
      }
      for (final row in await transaction.query('catalog_families')) {
        final other = CatalogFamily.fromRow(row);
        if (other.id == family.id) continue;
        final remaining = other.categoryIds
            .where((id) => !assigned.contains(id))
            .toList();
        if (remaining.length != other.categoryIds.length) {
          await transaction.update(
            'catalog_families',
            {'category_ids': jsonEncode(remaining)},
            where: 'id = ?',
            whereArgs: [other.id],
          );
        }
      }
      await transaction.insert(
        'catalog_families',
        family.toRow(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<void> insertCategoryInFamily(
    ProductCategory category,
    String familyId,
  ) async {
    await (await _database).transaction((transaction) async {
      final rows = await transaction.query(
        'catalog_families',
        where: 'id = ?',
        whereArgs: [familyId],
      );
      if (rows.isEmpty) throw StateError('Famille introuvable.');
      final family = CatalogFamily.fromRow(rows.single);
      await transaction.insert('categories', _categoryToRow(category));
      await transaction.update(
        'catalog_families',
        {
          'category_ids': jsonEncode([...family.categoryIds, category.id]),
        },
        where: 'id = ?',
        whereArgs: [familyId],
      );
    });
  }

  Future<void> updateCategory(ProductCategory category) async =>
      (await _database).update(
        'categories',
        {'name': category.name, 'image': category.image},
        where: 'id = ?',
        whereArgs: [category.id],
      );
  Future<void> insertMachine(FactoryMachine machine) async =>
      (await _database).insert('machines', _machineToRow(machine));
  Future<void> updateMachine(FactoryMachine machine) async =>
      (await _database).update(
        'machines',
        _machineToRow(machine),
        where: 'id = ?',
        whereArgs: [machine.id],
      );
  Future<void> deleteMachine(String id) async =>
      (await _database).delete('machines', where: 'id = ?', whereArgs: [id]);
  Future<void> updateDepot(Depot depot) async => (await _database).update(
    'depots',
    _depotToRow(depot),
    where: 'id = ?',
    whereArgs: [depot.id],
  );
  Future<void> deleteDepot(String id) async {
    if (id == _generalDepotId) {
      throw StateError('Le dépôt général ne peut pas être supprimé.');
    }
    await (await _database).delete('depots', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> insertOperation(Operation operation) async =>
      (await _database).insert('operations', _operationToRow(operation));
  Future<void> insertSupplier(Supplier supplier) async =>
      (await _database).insert('suppliers', _supplierToRow(supplier));
  Future<void> insertClient(Client client) async =>
      (await _database).insert('clients', _clientToRow(client));
  Future<void> updateSupplier(Supplier supplier) async =>
      (await _database).update(
        'suppliers',
        _supplierToRow(supplier),
        where: 'id = ?',
        whereArgs: [supplier.id],
      );
  Future<void> updateClient(Client client) async => (await _database).update(
    'clients',
    _clientToRow(client),
    where: 'id = ?',
    whereArgs: [client.id],
  );
  Future<void> deleteSupplier(String id) async {
    final linked = await (await _database).query(
      'stock_additions',
      columns: ['id'],
      where: 'supplier_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (linked.isNotEmpty) {
      throw StateError(
        'Ce fournisseur est lié à des achats. Modifiez sa fiche au lieu de le supprimer.',
      );
    }
    await (await _database).delete(
      'suppliers',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteClient(String id) async {
    final linked = await (await _database).query(
      'sales',
      columns: ['id'],
      where: 'client_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (linked.isNotEmpty) {
      throw StateError(
        'Ce client est lié à des ventes. Modifiez sa fiche au lieu de le supprimer.',
      );
    }
    await (await _database).delete('clients', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> insertCompetitor(Competitor competitor) async =>
      (await _database).insert('competitors', _competitorToRow(competitor));
  Future<void> insertTransactionPayments({
    String? saleId,
    int? stockAdditionId,
    required List<PaymentAllocation> allocations,
  }) async {
    if (allocations.isEmpty) return;
    final database = await _database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final batch = database.batch();
    for (final allocation in allocations) {
      batch.insert('transaction_payments', {
        'id': '$now-${Random.secure().nextInt(1 << 32)}',
        'sale_id': saleId,
        'stock_addition_id': stockAdditionId,
        'source': allocation.source.name,
        'competitor_id': allocation.competitorId,
        'payment_mode': allocation.mode,
        'amount': allocation.amount,
        'created_at': now,
      });
    }
    await batch.commit(noResult: true);
  }

  Future<List<TransactionPayment>> loadTransactionPayments() async =>
      (await (await _database).query(
        'transaction_payments',
        orderBy: 'created_at DESC',
      )).map(_transactionPaymentFromRow).toList();
  Future<void> insertSale(Sale sale) async =>
      (await _database).insert('sales', _saleToRow(sale));
  Future<void> insertSaleReturn(SaleReturn saleReturn) async =>
      (await _database).insert('sale_returns', _saleReturnToRow(saleReturn));
  Future<void> updateSaleReturn(SaleReturn saleReturn) async =>
      (await _database).update(
        'sale_returns',
        _saleReturnToRow(saleReturn),
        where: 'id = ?',
        whereArgs: [saleReturn.id],
      );
  Future<void> insertOperatorPayment(OperatorPayment payment) async =>
      (await _database).insert('operator_payments', _paymentToRow(payment));
  Future<StockAddition> addStock(StockAddition addition) async =>
      _insertStock(await _database, addition);

  Future<List<StockAddition>> addPurchaseDrafts(
    List<StockAddition> lines,
  ) async {
    if (lines.isEmpty || lines.length > _purchaseLineLimit) {
      throw ArgumentError('Nombre de produits incorrect.');
    }
    final first = lines.first;
    if (lines.any(
      (line) =>
          !line.draft ||
          line.returnOfPurchaseId != null ||
          line.receiptNumber != first.receiptNumber ||
          line.supplierId != first.supplierId ||
          line.supplierId == null ||
          line.depotId != first.depotId ||
          line.operationDate != first.operationDate ||
          line.transportCharge != first.transportCharge,
    )) {
      throw ArgumentError('Les lignes doivent appartenir au même bon.');
    }
    return (await _database).transaction(
      (txn) async => [for (final line in lines) await _insertStock(txn, line)],
    );
  }

  Future<StockAddition> _insertStock(
    DatabaseExecutor executor,
    StockAddition addition,
  ) async {
    final id = await executor.insert('stock_additions', {
      'product_id': addition.productId,
      'depot_id': addition.depotId,
      'pieces': addition.pieces,
      'receipt_number': addition.receiptNumber,
      'supplier_id': addition.supplierId,
      'return_purchase_id': addition.returnOfPurchaseId,
      'quantity': addition.quantity,
      'unit': addition.unit.name,
      'images': _imagesToJson(addition.images),
      'transport_charge': addition.transportCharge.name,
      'created_at': addition.addedAt.millisecondsSinceEpoch,
      'operation_date': _operationDateValue(addition.operationDate),
      'draft': addition.draft ? 1 : 0,
    });
    return StockAddition(
      id: id,
      productId: addition.productId,
      depotId: addition.depotId,
      pieces: addition.pieces,
      receiptNumber: addition.receiptNumber,
      supplierId: addition.supplierId,
      returnOfPurchaseId: addition.returnOfPurchaseId,
      quantity: addition.quantity,
      unit: addition.unit,
      images: addition.images,
      addedAt: addition.addedAt,
      operationDate: addition.operationDate,
      draft: addition.draft,
      transportCharge: addition.transportCharge,
      payments: addition.payments,
    );
  }

  Future<void> updateStockAddition(
    StockAddition addition, {
    bool replaceDetails = false,
  }) async => (await _database).update(
    'stock_additions',
    {
      if (replaceDetails) ...{
        'product_id': addition.productId,
        'depot_id': addition.depotId,
        'supplier_id': addition.supplierId,
        'images': _imagesToJson(addition.images),
      },
      'pieces': addition.pieces,
      'receipt_number': addition.receiptNumber,
      'quantity': addition.quantity,
      'unit': addition.unit.name,
      'return_purchase_id': addition.returnOfPurchaseId,
      'transport_charge': addition.transportCharge.name,
      if (addition.operationDate != null)
        'operation_date': _operationDateValue(addition.operationDate),
      'draft': addition.draft ? 1 : 0,
    },
    where: 'id = ?',
    whereArgs: [addition.id],
  );
  Future<void> updateSale(Sale sale) async => (await _database).update(
    'sales',
    _saleToRow(sale),
    where: 'id = ?',
    whereArgs: [sale.id],
  );
  Future<void> insertStockTransfer(StockTransfer transfer) async =>
      (await _database).insert(
        'stock_transfers',
        _stockTransferToRow(transfer),
      );
  Future<void> updateStockTransfer(StockTransfer transfer) async =>
      (await _database).update(
        'stock_transfers',
        _stockTransferToRow(transfer),
        where: 'id = ?',
        whereArgs: [transfer.id],
      );
  Future<void> deleteStockAddition(int id) async {
    final database = await _database;
    await database.transaction((transaction) async {
      await transaction.rawDelete(
        'DELETE FROM transaction_payments WHERE stock_addition_id = ? OR stock_addition_id IN (SELECT id FROM stock_additions WHERE return_purchase_id = ?)',
        [id, id],
      );
      await transaction.delete(
        'stock_additions',
        where: 'return_purchase_id = ?',
        whereArgs: [id],
      );
      await transaction.delete(
        'stock_additions',
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  Future<void> deleteStockTransfer(String id) async => (await _database).delete(
    'stock_transfers',
    where: 'id = ?',
    whereArgs: [id],
  );
  Future<void> deleteSaleReturn(String id) async => (await _database).delete(
    'sale_returns',
    where: 'id = ?',
    whereArgs: [id],
  );
  Future<void> deleteOperation(String id) async =>
      (await _database).delete('operations', where: 'id = ?', whereArgs: [id]);
  Future<void> deleteSaleAndReturns(String id) async {
    await (await _database).transaction((transaction) async {
      await transaction.delete(
        'transaction_payments',
        where: 'sale_id = ?',
        whereArgs: [id],
      );
      await transaction.delete(
        'sale_returns',
        where: 'sale_id = ?',
        whereArgs: [id],
      );
      await transaction.delete('sales', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> deleteCategory(String id) async {
    await (await _database).transaction((transaction) async {
      for (final row in await transaction.query('catalog_families')) {
        final family = CatalogFamily.fromRow(row);
        if (!family.categoryIds.contains(id)) continue;
        await transaction.update(
          'catalog_families',
          {
            'category_ids': jsonEncode(
              family.categoryIds.where((value) => value != id).toList(),
            ),
          },
          where: 'id = ?',
          whereArgs: [family.id],
        );
      }
      await transaction.delete('categories', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> deleteProductAndHistory(String id) async {
    final database = await _database;
    final machines = await database.query(
      'machines',
      columns: ['id'],
      where: 'output = ? OR inputs LIKE ?',
      whereArgs: [id, '%$id%'],
      limit: 1,
    );
    if (machines.isNotEmpty) {
      throw StateError(
        'Supprimez ou modifiez d’abord les machines liées à ce produit.',
      );
    }
    await database.transaction((transaction) async {
      final children = (await transaction.query(
        'products',
        columns: ['id'],
        where: 'parent_product_id = ?',
        whereArgs: [id],
      )).any((row) => (row['id'] as String).startsWith('$id-montage-'));
      if (children) {
        throw StateError(
          'Ce produit contient des montages. Gérez-les avant de supprimer le tube.',
        );
      }
      await transaction.rawDelete(
        'DELETE FROM transaction_payments WHERE sale_id IN (SELECT id FROM sales WHERE product_id = ?) OR stock_addition_id IN (SELECT id FROM stock_additions WHERE product_id = ?)',
        [id, id],
      );
      await transaction.delete(
        'stock_transfers',
        where: 'product_id = ?',
        whereArgs: [id],
      );
      await transaction.delete(
        'sale_returns',
        where: 'product_id = ?',
        whereArgs: [id],
      );
      await transaction.delete(
        'sales',
        where: 'product_id = ?',
        whereArgs: [id],
      );
      await transaction.delete(
        'stock_additions',
        where: 'product_id = ?',
        whereArgs: [id],
      );
      await transaction.delete(
        'operations',
        where: 'product_id = ? OR output_product_id = ?',
        whereArgs: [id, id],
      );
      final categories = await transaction.query('categories');
      for (final row in categories) {
        final category = _categoryFromRow(row);
        if (!category.productIds.contains(id)) continue;
        final updated = category
            .withProductInModel(id, null)
            .copyWith(
              productIds: category.productIds
                  .where((item) => item != id)
                  .toList(),
            );
        await transaction.update(
          'categories',
          _categoryToRow(updated),
          where: 'id = ?',
          whereArgs: [category.id],
        );
      }
      await transaction.delete('products', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> adjustStock({
    required String productId,
    required String depotId,
    required int pieces,
  }) async {
    if (pieces == 0) return;
    await (await _database).insert('stock_additions', {
      'product_id': productId,
      'depot_id': depotId,
      'pieces': pieces,
      'receipt_number': 'Correction développeur',
      'quantity': pieces.toDouble(),
      'unit': InventoryUnit.piece.name,
      'images': '[]',
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'draft': 0,
    });
  }

  Future<void> _updateOperationCompletion(
    Operation operation,
    Completion result,
    String? scrapId,
    Product? scrap,
  ) async {
    await (await _database).transaction((transaction) async {
      if (scrap != null) {
        await transaction.insert(
          'products',
          _productToRow(scrap),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      final changed = await transaction.update(
        'operations',
        {
          'output_pieces': result.outputPieces,
          'output_depot_id': result.outputPieces == 0
              ? null
              : result.outputDepotId,
          'final_image': result.outputPieces == 0 ? null : result.image,
          'remainder_pieces': result.remainderPieces,
          'remainder_depot_id': result.remainderPieces == 0
              ? null
              : result.remainderDepotId,
          'remainder_image': result.remainderPieces == 0
              ? null
              : result.remainderImage,
          'scrap_pieces': result.scrapPieces,
          'scrap_depot_id': result.scrapPieces == 0
              ? null
              : result.scrapDepotId,
          'scrap_image': result.scrapPieces == 0 ? null : result.scrapImage,
          'scrap_product_id': scrapId,
        },
        where: 'id = ? AND finished_at = ?',
        whereArgs: [operation.id, operation.finishedAt!.millisecondsSinceEpoch],
      );
      if (changed != 1) {
        throw StateError('Cette opération a changé. Rouvrez-la.');
      }
    });
  }

  Future<void> updateOperation(Operation operation) async =>
      (await _database).update(
        'operations',
        _operationToRow(operation),
        where: 'id = ?',
        whereArgs: [operation.id],
      );

  Map<String, Object?> _userToRow(AppUser user) => {
    'id': user.id,
    'username': user.username,
    'password': user.password,
    'full_name': user.fullName,
    'admin': user.isAdmin ? 1 : 0,
    'role': user.effectiveRole.name,
    'roles': jsonEncode(user.roles.map((role) => role.name).toList()),
    'allowed_pages': jsonEncode(
      user.allowedPages.map((page) => page.name).toList(),
    ),
    'writable_pages': jsonEncode(
      user.writablePages.map((page) => page.name).toList(),
    ),
    'status': user.status.name,
    'leave_until': user.leaveUntil?.millisecondsSinceEpoch,
    'is_private_owner': user.isPrivateOwner ? 1 : 0,
  };
  AppUser _userFromRow(Map<String, Object?> row) => AppUser(
    id: row['id'] as String,
    username: row['username'] as String,
    password: row['password'] as String,
    fullName: row['full_name'] as String,
    admin: row['admin'] == 1,
    role: UserRole.values.byName(
      (row['role'] as String?) ??
          (row['admin'] == 1 ? UserRole.admin.name : UserRole.operator.name),
    ),
    roles: _rolesFromJson(
      row['roles'] as String?,
      row['role'] as String?,
      row['admin'] == 1,
    ),
    allowedPages: _pagesFromJson(row['allowed_pages'] as String?),
    writablePages: _pagesFromJson(row['writable_pages'] as String?),
    status: UserStatus.values.byName(
      row['status'] as String? ?? UserStatus.active.name,
    ),
    leaveUntil: row['leave_until'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['leave_until'] as int),
    isPrivateOwner: row['is_private_owner'] == 1,
  );

  Set<UserRole> _rolesFromJson(
    String? value,
    String? fallbackRole,
    bool isAdmin,
  ) {
    if (value != null) {
      final decoded = jsonDecode(value) as List;
      if (decoded.isNotEmpty) {
        return decoded
            .map((item) => UserRole.values.byName(item as String))
            .toSet();
      }
    }
    return {
      isAdmin
          ? UserRole.admin
          : UserRole.values.byName(fallbackRole ?? UserRole.operator.name),
    };
  }

  Set<AppPage>? _pagesFromJson(String? value) {
    if (value == null) return null;
    final decoded = jsonDecode(value) as List;
    if (decoded.isEmpty) return null;
    return decoded.map((item) => AppPage.values.byName(item as String)).toSet();
  }

  Map<String, Object?> _productToRow(Product product) => {
    'id': product.id,
    'name': product.name,
    'reference': product.reference,
    'width': product.width,
    'length_meters': product.lengthMeters,
    'length_unit': product.lengthUnit.name,
    'thickness': product.thickness,
    'manufactured': product.manufactured ? 1 : 0,
    'kind': product.kind.name,
    'diameter': product.diameter,
    'diameter_is_external': product.diameterIsExternal ? 1 : 0,
    'diameter_calculated_from_dimensions':
        product.diameterCalculatedFromDimensions ? 1 : 0,
    'hose_unit': product.hoseUnit.name,
    'meters_per_piece': product.metersPerPiece,
    'initial_stock': product.initialStock,
    'initial_depot_id': product.initialDepotId,
    'material_type': product.material.name,
    'image': product.image,
    'parent_product_id': product.parentProductId,
    'production_input': product.productionInput == null
        ? null
        : (product.productionInput! ? 1 : 0),
    'production_output': product.productionOutput == null
        ? null
        : (product.productionOutput! ? 1 : 0),
    'catalog_type': product.catalogType?.name,
    'note': product.note,
    'stock_unit': product.stockUnit.name,
  };
  Product _productFromRow(Map<String, Object?> row) => Product(
    id: row['id'] as String,
    name: row['name'] as String,
    reference: row['reference'] as String? ?? '',
    width: (row['width'] as num).toDouble(),
    lengthMeters: (row['length_meters'] as num).toDouble(),
    lengthUnit: LengthUnit.values.byName(row['length_unit'] as String),
    thickness: (row['thickness'] as num).toDouble(),
    kind: row['kind'] == null
        ? (row['manufactured'] == 1
              ? ProductKind.manufactured
              : ProductKind.standard)
        : ProductKind.values.byName(row['kind'] as String),
    diameter: (row['diameter'] as num?)?.toDouble(),
    diameterIsExternal: row['diameter_is_external'] != 0,
    diameterCalculatedFromDimensions:
        row['diameter_calculated_from_dimensions'] == 1,
    hoseUnit: HoseUnit.values.byName(
      (row['hose_unit'] as String?) ?? HoseUnit.piece.name,
    ),
    metersPerPiece: (row['meters_per_piece'] as num?)?.toDouble(),
    initialStock: row['initial_stock'] as int,
    initialDepotId: row['initial_depot_id'] as String? ?? _generalDepotId,
    material: MaterialType.values.byName(
      (row['material_type'] as String?) ?? MaterialType.steel.name,
    ),
    image: row['image'] as Uint8List?,
    parentProductId: row['parent_product_id'] as String?,
    productionInput: row['production_input'] == null
        ? null
        : row['production_input'] == 1,
    productionOutput: row['production_output'] == null
        ? null
        : row['production_output'] == 1,
    catalogType: CatalogProductType.values
        .where((type) => type.name == row['catalog_type'])
        .firstOrNull,
    note: row['note'] as String?,
    stockUnit: InventoryUnit.values.byName(
      (row['stock_unit'] as String?) ?? InventoryUnit.piece.name,
    ),
  );

  Map<String, Object?> _depotToRow(Depot depot) => {
    'id': depot.id,
    'name': depot.name,
    'image': depot.image,
    'note': depot.note,
    'depot_type': depot.type?.name,
  };
  Depot _depotFromRow(Map<String, Object?> row) => Depot(
    id: row['id'] as String,
    name: row['name'] as String,
    image: row['image'] as Uint8List?,
    note: row['note'] as String?,
    type: DepotType.values
        .where((type) => type.name == row['depot_type'])
        .firstOrNull,
  );

  Map<String, Object?> _categoryToRow(ProductCategory category) => {
    'id': category.id,
    'name': category.name,
    'product_ids': jsonEncode(category.productIds),
    // Keep the existing snapshot and backup key used by older clients.
    'families': jsonEncode(category.models),
    'image': category.image,
  };
  ProductCategory _categoryFromRow(Map<String, Object?> row) => ProductCategory(
    id: row['id'] as String,
    name: row['name'] as String,
    productIds: List<String>.from(
      jsonDecode(row['product_ids'] as String) as List,
    ),
    image: row['image'] as Uint8List? ?? Uint8List(0),
    models: [
      for (final item in jsonDecode(row['families'] as String? ?? '[]') as List)
        ProductModel.fromJson(item as Map<String, dynamic>),
    ],
  );

  StockAddition _stockAdditionFromRow(Map<String, Object?> row) =>
      StockAddition(
        id: row['id'] as int?,
        productId: row['product_id'] as String,
        depotId: row['depot_id'] as String? ?? _generalDepotId,
        pieces: row['pieces'] as int,
        receiptNumber: row['receipt_number'] as String? ?? '',
        supplierId: row['supplier_id'] as String?,
        returnOfPurchaseId: row['return_purchase_id'] as int?,
        quantity:
            (row['quantity'] as num?)?.toDouble() ??
            (row['pieces'] as num).toDouble(),
        unit: InventoryUnit.values.byName(
          (row['unit'] as String?) ?? InventoryUnit.piece.name,
        ),
        images: _imagesFromJson(row['images'] as String? ?? '[]'),
        addedAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
        operationDate: _operationDateFromRow(row),
        draft: row['draft'] == 1,
        transportCharge: TransportCharge.values.byName(
          row['transport_charge'] as String? ?? TransportCharge.none.name,
        ),
      );

  Map<String, Object?> _supplierToRow(Supplier supplier) => {
    'id': supplier.id,
    'name': supplier.name,
    'company': supplier.company,
    'contact': _encodeSupplierContact(supplier),
    'images': _imagesToJson(supplier.images),
  };
  Supplier _supplierFromRow(Map<String, Object?> row) {
    final details = _decodeSupplierContact(row['contact'] as String? ?? '');
    return Supplier(
      id: row['id'] as String,
      name: row['name'] as String,
      company: row['company'] as String? ?? '',
      contact: details.contact,
      fax: details.fax,
      ice: details.ice,
      images: _imagesFromJson(row['images'] as String? ?? '[]'),
    );
  }

  Map<String, Object?> _clientToRow(Client client) => {
    'id': client.id,
    'name': client.name,
    'company': client.company,
    'phone': client.phone,
    'ice': client.ice,
    'images': _imagesToJson(client.images),
  };
  Client _clientFromRow(Map<String, Object?> row) => Client(
    id: row['id'] as String,
    name: row['name'] as String? ?? '',
    company: row['company'] as String? ?? '',
    phone: row['phone'] as String? ?? '',
    ice: row['ice'] as String? ?? '',
    images: _imagesFromJson(row['images'] as String? ?? '[]'),
  );
  Map<String, Object?> _competitorToRow(Competitor competitor) => {
    'id': competitor.id,
    'name': competitor.name,
  };
  Competitor _competitorFromRow(Map<String, Object?> row) =>
      Competitor(id: row['id'] as String, name: row['name'] as String);
  TransactionPayment _transactionPaymentFromRow(Map<String, Object?> row) =>
      TransactionPayment(
        id: row['id'] as String,
        saleId: row['sale_id'] as String?,
        stockAdditionId: row['stock_addition_id'] as int?,
        source: PaymentSource.values.byName(row['source'] as String),
        competitorId: row['competitor_id'] as String?,
        mode: row['payment_mode'] as String,
        amount: (row['amount'] as num).toDouble(),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          row['created_at'] as int,
        ),
      );

  Map<String, Object?> _saleToRow(Sale sale) => {
    'id': sale.id,
    'product_id': sale.productId,
    'depot_id': sale.depotId,
    'client_id': sale.clientId,
    'pieces': sale.pieces,
    'quantity': sale.quantity,
    'unit': sale.unit.name,
    'images': _imagesToJson(sale.images),
    'transport_charge': sale.transportCharge.name,
    'created_at': sale.createdAt.millisecondsSinceEpoch,
    if (sale.operationDate != null)
      'operation_date': _operationDateValue(sale.operationDate),
    'draft': sale.draft ? 1 : 0,
  };
  Sale _saleFromRow(Map<String, Object?> row) => Sale(
    id: row['id'] as String,
    productId: row['product_id'] as String,
    depotId: row['depot_id'] as String,
    clientId: row['client_id'] as String,
    pieces: row['pieces'] as int,
    quantity: (row['quantity'] as num).toDouble(),
    unit: InventoryUnit.values.byName(row['unit'] as String),
    images: _imagesFromJson(row['images'] as String? ?? '[]'),
    createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
    operationDate: _operationDateFromRow(row),
    draft: row['draft'] == 1,
    transportCharge: TransportCharge.values.byName(
      row['transport_charge'] as String? ?? TransportCharge.none.name,
    ),
  );
  Map<String, Object?> _stockTransferToRow(StockTransfer transfer) => {
    'id': transfer.id,
    'product_id': transfer.productId,
    'source_depot_id': transfer.sourceDepotId,
    'destination_depot_id': transfer.destinationDepotId,
    'pieces': transfer.pieces,
    'created_at': transfer.createdAt.millisecondsSinceEpoch,
    'draft': transfer.draft ? 1 : 0,
  };
  StockTransfer _stockTransferFromRow(Map<String, Object?> row) =>
      StockTransfer(
        id: row['id'] as String,
        productId: row['product_id'] as String,
        sourceDepotId: row['source_depot_id'] as String,
        destinationDepotId: row['destination_depot_id'] as String,
        pieces: row['pieces'] as int,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          row['created_at'] as int,
        ),
        draft: row['draft'] == 1,
      );
  Map<String, Object?> _saleReturnToRow(SaleReturn saleReturn) => {
    'id': saleReturn.id,
    'sale_id': saleReturn.saleId,
    'product_id': saleReturn.productId,
    'depot_id': saleReturn.depotId,
    'pieces': saleReturn.pieces,
    'created_at': saleReturn.createdAt.millisecondsSinceEpoch,
    'status': saleReturn.status.name,
  };
  SaleReturn _saleReturnFromRow(Map<String, Object?> row) => SaleReturn(
    id: row['id'] as String,
    saleId: row['sale_id'] as String,
    productId: row['product_id'] as String,
    depotId: row['depot_id'] as String,
    pieces: row['pieces'] as int,
    createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
    status: switch (row['status'] as String? ?? 'approved') {
      'pending' => ReturnValidationStatus.pending,
      'rejected' => ReturnValidationStatus.rejected,
      _ => ReturnValidationStatus.approved,
    },
  );

  Map<String, Object?> _paymentToRow(OperatorPayment payment) => {
    'id': payment.id,
    'operator_id': payment.operatorId,
    'amount': payment.amount,
    'paid_at': payment.paidAt.millisecondsSinceEpoch,
  };
  OperatorPayment _paymentFromRow(Map<String, Object?> row) => OperatorPayment(
    id: row['id'] as String,
    operatorId: row['operator_id'] as String,
    amount: (row['amount'] as num).toDouble(),
    paidAt: DateTime.fromMillisecondsSinceEpoch(row['paid_at'] as int),
  );

  String _imagesToJson(List<Uint8List> images) =>
      jsonEncode(images.map(base64Encode).toList());
  static List<Uint8List> _imagesFromJson(String value) {
    try {
      return (jsonDecode(value) as List)
          .whereType<String>()
          .map(base64Decode)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Map<String, Object?> _machineToRow(FactoryMachine machine) => {
    'id': machine.id,
    'name': machine.name,
    'copies': machine.copies,
    'type': machine.type.name,
    // Kept so installations created with the first version stay readable.
    'inputs': '[]',
    'output': machine.outputId,
    'operator_ids': jsonEncode(machine.operatorIds),
    // The legacy column must remain populated on old databases. Individual
    // pictures live in `units`; an empty blob represents a temporary machine.
    'image': machine.image ?? Uint8List(0),
    'category_id': machine.categoryId,
    'temporary': machine.temporary ? 1 : 0,
    'deadline': machine.deadline?.millisecondsSinceEpoch,
    'planned_pieces': machine.plannedPieces,
    'hopper_pieces': machine.hopperPieces,
    'temporary_input_product_id': machine.temporaryInputProductId,
    'temporary_source_depot_id': machine.temporarySourceDepotId,
    'temporary_input_pieces': machine.temporaryInputPieces,
    'units': jsonEncode(
      machine.units
          .map(
            (unit) => {
              'number': unit.number,
              'image': unit.image == null ? null : base64Encode(unit.image!),
              'state': unit.state.name,
              'until': unit.unavailableUntil?.millisecondsSinceEpoch,
            },
          )
          .toList(),
    ),
  };
  FactoryMachine _machineFromRow(Map<String, Object?> row) => FactoryMachine(
    id: row['id'] as String,
    name: row['name'] as String,
    type: MachineType.values.byName(row['type'] as String),
    categoryId: row['category_id'] as String? ?? _legacyCategoryId,
    outputId: row['output'] as String,
    units: _unitsFromJson(row['units'] as String? ?? '[]'),
    operatorIds: List<String>.from(
      jsonDecode(row['operator_ids'] as String) as List,
    ),
    image: (row['image'] as Uint8List?)?.isEmpty == true
        ? null
        : row['image'] as Uint8List?,
    temporary: row['temporary'] == 1,
    deadline: row['deadline'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['deadline'] as int),
    plannedPieces: row['planned_pieces'] as int?,
    hopperPieces: row['hopper_pieces'] as int?,
    temporaryInputProductId: row['temporary_input_product_id'] as String?,
    temporarySourceDepotId: row['temporary_source_depot_id'] as String?,
    temporaryInputPieces: row['temporary_input_pieces'] as int?,
  );

  List<MachineUnit> _unitsFromJson(String value) {
    final decoded = jsonDecode(value) as List;
    return decoded.map((item) {
      final map = Map<String, dynamic>.from(item as Map);
      return MachineUnit(
        number: map['number'] as int,
        image: map['image'] is String
            ? base64Decode(map['image'] as String)
            : null,
        state: MachineUnitState.values.byName(map['state'] as String),
        unavailableUntil: map['until'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(map['until'] as int),
      );
    }).toList();
  }

  Map<String, Object?> _operationToRow(Operation operation) => {
    'id': operation.id,
    'machine_id': operation.machineId,
    'operator_id': operation.operatorId,
    'pieces': operation.pieces,
    'product_id': operation.productId,
    'source_depot_id': operation.sourceDepotId,
    'output_depot_id': operation.outputDepotId,
    'remainder_depot_id': operation.remainderDepotId,
    'scrap_depot_id': operation.scrapDepotId,
    'scrap_product_id': operation.scrapProductId,
    'machine_unit_number': operation.machineUnitNumber,
    'hopper_pieces': operation.hopperPieces,
    'started_at': operation.startedAt.millisecondsSinceEpoch,
    'finished_at': operation.finishedAt?.millisecondsSinceEpoch,
    'output_pieces': operation.outputPieces,
    'final_image': operation.finalImage,
    'remainder_image': operation.remainderImage,
    'scrap_image': operation.scrapImage,
    'needs_review': operation.needsReview ? 1 : 0,
    'scrap_pieces': operation.scrapPieces,
    'remainder_pieces': operation.remainderPieces,
    'completion_draft': operation.completionDraft ? 1 : 0,
    'validated_at': operation.validatedAt?.millisecondsSinceEpoch,
    'output_product_id': operation.outputProductId,
    'external_production': operation.externalProduction ? 1 : 0,
  };
  Operation _operationFromRow(Map<String, Object?> row) => Operation(
    id: row['id'] as String,
    machineId: row['machine_id'] as String,
    operatorId: row['operator_id'] as String,
    pieces: row['pieces'] as int,
    productId: row['product_id'] as String,
    sourceDepotId: row['source_depot_id'] as String? ?? _generalDepotId,
    machineUnitNumber: row['machine_unit_number'] as int,
    hopperPieces: row['hopper_pieces'] as int?,
    startedAt: DateTime.fromMillisecondsSinceEpoch(row['started_at'] as int),
    finishedAt: row['finished_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['finished_at'] as int),
    outputPieces: row['output_pieces'] as int?,
    finalImage: row['final_image'] as Uint8List?,
    remainderImage: row['remainder_image'] as Uint8List?,
    scrapImage: row['scrap_image'] as Uint8List?,
    outputDepotId: row['output_depot_id'] as String?,
    remainderDepotId: row['remainder_depot_id'] as String?,
    scrapDepotId: row['scrap_depot_id'] as String?,
    scrapProductId: row['scrap_product_id'] as String?,
    needsReview: row['needs_review'] == 1,
    scrapPieces: row['scrap_pieces'] as int? ?? 0,
    remainderPieces: row['remainder_pieces'] as int? ?? 0,
    completionDraft: row['completion_draft'] == 1,
    validatedAt: row['validated_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['validated_at'] as int),
    outputProductId: row['output_product_id'] as String?,
    externalProduction: row['external_production'] == 1,
  );

  Future<void> _migrateLegacyRecords(Database database) async {
    final machines = await database.query('machines');
    for (final machine in machines) {
      final copies = machine['copies'] as int;
      final rawUnits = machine['units'] as String? ?? '[]';
      if (machine['category_id'] == null || rawUnits == '[]') {
        final units = rawUnits == '[]'
            ? List.generate(
                copies,
                (index) => {'number': index + 1, 'state': 'ready'},
              )
            : jsonDecode(rawUnits);
        await database.update(
          'machines',
          {
            'category_id': machine['category_id'] ?? _legacyCategoryId,
            'units': jsonEncode(units),
          },
          where: 'id = ?',
          whereArgs: [machine['id']],
        );
      }
    }
    final operations = await database.query('operations');
    for (final operation in operations) {
      if (operation['product_id'] == null ||
          operation['machine_unit_number'] == null) {
        final machineRows = await database.query(
          'machines',
          columns: ['output'],
          where: 'id = ?',
          whereArgs: [operation['machine_id']],
        );
        final productId = machineRows.isEmpty
            ? ''
            : machineRows.first['output'] as String;
        await database.update(
          'operations',
          {'product_id': productId, 'machine_unit_number': 1},
          where: 'id = ?',
          whereArgs: [operation['id']],
        );
      }
    }
  }
}

class ForageApp extends StatefulWidget {
  const ForageApp({super.key, this.database});

  final AppDatabase? database;

  @override
  State<ForageApp> createState() => _ForageAppState();
}

class _ForageAppState extends State<ForageApp> {
  late final AppDatabase database;
  final navigatorKey = GlobalKey<NavigatorState>();
  bool get _usesCloud => widget.database == null;
  var users = <AppUser>[];
  var _cloudUsersRequest = 0;
  AppUser? current;
  var loading = true;
  String? startupError;
  AppUpdate? update;
  double? updateProgress;
  String? updateError;
  var appearance = ForageAppearance.light;
  Timer? _presenceTimer;
  bool _presenceBusy = false;
  final BiometricLogin _biometricLogin = DeviceBiometricLogin();
  ({String identifier, String credential})? _pendingBiometricCredential;

  @override
  void initState() {
    super.initState();
    database =
        widget.database ??
        AppDatabase(
          cloudSync: SupabaseCloudSyncClient(Supabase.instance.client),
        );
    loadUsers();
    if (_usesCloud) {
      _presenceTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        unawaited(_heartbeat());
      });
    }
    _checkForUpdate();
    _loadAppearance();
  }

  Future<void> _loadAppearance() async {
    final saved = await SecureAppPreferences.darkAppearance();
    if (!mounted || saved == null) return;
    setState(() {
      appearance = saved ? ForageAppearance.dark : ForageAppearance.light;
    });
  }

  void _setAppearance(ForageAppearance next) {
    if (appearance == next) return;
    setState(() => appearance = next);
    // Persisting the preference must never delay the visible mode change.
    unawaited(
      SecureAppPreferences.saveDarkAppearance(next == ForageAppearance.dark),
    );
  }

  Future<void> _checkForUpdate() async {
    final available = await GitHubUpdates.check();
    if (!mounted || available == null) return;
    setState(() => update = available);
  }

  Future<void> _startUpdate(AppUpdate available) async {
    if (updateProgress != null) return;
    setState(() {
      updateProgress = 0;
      updateError = null;
    });
    void onProgress(double progress) {
      if (mounted) setState(() => updateProgress = progress);
    }

    String? error;
    try {
      switch (available) {
        case WindowsUpdate():
          await available.startInstaller(onProgress: onProgress);
        case AndroidUpdate():
          if (!await available.startInstaller(onProgress: onProgress)) {
            error = 'Autorisez Forage Zouhour à installer cette mise à jour.';
          }
      }
    } on PlatformException catch (failure) {
      error = switch (failure.code) {
        'signature' => 'La signature de la mise à jour diffère de celle de votre application.',
        'version' =>
          'Cette version Android est incompatible avec votre application.',
        'permission' =>
          'Autorisez Forage Zouhour à installer cette mise à jour.',
        _ => 'La mise à jour a échoué. Réessayez.',
      };
    } on HttpException catch (failure) {
      error = 'Téléchargement refusé : ${failure.message}';
    } on FormatException catch (failure) {
      error = 'Fichier de mise à jour refusé : ${failure.message}';
    } on ProcessException catch (failure) {
      error = 'Windows a refusé de lancer l’installateur : ${failure.message}';
    } on StateError catch (failure) {
      error = 'Mise à jour refusée : ${failure.message}';
    } catch (failure) {
      error = 'Mise à jour refusée : ${failure.toString()}';
    }
    if (error == null && available is WindowsUpdate) {
      try {
        await database.close().timeout(const Duration(seconds: 5));
      } finally {
        // The Windows installer waits for this process to release its files.
        exit(0);
      }
    }
    if (mounted) {
      setState(() {
        updateProgress = null;
        updateError = error;
      });
    }
  }

  Future<void> loadUsers() async {
    var savedUsers = <AppUser>[];
    AppUser? signedIn;
    String? error;
    try {
      if (_usesCloud) {
        // A new launch must always show the login form.  The app clears a
        // previously stored Supabase session here; signing in later during
        // this run still works normally.
        try {
          await SupabaseAccounts.signOut();
        } catch (_) {}
        signedIn = null;
        savedUsers = <AppUser>[];
      } else {
        savedUsers = await database.loadUsers();
      }
    } catch (_) {
      // A connection problem must lead to the login screen, never to a
      // permanent splash screen. Local mode keeps the failure visible.
      if (!_usesCloud) {
        error = 'Impossible d’ouvrir les données locales. Réessayez.';
      }
    }
    if (mounted) {
      setState(() {
        users = savedUsers;
        current = signedIn;
        startupError = error;
        loading = false;
      });
    }
  }

  Future<AppUser> addUser(AppUser user) async {
    final account = current;
    final protected = _usesCloud
        ? await SupabaseAccounts.createUser(user)
        : await database.insertUser(user);
    if (mounted && current?.id == account?.id) {
      _cloudUsersRequest++;
      setState(() {
        users = [...users.where((item) => item.id != protected.id), protected];
      });
    }
    return protected;
  }

  Future<void> createFirstAdmin(AppUser user) async {
    if (_usesCloud) {
      throw StateError('Le premier administrateur est géré dans Supabase.');
    }
    if (users.isNotEmpty) {
      throw StateError('Un compte administrateur existe déjà.');
    }
    final protected = await database.insertUser(user);
    if (!mounted) return;
    setState(() {
      users.add(protected);
      current = protected;
    });
  }

  Future<void> updateUser(AppUser user) async {
    final account = current;
    late final AppUser protected;
    if (_usesCloud) {
      await SupabaseAccounts.updateUser(user);
      // Never retain a newly entered password in application state.
      protected = user.copyWith(password: '');
    } else {
      protected = await database.updateUser(user);
    }
    if (!mounted || current?.id != account?.id) return;
    _cloudUsersRequest++;
    setState(() {
      final index = users.indexWhere((item) => item.id == user.id);
      if (index >= 0) users[index] = protected;
      if (current?.id == user.id) current = protected;
    });
  }

  Future<void> _renameOwnProfile(String name) async {
    final account = current;
    final value = name.trim();
    if (account == null || !account.isAdmin || !_validProfileName(value)) {
      throw StateError('Modification du profil indisponible.');
    }
    if (_usesCloud) {
      await SupabaseAccounts._client
          .from('profiles')
          .update({'full_name': value})
          .eq('id', account.id)
          .select('id')
          .single();
    } else {
      final local = await database._database;
      final changed = await local.update(
        'users',
        {'full_name': value},
        where: 'id = ?',
        whereArgs: [account.id],
      );
      if (changed != 1) throw StateError('Compte introuvable.');
    }
    final active = current;
    if (!mounted || active?.id != account.id) return;
    _cloudUsersRequest++;
    setState(() {
      current = active!.copyWith(fullName: value);
      final index = users.indexWhere((user) => user.id == account.id);
      if (index >= 0) users[index] = users[index].copyWith(fullName: value);
    });
  }

  Future<void> _refreshCloudUsers() async {
    final account = current;
    if (!_usesCloud || account == null) return;
    final request = ++_cloudUsersRequest;
    try {
      final cloudUsers = await SupabaseAccounts.loadUsers().timeout(
        const Duration(seconds: 10),
      );
      // A newer request or save must take precedence over this response.
      if (!mounted ||
          current?.id != account.id ||
          request != _cloudUsersRequest) {
        return;
      }
      setState(() => users = cloudUsers);
    } catch (_) {
      // Keep the current list during outages. The next refresh will retry.
    }
  }

  Future<LoginResult> login(String username, String password) async {
    _pendingBiometricCredential = _usesCloud
        ? (identifier: username.trim().toLowerCase(), credential: password)
        : null;
    final result = _usesCloud
        ? await SupabaseAccounts.signIn(username, password)
        : await database.authenticate(username, password);
    if (!result.succeeded && result.failure != LoginFailure.devicePending) {
      _pendingBiometricCredential = null;
    }
    await _completeLogin(result);
    return result;
  }

  /// Finishes a device-login request which was approved while the login page
  /// was open.  We deliberately do not call [login] again here: doing that
  /// would create a new device request and require a second approval.
  Future<void> acceptApprovedDeviceLogin(LoginResult result) =>
      _completeLogin(result);

  Future<void> _completeLogin(LoginResult result) async {
    final user = result.user;
    if (user == null || !mounted) return;
    final candidate = _pendingBiometricCredential;
    _pendingBiometricCredential = null;
    if (_usesCloud &&
        candidate != null &&
        candidate.identifier == user.email.trim().toLowerCase()) {
      await _offerBiometricLogin(candidate.identifier, candidate.credential);
      if (!mounted) return;
    }
    setState(() {
      current = user;
      if (_usesCloud) users = [user];
    });
    if (_usesCloud) unawaited(_heartbeat());
    await _refreshCloudUsers();
  }

  Future<void> _offerBiometricLogin(
    String identifier,
    String credential,
  ) async {
    try {
      if (!await _biometricLogin.isAvailable()) {
        return;
      }
      if (await _biometricLogin.wasAsked(identifier)) {
        await _biometricLogin.remember(identifier);
        return;
      }
      final context = navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      final enable = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Connexion biométrique'),
          content: const Text(
            'Voulez-vous utiliser la biométrie de cet appareil pour vous connecter à ce compte ? Toute personne dont la biométrie est enregistrée sur cet appareil pourra ouvrir ce compte. Vous pourrez toujours utiliser votre mot de passe ou votre schéma.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Non, merci'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Activer'),
            ),
          ],
        ),
      );
      if (enable == true) {
        await _biometricLogin.enroll(identifier, credential);
      } else if (enable == false) {
        await _biometricLogin.decline(identifier);
      }
    } catch (_) {
      final context = navigatorKey.currentContext;
      if (context != null && context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Activation biométrique impossible. Vous pouvez utiliser votre mot de passe.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _heartbeat() async {
    final account = current;
    final nonce = SupabaseAccounts._loginNonce;
    if (account == null || _presenceBusy) return;
    _presenceBusy = true;
    try {
      final allowed = await SupabaseAccounts.heartbeatDevice().timeout(
        const Duration(seconds: 10),
      );
      if (!allowed &&
          mounted &&
          current?.id == account.id &&
          nonce == SupabaseAccounts._loginNonce) {
        await logout();
      }
    } catch (_) {
      // Temporary failures leave the current session intact.
    } finally {
      _presenceBusy = false;
    }
  }

  @override
  void dispose() {
    _presenceTimer?.cancel();
    _pendingBiometricCredential = null;
    super.dispose();
  }

  Future<void> logout() async {
    _pendingBiometricCredential = null;
    if (_usesCloud) {
      try {
        await SupabaseAccounts.signOut();
      } finally {
        _cloudUsersRequest++;
        if (mounted) {
          setState(() {
            current = null;
            users = [];
          });
        }
      }
    } else {
      final user = current;
      if (user != null) await database.recordLogout(user.id);
    }
    if (mounted) {
      navigatorKey.currentState?.popUntil((route) => route.isFirst);
      setState(() => current = null);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigatorKey,
    debugShowCheckedModeBanner: false,
    title: 'FORAGE ZOUHOUR',
    theme: atelierTheme().copyWith(scaffoldBackgroundColor: Colors.transparent),
    darkTheme: atelierDarkTheme().copyWith(
      scaffoldBackgroundColor: Colors.transparent,
    ),
    themeMode: appearance == ForageAppearance.dark
        ? ThemeMode.dark
        : ThemeMode.light,
    builder: (context, child) => ForageAppearanceScope(
      appearance: appearance,
      onChanged: _setAppearance,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: appearance == ForageAppearance.dark
              ? Brightness.light
              : Brightness.dark,
          statusBarBrightness: appearance == ForageAppearance.dark
              ? Brightness.dark
              : Brightness.light,
          systemNavigationBarColor: appearance == ForageAppearance.dark
              ? const Color(0xFF11001C)
              : AppPalette.background,
          systemNavigationBarIconBrightness: appearance == ForageAppearance.dark
              ? Brightness.light
              : Brightness.dark,
        ),
        child: AtelierLiquidStage(
          dark: appearance == ForageAppearance.dark,
          fixedWallpaper: true,
          child: _AppearanceCanvas(
            dark: appearance == ForageAppearance.dark,
            child: Stack(
              children: [
                WorkspaceAssistantHost(
                  enabled: current != null && updateProgress == null,
                  child: child ?? const SizedBox.shrink(),
                ),
                if (updateProgress != null)
                  const ModalBarrier(color: Colors.black26, dismissible: false),
                if (update != null)
                  SafeArea(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: _UpdateBanner(
                        update: update!,
                        progress: updateProgress,
                        error: updateError,
                        onDismiss: () => setState(() => update = null),
                        onStartUpdate: _startUpdate,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
    home: loading
        ? const Scaffold(body: Center(child: CircularProgressIndicator()))
        : startupError != null
        ? _StartupFailure(
            message: startupError!,
            onRetry: () {
              setState(() {
                loading = true;
                startupError = null;
              });
              loadUsers();
            },
          )
        : current == null
        ? _usesCloud
              ? LoginPage(
                  onLogin: login,
                  onApprovedDeviceLogin: acceptApprovedDeviceLogin,
                  biometricLogin: _biometricLogin,
                  onPendingLoginEnded: () => _pendingBiometricCredential = null,
                )
              : users.isEmpty
              ? InitialAdminSetup(onCreate: createFirstAdmin)
              : LoginPage(
                  onLogin: login,
                  onApprovedDeviceLogin: acceptApprovedDeviceLogin,
                  signInWithEmail: false,
                )
        : current!.isAccountant
        ? AccountingPaymentsPage(database: database, onLogout: logout)
        : ForageHome(
            user: current!,
            users: users,
            database: database,
            onUserAdded: addUser,
            onUserUpdated: updateUser,
            onRenameProfile: current!.isAdmin ? _renameOwnProfile : null,
            onRefreshUsers: _usesCloud && current!.isAdmin
                ? _refreshCloudUsers
                : null,
            onLogout: logout,
            signInWithEmail: _usesCloud,
          ),
  );
}

class _StartupFailure extends StatelessWidget {
  const _StartupFailure({
    required this.message,
    required this.onRetry,
    this.onRestoreLocalCache,
  });
  final String message;
  final VoidCallback onRetry;
  final Future<void> Function()? onRestoreLocalCache;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Aura(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Glass(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: AppPalette.coral,
                    size: 44,
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Démarrage impossible',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20),
                  ),
                  const SizedBox(height: 8),
                  Text(message, textAlign: TextAlign.center),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Réessayer'),
                  ),
                  if (onRestoreLocalCache != null) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => onRestoreLocalCache!(),
                      icon: const Icon(Icons.cloud_download_outlined),
                      label: const Text('Restaurer depuis le serveur'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({
    required this.update,
    required this.progress,
    required this.error,
    required this.onDismiss,
    required this.onStartUpdate,
  });
  final AppUpdate update;
  final double? progress;
  final String? error;
  final VoidCallback onDismiss;
  final Future<void> Function(AppUpdate update) onStartUpdate;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.outline),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final action = FilledButton(
            onPressed: progress == null ? () => onStartUpdate(update) : null,
            child: const Text('Mise à jour'),
          );
          final heading = Row(
            children: [
              Icon(
                Icons.system_update_rounded,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  progress == null
                      ? error ?? 'Mise à jour ${update.version} disponible'
                      : progress! < 1
                      ? 'Téléchargement… ${(progress! * 100).floor()} %'
                      : update is AndroidUpdate
                      ? 'Vérification du fichier…'
                      : 'Installation et redémarrage…',
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (progress == null)
                IconButton(
                  tooltip: 'Fermer',
                  onPressed: onDismiss,
                  icon: const Icon(Icons.close_rounded),
                ),
            ],
          );
          if (progress != null || constraints.maxWidth < 520) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading,
                const SizedBox(height: 8),
                if (progress case final double value)
                  LinearProgressIndicator(value: value < 1 ? value : null)
                else
                  Align(alignment: Alignment.centerRight, child: action),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: heading),
              action,
            ],
          );
        },
      ),
    ),
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.onLogin,
    required this.onApprovedDeviceLogin,
    this.signInWithEmail = true,
    this.biometricLogin,
    this.onPendingLoginEnded,
  });
  final Future<LoginResult> Function(String username, String password) onLogin;
  final Future<void> Function(LoginResult result) onApprovedDeviceLogin;
  final bool signInWithEmail;
  final BiometricLogin? biometricLogin;
  final VoidCallback? onPendingLoginEnded;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

/// First-run bootstrap. It is only displayed when the local database has no
/// users, so there is no hard-coded administrator or factory password.
class InitialAdminSetup extends StatefulWidget {
  const InitialAdminSetup({super.key, required this.onCreate});
  final Future<void> Function(AppUser) onCreate;
  @override
  State<InitialAdminSetup> createState() => _InitialAdminSetupState();
}

class _InitialAdminSetupState extends State<InitialAdminSetup> {
  final form = GlobalKey<FormState>();
  final fullName = TextEditingController();
  final username = TextEditingController();
  final password = TextEditingController();
  final confirmation = TextEditingController();
  bool saving = false;
  String? error;

  Future<void> create() async {
    if (!(form.currentState?.validate() ?? false)) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.onCreate(
        AppUser(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          username: username.text.trim(),
          password: password.text,
          fullName: fullName.text.trim(),
          admin: true,
          role: UserRole.admin,
          roles: {UserRole.admin},
          isPrivateOwner: true,
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Impossible de créer le compte. Vérifiez les informations saisies.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Aura(
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Glass(
                padding: const EdgeInsets.all(22),
                child: Form(
                  key: form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        Icons.admin_panel_settings_outlined,
                        size: 48,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Créer le compte administrateur',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Cette étape n’apparaît qu’au premier lancement. Conservez ce mot de passe dans un gestionnaire sécurisé.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: _atelierMuted(context)),
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: fullName,
                        decoration: const InputDecoration(
                          labelText: 'Nom complet *',
                        ),
                        validator: required,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: username,
                        decoration: const InputDecoration(
                          labelText: 'Nom d’utilisateur *',
                        ),
                        validator: usernameValidator,
                      ),
                      const SizedBox(height: 12),
                      _GlassPasswordField(
                        controller: password,
                        decoration: const InputDecoration(
                          labelText: 'Mot de passe *',
                        ),
                        validator: securePasswordValidator,
                      ),
                      const SizedBox(height: 12),
                      _GlassPasswordField(
                        controller: confirmation,
                        decoration: const InputDecoration(
                          labelText: 'Confirmer le mot de passe *',
                        ),
                        validator: (value) => value == password.text
                            ? null
                            : 'Les mots de passe ne correspondent pas.',
                      ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            error!,
                            style: const TextStyle(color: Color(0xFFB42318)),
                          ),
                        ),
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: saving ? null : create,
                        child: saving
                            ? const CircularProgressIndicator()
                            : const Text('Créer et continuer'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  final pattern = <int>[];
  var usesPattern = false;
  String? error;
  var authenticating = false;
  var awaitingApproval = false;
  Timer? _approvalTimer;
  bool biometricAvailable = false;
  String? rememberedIdentifier;
  bool manualLogin = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadBiometricLogin());
  }

  Future<void> _loadBiometricLogin() async {
    final biometric = widget.biometricLogin;
    if (biometric == null) return;
    try {
      final available = await biometric.isAvailable();
      final saved = available ? await biometric.lastIdentifier() : null;
      final last = saved != null && await biometric.isEnabled(saved)
          ? saved
          : null;
      if (!mounted) return;
      setState(() {
        if (email.text.isNotEmpty) manualLogin = true;
        biometricAvailable = available;
        rememberedIdentifier = last;
        if (email.text.isEmpty && last != null) email.text = last;
      });
    } catch (_) {
      // Password and pattern remain available if the device store fails.
    }
  }

  void _handleLoginFailure(LoginResult result) {
    if (!mounted || result.succeeded) return;
    if (result.failure == LoginFailure.devicePending) {
      setState(() => awaitingApproval = true);
      _waitForAdministratorApproval();
    }
    setState(
      () => error = switch (result.failure!) {
        LoginFailure.invalidCredentials => 'E-mail ou mot de passe incorrect.',
        LoginFailure.temporarilyLocked =>
          'Compte temporairement verrouillé. Réessayez dans 15 minutes.',
        LoginFailure.inactiveAccount => 'Ce compte est en congé ou désactivé.',
        LoginFailure.devicePending => 'Demande envoyée à l’administrateur. Attendez son autorisation sur cet appareil.',
        LoginFailure.deviceRejected =>
          'Cet appareil a été refusé par l’administrateur.',
        LoginFailure.outsideSchedule =>
          'La plage horaire autorisée pour ce compte est terminée.',
        LoginFailure.serverSetupRequired => 'Le serveur doit être initialisé : appliquez la migration Supabase de contrôle des appareils.',
        LoginFailure.serviceUnavailable => 'Connexion impossible au serveur. Vérifiez Internet et la configuration Supabase.',
      },
    );
  }

  Future<void> loginWithBiometrics() async {
    final biometric = widget.biometricLogin;
    if (authenticating || awaitingApproval || biometric == null) return;
    final identifier = rememberedIdentifier?.trim().toLowerCase() ?? '';
    setState(() {
      authenticating = true;
      error = null;
    });
    try {
      if (identifier.isEmpty || !await biometric.isEnabled(identifier)) {
        if (mounted) {
          setState(
            () => error = 'La biométrie n’est pas activée pour ce compte sur cet appareil.',
          );
        }
        return;
      }
      final secret = await biometric.unlock(identifier);
      if (secret == null) {
        if (mounted) setState(() => error = 'Connexion biométrique annulée.');
        return;
      }
      final result = await widget.onLogin(identifier, secret);
      if (!mounted) return;
      if (result.failure == LoginFailure.invalidCredentials) {
        try {
          await biometric.forget(identifier);
        } catch (_) {}
        if (!mounted) return;
        setState(() {
          rememberedIdentifier = null;
          error = 'Connexion refusée. Utilisez votre mot de passe ou schéma pour réactiver la biométrie.';
        });
        return;
      }
      _handleLoginFailure(result);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Biométrie indisponible ou annulée. Utilisez votre mot de passe ou schéma.',
        );
      }
    } finally {
      if (mounted) setState(() => authenticating = false);
    }
  }

  Future<void> login() async {
    if (authenticating) return;
    setState(() {
      authenticating = true;
      error = null;
      awaitingApproval = false;
    });
    try {
      if (usesPattern && pattern.length < 4) {
        setState(() => error = 'Reliez au moins 4 points.');
        return;
      }
      final secret = usesPattern
          ? await passwordFromPattern(email.text, pattern)
          : password.text;
      final result = await widget.onLogin(email.text, secret);
      _handleLoginFailure(result);
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              error = 'Connexion impossible. Vérifiez Internet puis réessayez.',
        );
      }
    } finally {
      if (mounted) setState(() => authenticating = false);
    }
  }

  void _waitForAdministratorApproval() {
    _approvalTimer?.cancel();
    _approvalTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      try {
        final result = await SupabaseAccounts.checkPendingDeviceLogin();
        if (!mounted || !result.succeeded) {
          if (mounted && result.failure == LoginFailure.deviceRejected) {
            _approvalTimer?.cancel();
            widget.onPendingLoginEnded?.call();
            setState(() {
              awaitingApproval = false;
              error = 'Cet appareil a été refusé par l’administrateur.';
            });
          }
          if (mounted && result.failure == LoginFailure.outsideSchedule) {
            _approvalTimer?.cancel();
            widget.onPendingLoginEnded?.call();
            setState(() {
              awaitingApproval = false;
              error = 'La plage horaire autorisée pour ce compte est terminée.';
            });
          }
          return;
        }
        _approvalTimer?.cancel();
        if (mounted) await widget.onApprovedDeviceLogin(result);
      } catch (_) {
        // Network interruptions keep the pending request intact. Poll again.
      }
    });
  }

  @override
  void dispose() {
    _approvalTimer?.cancel();
    if (awaitingApproval) widget.onPendingLoginEnded?.call();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: LayoutBuilder(
      builder: (context, constraints) =>
          _buildScene(context, wide: constraints.maxWidth >= 880),
    ),
  );

  Widget _buildScene(BuildContext context, {required bool wide}) {
    final baseTheme = Theme.of(context);
    final dark = ForageAppearanceScope.of(context).isDark;
    final ios = baseTheme.platform == TargetPlatform.iOS;
    final mobile =
        !wide && (ios || baseTheme.platform == TargetPlatform.android);
    final accent = dark ? const Color(0xFFDA82F8) : AppPalette.primaryDark;
    final foreground = dark ? const Color(0xFFFFF4FF) : AppPalette.text;
    final muted = dark ? const Color(0xFFDFC3E9) : AppPalette.muted;
    final biometricFirst =
        biometricAvailable && rememberedIdentifier != null && !manualLogin;
    final credentialMode = SegmentedButton<bool>(
      expandedInsets: EdgeInsets.zero,
      style: SegmentedButton.styleFrom(
        backgroundColor: dark
            ? const Color(0xCB21102F)
            : const Color(0xC6DDEDFC),
        foregroundColor: foreground,
        selectedBackgroundColor: dark
            ? const Color(0xFF56257B)
            : const Color(0xFF165FA8),
        selectedForegroundColor: Colors.white,
        side: BorderSide(color: accent.withValues(alpha: .37)),
        shape: const StadiumBorder(),
        minimumSize: Size(0, wide ? 45 : 42),
      ),
      segments: [
        ButtonSegment(
          value: false,
          icon: mobile ? null : const Icon(PhosphorIconsRegular.lockSimple),
          label: const Text('Mot de passe'),
        ),
        ButtonSegment(
          value: true,
          icon: mobile ? null : const Icon(Icons.gesture_rounded),
          label: const Text('Schéma'),
        ),
      ],
      selected: {usesPattern},
      onSelectionChanged: authenticating || awaitingApproval
          ? null
          : (value) => setState(() => usesPattern = value.first),
    );
    final fields = AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _LoginFeatureMark(
                PhosphorIconsRegular.shieldCheck,
                accent: accent,
                size: wide ? 62 : 44,
              ),
              SizedBox(width: wide ? 15 : 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        'Connexion sécurisée',
                        style: TextStyle(
                          fontSize: wide ? 29 : 21,
                          height: 1.12,
                          letterSpacing: -.55,
                          fontWeight: FontWeight.w800,
                          color: foreground,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Accédez à votre espace atelier',
                      style: TextStyle(
                        color: muted,
                        fontSize: wide ? 15 : 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: wide ? 28 : 17),
          if (!biometricFirst) ...[
            TextField(
              controller: email,
              enabled: !authenticating && !awaitingApproval,
              textInputAction: TextInputAction.next,
              keyboardType: widget.signInWithEmail
                  ? TextInputType.emailAddress
                  : TextInputType.text,
              autofillHints: const [AutofillHints.username],
              decoration: InputDecoration(
                labelText: widget.signInWithEmail
                    ? 'Adresse e-mail'
                    : 'Nom d’utilisateur',
                prefixIcon: Icon(
                  widget.signInWithEmail
                      ? PhosphorIconsRegular.envelopeSimple
                      : PhosphorIconsRegular.identificationCard,
                ),
              ),
            ),
            SizedBox(height: wide ? 15 : 11),
            credentialMode,
            SizedBox(height: wide ? 15 : 11),
            if (usesPattern)
              PatternPad(
                pattern: pattern,
                onChanged: authenticating || awaitingApproval
                    ? null
                    : (value) => setState(() {
                        pattern
                          ..clear()
                          ..addAll(value);
                      }),
              )
            else
              _GlassPasswordField(
                controller: password,
                enabled: !authenticating && !awaitingApproval,
                autofillHints: const [AutofillHints.password],
                onSubmitted: authenticating ? null : (_) => login(),
                decoration: const InputDecoration(
                  labelText: 'Mot de passe',
                  prefixIcon: Icon(PhosphorIconsRegular.lockSimple),
                ),
              ),
          ] else ...[
            Icon(Icons.fingerprint, size: 72, color: accent),
            const SizedBox(height: 12),
            Text(
              'Utilisez la biométrie enregistrée sur cet appareil pour vous connecter.',
              textAlign: TextAlign.center,
              style: TextStyle(color: foreground),
            ),
            const SizedBox(height: 6),
            Text(
              rememberedIdentifier!,
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: awaitingApproval
                      ? accent.withValues(alpha: .13)
                      : AppPalette.coral.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: awaitingApproval
                        ? accent.withValues(alpha: .42)
                        : AppPalette.coral.withValues(alpha: .42),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      awaitingApproval
                          ? Icons.hourglass_top_rounded
                          : Icons.error_outline_rounded,
                      color: awaitingApproval ? accent : AppPalette.coral,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: awaitingApproval
                              ? foreground
                              : AppPalette.coral,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (!biometricFirst)
            Padding(
              padding: EdgeInsets.symmetric(vertical: wide ? 14 : 5),
              child: Text(
                'Contactez un administrateur pour toute récupération d’accès.',
                style: TextStyle(fontSize: wide ? 13 : 11, color: muted),
                textAlign: TextAlign.center,
              ),
            ),
          if (!biometricFirst) const SizedBox(height: 16),
          if (!biometricFirst)
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: authenticating || awaitingApproval ? null : login,
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  foregroundColor: Colors.white,
                  minimumSize: Size.fromHeight(wide ? 60 : 52),
                  padding: const EdgeInsets.symmetric(horizontal: 19),
                  textStyle: baseTheme.textTheme.labelLarge?.copyWith(
                    fontSize: wide ? 19 : 16,
                    fontWeight: FontWeight.w800,
                  ),
                  shape: const StadiumBorder(),
                ).copyWith(backgroundBuilder: _loginButtonSurface),
                child: authenticating
                    ? SizedBox(
                        height: 22,
                        width: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: mobile ? Colors.white : accent,
                        ),
                      )
                    : awaitingApproval
                    ? const Text('En attente d’autorisation')
                    : const Row(
                        children: [
                          SizedBox(width: 23),
                          Expanded(
                            child: Text(
                              'Connexion',
                              textAlign: TextAlign.center,
                            ),
                          ),
                          Icon(Icons.arrow_forward_rounded, size: 23),
                        ],
                      ),
              ),
            ),
          if (biometricAvailable && rememberedIdentifier != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: biometricFirst
                  ? FilledButton.icon(
                      onPressed: authenticating || awaitingApproval
                          ? null
                          : loginWithBiometrics,
                      icon: const Icon(Icons.fingerprint),
                      label: Text(
                        authenticating
                            ? 'Vérification…'
                            : 'Connexion biométrique',
                      ),
                    )
                  : OutlinedButton.icon(
                      onPressed: authenticating || awaitingApproval
                          ? null
                          : () => setState(() {
                              manualLogin = false;
                              error = null;
                            }),
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('Retour à la biométrie'),
                    ),
            ),
            if (biometricFirst)
              TextButton(
                onPressed: authenticating || awaitingApproval
                    ? null
                    : () => setState(() {
                        manualLogin = true;
                        error = null;
                      }),
                child: const Text('Utiliser un mot de passe ou un schéma'),
              ),
          ],
        ],
      ),
    );
    final signIn = _LoginGlassPanel(
      radius: wide ? 38 : 25,
      accent: accent,
      padding: EdgeInsets.symmetric(
        horizontal: wide ? 30 : 17,
        vertical: wide ? 32 : 19,
      ),
      child: fields,
    );
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(wide ? 26 : 17),
      borderSide: BorderSide(
        color: dark ? const Color(0xFF75468B) : const Color(0xFF9DC7EC),
      ),
    );
    final theme = mobile ? _mobileLoginTheme(baseTheme, accent) : baseTheme;
    final pageTheme = theme.copyWith(
      inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: dark ? const Color(0xC6241132) : const Color(0xDAEDF7FF),
        constraints: BoxConstraints(minHeight: wide ? 55 : 51),
        labelStyle: TextStyle(color: muted),
        floatingLabelStyle: TextStyle(color: accent),
        prefixIconColor: accent,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: accent, width: 1.5),
        ),
      ),
    );
    return Theme(
      data: pageTheme,
      child: _LoginScene(wide: wide, signIn: signIn),
    );
  }
}

class ForageHome extends StatefulWidget {
  const ForageHome({
    super.key,
    required this.user,
    required this.users,
    required this.database,
    required this.onUserAdded,
    required this.onUserUpdated,
    required this.onLogout,
    this.onRefreshUsers,
    this.onRenameProfile,
    this.signInWithEmail = true,
  });
  final AppUser user;
  final List<AppUser> users;
  final AppDatabase database;
  final Future<AppUser> Function(AppUser) onUserAdded;
  final Future<void> Function(AppUser) onUserUpdated;
  final Future<void> Function()? onRefreshUsers;
  final Future<void> Function(String)? onRenameProfile;
  final VoidCallback onLogout;
  final bool signInWithEmail;
  @override
  State<ForageHome> createState() => _ForageHomeState();
}

class _ForageHomeState extends State<ForageHome> {
  static const _pageKeys = [
    AppPage.dashboard,
    AppPage.products,
    AppPage.stock,
    AppPage.machines,
    AppPage.team,
    AppPage.validation,
  ];

  int section = 0;
  var products = <Product>[];
  var depots = <Depot>[];
  var categories = <ProductCategory>[];
  var catalogFamilies = <CatalogFamily>[];
  var machines = <FactoryMachine>[];
  var operations = <Operation>[];
  var stockAdditions = <StockAddition>[];
  var suppliers = <Supplier>[];
  var clients = <Client>[];
  var competitors = <Competitor>[];
  var transactionPayments = <TransactionPayment>[];
  var sales = <Sale>[];
  var stockTransfers = <StockTransfer>[];
  var stockConsumptions = <StockConsumption>[];
  var saleReturns = <SaleReturn>[];
  var payments = <OperatorPayment>[];
  var meterRate = 7.0;
  var received = <String, int>{};
  var loading = true;
  String? loadError;
  var _automaticBackupChecked = false;
  Timer? _cloudSyncTimer;
  Timer? _deviceRequestTimer;
  Timer? _tubeStockAlertTimer;
  var _cloudSyncInProgress = false;
  var _tubeStockAlertInProgress = false;
  bool _syncDeniedShown = false;
  final _announcedDeviceRequests = <String>{};
  final _stockPartnerRevision = ValueNotifier(0);
  final _production = ValueNotifier(const _ProductionData.empty());
  Future<void>? _productionLoad;
  final _productionActions = <String>{};
  late final _notifications = WorkshopNotifications(
    widget.database,
    widget.user,
  );

  @override
  void initState() {
    super.initState();
    _startWorkshop();
  }

  Future<void> _startWorkshop() async {
    // Show the local workshop immediately after login.  A full cloud mirror
    // can be large because it contains pictures, so it must not hold the
    // first usable frame hostage.
    await Future.wait([loadWorkshop(), _notifications.load()]);
    if (!mounted) return;
    unawaited(_checkTubeStockAlerts());
    _tubeStockAlertTimer = Timer.periodic(
      const Duration(hours: 5),
      (_) => _checkTubeStockAlerts(),
    );
    if (widget.database.cloudSync != null) {
      _cloudSyncTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        unawaited(_synchronizeWorkshop());
        unawaited(_notifications.poll());
        unawaited(_refreshProduction());
      });
      unawaited(_notifications.poll());
      unawaited(_refreshProduction());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_synchronizeWorkshop());
      });
    }
    if (widget.user.isAdmin) {
      await _pollDeviceRequests();
      if (!mounted) return;
      _deviceRequestTimer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => _pollDeviceRequests(),
      );
    }
  }

  Future<void> _pollDeviceRequests() async {
    try {
      final requests = await SupabaseAccounts.pendingDeviceRequests();
      for (final request in requests) {
        if (!_announcedDeviceRequests.add(request.id)) continue;
        await _notifications.show(
          title: 'Nouvelle demande d’appareil',
          body:
              '${appUser(request.userId)?.fullName ?? 'Un utilisateur'} souhaite se connecter depuis ${request.deviceLabel}.',
        );
      }
    } catch (_) {
      // A temporary network failure is retried on the next polling pass.
    }
  }

  Future<void> _synchronizeWorkshop({
    bool importLegacy = false,
    bool reload = false,
    bool showStatus = false,
  }) async {
    if (_cloudSyncInProgress) {
      if (reload) await loadWorkshop();
      if (mounted && showStatus) message(context, 'Synchronisation en cours.');
      return;
    }
    _cloudSyncInProgress = true;
    var openLegacyImport = false;
    try {
      if (widget.database.cloudSync != null) {
        final current = await SupabaseAccounts.currentUser();
        if (!mounted) return;
        if (current == null ||
            current.id != widget.user.id ||
            !current.canLogIn ||
            current.effectiveRole != widget.user.effectiveRole ||
            current.isDeveloper != widget.user.isDeveloper ||
            !setEquals(current.allowedPages, widget.user.allowedPages) ||
            !setEquals(current.writablePages, widget.user.writablePages)) {
          widget.onLogout();
          return;
        }
        unawaited(widget.onRefreshUsers?.call());
      }
      final changed = await widget.database
          .synchronizeWithCloud(importLegacy: importLegacy)
          .timeout(const Duration(seconds: 45));
      _syncDeniedShown = false;
      if (mounted && (changed || reload)) await loadWorkshop();
      if (mounted && changed) unawaited(_notifications.poll());
      if (mounted && showStatus) {
        message(context, 'Vérification du catalogue terminée.');
      }
    } on _LegacySyncRequired {
      if (mounted && showStatus && widget.user.isAdmin && !importLegacy) {
        _syncDeniedShown = true;
        openLegacyImport = true;
      } else if (mounted && (!_syncDeniedShown || showStatus)) {
        _offerLegacyImport();
      }
    } on _SyncAccountChanged {
      _showSyncNotice(
        'Des modifications locales sont en attente pour le compte précédent.',
        showStatus,
      );
    } on _SyncConflict {
      _showSyncNotice(
        'Des fiches ont changé sur plusieurs appareils. Vos modifications restent sur cet appareil.',
        showStatus,
      );
    } on CloudSyncAccessDenied {
      if (mounted) widget.onLogout();
    } on CloudSyncStockUnitsUpgradeRequired {
      _showSyncNotice(
        'Le serveur doit être mis à jour pour synchroniser les unités de stock. Vos modifications restent sur cet appareil.',
        showStatus,
      );
    } on CloudSyncDepotNotesUpgradeRequired {
      _showSyncNotice(
        'Le serveur doit être mis à jour pour synchroniser les notes des dépôts. Vos modifications restent sur cet appareil.',
        showStatus,
      );
    } on CloudSyncDepotTypesUpgradeRequired {
      _showSyncNotice(
        'Le serveur doit être mis à jour pour synchroniser les types de dépôt. Vos modifications restent sur cet appareil.',
        showStatus,
      );
    } on CloudSyncOperationDatesUpgradeRequired {
      _showSyncNotice(
        'Le serveur doit être mis à jour pour synchroniser les dates d’opération. Vos modifications restent sur cet appareil.',
        showStatus,
      );
    } on PostgrestException catch (error) {
      _showSyncNotice(switch ((error.code, error.message)) {
        ('PGRST202', _) =>
          'La synchronisation attend la mise à jour du serveur.',
        ('42501', _) => 'Le serveur a refusé l’écriture pour ce compte ou cet appareil. Vos modifications restent sur cet appareil.',
        ('57014', _) => 'Le serveur a interrompu la synchronisation car elle prenait trop de temps. Vos modifications sont conservées et seront renvoyées automatiquement.',
        ('23514', 'Available stock has changed') => 'Le stock disponible a changé. Vos modifications restent sur cet appareil.',
        ('22023', _) => 'Des données ont été rejetées par le serveur (22023). Vos modifications restent sur cet appareil.',
        _ => 'Le serveur a refusé la synchronisation. Les modifications restent sur cet appareil.',
      }, showStatus);
    } catch (_) {
      _showSyncNotice(
        'Synchronisation indisponible. Les modifications restent sur cet appareil.',
        showStatus,
      );
    } finally {
      _cloudSyncInProgress = false;
      if (mounted && reload && loading) await loadWorkshop();
    }
    if (mounted && openLegacyImport) await _confirmLegacyImport();
  }

  void _showSyncNotice(String notice, bool showStatus) {
    if (!mounted || (_syncDeniedShown && !showStatus)) return;
    _syncDeniedShown = true;
    message(context, notice);
  }

  void _offerLegacyImport() {
    _syncDeniedShown = true;
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text(
          'Des données enregistrées avec l’ancienne version attendent leur premier import.',
        ),
        duration: const Duration(seconds: 15),
        action: widget.user.isAdmin
            ? SnackBarAction(
                label: 'Vérifier',
                textColor: scheme.brightness == Brightness.dark
                    ? scheme.primary
                    : AppPalette.primaryDark,
                onPressed: _confirmLegacyImport,
              )
            : null,
      ),
    );
  }

  Future<void> _confirmLegacyImport() async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Importer les fiches locales ?'),
        content: const Text(
          'Les fiches absentes de Supabase seront ajoutées, même si elles avaient été supprimées sur le serveur. Les fiches déjà présentes garderont leur version serveur. Une copie des données actuelles sera conservée sur cet appareil.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Importer'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _synchronizeWorkshop(importLegacy: true, showStatus: true);
    }
  }

  @override
  void dispose() {
    _cloudSyncTimer?.cancel();
    _deviceRequestTimer?.cancel();
    _tubeStockAlertTimer?.cancel();
    _stockPartnerRevision.dispose();
    _production.dispose();
    _notifications.dispose();
    super.dispose();
  }

  Future<void> loadWorkshop() async {
    try {
      // Never leave the whole native window on an endless loading screen.
      // A locked/corrupt local SQLite file is reported to the user instead
      // of blocking navigation forever after a successful login.
      final data = await widget.database.loadWorkshop().timeout(
        const Duration(seconds: 12),
      );
      final savedMeterRate = await widget.database.meterRate().timeout(
        const Duration(seconds: 5),
      );
      if (!mounted) return;
      setState(() {
        products = data.products;
        depots = data.depots;
        categories = data.categories;
        catalogFamilies = data.catalogFamilies;
        machines = data.machines;
        operations = data.operations;
        stockAdditions = data.stockAdditions;
        suppliers = data.suppliers;
        clients = data.clients;
        competitors = data.competitors;
        transactionPayments = data.transactionPayments;
        sales = data.sales;
        stockTransfers = data.stockTransfers;
        stockConsumptions = data.stockConsumptions;
        saleReturns = data.saleReturns;
        payments = data.payments;
        meterRate = savedMeterRate > 0 ? savedMeterRate : 7;
        received = data.received;
        loadError = null;
        loading = false;
      });
      _stockPartnerRevision.value++;
      unawaited(_checkTubeStockAlerts());
      if (widget.user.isAdmin && !_automaticBackupChecked) {
        _automaticBackupChecked = true;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _checkAutomaticBackup(),
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        loadError = _showStartupDiagnostics
            ? 'Impossible de charger les données de l’atelier.\n\n$error'
            : 'Impossible de charger les données de l’atelier.';
        loading = false;
      });
    }
  }

  Future<void> _checkTubeStockAlerts() async {
    if (!mounted ||
        loading ||
        _tubeStockAlertInProgress ||
        !_notifications.enabled ||
        !(widget.user.canAccess(AppPage.stock) ||
            widget.user.canAccess(AppPage.products))) {
      return;
    }
    _tubeStockAlertInProgress = true;
    try {
      final now = DateTime.now();
      final pieceTubes = products.where(
        (item) => item.isHose && !item.hoseManagedByMeter,
      );
      final lowStock = <Product>[];
      for (final product in pieceTubes) {
        final quantity = stock(product.id);
        if (quantity > 50) {
          await widget.database.clearTubeLowStockAlert(product.id);
          continue;
        }
        final last = await widget.database.tubeLowStockAlertAt(product.id);
        if (last == null || now.difference(last) >= const Duration(hours: 5)) {
          lowStock.add(product);
        }
      }
      if (lowStock.isEmpty || !mounted || !_notifications.enabled) return;
      for (final product in lowStock) {
        await widget.database.recordTubeLowStockAlert(product.id, now);
      }
      await _notifications.show(
        title: 'Alerte stock des tuyaux',
        body: lowStock
            .map(
              (product) =>
                  '${product.displayReference} : ${stock(product.id)} pièce(s) restantes',
            )
            .join('\n'),
      );
    } finally {
      _tubeStockAlertInProgress = false;
    }
  }

  Future<bool> _downloadBackup({bool showSuccess = true}) async {
    try {
      final passphrase = await _requestBackupPassphrase(
        title: 'Chiffrer la sauvegarde',
        confirm: true,
      );
      if (passphrase == null) return false;
      final now = DateTime.now();
      final stamp = now.toIso8601String().replaceAll(RegExp('[:.]'), '-');
      final savedFile = await FilePicker.saveFile(
        dialogTitle: 'Télécharger la sauvegarde FORAGE ZOUHOUR',
        fileName: 'forage-zouhour-backup-$stamp.json',
        bytes: await widget.database.createBackup(passphrase),
        mimeType: 'application/json',
      );
      if (savedFile == null) return false;
      await widget.database.recordSuccessfulBackup(now);
      if (mounted && showSuccess) {
        message(context, 'Sauvegarde téléchargée avec succès.');
      }
      return true;
    } catch (_) {
      if (mounted) {
        message(context, 'Impossible de télécharger la sauvegarde. Réessayez.');
      }
      return false;
    }
  }

  Future<void> _restoreBackup() async {
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: 'Importer une sauvegarde FORAGE ZOUHOUR',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (file == null) return;
      final passphrase = await _requestBackupPassphrase(
        title: 'Ouvrir la sauvegarde',
      );
      if (passphrase == null) return;
      await widget.database.restoreBackup(await file.readAsBytes(), passphrase);
      await loadWorkshop();
      if (mounted) message(context, 'La sauvegarde a été restaurée.');
    } on FormatException catch (error) {
      if (mounted) message(context, error.message);
    } catch (_) {
      if (mounted) {
        message(context, 'Impossible de restaurer cette sauvegarde.');
      }
    }
  }

  Future<bool> _clearWorkshopData() async {
    final lastBackup = await widget.database.lastBackupAt();
    final hasRecentBackup =
        lastBackup != null && DateTime.now().difference(lastBackup).inDays < 5;
    if (!hasRecentBackup) {
      if (mounted) {
        message(
          context,
          'Téléchargez d’abord une nouvelle sauvegarde avant de supprimer les données.',
        );
      }
      return false;
    }
    await widget.database.clearWorkshopData();
    await loadWorkshop();
    if (mounted) {
      message(context, 'Les données de l’atelier ont été supprimées.');
    }
    return true;
  }

  Future<void> _checkAutomaticBackup() async {
    // An encrypted backup needs a passphrase and must never retain it on the
    // device. For that reason scheduled unencrypted exports are disabled.
    await widget.database.setAutomaticBackupsEnabled(false);
  }

  Future<String?> _requestBackupPassphrase({
    required String title,
    bool confirm = false,
  }) async {
    final password = TextEditingController();
    final confirmation = TextEditingController();
    String? error;
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Utilisez un mot de passe robuste et conservez-le en lieu sûr : '
                'la sauvegarde ne peut pas être récupérée sans lui.',
              ),
              const SizedBox(height: 12),
              _GlassPasswordField(
                controller: password,
                decoration: const InputDecoration(labelText: 'Mot de passe *'),
              ),
              if (confirm) ...[
                const SizedBox(height: 10),
                _GlassPasswordField(
                  controller: confirmation,
                  decoration: const InputDecoration(
                    labelText: 'Confirmer le mot de passe *',
                  ),
                ),
              ],
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: const TextStyle(color: Color(0xFFB42318)),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () {
                final validation = securePasswordValidator(password.text);
                if (validation != null) {
                  setState(() => error = validation);
                  return;
                }
                if (confirm && password.text != confirmation.text) {
                  setState(
                    () => error = 'Les mots de passe ne correspondent pas.',
                  );
                  return;
                }
                Navigator.pop(dialogContext, password.text);
              },
              child: const Text('Continuer'),
            ),
          ],
        ),
      ),
    );
  }

  int stock(String productId) {
    return depots.fold(
      0,
      (total, depot) => total + depotStock(productId, depot.id),
    );
  }

  int depotStock(String productId, String depotId) {
    final initial = product(productId)?.initialDepotId == depotId
        ? product(productId)?.initialStock ?? 0
        : 0;
    final added = stockAdditions
        .where(
          (item) =>
              !item.draft &&
              item.productId == productId &&
              item.depotId == depotId,
        )
        .fold(0, (total, item) => total + item.pieces);
    final manufactured = operations
        .where(
          (op) =>
              !op.active &&
              !op.completionDraft &&
              (op.outputProductId ?? machine(op.machineId)?.outputId) ==
                  productId &&
              (op.outputDepotId ?? 'general-depot') == depotId,
        )
        .fold(0, (total, op) => total + (op.outputPieces ?? 0));
    final consumed = operations
        .where(
          (op) =>
              op.productId == productId &&
              op.sourceDepotId == depotId &&
              // An external job is only a proposal until the validator confirms
              // it; then its source material is deducted with the output entry.
              (!op.externalProduction || !op.completionDraft),
        )
        .fold(0, (total, op) => total + op.pieces);
    final returned = operations
        .where(
          (op) =>
              !op.active &&
              !op.completionDraft &&
              op.productId == productId &&
              op.remainderDepotId == depotId,
        )
        .fold(0, (total, op) => total + op.remainderPieces);
    final scrap = operations
        .where(
          (op) =>
              !op.active &&
              !op.completionDraft &&
              op.scrapProductId == productId &&
              op.scrapDepotId == depotId,
        )
        .fold(0, (total, op) => total + op.scrapPieces);
    final sold = sales
        .where(
          (sale) =>
              !sale.draft &&
              sale.productId == productId &&
              sale.depotId == depotId,
        )
        .fold(0, (total, sale) => total + sale.pieces);
    final returnedByClients = saleReturns
        .where(
          (item) =>
              item.status == ReturnValidationStatus.approved &&
              item.productId == productId &&
              item.depotId == depotId,
        )
        .fold(0, (total, item) => total + item.pieces);
    final transferredOut = stockTransfers
        .where(
          (item) =>
              !item.draft &&
              item.productId == productId &&
              item.sourceDepotId == depotId,
        )
        .fold(0, (total, item) => total + item.pieces);
    final transferredIn = stockTransfers
        .where(
          (item) =>
              !item.draft &&
              item.productId == productId &&
              item.destinationDepotId == depotId,
        )
        .fold(0, (total, item) => total + item.pieces);
    final usedInternally = stockConsumptions
        .where((item) => item.productId == productId && item.depotId == depotId)
        .fold(0, (total, item) => total + item.pieces);
    return initial -
        usedInternally +
        added +
        manufactured -
        consumed +
        returned +
        scrap -
        sold +
        returnedByClients -
        transferredOut +
        transferredIn +
        (_production.value.stockDeltas[(productId, depotId)] ?? 0);
  }

  FactoryMachine? machine(String id) {
    for (final item in machines) {
      if (item.id == id) return item;
    }
    return null;
  }

  Product? product(String id) {
    for (final item in products) {
      if (item.id == id) return item;
    }
    return null;
  }

  ProductCategory? category(String id) =>
      _lookupMachineCategory(id, categories, products);

  Depot? depot(String id) {
    for (final item in depots) {
      if (item.id == id) return item;
    }
    return null;
  }

  AppUser? appUser(String id) {
    for (final item in widget.users) {
      if (item.id == id) return item;
    }
    return null;
  }

  Supplier? supplier(String id) {
    for (final item in suppliers) {
      if (item.id == id) return item;
    }
    return null;
  }

  Client? client(String id) {
    for (final item in clients) {
      if (item.id == id) return item;
    }
    return null;
  }

  bool get hasMyActiveOperation =>
      operations.any((op) => op.operatorId == widget.user.id && op.active);

  Product _producedVariant(Product template, Product source) {
    for (final product in products) {
      if (product.parentProductId == template.id &&
          product.width == source.width &&
          product.lengthMeters == source.lengthMeters &&
          product.lengthUnit == source.lengthUnit &&
          product.thickness == source.thickness &&
          product.material == source.material) {
        return product;
      }
    }
    final measures =
        '${formatNumber(source.lengthInChosenUnit)} ${source.lengthUnit.label} · '
        '${formatNumber(source.thickness)} mm';
    final variantName = '${template.name} · $measures';
    return Product(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: variantName,
      reference: variantName,
      width: source.width,
      lengthMeters: source.lengthMeters,
      lengthUnit: source.lengthUnit,
      thickness: source.thickness,
      kind: ProductKind.manufactured,
      initialStock: 0,
      initialDepotId: 'general-depot',
      material: source.material,
      image: template.image,
      parentProductId: template.id,
    );
  }

  /// Waste is stocked independently from usable raw material.  One reusable
  /// waste product is kept for each source product, while every operation
  /// still records the depot and the picture that prove where it was placed.
  Product _scrapVariant(Product source) {
    final id = 'scrap-${source.id}';
    return products.firstWhere(
      (product) => product.id == id,
      orElse: () => Product(
        id: id,
        name: 'Déchets · ${source.name}',
        reference: source.reference,
        width: source.width,
        lengthMeters: source.lengthMeters,
        lengthUnit: source.lengthUnit,
        thickness: source.thickness,
        kind: ProductKind.standard,
        initialStock: 0,
        initialDepotId: 'general-depot',
        material: source.material,
        image: source.image,
        parentProductId: source.id,
      ),
    );
  }

  Future<Product?> addProduct({String? categoryId, String? modelId}) async {
    if (!widget.user.canWritePage(AppPage.products)) {
      forbidden('Vous n’avez pas le droit d’ajouter un produit.');
      return null;
    }
    final type = await Navigator.push<CatalogProductType>(
      context,
      MaterialPageRoute(builder: (_) => const ProductKindPage()),
    );
    if (type == null || !mounted) return null;
    final item = await Navigator.push<ProductCreation>(
      context,
      MaterialPageRoute(
        builder: (_) => ProductForm(
          kind: type.kind,
          catalogType: type,
          initialCategoryId: categoryId,
          initialModelId: modelId,
          lockClassification: categoryId != null,
          depots: depots,
          categories: categories,
          catalogFamilies: catalogFamilies,
          photoSync: widget.database.cloudSync,
          onManageCatalog: () async {
            await _openCategories(context);
            return categories;
          },
        ),
      ),
    );
    if (!mounted || item == null) return null;
    final ProductCategory updatedCategory;
    try {
      updatedCategory = await widget.database.insertCatalogProduct(
        item.product,
        item.categoryId,
        item.modelId,
        montages: item.montages,
      );
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
      return null;
    }
    if (!mounted) return null;
    setState(() {
      final index = categories.indexWhere(
        (value) => value.id == item.categoryId,
      );
      if (index >= 0) {
        categories[index] = updatedCategory;
      }
      products.addAll([item.product, ...item.montages]);
    });
    if (widget.database.cloudSync != null) unawaited(_synchronizeWorkshop());
    return item.product;
  }

  bool _scanningPhonePhoto = false;

  VoidCallback? get _photoScannerAction {
    final cloud = widget.database.cloudSync;
    final user = widget.user;
    if ((!Platform.isAndroid && !Platform.isIOS) ||
        cloud is! SupabaseCloudSyncClient ||
        cloud.accountId != user.id ||
        !(user.canWritePage(AppPage.stock) ||
            user.canWritePage(AppPage.products) ||
            user.canManageProductionOrders ||
            user.canValidate)) {
      return null;
    }
    return () async {
      if (_scanningPhonePhoto) return;
      _scanningPhonePhoto = true;
      try {
        await _scanPhonePhoto(cloud);
      } finally {
        _scanningPhonePhoto = false;
      }
    };
  }

  Future<void> _scanPhonePhoto(SupabaseCloudSyncClient cloud) async {
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _PhonePhotoScanner()),
    );
    if (id == null || !mounted) return;
    final ({String purpose, int limit, bool receiptScan})? request;
    try {
      request = await cloud.inspectPhonePhoto(id);
    } catch (_) {
      if (mounted) {
        message(context, 'Vérification du QR impossible. Réessayez.');
      }
      return;
    }
    if (!mounted) return;
    final purpose = _PhonePhotoPurpose.values
        .where((value) => value.name == request?.purpose)
        .firstOrNull;
    if (purpose == null || request == null) {
      return message(
        context,
        'QR expiré, déjà utilisé ou associé à un autre compte.',
      );
    }
    final limit = request.limit;
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _PhonePhotoSender(
          cloud: cloud,
          id: id,
          purpose: purpose,
          limit: limit,
          forReceipt: request?.receiptScan ?? false,
        ),
      ),
    );
    if (sent == true && mounted) message(context, 'Envoi au PC terminé.');
  }

  Future<void> addStock({
    String? initialProductId,
    _CapturedOperation? capture,
  }) async {
    if (!widget.user.canWritePage(AppPage.stock)) {
      return forbidden('Seul l’administrateur peut ajouter du stock.');
    }
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => StockForm(
          products: products.where((p) => p.canBePurchased).toList(),
          categories: categories,
          catalogFamilies: catalogFamilies,
          stock: stock,
          depots: depots,
          suppliers: suppliers,
          onAddSupplier: addSupplier,
          canPreviewAttachments: widget.user.isAdmin,
          photoSync: widget.database.cloudSync,
          initialProductId: initialProductId,
          capturePreview: capture == null
              ? null
              : _OperationCapturePreview(capture),
          capturedPhotoCount: capture?.photos.length ?? 0,
          receiptScanner: PurchaseReceiptScanner(widget.database.cloudSync),
          onSavePurchases: (lines) async {
            if (capture != null) {
              await _completeOperationCapture(capture, [
                for (final line in lines)
                  {
                    'product_id': line.productId,
                    'depot_id': line.depotId,
                    'pieces': line.pieces,
                    'receipt_number': line.receiptNumber,
                    'supplier_id': line.supplierId,
                    'quantity': line.quantity,
                    'unit': line.unit.name,
                    'images': widget.database._imagesToJson(line.images),
                    'transport_charge': line.transportCharge.name,
                    'operation_date': _operationDateValue(line.operationDate),
                  },
              ]);
              return;
            }
            final drafts = await widget.database.addPurchaseDrafts(lines);
            if (!mounted) return;
            setState(() => stockAdditions = [...drafts, ...stockAdditions]);
          },
          onNewReceiptSupplier: (company, ice) =>
              addSupplier(company: company, ice: ice),
        ),
      ),
    );
    if (!mounted || saved != true) return;
    message(context, 'Bon enregistré en brouillon. Validation requise.');
    if (widget.database.cloudSync != null) {
      unawaited(_synchronizeWorkshop(reload: capture != null));
    }
  }

  Future<void> addStockFor(Product product) async {
    if (!product.canBePurchased) {
      return forbidden(
        'Le stock des produits fabriqués est ajouté à la fin d’une opération.',
      );
    }
    await addStock(initialProductId: product.id);
  }

  Future<Supplier?> addSupplier({String company = '', String ice = ''}) async {
    if (!widget.user.canWritePage(AppPage.stock)) return null;
    final item = await Navigator.push<Supplier>(
      context,
      MaterialPageRoute(
        builder: (_) => SupplierForm(company: company, ice: ice),
      ),
    );
    if (item == null || !mounted) return null;
    try {
      await widget.database.insertSupplier(item);
    } catch (_) {
      if (mounted) message(context, 'Impossible d’enregistrer le fournisseur.');
      return null;
    }
    if (!mounted) return null;
    setState(() => suppliers.add(item));
    _stockPartnerRevision.value++;
    return item;
  }

  Future<Client?> addClient() async {
    if (!widget.user.canWritePage(AppPage.stock)) return null;
    final item = await Navigator.push<Client>(
      context,
      MaterialPageRoute(builder: (_) => const ClientForm()),
    );
    if (item == null || !mounted) return null;
    try {
      await widget.database.insertClient(item);
    } catch (_) {
      if (mounted) message(context, 'Impossible d’enregistrer le client.');
      return null;
    }
    if (!mounted) return null;
    setState(() => clients.add(item));
    _stockPartnerRevision.value++;
    return item;
  }

  Future<void> addSale({_CapturedOperation? capture}) async {
    if (!widget.user.canWritePage(AppPage.stock)) {
      return forbidden('Seul l’administrateur peut enregistrer une vente.');
    }
    final sale = await Navigator.push<Sale>(
      context,
      MaterialPageRoute(
        builder: (_) => SaleForm(
          products: products,
          categories: categories,
          catalogFamilies: catalogFamilies,
          depots: depots,
          clients: clients,
          available: depotStock,
          onAddClient: addClient,
          canPreviewAttachments: widget.user.isAdmin,
          photoSync: widget.database.cloudSync,
          capturePreview: capture == null
              ? null
              : _OperationCapturePreview(capture),
          capturedPhotoCount: capture?.photos.length ?? 0,
          onSaveCapture: capture == null
              ? null
              : (sale) => _completeOperationCapture(capture, [
                  widget.database._saleToRow(sale)
                    ..remove('id')
                    ..remove('created_at')
                    ..remove('draft'),
                ]),
        ),
      ),
    );
    if (!mounted || sale == null) return;
    if (capture != null) {
      message(
        context,
        'Vente enregistrée comme brouillon : validation requise.',
      );
      unawaited(_synchronizeWorkshop(reload: true));
      return;
    }
    final item = Sale(
      id: sale.id,
      productId: sale.productId,
      depotId: sale.depotId,
      clientId: sale.clientId,
      pieces: sale.pieces,
      quantity: sale.quantity,
      unit: sale.unit,
      images: sale.images,
      createdAt: DateTime.now(),
      operationDate: sale.operationDate,
      transportCharge: sale.transportCharge,
    );
    await widget.database.insertSale(item);
    if (mounted) {
      setState(() => sales = [item, ...sales]);
      message(
        context,
        'Vente enregistrée comme brouillon : validation requise.',
      );
      if (widget.database.cloudSync != null) unawaited(_synchronizeWorkshop());
    }
  }

  Future<SaleReturn?> returnSale(Sale sale, int pieces) async {
    if (!widget.user.canWritePage(AppPage.stock)) {
      forbidden('Vous n’avez pas le droit d’enregistrer un retour.');
      return null;
    }
    if (sale.draft) {
      forbidden('Validez d’abord cette vente avant d’enregistrer un retour.');
      return null;
    }
    final remaining = _saleReturnMaximum(sale.id);
    if (pieces <= 0 || pieces > remaining) {
      forbidden(
        'La quantité retournée doit être comprise entre 1 et $remaining.',
      );
      return null;
    }
    final item = SaleReturn(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      saleId: sale.id,
      productId: sale.productId,
      depotId: sale.depotId,
      pieces: pieces,
      createdAt: DateTime.now(),
      status: ReturnValidationStatus.pending,
    );
    await widget.database.insertSaleReturn(item);
    if (mounted) {
      setState(() => saleReturns = [item, ...saleReturns]);
      message(
        context,
        'Retour envoyé à la validation : le stock ne changera qu’après acceptation.',
      );
      await _notifications.show(
        title: 'Retour client à valider',
        body:
            'Un retour de ${product(sale.productId)?.displayReference ?? 'produit'} attend votre contrôle.',
      );
    }
    return item;
  }

  Future<StockAddition?> returnPurchase(
    StockAddition purchase,
    int pieces,
  ) async {
    if (!widget.user.canWritePage(AppPage.stock)) {
      forbidden(
        'Vous n’avez pas le droit d’enregistrer un retour fournisseur.',
      );
      return null;
    }
    if (purchase.id == null ||
        purchase.draft ||
        purchase.returnOfPurchaseId != null) {
      forbidden('Validez d’abord l’achat d’origine avant de créer un retour.');
      return null;
    }
    final remaining = _purchaseReturnMaximum(purchase.id!);
    if (pieces <= 0 || pieces > remaining) {
      forbidden('La quantité retournée dépasse la quantité achetée restante.');
      return null;
    }
    if (pieces > depotStock(purchase.productId, purchase.depotId)) {
      forbidden('Le stock disponible dans ce dépôt est insuffisant.');
      return null;
    }
    final item = await widget.database.addStock(
      StockAddition(
        productId: purchase.productId,
        depotId: purchase.depotId,
        pieces: -pieces,
        receiptNumber: 'Retour achat #${purchase.id}',
        supplierId: purchase.supplierId,
        returnOfPurchaseId: purchase.id,
        quantity: -pieces.toDouble(),
        unit: InventoryUnit.piece,
        images: const [],
        addedAt: DateTime.now(),
      ),
    );
    if (!mounted) return null;
    setState(() => stockAdditions = [item, ...stockAdditions]);
    message(context, 'Retour fournisseur envoyé à la validation.');
    return item;
  }

  int _saleReturnMaximum(String saleId, {String? excluding}) {
    final sale = sales
        .where((item) => item.id == saleId && !item.draft)
        .firstOrNull;
    if (sale == null) return 0;
    final used = saleReturns
        .where(
          (item) =>
              item.saleId == saleId &&
              item.id != excluding &&
              item.status != ReturnValidationStatus.rejected,
        )
        .fold(0, (total, item) => total + item.pieces);
    return max(0, sale.pieces - used);
  }

  int _purchaseReturnMaximum(int purchaseId, {int? excluding}) {
    final purchase = stockAdditions
        .where((item) => item.id == purchaseId && !item.draft)
        .firstOrNull;
    if (purchase == null) return 0;
    final used = stockAdditions
        .where(
          (item) =>
              item.returnOfPurchaseId == purchaseId && item.id != excluding,
        )
        .fold(0, (total, item) => total + item.pieces.abs());
    return max(
      0,
      min(
        purchase.pieces - used,
        depotStock(purchase.productId, purchase.depotId),
      ),
    );
  }

  Future<void> _openStockConsumption({_CapturedOperation? capture}) async {
    final user = widget.user;
    if (!user.canAccess(AppPage.stock) || !user.canWritePage(AppPage.stock)) {
      return forbidden('Vous n’avez pas le droit de sortir du stock.');
    }
    final availableProducts = products
        .where((item) => stock(item.id) > 0)
        .toList();
    final workshopMachines = machines.where((item) => !item.temporary).toList();
    if (availableProducts.isEmpty) {
      return message(context, 'Un produit en stock est nécessaire.');
    }
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _StockConsumptionForm(
          products: availableProducts,
          depots: depots,
          machines: workshopMachines,
          beneficiaryNames:
              widget.users
                  .where((member) => member.canLogIn)
                  .map((member) => member.fullName.trim())
                  .where(_validBeneficiary)
                  .toSet()
                  .toList()
                ..sort(),
          actor: user,
          capture: capture,
          available: depotStock,
          onSave: (value) async {
            if (capture != null) {
              await _completeOperationCapture(capture, [
                {
                  'product_id': value.productId,
                  'depot_id': value.depotId,
                  'machine_id': value.machineId,
                  'beneficiary': value.beneficiary,
                  'operation_date': _operationDateValue(value.operationDate),
                  'pieces': value.pieces,
                },
              ]);
              if (mounted) unawaited(_synchronizeWorkshop(reload: true));
              return;
            }
            final item = await widget.database.recordStockConsumption(
              id: value.id,
              actor: user,
              productId: value.productId,
              depotId: value.depotId,
              machineId: value.machineId,
              beneficiary: value.beneficiary,
              operationDate: value.operationDate,
              pieces: value.pieces,
              photos: value.photos,
            );
            if (!mounted) return;
            setState(
              () => stockConsumptions = [
                item,
                ...stockConsumptions.where((current) => current.id != item.id),
              ],
            );
            _stockPartnerRevision.value++;
            if (widget.database.cloudSync != null) {
              unawaited(_synchronizeWorkshop());
            }
          },
        ),
      ),
    );
    if (mounted && saved == true) message(context, 'Consommation enregistrée.');
  }

  void _openStockConsumptionHistory() {
    if (!widget.user.canAccess(AppPage.stock)) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: _stockPartnerRevision,
          builder: (_, _) => _StockConsumptionHistory(
            items: stockConsumptions,
            loadPhotos: widget.user.isAdmin
                ? (item) {
                    final sync = widget.database.cloudSync;
                    return sync is SupabaseCloudSyncClient
                        ? sync.loadStockConsumptionPhotos(item.id)
                        : Future.value(item.images);
                  }
                : null,
          ),
        ),
      ),
    );
  }

  void openStockRecords() {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => StockRecordsPage(
          products: products,
          additions: stockAdditions,
          sales: sales,
          transfers: stockTransfers,
          depots: depots,
          saleReturns: saleReturns,
          suppliers: suppliers,
          clients: clients,
          depotName: (id) => depot(id)?.name ?? 'Stock général',
          canReturn: widget.user.canWritePage(AppPage.stock),
          onReturn: returnSale,
          canReturnPurchase: widget.user.canWritePage(AppPage.stock),
          onReturnPurchase: returnPurchase,
          onOpenConsumptions: _openStockConsumptionHistory,
          onOpenAttachments: widget.user.isAdmin
              ? _openTransactionPhotos
              : null,
        ),
      ),
    );
  }

  void _openStockPartners() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: _stockPartnerRevision,
          builder: (_, _) {
            final canAdd = widget.user.canWritePage(AppPage.stock);
            return _StockPartnersPage(
              suppliers: suppliers,
              clients: clients,
              onOpenPartner: _openStockPartner,
              onAddSupplier: canAdd ? addSupplier : null,
              onAddClient: canAdd ? addClient : null,
            );
          },
        ),
      ),
    );
  }

  void _openStockPartner(_StockPartnerKind kind, String id) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: _stockPartnerRevision,
          builder: (_, _) {
            final supplier = kind == _StockPartnerKind.supplier
                ? suppliers.where((item) => item.id == id).firstOrNull
                : null;
            final client = kind == _StockPartnerKind.client
                ? clients.where((item) => item.id == id).firstOrNull
                : null;
            return _StockPartnerDetails(
              kind: kind,
              supplier: supplier,
              client: client,
              purchases: supplier == null
                  ? const []
                  : stockAdditions
                        .where((item) => item.supplierId == id)
                        .toList(),
              sales: client == null
                  ? const []
                  : sales.where((item) => item.clientId == id).toList(),
              productName: (id) => product(id)?.displayReference ?? 'Produit',
              depotName: (id) => depot(id)?.name ?? 'Stock général',
              onOpenAttachments: widget.user.isAdmin
                  ? _openTransactionPhotos
                  : null,
            );
          },
        ),
      ),
    );
  }

  void openTransactionPayments() {
    if (!widget.user.isAdmin) return;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => AccountingPaymentsPage(database: widget.database),
      ),
    );
  }

  void _openTransactionPhotos(
    BuildContext context,
    bool sale,
    String? id,
    List<Uint8List> images,
  ) {
    if (!widget.user.isAdmin) return;
    final sync = widget.database.cloudSync;
    final photos =
        images.isEmpty && id != null && sync is SupabaseCloudSyncClient
        ? sync.loadTransactionPhotos(sale: sale, id: id)
        : Future.value(images);
    _showTransactionPhotos(context, photos);
  }

  Future<void> openExcelExport() async {
    if (!widget.user.isAdmin && !widget.user.canExport) {
      return forbidden('Vous n’avez pas le droit d’exporter les données.');
    }
    await showDialog<void>(
      context: context,
      builder: (_) => ExcelExportDialog(
        products: products,
        categories: categories,
        catalogFamilies: catalogFamilies,
        depots: depots,
        stockAdditions: stockAdditions,
        consumptions: stockConsumptions,
        sales: sales,
        operations: operations,
        transfers: stockTransfers,
        returns: saleReturns,
        machines: machines,
        suppliers: suppliers,
        clients: clients,
        productName: (id) => product(id)?.displayReference ?? id,
        depotName: (id) => depot(id)?.name ?? id,
        clientName: (id) => client(id)?.name ?? id,
        supplierName: (id) => supplier(id)?.name ?? id,
      ),
    );
  }

  Future<void> openDeviceRequests() async {
    if (!widget.user.isAdmin) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            DeviceRequestsPage(userName: (id) => appUser(id)?.fullName ?? id),
      ),
    );
  }

  Future<void> addDepot() async {
    if (!widget.user.canWritePage(AppPage.stock)) {
      return forbidden('Vous n’avez pas le droit de modifier les dépôts.');
    }
    final item = await Navigator.push<Depot>(
      context,
      MaterialPageRoute(builder: (_) => const DepotForm()),
    );
    if (item != null) {
      await widget.database.insertDepot(item);
      if (mounted) setState(() => depots.add(item));
    }
  }

  Future<Depot?> _editStockDepot(Depot depot) async {
    if (!widget.user.canWritePage(AppPage.stock)) return null;
    final updated = await Navigator.push<Depot>(
      context,
      MaterialPageRoute(builder: (_) => DepotForm(initial: depot)),
    );
    if (updated == null || !mounted) return null;
    await widget.database.updateDepot(updated);
    if (!mounted) return null;
    setState(() {
      depots = [
        for (final item in depots) item.id == updated.id ? updated : item,
      ];
    });
    return updated;
  }

  Future<void> createStockTransfer() async {
    if (!widget.user.isAdmin) {
      return forbidden('Seul l’administrateur peut demander un transfert.');
    }
    final transfer = await Navigator.push<StockTransfer>(
      context,
      MaterialPageRoute(
        builder: (_) => StockTransferForm(
          products: products,
          categories: categories,
          catalogFamilies: catalogFamilies,
          depots: depots,
          available: depotStock,
        ),
      ),
    );
    if (transfer == null) return;
    await widget.database.insertStockTransfer(transfer);
    if (mounted) {
      setState(() => stockTransfers = [transfer, ...stockTransfers]);
      message(
        context,
        'Transfert enregistré en brouillon : validation requise.',
      );
    }
  }

  Future<void> _refreshProduction({bool afterWrite = false}) async {
    final cloud = widget.database.cloudSync;
    final user = widget.user;
    if (cloud is! SupabaseCloudSyncClient ||
        cloud.accountId != user.id ||
        !(user.canAccess(AppPage.machines) ||
            user.canAccess(AppPage.stock) ||
            user.canAccess(AppPage.products))) {
      return;
    }
    final active = _productionLoad;
    if (active != null) {
      await active;
      if (!afterWrite || !mounted) return;
      return _refreshProduction();
    }
    final request = () async {
      try {
        final data = await cloud
            .readProduction(user.id, _production.value.revision)
            .timeout(const Duration(seconds: 18));
        if (mounted &&
            cloud.accountId == user.id &&
            data['unchanged'] != true) {
          final production = _ProductionData.fromRow(data);
          setState(() => _production.value = production);
        }
      } catch (_) {
        // Keep the last confirmed production movements when the server is unavailable.
      }
    }();
    _productionLoad = request;
    try {
      await request;
    } finally {
      _productionLoad = null;
    }
  }

  Future<bool> _changeProduction(
    String key,
    Future<void> Function(SupabaseCloudSyncClient) change,
  ) async {
    final cloud = widget.database.cloudSync;
    if (cloud is! SupabaseCloudSyncClient) {
      forbidden('Une connexion à l’atelier est requise pour la production.');
      return false;
    }
    if (!_productionActions.add(key)) return false;
    try {
      await change(cloud).timeout(const Duration(seconds: 40));
      if (mounted) await _refreshProduction(afterWrite: true);
      return true;
    } on PostgrestException catch (error) {
      if (mounted) {
        if (error.message == 'Tube link changed' || error.code == '23514') {
          unawaited(_refreshProduction(afterWrite: true));
        }
        message(context, switch ((error.code, error.message)) {
          ('42501', _) => 'Vous n’avez pas accès à cette action de production.',
          ('23514', _) =>
            'Le stock disponible est insuffisant. Vérifiez le dépôt de départ.',
          ('PGRST202', _) =>
            'La production nécessite la mise à jour du serveur.',
          ('0A000', _) =>
            'Mettez à jour l’application pour enregistrer ce paiement.',
          ('23505', 'Production identifier already used') => 'Cette saisie a déjà été enregistrée. Vérifiez l’historique de production.',
          ('23505', _) => 'Cette équipe ou cette configuration existe déjà.',
          (_, 'Machine already has an order in production') =>
            'Clôturez la production en cours sur cette machine.',
          (_, 'Finish open operations before converting the machine') =>
            'Terminez et validez les opérations ouvertes avant la conversion.',
          (_, 'Invalid machine configuration') =>
            'Vérifiez le nom, le type, la photo et l’équipe de la machine.',
          (_, 'Production categories not configured') => 'Configurez les catégories de ce type de machine dans Paramètres de production.',
          (_, 'Production category no longer exists') => 'Une catégorie sélectionnée n’est plus dans le catalogue. Synchronisez le catalogue puis vérifiez les paramètres.',
          (_, 'Production products outside configured categories') => 'Les catégories autorisées ont changé. Vérifiez les paramètres puis rouvrez le formulaire.',
          (_, 'Invalid tube link') =>
            'Vérifiez le tube, ses montages, la tôle et le dépôt de stock.',
          (_, 'Tube link changed') =>
            'La liaison a changé. Rouvrez le formulaire de production.',
          (_, 'Invalid tube production') =>
            'Vérifiez le montage, la quantité de tubes et les déchets.',
          (_, 'Unbalanced production quantities') => 'Les quantités de matière, de retour et de déchets ne correspondent pas.',
          (_, 'Material already collected') =>
            'Le prélèvement est déjà confirmé.',
          _ => 'Impossible d’enregistrer cette action. Vérifiez les données de production.',
        });
      }
      return false;
    } catch (_) {
      if (mounted) {
        message(
          context,
          'Le serveur est indisponible. Réessayez la même action.',
        );
      }
      return false;
    } finally {
      _productionActions.remove(key);
    }
  }

  Future<_ProductionTeam?> _editProductionTeam([_ProductionTeam? initial]) {
    return Navigator.push<_ProductionTeam>(
      context,
      MaterialPageRoute(
        builder: (_) => _ProductionTeamForm(
          initial: initial,
          save: (team) => _changeProduction(
            team.id,
            (cloud) => cloud.saveProductionTeam(team.id, team.name, team.rate),
          ),
        ),
      ),
    );
  }

  Future<void> _configureProductionMachine({
    _ProductionMachine? machine,
    FactoryMachine? legacy,
  }) async {
    if (!widget.user.isAdmin) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _OrderMachineForm(
          depots: depots,
          teams: _production.value.teams,
          machine: machine,
          legacy: legacy,
          addTeam: _editProductionTeam,
          save: (values) => _changeProduction(
            values['p_id'] as String,
            (cloud) => cloud.saveProductionMachine(values),
          ),
        ),
      ),
    );
  }

  Future<void> addMachine() => _configureProductionMachine();

  Future<void> _openProductionSettings({_ProductionProcess? process}) async {
    if (!widget.user.isAdmin) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _ProductionSettingsForm(
          categories: categories,
          rules: _production.value.categoryRules,
          initialProcess: process ?? _ProductionProcess.values.first,
          save: (type, rules) => _changeProduction(
            'production-categories-${type.name}',
            (cloud) => cloud.saveProductionCategories(
              type.name,
              rules.inputs,
              rules.outputs,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _linkTube(_ProductionMachine machine) async {
    if (!widget.user.isAdmin) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ValueListenableBuilder<_ProductionData>(
          valueListenable: _production,
          builder: (_, data, _) => _TubeLinkForm(
            process: machine.process,
            products: products,
            categories: categories,
            depots: depots,
            rules: data.categoryRules[machine.process],
            links: data.tubeLinks,
            configure: () => _openProductionSettings(process: machine.process),
            save: (tube, sheet, source, counts) => _changeProduction(
              'link-${machine.process.name}-$tube',
              (cloud) => cloud.saveTubeLink(
                process: machine.process.name,
                tubeId: tube,
                sheetId: sheet,
                sourceId: source,
                sheetCounts: counts,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _recordTubeProduction(_ProductionMachine machine) async {
    if (!widget.user.canManageProductionOrders) return;
    final id = _productionId();
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _TubeProductionForm(
          machine: machine,
          products: products,
          depots: depots,
          links: _production.value.tubeLinks,
          available: depotStock,
          save: (link, montage, tubes, scrap) => _changeProduction(
            id,
            (cloud) => cloud.recordTubeProduction(
              id: id,
              machineId: machine.id,
              linkRevision: link.revision,
              montageId: montage,
              tubes: tubes,
              scrap: scrap,
            ),
          ),
        ),
      ),
    );
    if (saved == true && mounted) {
      message(context, 'Production enregistrée.');
    }
  }

  Future<void> _productionOrderAction(
    _ProductionOrder order,
    String action,
  ) async {
    if (action == 'finish') {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => _FinishProductionOrderForm(
            order: order,
            depots: depots,
            save: (values) => _changeProduction(
              order.id,
              (cloud) => cloud.changeProductionOrder(order.id, action, values),
            ),
          ),
        ),
      );
      if (!mounted) return;
      final updated = _production.value.orders
          .where((item) => item.id == order.id)
          .firstOrNull;
      if (updated != null && updated.stage == _ProductionStage.completed) {
        _openProductionTicket(updated);
      }
      return;
    }
    if (action != 'cancel' || !widget.user.isAdmin) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Annuler cette production ?'),
        content: Text('${order.machineName} · ${order.outputName}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Revenir'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirmer'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final saved = await _changeProduction(
      order.id,
      (cloud) => cloud.changeProductionOrder(order.id, 'cancel', const {}),
    );
    if (saved && mounted) message(context, 'Production annulée.');
  }

  void _openProductionTicket(_ProductionOrder order) {
    final cloud = widget.database.cloudSync;
    if (cloud is! SupabaseCloudSyncClient) return;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _ProductionTicketPage(
          order: order,
          photos: () => cloud.readProductionPhotos(order.id),
        ),
      ),
    );
  }

  Future<void> _payProductionTeam(_ProductionTeam team) async {
    final id = _productionId();
    final data = _production.value;
    final produced = data.orders
        .where(
          (order) =>
              order.teamId == team.id &&
              order.stage == _ProductionStage.completed,
        )
        .fold<double>(0, (total, order) => total + order.meters);
    final paid = data.payments
        .where((payment) => payment['team_id'] == team.id)
        .fold<double>(
          0,
          (total, payment) =>
              total + ((payment['meters_paid'] as num?)?.toDouble() ?? 0),
        );
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _ProductionPaymentForm(
          team: team,
          remainingMeters: produced - paid,
          save: (amount, rate) => _changeProduction(
            id,
            (cloud) => cloud.payProductionTeam(id, team.id, amount, rate),
          ),
        ),
      ),
    );
  }

  Future<void> _addExternalProduction() async {
    if (!widget.user.canWritePage(AppPage.machines)) {
      return forbidden('Seul l’administrateur peut ajouter une machine.');
    }
    final item = await Navigator.push<FactoryMachine>(
      context,
      MaterialPageRoute(
        builder: (_) => MachineForm(
          categories: categories,
          signInWithEmail: widget.signInWithEmail,
          products: products,
          users: widget.users,
          onUserAdded: widget.onUserAdded,
          canManageUsers: widget.user.isAdmin,
          canCreateTemporary: widget.user.isAdmin,
          externalOnly: true,
          allowGallery: false,
          depots: depots,
          available: depotStock,
        ),
      ),
    );
    if (item == null) return;
    final operation = Operation(
      id: '${item.id}-external',
      machineId: item.id,
      operatorId: '',
      productId: item.temporaryInputProductId!,
      sourceDepotId: item.temporarySourceDepotId!,
      machineUnitNumber: 1,
      pieces: item.temporaryInputPieces ?? 0,
      hopperPieces: item.hopperPieces,
      startedAt: DateTime.now(),
      finishedAt: DateTime.now(),
      outputPieces: item.plannedPieces,
      outputDepotId: 'general-depot',
      completionDraft: true,
      outputProductId: item.outputId,
      externalProduction: true,
    );
    await widget.database.insertMachine(item);
    await widget.database.insertOperation(operation);
    if (mounted) {
      setState(() {
        machines.add(item);
        operations.add(operation);
      });
    }
    await _notifications.show(
      title: 'Travail externe à valider',
      body: '${item.name} attend la validation administrative.',
    );
  }

  Future<void> addCategory() async {
    if (!widget.user.canWritePage(AppPage.products)) {
      return forbidden('Vous n’avez pas le droit de modifier les produits.');
    }
    final item = await Navigator.push<ProductCategory>(
      context,
      MaterialPageRoute(builder: (_) => const CategoryForm()),
    );
    if (item != null) {
      await widget.database.insertCategory(item);
      if (mounted) await loadWorkshop();
    }
  }

  Future<void> editProduct(Product item) async {
    if (!widget.user.canAccess(AppPage.products) ||
        !widget.user.canWritePage(AppPage.products)) {
      return forbidden('Vous n’avez pas le droit de modifier les produits.');
    }
    final updated = await Navigator.push<ProductCreation>(
      context,
      MaterialPageRoute(
        builder: (_) => ProductForm(
          kind: item.kind,
          catalogType: item.catalogType,
          depots: depots,
          categories: categories,
          catalogFamilies: catalogFamilies,
          initial: item,
          existingMontages: _tubeMontages(products, item.id),
          allowInitialStockEdit: widget.user.isAdmin,
          onManageCatalog: () async {
            await _openCategories(context);
            return categories;
          },
        ),
      ),
    );
    if (updated == null || !mounted) return;
    try {
      await widget.database.updateCatalogProduct(updated);
      if (mounted) await loadWorkshop();
      if (mounted && widget.database.cloudSync != null) {
        await _synchronizeWorkshop(showStatus: true);
      }
    } on Exception {
      if (mounted) {
        message(context, 'Impossible d’enregistrer la modification.');
      }
    }
  }

  Future<void> editCategory(ProductCategory value) async {
    if (!widget.user.canWritePage(AppPage.products)) {
      return forbidden('Vous n’avez pas le droit de modifier les produits.');
    }
    final item = await Navigator.push<ProductCategory>(
      context,
      MaterialPageRoute(builder: (_) => CategoryForm(initial: value)),
    );
    if (item != null) {
      await widget.database.updateCategory(item);
      if (mounted) {
        final index = categories.indexWhere(
          (category) => category.id == item.id,
        );
        if (index >= 0) setState(() => categories[index] = item);
      }
    }
  }

  Future<void> saveCatalogFamily(CatalogFamily family) async {
    if (!widget.user.canWritePage(AppPage.products)) {
      return forbidden('Vous n’avez pas le droit de modifier les produits.');
    }
    try {
      await widget.database.saveCatalogFamily(family);
      if (mounted) await loadWorkshop();
    } on StateError catch (error) {
      if (mounted) message(context, error.message.toString());
    }
  }

  Future<void> saveCatalogModel(String categoryId, ProductModel model) async {
    if (!widget.user.canWritePage(AppPage.products)) {
      return forbidden('Vous n’avez pas le droit de modifier les produits.');
    }
    try {
      final updated = await widget.database.saveCatalogModel(categoryId, model);
      if (!mounted) return;
      final index = categories.indexWhere((item) => item.id == categoryId);
      if (index >= 0) setState(() => categories[index] = updated);
    } on StateError catch (error) {
      if (mounted) message(context, error.message.toString());
    }
  }

  Future<void> manageMachine(FactoryMachine value) async {
    if (!widget.user.canWritePage(AppPage.machines)) {
      return forbidden('Vous n’avez pas le droit de gérer les machines.');
    }
    final updated = await Navigator.push<FactoryMachine>(
      context,
      MaterialPageRoute(builder: (_) => MachineUnitsPage(machine: value)),
    );
    if (updated != null) {
      await widget.database.updateMachine(updated);
      if (mounted) setState(() => machines[machines.indexOf(value)] = updated);
    }
  }

  void forbidden(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> start(FactoryMachine item, MachineUnit unit) async {
    if (!widget.user.isOperator ||
        !widget.user.canWritePage(AppPage.machines) ||
        !item.operatorIds.contains(widget.user.id)) {
      return forbidden('Cette machine est réservée à son opérateur assigné.');
    }
    final operation = await Navigator.push<Operation>(
      context,
      MaterialPageRoute(
        builder: (_) => StartOperation(
          machine: item,
          available: depotStock,
          operatorId: widget.user.id,
          category: category(item.categoryId),
          products: products,
          depots: depots,
          unitNumber: unit.number,
        ),
      ),
    );
    if (operation != null) {
      await widget.database.insertOperation(operation);
      if (mounted) setState(() => operations.add(operation));
      await _notifications.show(
        title: 'Opération démarrée',
        body:
            '${widget.user.fullName} a démarré une opération sur ${item.name}.',
      );
    }
  }

  Future<void> finish(Operation operation) async {
    if (!widget.user.isOperator ||
        !widget.user.canWritePage(AppPage.machines) ||
        operation.operatorId != widget.user.id) {
      return forbidden(
        'Seul l’opérateur ayant démarré cette opération peut la terminer.',
      );
    }
    final item = machine(operation.machineId)!;
    final template = product(item.outputId);
    final source = product(operation.productId);
    if (template == null || source == null) {
      return forbidden('Un produit lié à cette opération est introuvable.');
    }
    final montages = _tubeMontages(products, template.id);
    var output = product(operation.outputProductId ?? '');
    if (operation.outputProductId != null && output == null) {
      return forbidden('Le produit de sortie sélectionné est introuvable.');
    }
    if (output == null && montages.isNotEmpty) {
      output = await showDialog<Product>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: const Text('Montage fabriqué'),
          children: [
            for (final montage in montages)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialogContext, montage),
                child: Text(_montageLabel((montage.width * 1000).round())),
              ),
          ],
        ),
      );
      if (output == null || !mounted) return;
    }
    final finishedProduct =
        output ??
        (template.hasFixedProductionOutput
            ? template
            : _producedVariant(template, source));
    final completion = await Navigator.push<Completion>(
      context,
      MaterialPageRoute(
        builder: (_) => FinishOperation(
          operation: operation,
          machine: item,
          output: finishedProduct,
          depots: depots,
        ),
      ),
    );
    if (completion == null || !mounted) return;
    if (!products.any((product) => product.id == finishedProduct.id)) {
      await widget.database.insertProduct(finishedProduct);
      if (!mounted) return;
      setState(() => products.add(finishedProduct));
    }
    Product? scrapProduct;
    if (completion.scrapPieces > 0) {
      final wasteProduct = _scrapVariant(source);
      scrapProduct = wasteProduct;
      if (!products.any((product) => product.id == wasteProduct.id)) {
        await widget.database.insertProduct(wasteProduct);
        if (mounted) setState(() => products.add(wasteProduct));
      }
    }
    if (!mounted) return;
    setState(() {
      operation.outputPieces = completion.outputPieces;
      operation.scrapPieces = completion.scrapPieces;
      operation.finalImage = completion.image;
      operation.remainderImage = completion.remainderImage;
      operation.scrapImage = completion.scrapImage;
      operation.needsReview = false;
      operation.completionDraft = true;
      operation.outputDepotId = completion.outputDepotId;
      operation.remainderDepotId = completion.remainderDepotId;
      operation.remainderPieces = completion.remainderPieces;
      operation.scrapDepotId = completion.scrapDepotId;
      operation.scrapProductId = scrapProduct?.id;
      operation.finishedAt = completion.finishedAt;
      operation.outputProductId = finishedProduct.id;
    });
    await widget.database.updateOperation(operation);
    await _notifications.show(
      title: 'Fin de production en brouillon',
      body: 'L’opération sur ${item.name} attend la validation finale.',
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => Receipt(
        operation: operation,
        machine: item,
        output: finishedProduct,
        operator: widget.user,
      ),
    );
  }

  Future<void> approveReview(Operation operation, String depotId) async {
    if (!widget.user.isAdmin) {
      return forbidden('Seul l’administrateur peut valider ce contrôle.');
    }
    operation.remainderDepotId = depotId;
    operation.needsReview = false;
    await widget.database.updateOperation(operation);
    await _notifications.show(
      title: 'Contrôle validé',
      body:
          'Les pièces restantes ont été affectées au dépôt ${depot(depotId)?.name ?? 'sélectionné'}.',
    );
    if (!mounted) return;
    setState(() {});
    message(context, 'Le reste a été accepté et l’opération est terminée.');
  }

  Future<void> approveStockDraft(StockAddition draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit de valider.');
    }
    if (draft.returnOfPurchaseId != null) {
      final purchase = stockAdditions
          .where((item) => item.id == draft.returnOfPurchaseId)
          .firstOrNull;
      final otherReturns = stockAdditions
          .where(
            (item) =>
                item.returnOfPurchaseId == draft.returnOfPurchaseId &&
                item.id != draft.id,
          )
          .fold(0, (total, item) => total + item.pieces.abs());
      if (purchase == null ||
          draft.pieces >= 0 ||
          draft.pieces.abs() > purchase.pieces - otherReturns) {
        return forbidden(
          'Ce retour fournisseur dépasse la quantité de l’achat d’origine.',
        );
      }
      if (draft.pieces.abs() > depotStock(draft.productId, draft.depotId)) {
        return forbidden(
          'Le stock disponible est insuffisant pour valider ce retour fournisseur.',
        );
      }
    }
    final approved = StockAddition(
      id: draft.id,
      productId: draft.productId,
      depotId: draft.depotId,
      pieces: draft.pieces,
      receiptNumber: draft.receiptNumber,
      supplierId: draft.supplierId,
      returnOfPurchaseId: draft.returnOfPurchaseId,
      quantity: draft.quantity,
      unit: draft.unit,
      images: draft.images,
      addedAt: draft.addedAt,
      operationDate: draft.operationDate,
      draft: false,
      transportCharge: draft.transportCharge,
    );
    await widget.database.updateStockAddition(approved);
    if (!mounted) return;
    setState(() {
      stockAdditions[stockAdditions.indexWhere((item) => item.id == draft.id)] =
          approved;
      received[approved.productId] =
          (received[approved.productId] ?? 0) + approved.pieces;
    });
    message(
      context,
      approved.returnOfPurchaseId == null
          ? 'Achat validé et ajouté au stock.'
          : 'Retour fournisseur validé et déduit du stock.',
    );
    if (widget.database.cloudSync != null) unawaited(_synchronizeWorkshop());
  }

  bool _openingValidationEditor = false;

  Future<void> _editValidationDraft<T>({
    required _ValidationDraftType type,
    required String id,
    required Widget Function(_ValidationDraft) form,
    required Map<String, Object?> Function(T) updates,
    required void Function(Map<String, Object?>) updateLocal,
    List<Uint8List> Function(T)? newPhotos,
  }) async {
    if (!widget.user.canValidate ||
        !widget.user.canAccess(AppPage.validation) ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit de modifier ce brouillon.');
    }
    if (_openingValidationEditor) return;
    _openingValidationEditor = true;
    try {
      final draft = await widget.database._loadValidationDraft(
        type,
        id,
        canViewPhotos: widget.user.isAdmin,
      );
      if (!mounted) return;
      if (draft == null) {
        return forbidden('Ce brouillon n’est plus disponible.');
      }
      final result = await Navigator.push<T>(
        context,
        MaterialPageRoute(builder: (_) => form(draft)),
      );
      if (!mounted || result == null) return;
      final saved = await widget.database._saveValidationDraft(
        draft,
        updates(result),
        actor: widget.user,
        addedPhotos: newPhotos?.call(result) ?? const [],
      );
      if (!mounted) return;
      if (saved == null) return message(context, 'Aucune modification.');
      setState(() => updateLocal(saved));
      _stockPartnerRevision.value++;
      message(
        context,
        draft.revision == null
            ? 'Brouillon enregistré sur cet appareil.'
            : 'Brouillon corrigé. Modification enregistrée dans Sécurité.',
      );
    } on PostgrestException catch (error) {
      if (!mounted) return;
      message(context, switch (error.code) {
        '40001' => 'Le brouillon a changé sur le serveur. Rouvrez-le avant de recommencer.',
        'PGRST202' => 'La mise à jour du serveur nécessaire à la correction n’est pas installée.',
        '42501' => 'La correction a été refusée. Vérifiez vos droits et l’état du brouillon.',
        _ => 'Impossible d’enregistrer la correction. Vérifiez les données du brouillon.',
      });
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    } catch (_) {
      if (mounted) {
        message(
          context,
          'Correction indisponible. Vérifiez la connexion et réessayez.',
        );
      }
    } finally {
      _openingValidationEditor = false;
    }
  }

  Future<void> _openPurchaseCorrection(StockAddition item) async {
    final id = item.id;
    if (id == null) return;
    if (item.returnOfPurchaseId != null) {
      String? receipt;
      return _editValidationDraft<int>(
        type: _ValidationDraftType.purchase,
        id: id.toString(),
        form: (draft) {
          final initial = widget.database._stockAdditionFromRow(draft.row);
          return _ReturnQuantityForm(
            title: 'Modifier le retour fournisseur',
            summary: product(initial.productId)?.displayReference ?? 'Produit',
            maximum: _purchaseReturnMaximum(
              initial.returnOfPurchaseId!,
              excluding: id,
            ),
            initial: initial.pieces.abs(),
            receipt: initial.receiptNumber,
            onSaveReceipt: (value) => receipt = value,
          );
        },
        updates: (pieces) => {
          'pieces': -pieces,
          'quantity': -pieces.toDouble(),
          'unit': InventoryUnit.piece.name,
          'receipt_number': ?receipt,
        },
        updateLocal: (row) => stockAdditions = [
          for (final current in stockAdditions)
            if (current.id == id)
              widget.database._stockAdditionFromRow(row)
            else
              current,
        ],
      );
    }
    await _editValidationDraft<StockAddition>(
      type: _ValidationDraftType.purchase,
      id: id.toString(),
      form: (draft) => StockForm(
        products: products
            .where(
              (product) =>
                  product.canBePurchased ||
                  product.id == draft.row['product_id'],
            )
            .toList(),
        categories: categories,
        catalogFamilies: catalogFamilies,
        stock: stock,
        depots: depots,
        suppliers: suppliers,
        onAddSupplier: widget.user.canWritePage(AppPage.stock)
            ? addSupplier
            : null,
        canPreviewAttachments: widget.user.isAdmin,
        photoSync: widget.database.cloudSync,
        initialDraft: widget.database._stockAdditionFromRow(draft.row),
        existingPhotos: draft.attachments,
      ),
      updates: (purchase) => {
        'product_id': purchase.productId,
        'depot_id': purchase.depotId,
        'supplier_id': purchase.supplierId,
        'pieces': purchase.pieces,
        'quantity': purchase.quantity,
        'unit': purchase.unit.name,
        'receipt_number': purchase.receiptNumber,
        'transport_charge': purchase.transportCharge.name,
        'operation_date': _operationDateValue(purchase.operationDate),
      },
      newPhotos: (purchase) => purchase.images,
      updateLocal: (row) => stockAdditions = [
        for (final current in stockAdditions)
          if (current.id == id)
            widget.database._stockAdditionFromRow(row)
          else
            current,
      ],
    );
  }

  Future<void> _openSaleCorrection(Sale item) => _editValidationDraft<Sale>(
    type: _ValidationDraftType.sale,
    id: item.id,
    form: (draft) => SaleForm(
      products: products,
      categories: categories,
      catalogFamilies: catalogFamilies,
      depots: depots,
      clients: clients,
      available: depotStock,
      onAddClient: widget.user.canWritePage(AppPage.stock) ? addClient : null,
      canPreviewAttachments: widget.user.isAdmin,
      photoSync: widget.database.cloudSync,
      initialDraft: widget.database._saleFromRow(draft.row),
      existingPhotos: draft.attachments,
    ),
    updates: (sale) => widget.database._saleToRow(sale)..remove('images'),
    newPhotos: (sale) => sale.images,
    updateLocal: (row) => sales = [
      for (final current in sales)
        if (current.id == item.id)
          widget.database._saleFromRow(row)
        else
          current,
    ],
  );

  Future<void> _openTransferCorrection(StockTransfer item) =>
      _editValidationDraft<StockTransfer>(
        type: _ValidationDraftType.transfer,
        id: item.id,
        form: (draft) => StockTransferForm(
          products: products,
          categories: categories,
          catalogFamilies: catalogFamilies,
          depots: depots,
          available: depotStock,
          initialDraft: widget.database._stockTransferFromRow(draft.row),
        ),
        updates: widget.database._stockTransferToRow,
        updateLocal: (row) => stockTransfers = [
          for (final current in stockTransfers)
            if (current.id == item.id)
              widget.database._stockTransferFromRow(row)
            else
              current,
        ],
      );

  Future<void> _openReturnCorrection(SaleReturn item) =>
      _editValidationDraft<int>(
        type: _ValidationDraftType.customerReturn,
        id: item.id,
        form: (draft) {
          final initial = widget.database._saleReturnFromRow(draft.row);
          return _ReturnQuantityForm(
            title: 'Modifier le retour client',
            summary: product(initial.productId)?.displayReference ?? 'Produit',
            maximum: _saleReturnMaximum(initial.saleId, excluding: initial.id),
            initial: initial.pieces,
          );
        },
        updates: (pieces) => {'pieces': pieces},
        updateLocal: (row) => saleReturns = [
          for (final current in saleReturns)
            if (current.id == item.id)
              widget.database._saleReturnFromRow(row)
            else
              current,
        ],
      );

  Future<void> _openProductionCorrection(
    Operation item,
  ) => _editValidationDraft<Completion>(
    type: _ValidationDraftType.operation,
    id: item.id,
    form: (draft) {
      final initial = widget.database._operationFromRow(draft.row);
      final factory = machine(initial.machineId);
      final output = product(
        initial.outputProductId ?? factory?.outputId ?? '',
      );
      if (factory == null || output == null || initial.finishedAt == null) {
        return const FormShell(
          title: 'Production indisponible',
          icon: _WorkspaceIcons.machines,
          child: Text(
            'Une machine ou un produit lié à cette production est introuvable.',
          ),
        );
      }
      return FinishOperation(
        operation: initial,
        machine: factory,
        output: output,
        depots: depots,
        editing: true,
      );
    },
    updates: (result) {
      final source = product(item.productId);
      final scrapId =
          item.scrapProductId ??
          (source == null ? null : _scrapVariant(source).id);
      if (result.scrapPieces > 0 &&
          (scrapId == null || product(scrapId) == null)) {
        throw StateError(
          'Le produit de déchets doit exister dans le catalogue avant cette correction.',
        );
      }
      return {
        'output_pieces': result.outputPieces,
        'output_depot_id': result.outputDepotId,
        'remainder_pieces': result.remainderPieces,
        'remainder_depot_id': result.remainderDepotId,
        'scrap_pieces': result.scrapPieces,
        'scrap_depot_id': result.scrapDepotId,
        'scrap_product_id': result.scrapPieces == 0 ? null : scrapId,
        'final_image': result.image,
        'remainder_image': result.remainderImage,
        'scrap_image': result.scrapImage,
      };
    },
    updateLocal: (row) => operations = [
      for (final current in operations)
        if (current.id == item.id)
          widget.database._operationFromRow(row)
        else
          current,
    ],
  );

  Future<void> cancelStockDraft(StockAddition draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit d’annuler ce brouillon.');
    }
    if (draft.id == null) return;
    await widget.database.deleteStockAddition(draft.id!);
    if (mounted) {
      setState(() => stockAdditions.removeWhere((item) => item.id == draft.id));
    }
  }

  Future<void> approveSaleDraft(Sale draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit de valider.');
    }
    if (draft.pieces > depotStock(draft.productId, draft.depotId)) {
      return forbidden(
        'Le stock disponible est insuffisant pour valider cette vente.',
      );
    }
    final approved = Sale(
      id: draft.id,
      productId: draft.productId,
      depotId: draft.depotId,
      clientId: draft.clientId,
      pieces: draft.pieces,
      quantity: draft.quantity,
      unit: draft.unit,
      images: draft.images,
      createdAt: draft.createdAt,
      operationDate: draft.operationDate,
      draft: false,
      transportCharge: draft.transportCharge,
    );
    await widget.database.updateSale(approved);
    if (!mounted) return;
    setState(
      () => sales[sales.indexWhere((item) => item.id == draft.id)] = approved,
    );
    message(context, 'Vente validée et déduite du stock.');
  }

  Future<void> approveStockTransfer(StockTransfer draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit de valider.');
    }
    if (draft.pieces <= 0 ||
        draft.sourceDepotId == draft.destinationDepotId ||
        draft.pieces > depotStock(draft.productId, draft.sourceDepotId)) {
      return forbidden(
        'Le stock disponible dans le dépôt de départ est insuffisant.',
      );
    }
    final approved = StockTransfer(
      id: draft.id,
      productId: draft.productId,
      sourceDepotId: draft.sourceDepotId,
      destinationDepotId: draft.destinationDepotId,
      pieces: draft.pieces,
      createdAt: draft.createdAt,
      draft: false,
    );
    await widget.database.updateStockTransfer(approved);
    if (mounted) {
      setState(
        () =>
            stockTransfers[stockTransfers.indexWhere(
                  (item) => item.id == draft.id,
                )] =
                approved,
      );
      message(context, 'Transfert validé : le stock a été déplacé.');
    }
  }

  Future<void> cancelSaleDraft(Sale draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit d’annuler ce brouillon.');
    }
    await widget.database.deleteSaleAndReturns(draft.id);
    if (mounted) {
      setState(() {
        sales.removeWhere((item) => item.id == draft.id);
        saleReturns.removeWhere((item) => item.saleId == draft.id);
      });
    }
  }

  Future<void> approveSaleReturn(SaleReturn draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit de valider.');
    }
    final sale = sales.where((item) => item.id == draft.saleId).firstOrNull;
    if (sale == null || sale.draft) {
      return forbidden('La vente associée à ce retour n’est pas valide.');
    }
    final otherReturns = saleReturns
        .where(
          (item) =>
              item.saleId == draft.saleId &&
              item.id != draft.id &&
              item.status != ReturnValidationStatus.rejected,
        )
        .fold(0, (total, item) => total + item.pieces);
    if (draft.pieces <= 0 || otherReturns + draft.pieces > sale.pieces) {
      return forbidden('La quantité retournée dépasse la quantité vendue.');
    }
    final approved = SaleReturn(
      id: draft.id,
      saleId: draft.saleId,
      productId: draft.productId,
      depotId: draft.depotId,
      pieces: draft.pieces,
      createdAt: draft.createdAt,
      status: ReturnValidationStatus.approved,
    );
    await widget.database.updateSaleReturn(approved);
    if (!mounted) return;
    setState(
      () => saleReturns[saleReturns.indexWhere((item) => item.id == draft.id)] =
          approved,
    );
    message(context, 'Retour validé et ajouté au stock.');
  }

  Future<void> rejectSaleReturn(SaleReturn draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit de refuser ce retour.');
    }
    final rejected = SaleReturn(
      id: draft.id,
      saleId: draft.saleId,
      productId: draft.productId,
      depotId: draft.depotId,
      pieces: draft.pieces,
      createdAt: draft.createdAt,
      status: ReturnValidationStatus.rejected,
    );
    await widget.database.updateSaleReturn(rejected);
    if (!mounted) return;
    setState(
      () => saleReturns[saleReturns.indexWhere((item) => item.id == draft.id)] =
          rejected,
    );
    message(context, 'Retour refusé : le stock reste inchangé.');
  }

  Future<void> cancelSaleReturn(SaleReturn draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit d’annuler ce retour.');
    }
    await widget.database.deleteSaleReturn(draft.id);
    if (mounted) {
      setState(() => saleReturns.removeWhere((item) => item.id == draft.id));
    }
  }

  Future<void> approveOperationDraft(Operation draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit de valider.');
    }
    draft.completionDraft = false;
    draft.validatedAt = DateTime.now();
    await widget.database.updateOperation(draft);
    if (draft.externalProduction) {
      // A temporary external machine represents one shipment only. The
      // operation remains in the history, while its temporary card vanishes.
      await widget.database.deleteMachine(draft.machineId);
    }
    if (!mounted) return;
    setState(() {
      if (draft.externalProduction) {
        machines.removeWhere((machine) => machine.id == draft.machineId);
      }
    });
    message(
      context,
      draft.externalProduction
          ? 'Travail externe validé : le stock a été mis à jour et la machine temporaire supprimée.'
          : 'Production validée et ajoutée au stock.',
    );
  }

  Future<void> cancelOperationDraft(Operation draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit d’annuler cette production.');
    }
    await widget.database.deleteOperation(draft.id);
    if (draft.externalProduction) {
      await widget.database.deleteMachine(draft.machineId);
    }
    if (mounted) {
      setState(() {
        operations.removeWhere((item) => item.id == draft.id);
        if (draft.externalProduction) {
          machines.removeWhere((item) => item.id == draft.machineId);
        }
      });
    }
  }

  Future<void> cancelStockTransfer(StockTransfer draft) async {
    if (!widget.user.canValidate ||
        !widget.user.canWritePage(AppPage.validation)) {
      return forbidden('Vous n’avez pas le droit d’annuler ce transfert.');
    }
    await widget.database.deleteStockTransfer(draft.id);
    if (mounted) {
      setState(() => stockTransfers.removeWhere((item) => item.id == draft.id));
    }
  }

  Future<void> addOperatorPayment(String operatorId, double amount) async {
    final payment = OperatorPayment(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      operatorId: operatorId,
      amount: amount,
      paidAt: DateTime.now(),
    );
    await widget.database.insertOperatorPayment(payment);
    if (mounted) setState(() => payments = [payment, ...payments]);
  }

  Future<void> changeMeterRate(double rate) async {
    if (rate <= 0) return;
    await widget.database.setMeterRate(rate);
    if (mounted) setState(() => meterRate = rate);
  }

  void _selectSection(int next) {
    if (section == next) return;
    setState(() => section = next);
    if (next == 4 && widget.user.isAdmin) {
      unawaited(widget.onRefreshUsers?.call());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (loadError != null) {
      return _StartupFailure(
        message: loadError!,
        onRetry: () {
          setState(() {
            loading = true;
            loadError = null;
          });
          _synchronizeWorkshop(reload: true);
        },
        onRestoreLocalCache: () async {
          setState(() {
            loading = true;
            loadError = null;
          });
          try {
            final restored = await widget.database
                .restoreLocalMirrorFromCloud();
            if (!restored) {
              throw StateError('Aucune copie distante disponible.');
            }
            await loadWorkshop();
          } catch (_) {
            if (mounted) {
              setState(() {
                loadError =
                    'Impossible de restaurer les données depuis le serveur.';
                loading = false;
              });
            }
          }
        },
      );
    }
    final visibleOperations = widget.user.isAdmin
        ? operations
        : operations
              .where((operation) => operation.operatorId == widget.user.id)
              .toList();
    if ((widget.user.isOperator || widget.user.isMachineManager) &&
        widget.user.allowedPages.length == 1 &&
        widget.user.allowedPages.contains(AppPage.machines)) {
      return Scaffold(
        body: Aura(
          child: SafeArea(
            child: Column(
              children: [
                AppHeader(
                  title: 'Machines',
                  user: widget.user,
                  onScanPhoto: _photoScannerAction,
                  onLogout: widget.onLogout,
                  onOpenTeam: () {},
                  onOpenBackups: () {},
                  onOpenAnalytics: () => _openAnalytics(context),
                  onOpenActivity: () => _openReviews(context),
                  canAccessAnalytics: widget.user.canAccess(AppPage.analytics),
                  canExport: widget.user.isAdmin || widget.user.canExport,
                  onOpenExport: openExcelExport,
                ),
                Expanded(
                  child: _machinesPage(
                    context,
                    visibleOperations,
                    showReviews: false,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (widget.user.canValidate &&
        widget.user.allowedPages.length == 1 &&
        widget.user.allowedPages.contains(AppPage.validation)) {
      return Scaffold(
        body: Aura(
          child: SafeArea(
            child: Column(
              children: [
                AppHeader(
                  title: 'Validations',
                  user: widget.user,
                  onScanPhoto: _photoScannerAction,
                  onLogout: widget.onLogout,
                  onOpenTeam: () {},
                  onOpenBackups: () {},
                  onOpenAnalytics: () => _openAnalytics(context),
                  canAccessAnalytics: widget.user.canAccess(AppPage.analytics),
                  canExport: widget.user.isAdmin || widget.user.canExport,
                  onOpenExport: openExcelExport,
                ),
                Expanded(
                  child: ValidationPage(
                    products: products,
                    depots: depots,
                    stockDrafts: stockAdditions
                        .where((item) => item.draft)
                        .toList(),
                    saleDrafts: sales.where((item) => item.draft).toList(),
                    returnDrafts: saleReturns
                        .where(
                          (item) =>
                              item.status == ReturnValidationStatus.pending,
                        )
                        .toList(),
                    operationDrafts: operations
                        .where((item) => !item.active && item.completionDraft)
                        .toList(),
                    transferDrafts: stockTransfers
                        .where((item) => item.draft)
                        .toList(),
                    onApproveStock: approveStockDraft,
                    onEditStock: _openPurchaseCorrection,
                    onCancelStock: cancelStockDraft,
                    onApproveSale: approveSaleDraft,
                    onEditSale: _openSaleCorrection,
                    onCancelSale: cancelSaleDraft,
                    onApproveReturn: approveSaleReturn,
                    onEditReturn: _openReturnCorrection,
                    onRejectReturn: rejectSaleReturn,
                    onCancelReturn: cancelSaleReturn,
                    onApproveOperation: approveOperationDraft,
                    onEditOperation: _openProductionCorrection,
                    onCancelOperation: cancelOperationDraft,
                    onApproveTransfer: approveStockTransfer,
                    onEditTransfer: _openTransferCorrection,
                    onCancelTransfer: cancelStockTransfer,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final pages = [
      DashboardPage(
        user: widget.user,
        inventory: DashboardInventory(
          products: products,
          depots: depots,
          additions: stockAdditions,
          sales: sales,
          returns: saleReturns,
          transfers: stockTransfers,
          consumptions: stockConsumptions,
          productionMovements: _production.value.movements,
          operations: operations,
          machines: machines,
        ),
        onDepots: () => _openDepots(context),
        onRecords: openStockRecords,
        onPurchase: addStock,
        onSale: addSale,
        machineCount: machines.length,
        pendingReviews: operations.where((op) => op.needsReview).length,
        onProducts: () => _selectSection(1),
        onStock: () => _selectSection(2),
        onMachines: () => _selectSection(3),
        onTeam: () => _selectSection(4),
        onValidation: () => _selectSection(5),
        onCategories: () => _openCategories(context),
        onReviews: () => _openReviews(context),
      ),
      ProductsPage(
        products: products,
        categories: categories,
        catalogFamilies: catalogFamilies,
        stock: stock,
        depots: depots,
        depotStock: depotStock,
        canEdit: widget.user.canWritePage(AppPage.products),
        onAdd: addProduct,
        onAddStock: addStockFor,
        onEditProduct: editProduct,
        onOpenCategories: () => _openCategories(context),
        onSynchronize: widget.database.cloudSync == null
            ? null
            : () => _synchronizeWorkshop(showStatus: true),
      ),
      StockPage(
        products: products,
        categories: categories,
        catalogFamilies: catalogFamilies,
        stock: stock,
        draftCount:
            stockAdditions.where((item) => item.draft).length +
            sales.where((item) => item.draft).length +
            saleReturns
                .where((item) => item.status == ReturnValidationStatus.pending)
                .length +
            stockTransfers.where((item) => item.draft).length,
        canEdit: widget.user.canWritePage(AppPage.stock),
        onPurchase: addStock,
        onSale: addSale,
        onConsume: _openStockConsumption,
        onCompleteCaptures: _canCompleteOperationCaptures
            ? _openOperationCaptures
            : null,
        onOpenDepots: () => _openDepots(context),
        onOpenRecords: openStockRecords,
        onOpenPayments: openTransactionPayments,
        onOpenPartners: _openStockPartners,
      ),
      _machinesPage(context, visibleOperations),
      UsersPage(
        users: widget.user.isAdmin ? widget.users : [widget.user],
        signInWithEmail: widget.signInWithEmail,
        admin: widget.user.isAdmin,
        onAdd: widget.onUserAdded,
        onUpdate: widget.onUserUpdated,
        onLoadSessions: widget.database.loadUserSessions,
        loadPresence: widget.user.isAdmin && widget.database.cloudSync != null
            ? SupabaseAccounts.devicePresence
            : null,
        onOpenPayroll: () => _openPayroll(context),
        onOpenDeviceRequests: openDeviceRequests,
        loadLocalSecurityEvents: widget.user.isAdmin
            ? widget.database._loadLocalValidationEvents
            : null,
      ),
      ValidationPage(
        products: products,
        depots: depots,
        stockDrafts: stockAdditions.where((item) => item.draft).toList(),
        saleDrafts: sales.where((item) => item.draft).toList(),
        returnDrafts: saleReturns
            .where((item) => item.status == ReturnValidationStatus.pending)
            .toList(),
        operationDrafts: operations
            .where((item) => !item.active && item.completionDraft)
            .toList(),
        transferDrafts: stockTransfers.where((item) => item.draft).toList(),
        onApproveStock: approveStockDraft,
        onEditStock: _openPurchaseCorrection,
        onCancelStock: cancelStockDraft,
        onApproveSale: approveSaleDraft,
        onEditSale: _openSaleCorrection,
        onCancelSale: cancelSaleDraft,
        onApproveReturn: approveSaleReturn,
        onEditReturn: _openReturnCorrection,
        onRejectReturn: rejectSaleReturn,
        onCancelReturn: cancelSaleReturn,
        onApproveOperation: approveOperationDraft,
        onEditOperation: _openProductionCorrection,
        onCancelOperation: cancelOperationDraft,
        onApproveTransfer: approveStockTransfer,
        onEditTransfer: _openTransferCorrection,
        onCancelTransfer: cancelStockTransfer,
      ),
    ];
    final titles = [
      'Accueil',
      'Produits',
      'Stock',
      'Machines',
      'Équipe',
      'Validations',
    ];
    final currentPage = widget.user.canAccess(_pageKeys[section])
        ? pages[section]
        : _PageAccessDenied(page: _pageKeys[section]);
    final isWindows = _usesWorkspaceRail(context);
    return Scaffold(
      extendBody: !isWindows,
      floatingActionButton: _WorkspaceAssistantLauncher(
        showLabel: isWindows,
        onPressed: _openAssistant,
      ),
      body: Aura(
        child: SafeArea(
          child: isWindows
              ? WindowsWorkspaceShell(
                  title: titles[section],
                  user: widget.user,
                  section: section,
                  onSectionChanged: _selectSection,
                  onLogout: widget.onLogout,
                  onOpenTeam: () => _selectSection(4),
                  onOpenBackups: () => _openBackups(context),
                  onOpenAnalytics: () => _openAnalytics(context),
                  onOpenReviews: widget.user.canAccess(AppPage.machines)
                      ? () => _openReviews(context)
                      : null,
                  onOpenCategories: () => _openCategories(context),
                  onOpenDepots: () => _openDepots(context),
                  onPurchase: widget.user.canWritePage(AppPage.stock)
                      ? addStock
                      : null,
                  onSale: widget.user.canWritePage(AppPage.stock)
                      ? addSale
                      : null,
                  searchItems: _workspaceSearchItems(
                    context,
                    visibleOperations,
                  ),
                  onRenameProfile: widget.onRenameProfile,
                  notifications: _notifications,
                  canAccessAnalytics: widget.user.canAccess(AppPage.analytics),
                  canExport: widget.user.isAdmin || widget.user.canExport,
                  onOpenExport: openExcelExport,
                  onOpenDeveloper: () => _openDeveloper(context),
                  child: currentPage,
                )
              : Column(
                  children: [
                    AppHeader(
                      title: titles[section],
                      user: widget.user,
                      onScanPhoto: _photoScannerAction,
                      onLogout: widget.onLogout,
                      onOpenTeam: () => _selectSection(4),
                      onOpenBackups: () => _openBackups(context),
                      onOpenAnalytics: () => _openAnalytics(context),
                      onOpenActivity: () => _openReviews(context),
                      canAccessAnalytics: widget.user.canAccess(
                        AppPage.analytics,
                      ),
                      canExport: widget.user.isAdmin || widget.user.canExport,
                      onOpenExport: openExcelExport,
                      onOpenDeveloper: () => _openDeveloper(context),
                      onRenameProfile: widget.onRenameProfile,
                      notifications: _notifications,
                    ),
                    Expanded(child: currentPage),
                  ],
                ),
        ),
      ),
      bottomNavigationBar: isWindows
          ? null
          : MobileGlassNavigation(
              index: section,
              onTap: _selectSection,
              showTeam: widget.user.isAdmin,
            ),
    );
  }

  Widget _machinesPage(
    BuildContext context,
    List<Operation> visibleOperations, {
    FactoryMachine? target,
    bool showReviews = true,
  }) {
    final converted =
        _production.value.machines.map((machine) => machine.legacyId).toSet()
          ..addAll(_production.value.archivedLegacyMachineIds);
    final displayed = widget.user.isMachineManager && !widget.user.isOperator
        ? const <FactoryMachine>[]
        : target == null
        ? machines
        : [target];
    return MachinesPage(
      machines: displayed
          .where((machine) => !converted.contains(machine.id))
          .toList(),
      operations: visibleOperations,
      user: widget.user,
      userName: (id) => appUser(id)?.fullName ?? '—',
      categoryName: (id) => category(id)?.name ?? 'Sans catégorie',
      productName: (id) =>
          product(id)?.displayReference ?? 'Produit introuvable',
      hasActive: hasMyActiveOperation,
      onAdd: addMachine,
      onStart: start,
      onCaptureOperation:
          widget.user.canManageProductionOrders &&
              _operationCaptureCloud != null
          ? _openOperationCaptureForm
          : null,
      onFinish: finish,
      onManage: manageMachine,
      onConfigureOrders: widget.user.isAdmin
          ? (machine) => _configureProductionMachine(legacy: machine)
          : null,
      onAddExternal: widget.user.isAdmin ? _addExternalProduction : null,
      onProductionSettings: widget.user.isAdmin
          ? _openProductionSettings
          : null,
      productionMachineCount: _production.value.machines.length,
      productionSection: _ProductionSection(
        data: _production.value,
        user: widget.user,
        depotName: (id) => depot(id)?.name ?? 'Dépôt introuvable',
        edit: (machine) => _configureProductionMachine(machine: machine),
        linkTube: _linkTube,
        record: _recordTubeProduction,
        act: _productionOrderAction,
        ticket: _openProductionTicket,
      ),
      pendingReviews: operations.where((op) => op.needsReview).length,
      onOpenReviews: () => _openReviews(context),
      showReviews: showReviews,
    );
  }

  void _openAssistant() {
    final host = context
        .findAncestorStateOfType<_WorkspaceAssistantHostState>();
    if (host == null) return;
    final user = widget.user;
    final client = widget.database.cloudSync is SupabaseCloudSyncClient
        ? WorkspaceAssistantClient(SupabaseAccounts._client)
        : null;
    host.open(
      (close, minimize) => _WorkspaceAssistantPanel(
        items: _assistantItems,
        ask: client?.ask,
        readStock: _readAssistantStock,
        readRecentProducts: _readAssistantRecentProducts,
        canOpenProducts: user.canAccess(AppPage.products),
        canOpenDepots: user.canAccess(AppPage.stock),
        onOpen: _openAssistantDestination,
        onClose: close,
        onMinimize: minimize,
      ),
    );
  }

  Future<bool> _openAssistantDestination(WorkspaceSearchItem item) async {
    if (!mounted) return false;
    final root = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    // Go back through pages with their normal PopScope checks so the
    // assistant cannot bypass an in-progress form or a confirmation.
    while (root != null && !root.isCurrent && root.isActive) {
      Route<dynamic>? top;
      navigator.popUntil((route) {
        top = route;
        return true;
      });
      if (top == null ||
          !await navigator.maybePop() ||
          top!.isCurrent ||
          !mounted) {
        return false;
      }
    }
    if (!mounted || (root != null && !root.isActive)) return false;
    item.open();
    return true;
  }

  List<WorkspaceSearchItem> _assistantItems() {
    if (!mounted) return [];
    const aliases = {
      AppPage.dashboard: 'home | dashboard | الرئيسية | الصفحة الرئيسية',
      AppPage.products: 'catalogue | products | منتجات | المنتجات | الكتالوج',
      AppPage.stock: 'inventory | ستوك | الستوك | مخزون | المخزون',
      AppPage.machines: 'machines | ماكينات | الماكينات | الآلات',
      AppPage.team: 'team | equipe | الفريق | المستخدمين',
      AppPage.validation: 'validation | validations | التحقق | المصادقة',
    };
    WorkspaceSearchItem target(
      String title,
      String keywords,
      IconData icon,
      VoidCallback open,
    ) => (
      title: title,
      detail: 'FORAGE',
      keywords: keywords,
      icon: icon,
      open: open,
    );

    final user = widget.user;
    final visibleOperations = user.isAdmin
        ? operations
        : operations.where((op) => op.operatorId == user.id).toList();
    return [
      for (final (index, page) in _pageKeys.indexed)
        if (user.canAccess(page))
          target(
            page.label,
            aliases[page] ?? '',
            Icons.dashboard_outlined,
            () => _selectSection(index),
          ),
      if (user.canAccess(AppPage.products))
        target(
          'Catégories',
          'categories | الفئات | التصنيفات',
          _WorkspaceIcons.categories,
          () => _openCategories(context),
        ),
      if (user.canAccess(AppPage.stock)) ...[
        target(
          'Dépôts',
          'depots | entrepots | zones | المستودعات | الزونات',
          _WorkspaceIcons.stock,
          () => _openDepots(context),
        ),
        target(
          'Mouvements de stock',
          'mouvements | transactions | حركات المخزون',
          _WorkspaceIcons.registers,
          openStockRecords,
        ),
        target(
          'Fournisseurs et clients',
          'fournisseurs | clients | partenaires | الموردين | الزبناء',
          _WorkspaceIcons.team,
          _openStockPartners,
        ),
        target(
          'Consommations internes',
          'consommation | الاستهلاك الداخلي',
          _WorkspaceIcons.stock,
          _openStockConsumptionHistory,
        ),
        for (final depot in depots)
          target(depot.name, depot.name, _WorkspaceIcons.stock, () {
            Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => DepotDetailsPage(
                  depot: depot,
                  products: products,
                  categories: categories,
                  catalogFamilies: catalogFamilies,
                  stock: depotStock,
                ),
              ),
            );
          }),
      ],
      if (user.canAccess(AppPage.machines))
        target(
          'Contrôles',
          'controles | المراقبة',
          _WorkspaceIcons.checks,
          () => _openReviews(context),
        ),
      if (user.canAccess(AppPage.analytics))
        target(
          'Analyses',
          'analytics | التحليلات | الإحصائيات',
          _WorkspaceIcons.analytics,
          () => _openAnalytics(context),
        ),
      if (user.isAdmin) ...[
        target(
          'Sauvegardes',
          'backup | النسخ الاحتياطية',
          Icons.backup_outlined,
          () => _openBackups(context),
        ),
        target(
          'Paiements',
          'payments | المدفوعات',
          _WorkspaceIcons.payments,
          openTransactionPayments,
        ),
      ],
      // Common actions are indexed as well as the pages themselves so the
      // assistant can take the user directly to the right form.
      if (user.canWritePage(AppPage.products))
        target(
          'Ajouter un produit',
          'ajouter produit nouveau produit add product new product إضافة منتج المنتج',
          _WorkspaceIcons.products,
          () => addProduct(),
        ),
      if (user.canWritePage(AppPage.stock)) ...[
        target(
          'Ajouter un achat',
          'ajouter achat entrée stock purchase شراء إضافة مخزون',
          _WorkspaceIcons.registers,
          addStock,
        ),
        target(
          'Ajouter une vente',
          'ajouter vente sortie stock sale بيع إخراج مخزون',
          _WorkspaceIcons.payments,
          addSale,
        ),
        target(
          'Nouvelle consommation',
          'consommer consommation interne consume استهلاك داخلي',
          _WorkspaceIcons.stock,
          _openStockConsumption,
        ),
        target(
          'Ajouter un dépôt',
          'ajouter dépôt entrepôt zone add depot إضافة مستودع ديبو',
          _WorkspaceIcons.stock,
          addDepot,
        ),
        target(
          'Ajouter un client',
          'ajouter client add client زبون عميل',
          _WorkspaceIcons.team,
          () async => await addClient(),
        ),
        target(
          'Ajouter un fournisseur',
          'ajouter fournisseur add supplier مورد فورنيسور',
          _WorkspaceIcons.team,
          () async => await addSupplier(),
        ),
      ],
      if (user.isAdmin)
        target(
          'Ajouter une machine',
          'ajouter machine add machine إضافة آلة ماكينة',
          _WorkspaceIcons.machines,
          addMachine,
        ),
      target(
        'Paramètres',
        'settings | الإعدادات | الاعدادات | بارامتر | باراميتر | بارامترات | الباراميتر',
        Icons.settings_outlined,
        () {
          _openWorkspaceSettings(
            context,
            user: user,
            onOpenTeam: () => _selectSection(4),
            onOpenBackups: () => _openBackups(context),
            onOpenExport: user.isAdmin || user.canExport
                ? openExcelExport
                : null,
            onOpenDeveloper: user.isDeveloper
                ? () => _openDeveloper(context)
                : null,
            onRenameProfile: widget.onRenameProfile,
            notifications: _notifications,
            onLogout: widget.onLogout,
          );
        },
      ),
      ..._workspaceSearchItems(context, visibleOperations),
    ];
  }

  String _readAssistantStock(String query, String? depotName) {
    if (!widget.user.canAccess(AppPage.stock)) {
      return 'Vous n’avez pas accès au stock.';
    }
    final key = _assistantKey(query);
    if (key.isEmpty) return 'Indiquez un nom de produit ou une référence.';
    final exact = products.where(
      (item) =>
          _assistantKey(item.name) == key ||
          _assistantKey(item.reference) == key,
    );
    final matches =
        (exact.isNotEmpty
                ? exact
                : products.where(
                    (item) =>
                        _assistantKey('${item.name} ${item.reference}')
                            .contains(key),
                  ))
            .take(2)
            .toList();
    if (matches.isEmpty) return 'Produit introuvable.';
    if (matches.length > 1) {
      return 'Plusieurs produits correspondent. Utilisez la référence exacte.';
    }

    final item = matches.single;
    Iterable<Depot> locations = depots;
    if (depotName != null && _assistantKey(depotName).isNotEmpty) {
      locations = depots.where(
        (depot) => _assistantKey(depot.name) == _assistantKey(depotName),
      );
      if (locations.length != 1) return 'Indiquez le nom exact du dépôt.';
    }
    final variants = products.where(
      (variant) => variant.parentProductId == item.id,
    );
    final counted =
        variants.isEmpty || item.catalogType?.supportsMontages == true
        ? [item, ...variants]
        : variants;
    final available = locations.fold<int>(
      0,
      (total, location) => counted.fold<int>(
        total,
        (sum, product) => sum + depotStock(product.id, location.id),
      ),
    );
    final locationName = locations.length == 1
        ? ' · ${locations.single.name}'
        : '';
    return '${item.displayReference}$locationName\nStock disponible : ${productQuantityLabel(item, available)}';
  }

  ({String text, List<WorkspaceSearchItem> matches})
  _readAssistantRecentProducts(bool arabic) {
    if (!widget.user.canAccess(AppPage.products)) {
      return (
        text: arabic
            ? 'ما عندكش صلاحية باش تشوف المنتجات.'
            : 'Vous n’avez pas accès au catalogue des produits.',
        matches: [],
      );
    }
    if (loading || loadError != null) {
      return (
        text: arabic
            ? 'حالياً ما قدرتش نتحقق من الكاتالوغ.'
            : 'Le catalogue est actuellement indisponible.',
        matches: [],
      );
    }

    final now = DateTime.now();
    final oldest = now.subtract(const Duration(days: 7)).microsecondsSinceEpoch;
    final newest = now.microsecondsSinceEpoch;
    final recent = <({int timestamp, Product product})>[];
    for (final product in products) {
      if (product.parentProductId != null) continue;
      // ProductForm assigns epoch microseconds on creation. Imports may use
      // other IDs, which cannot establish when a product was added.
      final timestamp = int.tryParse(product.id);
      if (timestamp != null && timestamp >= oldest && timestamp <= newest) {
        recent.add((timestamp: timestamp, product: product));
      }
    }
    recent.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (recent.isEmpty) {
      return (
        text: arabic
            ? 'ما لقيتش منتجات بتاريخ إضافة فآخر 7 أيام فالكاتالوغ ديال هاد الجهاز.'
            : 'Aucun produit daté des 7 derniers jours dans le catalogue de cet appareil.',
        matches: [],
      );
    }
    return (
      text: arabic
          ? 'آخر المنتجات المضافة فـ7 أيام فالكاتالوغ ديال هاد الجهاز.'
          : 'Derniers produits ajoutés ces 7 jours dans le catalogue de cet appareil.',
      matches: [
        for (final entry in recent.take(5))
          _productSearchItem(context, entry.product),
      ],
    );
  }

  WorkspaceSearchItem _productSearchItem(BuildContext context, Product item) =>
      (
        title: item.displayReference,
        detail: item.typeLabel,
        keywords: '${item.name} | ${item.reference}',
        icon: _WorkspaceIcons.products,
        open: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => ProductDetailsPage(
              product: item,
              stockPieces: stock(item.id),
              allProducts: products,
              stock: stock,
              categories: categories,
              depots: depots,
              depotStock: depotStock,
              canEdit: widget.user.canWritePage(AppPage.products),
              onAddStock: addStockFor,
              onEditProduct: editProduct,
            ),
          ),
        ),
      );

  List<WorkspaceSearchItem> _workspaceSearchItems(
    BuildContext context,
    List<Operation> visibleOperations,
  ) => [
    if (widget.user.canAccess(AppPage.products))
      for (final item in products) _productSearchItem(context, item),
    if (widget.user.canAccess(AppPage.machines))
      for (final item in machines)
        (
          title: item.name,
          detail:
              'Machine · ${category(item.categoryId)?.name ?? 'Sans catégorie'}',
          keywords: item.name,
          icon: _WorkspaceIcons.machines,
          open: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => ManagementScreen(
                title: item.name,
                child: _machinesPage(context, visibleOperations, target: item),
              ),
            ),
          ),
        ),
  ];

  Future<void> _openCategories(BuildContext context) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => ManagementScreen(
        title: 'Catégories',
        child: CatalogFamiliesPage(
          loadCategories: () => categories,
          loadProducts: () => products,
          admin: widget.user.canWritePage(AppPage.products),
          onAddCategory: addCategory,
          onEditCategory: editCategory,
          onSaveModel: saveCatalogModel,
          onAddProduct: (category, model) =>
              addProduct(categoryId: category.id, modelId: model?.id),
        ),
      ),
    ),
  );

  Future<void> _openDepots(BuildContext context) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => ManagementScreen(
        title: 'Dépôts',
        child: StatefulBuilder(
          builder: (context, refresh) {
            final canEdit = widget.user.canWritePage(AppPage.stock);
            return DepotsPage(
              depots: depots,
              products: products,
              categories: categories,
              catalogFamilies: catalogFamilies,
              stock: depotStock,
              productionChanges: _production,
              workInProgress: (depot) => _ProductionAtDepot(
                depot: depot,
                orders: _production.value.orders,
              ),
              canEdit: canEdit,
              canTransfer: widget.user.isAdmin,
              onAdd: () async {
                await addDepot();
                if (context.mounted) refresh(() {});
              },
              onEdit: canEdit
                  ? (depot) async {
                      final updated = await _editStockDepot(depot);
                      if (updated != null && context.mounted) refresh(() {});
                      return updated;
                    }
                  : null,
              onTransfer: createStockTransfer,
            );
          },
        ),
      ),
    ),
  );

  Future<void> _openReviews(BuildContext context) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => ManagementScreen(
        title: 'Contrôles',
        child: ReviewsPage(
          operations: operations.where((op) => op.needsReview).toList(),
          product: product,
          userName: (id) => appUser(id)?.fullName ?? '—',
          depots: depots,
          admin: widget.user.isAdmin,
          onApprove: approveReview,
        ),
      ),
    ),
  );

  Future<void> _openBackups(BuildContext context) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => BackupPage(
        lastBackupAt: widget.database.lastBackupAt,
        onDownload: () => _downloadBackup(),
        onRestore: _restoreBackup,
        onClearData: _clearWorkshopData,
      ),
    ),
  );

  Future<void> _openAnalytics(BuildContext context) {
    if (!widget.user.canAccess(AppPage.analytics)) {
      forbidden('Vous n’avez pas le droit d’accéder aux analyses.');
      return Future<void>.value();
    }
    return Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => AnalyticsPage(
          products: products,
          operations: operations,
          sales: sales,
          purchases: stockAdditions,
          stock: stock,
        ),
      ),
    );
  }

  Future<void> _openDeveloper(BuildContext context) {
    if (!widget.user.isDeveloper) return Future<void>.value();
    return Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => DeveloperModePage(
          products: products,
          categories: categories,
          depots: depots,
          purchases: stockAdditions,
          sales: sales,
          machines: machines,
          operations: operations,
          transfers: stockTransfers,
          returns: saleReturns,
          database: widget.database,
          available: depotStock,
          users: widget.users,
          clients: clients,
          suppliers: suppliers,
          catalogFamilies: catalogFamilies,
          onAddClient: addClient,
          onAddSupplier: addSupplier,
          onAddUser: widget.onUserAdded,
          scrapVariant: _scrapVariant,
          signInWithEmail: widget.signInWithEmail,
          productionTeams: () => [
            for (final team in _production.value.teams)
              (id: team.id, name: team.name),
          ],
          productionMachines: () => [
            for (final machine in _production.value.machines)
              (id: machine.id, name: machine.name, legacyId: machine.legacyId),
          ],
          hiddenLegacyMachineIds: () => {
            ..._production.value.archivedLegacyMachineIds,
            for (final machine in _production.value.machines)
              if (machine.legacyId != null) machine.legacyId!,
          },
          editProductionTeam: (id) async {
            final team = _production.value.teams
                .where((item) => item.id == id)
                .firstOrNull;
            if (team != null) await _editProductionTeam(team);
          },
          refreshProduction: () => _refreshProduction(afterWrite: true),
          onManageCatalog: () async {
            await _openCategories(context);
            return categories;
          },
          onChanged: () async {
            await loadWorkshop();
            if (widget.database.cloudSync != null) {
              unawaited(_synchronizeWorkshop());
            }
          },
        ),
      ),
    );
  }

  Future<void> _openPayroll(BuildContext context) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => ManagementScreen(
        title: 'Paie',
        child: PayrollPage(
          users: widget.users,
          products: products,
          operations: operations,
          payments: payments,
          meterRate: meterRate,
          onPay: addOperatorPayment,
          onRateChanged: changeMeterRate,
          productionPayroll: _ProductionPayroll(
            data: _production,
            edit: _editProductionTeam,
            pay: _payProductionTeam,
          ),
        ),
      ),
    ),
  );
}

class Aura extends StatelessWidget {
  const Aura({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (_LiquidSceneData.maybeOf(context)?.hasFixedWallpaper == true) {
      return SizedBox.expand(child: child);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        const RepaintBoundary(child: _LiquidWallpaper()),
        child,
      ],
    );
  }
}

class _PageAccessDenied extends StatelessWidget {
  const _PageAccessDenied({required this.page});
  final AppPage page;
  @override
  Widget build(BuildContext context) => Center(
    child: Glass(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            PhosphorIconsRegular.lockSimple,
            size: 42,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            'Accès à « ${page.label} » non autorisé',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          Text(
            'Demandez au responsable de modifier vos droits.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _atelierMuted(context)),
          ),
        ],
      ),
    ),
  );
}

enum ExportDataset {
  products,
  purchases,
  sales,
  consumptions,
  operations,
  transfers,
  returns,
  machines,
  suppliers,
  clients,
}

extension ExportDatasetLabel on ExportDataset {
  String get label => switch (this) {
    ExportDataset.products => 'Produits',
    ExportDataset.purchases => 'Achats',
    ExportDataset.sales => 'Ventes',
    ExportDataset.consumptions => 'Consommations internes',
    ExportDataset.operations => 'Opérations',
    ExportDataset.transfers => 'Transferts',
    ExportDataset.returns => 'Retours clients',
    ExportDataset.machines => 'Machines',
    ExportDataset.suppliers => 'Fournisseurs',
    ExportDataset.clients => 'Clients',
  };
}

class ExcelExportDialog extends StatefulWidget {
  const ExcelExportDialog({
    super.key,
    required this.products,
    required this.categories,
    this.catalogFamilies = const [],
    required this.depots,
    required this.stockAdditions,
    this.consumptions = const [],
    required this.sales,
    required this.operations,
    required this.transfers,
    required this.returns,
    required this.machines,
    required this.suppliers,
    required this.clients,
    required this.productName,
    required this.depotName,
    required this.clientName,
    required this.supplierName,
    this.saveSheets = ExcelReports.save,
  });

  final List<Product> products;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final List<Depot> depots;
  final List<StockAddition> stockAdditions;
  final List<StockConsumption> consumptions;
  final List<Sale> sales;
  final List<Operation> operations;
  final List<StockTransfer> transfers;
  final List<SaleReturn> returns;
  final List<FactoryMachine> machines;
  final List<Supplier> suppliers;
  final List<Client> clients;
  final String Function(String id) productName;
  final String Function(String id) depotName;
  final String Function(String id) clientName;
  final String Function(String id) supplierName;
  final Future<void> Function(List<ExcelSheetData>) saveSheets;

  @override
  State<ExcelExportDialog> createState() => _ExcelExportDialogState();
}

class _ExcelExportDialogState extends State<ExcelExportDialog> {
  final selected = <ExportDataset>{};
  DateTimeRange? period;
  final selections = <ExportDataset, Set<String>>{};
  Set<String> productFamilyIds = const {};
  Set<String> productModelIds = const {};
  var saving = false;
  String? firstDepot;
  String? secondDepot;

  bool matches(ExportDataset dataset, String? id) {
    final ids = selections[dataset];
    return ids == null || ids.isEmpty || ids.contains(id);
  }

  String _exportSupplierName(String id) {
    final supplier = widget.suppliers
        .where((item) => item.id == id)
        .firstOrNull;
    if (supplier != null) {
      final label = _partnerLabel(supplier.name, supplier.company);
      if (label.isNotEmpty) return label;
    }
    return widget.supplierName(id);
  }

  Iterable<ProductCategory> categoriesFor(Product item) =>
      widget.categories.where(
        (category) => category.productIds.contains(_catalogMembershipId(item)),
      );

  List<_CatalogGroup> get productGroups => _catalogGroups(
    widget.categories,
    widget.catalogFamilies,
    products: widget.products,
  );

  Iterable<_CatalogSection> productSections(List<_CatalogGroup> groups) =>
      groups
          .where(
            (group) =>
                productFamilyIds.isEmpty || productFamilyIds.contains(group.id),
          )
          .expand((group) => group.sections);

  String _modelKey(_CatalogSection section, ProductModel model) =>
      jsonEncode([section.category.id, model.id]);

  Iterable<_CatalogSection> _selectedProductSections(
    List<_CatalogGroup> groups,
  ) => productSections(groups)
      .where((section) => matches(ExportDataset.products, section.category.id));

  Map<String, String> _productModelOptions(List<_CatalogGroup> groups) => {
    for (final section in _selectedProductSections(groups))
      for (final model in section.models)
        _modelKey(section, model): '${section.category.name} · ${model.name}',
  };

  bool inRange(DateTime value) {
    final range = period;
    if (range == null) return true;
    final exclusiveEnd = DateTime(
      range.end.year,
      range.end.month,
      range.end.day + 1,
    );
    return !value.isBefore(range.start) && value.isBefore(exclusiveEnd);
  }

  Future<void> pickPeriod() async {
    final range = await showDateRangePicker(
      context: context,
      initialDateRange: period,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (range != null && mounted) setState(() => period = range);
  }

  Widget dateFilter() {
    final range = period;
    final localizations = MaterialLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: saving ? null : pickPeriod,
            icon: const Icon(Icons.date_range),
            label: Text(
              range == null
                  ? 'Toutes les dates'
                  : '${localizations.formatShortDate(range.start)} – ${localizations.formatShortDate(range.end)}',
            ),
          ),
        ),
        if (range != null)
          IconButton(
            tooltip: 'Effacer la période',
            icon: const Icon(Icons.clear),
            onPressed: saving ? null : () => setState(() => period = null),
          ),
      ],
    );
  }

  Widget datasetFilters(ExportDataset dataset) {
    final groups = dataset == ExportDataset.products
        ? productGroups
        : const <_CatalogGroup>[];
    final modelOptions = _productModelOptions(groups);
    final suppliers = _choices(
      widget.suppliers,
      (item) => item.id,
      (item) => _partnerLabel(item.name, item.company),
    );
    final clients = _choices(
      widget.clients,
      (item) => item.id,
      (item) => _partnerLabel(item.name, item.company),
    );
    final (label, options) = switch (dataset) {
      ExportDataset.products => (
        'Catégories',
        {
          for (final section in productSections(groups))
            section.category.id: section.category.name,
        },
      ),
      ExportDataset.machines => (
        'Catégories',
        _choices(widget.categories, (item) => item.id, (item) => item.name),
      ),
      ExportDataset.purchases => (
        'Fournisseurs',
        {
          ...suppliers,
          for (final id
              in widget.stockAdditions
                  .map((item) => item.supplierId)
                  .whereType<String>()
                  .toSet())
            if (id.isNotEmpty && !suppliers.containsKey(id))
              id: widget.supplierName(id),
        },
      ),
      ExportDataset.suppliers => ('Fournisseurs', suppliers),
      ExportDataset.sales => (
        'Clients',
        {
          ...clients,
          for (final id in widget.sales.map((item) => item.clientId).toSet())
            if (id.isNotEmpty && !clients.containsKey(id))
              id: widget.clientName(id),
        },
      ),
      ExportDataset.returns || ExportDataset.clients => ('Clients', clients),
      ExportDataset.operations => (
        'Machines',
        _choices(widget.machines, (item) => item.id, (item) => item.name),
      ),
      ExportDataset.consumptions => (
        'Dépôts',
        {
          ..._choices(widget.depots, (item) => item.id, (item) => item.name),
          for (final item in widget.consumptions)
            if (!widget.depots.any((depot) => depot.id == item.depotId))
              item.depotId: item.depotName,
        },
      ),
      ExportDataset.transfers => ('', const <String, String>{}),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (groups.isNotEmpty) ...[
            SearchChoiceField(
              label: 'Catégories',
              options: _choices(
                groups,
                (group) => group.id,
                (group) => group.name,
              ),
              selected: productFamilyIds,
              multiple: true,
              onChanged: (ids) => setState(() {
                productFamilyIds = ids;
                final available = productSections(groups)
                    .map((section) => section.category.id)
                    .toSet();
                selections[dataset] = (selections[dataset] ?? const <String>{})
                    .intersection(available);
                productModelIds = productModelIds.intersection(
                  _productModelOptions(groups).keys.toSet(),
                );
              }),
            ),
            if (options.isNotEmpty) const SizedBox(height: 8),
          ],
          if (options.isNotEmpty)
            SearchChoiceField(
              label: label,
              options: options,
              selected: selections[dataset] ?? const {},
              multiple: true,
              onChanged: (ids) => setState(() {
                selections[dataset] = ids;
                if (dataset == ExportDataset.products) {
                  productModelIds = productModelIds.intersection(
                    _productModelOptions(groups).keys.toSet(),
                  );
                }
              }),
            )
          else if (dataset == ExportDataset.purchases ||
              dataset == ExportDataset.sales)
            InputDecorator(
              decoration: InputDecoration(labelText: label, enabled: false),
              child: Text(
                dataset == ExportDataset.purchases
                    ? 'Aucun fournisseur disponible'
                    : 'Aucun client disponible',
              ),
            ),
          if (modelOptions.isNotEmpty) ...[
            const SizedBox(height: 8),
            SearchChoiceField(
              label: 'Modèles',
              options: modelOptions,
              selected: productModelIds,
              multiple: true,
              onChanged: (ids) => setState(() => productModelIds = ids),
            ),
          ],
          if (dataset == ExportDataset.transfers)
            _TransferDepotFields(
              depots: widget.depots,
              first: firstDepot,
              second: secondDepot,
              onChanged: (first, second) => setState(() {
                firstDepot = first;
                secondDepot = second;
              }),
            ),
        ],
      ),
    );
  }

  Future<void> export() async {
    if (selected.isEmpty || saving) return;
    setState(() => saving = true);
    try {
      final sheets = <ExcelSheetData>[];
      final clientBySale = {
        for (final sale in widget.sales) sale.id: sale.clientId,
      };
      if (selected.contains(ExportDataset.products)) {
        final filterProducts =
            productFamilyIds.isNotEmpty ||
            productModelIds.isNotEmpty ||
            selections[ExportDataset.products]?.isNotEmpty == true;
        final matchingIds = filterProducts
            ? _selectedProductSections(productGroups)
                  .expand(
                    (section) => productModelIds.isEmpty
                        ? section.productIds
                        : section.models
                              .where(
                                (model) => productModelIds.contains(
                                  _modelKey(section, model),
                                ),
                              )
                              .expand((model) => model.productIds),
                  )
                  .toSet()
            : null;
        sheets.add(
          ExcelSheetData(
            name: 'Produits',
            headers: const [
              'Référence',
              'Produit',
              'Catégorie',
              'Modèle',
              'Type',
              'Matière',
              'Longueur (m)',
              'Épaisseur (mm)',
            ],
            rows: widget.products
                .where(
                  (item) =>
                      matchingIds == null ||
                      matchingIds.contains(_catalogMembershipId(item)),
                )
                .map(
                  (item) => [
                    item.reference,
                    item.name,
                    categoriesFor(item)
                        .map((category) => category.name)
                        .join(', '),
                    categoriesFor(item)
                        .map(
                          (category) => category.models
                              .where(
                                (model) => model.productIds.contains(
                                  _catalogMembershipId(item),
                                ),
                              )
                              .firstOrNull
                              ?.name,
                        )
                        .nonNulls
                        .toSet()
                        .join(', '),
                    item.typeLabel,
                    item.isOther ? null : item.material.label,
                    item.isOther ? null : item.lengthMeters,
                    item.isOther ? null : item.thickness,
                  ],
                )
                .toList(),
          ),
        );
      }
      if (selected.contains(ExportDataset.purchases)) {
        sheets.add(
          ExcelSheetData(
            name: 'Achats',
            headers: const [
              'Date',
              'Produit',
              'Dépôt',
              'Quantité',
              'Unité',
              'Pièces',
              'Bon',
              'Fournisseur',
              'Statut',
            ],
            rows: widget.stockAdditions
                .where(
                  (item) =>
                      inRange(item.addedAt) &&
                      matches(ExportDataset.purchases, item.supplierId),
                )
                .map(
                  (item) => [
                    item.addedAt,
                    widget.productName(item.productId),
                    widget.depotName(item.depotId),
                    item.quantity,
                    item.unit.shortLabel,
                    item.pieces,
                    item.receiptNumber,
                    item.supplierId == null
                        ? ''
                        : _exportSupplierName(item.supplierId!),
                    item.draft ? 'Brouillon' : 'Validé',
                  ],
                )
                .toList(),
          ),
        );
      }
      if (selected.contains(ExportDataset.consumptions)) {
        sheets.add(
          ExcelSheetData(
            name: 'Consommations internes',
            headers: const [
              'Référence',
              'Date de consommation',
              'Date de création',
              'Produit',
              'Dépôt',
              'Quantité',
              'Unité',
              'Machine',
              'Bénéficiaire',
              'Enregistré par',
            ],
            rows: widget.consumptions
                .where(
                  (item) =>
                      inRange(item.operationDate ?? item.createdAt) &&
                      matches(ExportDataset.consumptions, item.depotId),
                )
                .map(
                  (item) => [
                    item.reference,
                    item.operationDate,
                    item.createdAt,
                    item.productName,
                    item.depotName,
                    item.pieces,
                    item.unit.shortLabel,
                    item.machineName ?? '',
                    item.beneficiary ?? '',
                    item.actorName,
                  ],
                )
                .toList(),
          ),
        );
      }
      if (selected.contains(ExportDataset.sales)) {
        sheets.add(
          ExcelSheetData(
            name: 'Ventes',
            headers: const [
              'Date',
              'Produit',
              'Dépôt',
              'Client',
              'Quantité',
              'Unité',
              'Pièces',
              'Statut',
            ],
            rows: widget.sales
                .where(
                  (item) =>
                      inRange(item.createdAt) &&
                      matches(ExportDataset.sales, item.clientId),
                )
                .map(
                  (item) => [
                    item.createdAt,
                    widget.productName(item.productId),
                    widget.depotName(item.depotId),
                    widget.clientName(item.clientId),
                    item.quantity,
                    item.unit.shortLabel,
                    item.pieces,
                    item.draft ? 'Brouillon' : 'Validé',
                  ],
                )
                .toList(),
          ),
        );
      }
      if (selected.contains(ExportDataset.operations)) {
        sheets.add(
          ExcelSheetData(
            name: 'Opérations',
            headers: const [
              'Début',
              'Fin',
              'Machine',
              'Produit',
              'Entrée',
              'Sortie',
              'Rebut',
              'Statut',
            ],
            rows: widget.operations
                .where(
                  (item) =>
                      inRange(item.startedAt) &&
                      matches(ExportDataset.operations, item.machineId),
                )
                .map(
                  (item) => [
                    item.startedAt,
                    item.finishedAt,
                    item.machineId,
                    widget.productName(item.productId),
                    item.pieces,
                    item.outputPieces,
                    item.scrapPieces,
                    item.active
                        ? 'En cours'
                        : (item.completionDraft ? 'Brouillon' : 'Terminée'),
                  ],
                )
                .toList(),
          ),
        );
      }
      if (selected.contains(ExportDataset.transfers)) {
        sheets.add(
          ExcelSheetData(
            name: 'Transferts',
            headers: const [
              'Date',
              'Produit',
              'Dépôt départ',
              'Dépôt arrivée',
              'Pièces',
              'Statut',
            ],
            rows: widget.transfers
                .where(
                  (item) =>
                      inRange(item.createdAt) &&
                      transferMatchesDepots(item, firstDepot, secondDepot),
                )
                .map(
                  (item) => [
                    item.createdAt,
                    widget.productName(item.productId),
                    widget.depotName(item.sourceDepotId),
                    widget.depotName(item.destinationDepotId),
                    item.pieces,
                    item.draft ? 'Brouillon' : 'Validé',
                  ],
                )
                .toList(),
          ),
        );
      }
      if (selected.contains(ExportDataset.returns)) {
        sheets.add(
          ExcelSheetData(
            name: 'Retours',
            headers: const [
              'Date',
              'Vente',
              'Produit',
              'Dépôt',
              'Pièces',
              'Statut',
            ],
            rows: widget.returns
                .where(
                  (item) =>
                      inRange(item.createdAt) &&
                      matches(ExportDataset.returns, clientBySale[item.saleId]),
                )
                .map(
                  (item) => [
                    item.createdAt,
                    item.saleId,
                    widget.productName(item.productId),
                    widget.depotName(item.depotId),
                    item.pieces,
                    item.status.label,
                  ],
                )
                .toList(),
          ),
        );
      }
      if (selected.contains(ExportDataset.machines)) {
        sheets.add(
          ExcelSheetData(
            name: 'Machines',
            headers: const [
              'Machine',
              'Type',
              'Unités',
              'Produit de sortie',
              'Temporaire',
            ],
            rows: widget.machines
                .where(
                  (item) => matches(ExportDataset.machines, item.categoryId),
                )
                .map(
                  (item) => [
                    item.name,
                    item.type.name,
                    item.units.length,
                    widget.productName(item.outputId),
                    item.temporary ? 'Oui' : 'Non',
                  ],
                )
                .toList(),
          ),
        );
      }
      if (selected.contains(ExportDataset.suppliers)) {
        sheets.add(
          ExcelSheetData(
            name: 'Fournisseurs',
            headers: const ['Nom', 'Société', 'Contact', 'Fax', 'ICE'],
            rows: widget.suppliers
                .where((item) => matches(ExportDataset.suppliers, item.id))
                .map(
                  (item) => [
                    item.name,
                    item.company,
                    item.contact,
                    item.fax,
                    item.ice,
                  ],
                )
                .toList(),
          ),
        );
      }
      if (selected.contains(ExportDataset.clients)) {
        sheets.add(
          ExcelSheetData(
            name: 'Clients',
            headers: const ['Nom', 'Société', 'Téléphone', 'ICE'],
            rows: widget.clients
                .where((item) => matches(ExportDataset.clients, item.id))
                .map((item) => [item.name, item.company, item.phone, item.ice])
                .toList(),
          ),
        );
      }
      await widget.saveSheets(sheets);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) message(context, 'Impossible de créer le fichier Excel.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Exporter vers Excel'),
    content: SizedBox(
      width: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          dateFilter(),
          const SizedBox(height: 8),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final dataset in ExportDataset.values) ...[
                    CheckboxListTile(
                      value: selected.contains(dataset),
                      title: Text(dataset.label),
                      onChanged: saving
                          ? null
                          : (checked) => setState(() {
                              if (checked == true) {
                                selected.add(dataset);
                              } else {
                                selected.remove(dataset);
                              }
                            }),
                    ),
                    if (selected.contains(dataset)) datasetFilters(dataset),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton.icon(
        onPressed: saving || selected.isEmpty ? null : export,
        icon: const Icon(_WorkspaceIcons.excel),
        label: Text(saving ? 'Création…' : 'Créer le fichier Excel'),
      ),
    ],
  );
}

class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.padding,
    this.radius = 24,
    this.accent = AppPalette.secondary,
    this.frosted = false,
    this.depth,
    this.opacity,
  });

  final Widget child;
  final EdgeInsets? padding;
  final double radius;
  final Color accent;
  final bool frosted;

  /// Allows floating UI such as the phone navigation to reveal the content
  /// scrolling underneath it, without changing normal glass panels.
  final double? depth;
  final double? opacity;

  @override
  Widget build(BuildContext context) {
    final rounded = BorderRadius.circular(radius);
    final panel = _LiquidLayer(
      radius: radius,
      accent: accent,
      depth: depth ?? (frosted ? 1.58 : 1.23),
      opacity: opacity ?? (frosted ? .93 : .87),
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );
    if (!frosted) return panel;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: rounded,
        boxShadow: [
          BoxShadow(
            color: dark ? const Color(0x440B000F) : const Color(0x244170A3),
            blurRadius: 20,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      child: panel,
    );
  }
}

class AppHeader extends StatelessWidget {
  const AppHeader({
    super.key,
    required this.title,
    required this.user,
    required this.onLogout,
    required this.onOpenTeam,
    required this.onOpenBackups,
    required this.onOpenAnalytics,
    required this.canAccessAnalytics,
    required this.canExport,
    required this.onOpenExport,
    this.onOpenActivity,
    this.onOpenDeveloper,
    this.onScanPhoto,
    this.onRenameProfile,
    this.notifications,
  });
  final String title;
  final AppUser user;
  final VoidCallback onLogout;
  final VoidCallback onOpenTeam;
  final VoidCallback onOpenBackups;
  final VoidCallback onOpenAnalytics;
  final bool canAccessAnalytics;
  final bool canExport;
  final VoidCallback onOpenExport;
  final VoidCallback? onOpenActivity;
  final VoidCallback? onOpenDeveloper;
  final VoidCallback? onScanPhoto;

  final Future<void> Function(String)? onRenameProfile;
  final WorkshopNotifications? notifications;

  void _showSettings(BuildContext context) {
    _openWorkspaceSettings(
      context,
      user: user,
      onOpenTeam: onOpenTeam,
      onOpenBackups: onOpenBackups,
      onOpenExport: onOpenActivity != null && canExport ? onOpenExport : null,
      onOpenDeveloper: onOpenActivity != null && user.isDeveloper
          ? onOpenDeveloper
          : null,
      onRenameProfile: onRenameProfile,
      notifications: notifications,
      onLogout: onLogout,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = ForageAppearanceScope.of(context).isDark;
    final foreground = dark ? const Color(0xFFFFF5FF) : AppPalette.text;
    final secondary = dark ? const Color(0xFFE0BFEA) : AppPalette.muted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: IconTheme(
        data: IconThemeData(color: foreground),
        child: Glass(
          radius: 28,
          frosted: true,
          depth: 1.72,
          opacity: .80,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 20,
                        letterSpacing: -.6,
                        fontWeight: FontWeight.w800,
                        color: foreground,
                      ),
                    ),
                    Text(
                      user.effectiveRole.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: secondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              if (onScanPhoto case final scan?) ...[
                _DashboardHeaderButton(
                  label: 'Scanner un QR photo',
                  onTap: scan,
                  child: const Icon(Icons.qr_code_scanner_rounded, size: 21),
                ),
                const SizedBox(width: 7),
              ],
              if (canAccessAnalytics) ...[
                _DashboardHeaderButton(
                  label: 'Analyses',
                  onTap: onOpenAnalytics,
                  child: const Icon(_WorkspaceIcons.analytics, size: 21),
                ),
                const SizedBox(width: 7),
              ],
              if (onOpenActivity case final openActivity?) ...[
                _DashboardHeaderButton(
                  label: 'Notifications et contrôles',
                  onTap: openActivity,
                  child: const Icon(_WorkspaceIcons.activity, size: 21),
                ),
                const SizedBox(width: 7),
              ],
              if (onOpenActivity == null &&
                  user.isDeveloper &&
                  onOpenDeveloper != null) ...[
                Tooltip(
                  message: 'Mode développeur',
                  child: IconButton(
                    onPressed: onOpenDeveloper,
                    icon: const Icon(Icons.admin_panel_settings_rounded),
                    color: AppPalette.coral,
                    style: IconButton.styleFrom(
                      side: const BorderSide(color: AppPalette.coral),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ],
              _DashboardHeaderButton(
                label: 'Profil',
                onTap: () => _showSettings(context),
                child: Text(
                  user.fullName.characters.first.toUpperCase(),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class BackupPage extends StatefulWidget {
  const BackupPage({
    super.key,
    required this.lastBackupAt,
    required this.onDownload,
    required this.onRestore,
    required this.onClearData,
  });

  final Future<DateTime?> Function() lastBackupAt;
  final Future<bool> Function() onDownload;
  final Future<void> Function() onRestore;
  final Future<bool> Function() onClearData;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  DateTime? lastBackup;
  var loading = true;
  var busy = false;

  bool get hasRecentBackup =>
      lastBackup != null && DateTime.now().difference(lastBackup!).inDays < 5;

  @override
  void initState() {
    super.initState();
    _refreshBackupStatus();
  }

  Future<void> _refreshBackupStatus() async {
    final value = await widget.lastBackupAt();
    if (mounted) {
      setState(() {
        lastBackup = value;
        loading = false;
      });
    }
  }

  Future<void> _download() async {
    setState(() => busy = true);
    await widget.onDownload();
    await _refreshBackupStatus();
    if (mounted) setState(() => busy = false);
  }

  Future<bool> _confirm({
    required String title,
    required String detail,
    required String action,
    required Color color,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(detail),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Annuler'),
              ),
              FilledButton(
                style: color == AppPalette.coral ? _criticalActionStyle : null,
                onPressed: () => Navigator.pop(context, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _restore() async {
    final confirmed = await _confirm(
      title: 'Restaurer la sauvegarde ?',
      detail: 'Les données actuelles de l’atelier seront remplacées par celles du fichier choisi.',
      action: 'Importer',
      color: Theme.of(context).colorScheme.primary,
    );
    if (!confirmed || !mounted) return;
    setState(() => busy = true);
    await widget.onRestore();
    await _refreshBackupStatus();
    if (mounted) setState(() => busy = false);
  }

  Future<void> _clearData() async {
    final confirmed = await _confirm(
      title: 'Supprimer les données de l’atelier ?',
      detail: 'Cette action supprimera les produits, catégories, machines, opérations, dépôts et ajouts de stock. Les comptes utilisateurs seront conservés.',
      action: 'Supprimer',
      color: AppPalette.coral,
    );
    if (!confirmed || !mounted) return;
    setState(() => busy = true);
    await widget.onClearData();
    await _refreshBackupStatus();
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: 'Sauvegardes',
    icon: PhosphorIconsRegular.database,
    subtitle: 'Protection des données de FORAGE ZOUHOUR',
    child: loading
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Glass(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: hasRecentBackup
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFFFEDD5),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        hasRecentBackup
                            ? _WorkspaceIcons.validation
                            : Icons.warning_amber_rounded,
                        color: hasRecentBackup
                            ? const Color(0xFF15803D)
                            : const Color(0xFFB45309),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            hasRecentBackup
                                ? 'Sauvegarde automatique à jour'
                                : 'Sauvegarde à effectuer',
                            style: const TextStyle(fontWeight: FontWeight.w900),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            lastBackup == null
                                ? 'Aucune sauvegarde n’a encore été téléchargée.'
                                : 'Dernier téléchargement : ${dateText(lastBackup!)}',
                            style: TextStyle(color: _atelierMuted(context)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Glass(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(
                      PhosphorIconsRegular.lockSimple,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Les sauvegardes automatiques sont volontairement désactivées : '
                        'chaque sauvegarde est chiffrée avec un mot de passe que '
                        'l’application ne conserve pas.',
                        style: TextStyle(
                          fontSize: 12,
                          color: _atelierMuted(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Télécharger une sauvegarde',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 6),
              Text(
                'Enregistre un fichier JSON complet que vous pourrez conserver et réimporter plus tard.',
                style: TextStyle(color: _atelierMuted(context)),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: busy ? null : _download,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Télécharger la sauvegarde'),
                ),
              ),
              const SizedBox(height: 22),
              const Text(
                'Restaurer une sauvegarde',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 6),
              Text(
                'Importez un fichier de sauvegarde FORAGE ZOUHOUR pour remplacer les données actuelles.',
                style: TextStyle(color: _atelierMuted(context)),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: busy ? null : _restore,
                  icon: const Icon(Icons.upload_file_rounded),
                  label: const Text('Importer une sauvegarde'),
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'Zone sensible',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                hasRecentBackup
                    ? 'Une sauvegarde récente a été téléchargée : vous pouvez supprimer les informations de l’atelier.'
                    : 'La suppression reste bloquée tant qu’une nouvelle sauvegarde n’a pas été téléchargée.',
                style: TextStyle(color: _atelierMuted(context)),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: _criticalActionStyle,
                  onPressed: busy || !hasRecentBackup ? null : _clearData,
                  icon: const Icon(Icons.delete_forever_rounded),
                  label: const Text('Supprimer les données de l’atelier'),
                ),
              ),
            ],
          ),
  );
}

class MobileGlassNavigation extends StatelessWidget {
  const MobileGlassNavigation({
    super.key,
    required this.index,
    required this.onTap,
    required this.showTeam,
  });

  final int index;
  final ValueChanged<int> onTap;
  final bool showTeam;

  static const _labels = ['Accueil', 'Produits', 'Stock', 'Machines', 'Équipe'];
  static const _icons = [
    _WorkspaceIcons.home,
    _WorkspaceIcons.products,
    _WorkspaceIcons.stock,
    _WorkspaceIcons.machines,
    _WorkspaceIcons.team,
  ];
  static const _selectedIcons = [
    PhosphorIconsFill.houseSimple,
    PhosphorIconsFill.cube,
    PhosphorIconsFill.warehouse,
    PhosphorIconsFill.factory,
    PhosphorIconsFill.usersThree,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ios = theme.platform == TargetPlatform.iOS;
    final radius = ios ? 34.0 : 24.0;
    final count = showTeam ? _labels.length : _labels.length - 1;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Duration(milliseconds: ios ? 300 : 220);

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(14, 0, 14, 9),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Glass(
            radius: radius,
            accent: scheme.primary,
            frosted: true,
            depth: ios ? 1.26 : 1.02,
            opacity: .78,
            padding: const EdgeInsets.all(4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius - 4),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth / count;
                  final active = index >= 0 && index < count;
                  final capsuleRadius = ios ? radius - 5 : 19.0;
                  return Stack(
                    children: [
                      AnimatedPositionedDirectional(
                        key: const ValueKey('mobile-tab-indicator'),
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        start: (active ? index : 0) * width + 1,
                        top: 1,
                        bottom: 1,
                        width: max(0.0, width - 2),
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            opacity: active ? 1 : 0,
                            duration: duration,
                            child: _AtelierNavCapsule(radius: capsuleRadius),
                          ),
                        ),
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          for (var tab = 0; tab < count; tab++)
                            Expanded(
                              child: _AtelierNavItem(
                                label: _labels[tab],
                                icon: index == tab
                                    ? _selectedIcons[tab]
                                    : _icons[tab],
                                selected: tab == index,
                                radius: capsuleRadius,
                                onTap: () => onTap(tab),
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Desktop-only workspace.  The phone keeps the compact bottom navigation,
/// while Windows gets a persistent rail and a calmer, card-based canvas.
class WindowsWorkspaceShell extends StatefulWidget {
  const WindowsWorkspaceShell({
    super.key,
    required this.title,
    required this.user,
    required this.section,
    required this.onSectionChanged,
    required this.onLogout,
    required this.onOpenTeam,
    required this.onOpenBackups,
    required this.onOpenAnalytics,
    required this.canAccessAnalytics,
    required this.canExport,
    required this.onOpenExport,
    required this.onOpenDeveloper,
    this.onOpenReviews,
    this.onOpenCategories,
    this.onOpenDepots,
    this.onPurchase,
    this.onSale,
    this.searchItems = const [],
    this.onRenameProfile,
    this.notifications,
    required this.child,
  });

  final String title;
  final AppUser user;
  final int section;
  final ValueChanged<int> onSectionChanged;
  final VoidCallback onLogout;
  final VoidCallback onOpenTeam;
  final VoidCallback onOpenBackups;
  final VoidCallback onOpenAnalytics;
  final bool canAccessAnalytics;
  final bool canExport;
  final VoidCallback onOpenExport;
  final VoidCallback onOpenDeveloper;
  final VoidCallback? onOpenReviews;
  final VoidCallback? onOpenCategories;
  final VoidCallback? onOpenDepots;
  final VoidCallback? onPurchase;
  final VoidCallback? onSale;
  final List<WorkspaceSearchItem> searchItems;
  final Future<void> Function(String)? onRenameProfile;
  final WorkshopNotifications? notifications;
  final Widget child;

  @override
  State<WindowsWorkspaceShell> createState() => _WindowsWorkspaceShellState();
}

class _WindowsWorkspaceShellState extends State<WindowsWorkspaceShell> {
  var collapsed = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final workspace = Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(painter: _WindowsWorkspaceBackdrop(dark)),
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _WindowsNavigationRail(
              user: widget.user,
              selectedIndex: widget.section,
              compact: collapsed,
              onToggle: () => setState(() => collapsed = !collapsed),
              onSelected: widget.onSectionChanged,
              onOpenProfile: () => _showSettings(context),
              onOpenReviews: widget.onOpenReviews,
              onOpenCategories: widget.onOpenCategories,
              onOpenDepots: widget.onOpenDepots,
              onPurchase: widget.onPurchase,
              onSale: widget.onSale,
              onLogout: widget.onLogout,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 12, 13, 0),
                    child: _WindowsTopBar(
                      title: widget.title,
                      user: widget.user,
                      onOpenAnalytics: widget.onOpenAnalytics,
                      canAccessAnalytics: widget.canAccessAnalytics,
                      canExport: widget.canExport,
                      onOpenExport: widget.onOpenExport,
                      onOpenReviews: widget.onOpenReviews,
                      onSearch: _openSearch,
                      onOpenProfile: () => _showSettings(context),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 8, 6),
                      // Change sections immediately, without retaining the outgoing page.
                      child: KeyedSubtree(
                        key: ValueKey(widget.section),
                        child: widget.child,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openSearch,
      },
      child: Focus(autofocus: true, child: workspace),
    );
  }

  Future<void> _openSearch() async {
    final choice = await showDialog<WorkspaceSearchItem>(
      context: context,
      builder: (_) => _WorkspaceSearchDialog(items: widget.searchItems),
    );
    if (mounted) choice?.open();
  }

  void _showSettings(BuildContext context) {
    _openWorkspaceSettings(
      context,
      user: widget.user,
      onOpenTeam: widget.onOpenTeam,
      onOpenBackups: widget.onOpenBackups,
      onOpenExport: widget.canExport ? widget.onOpenExport : null,
      onOpenDeveloper: widget.user.isDeveloper ? widget.onOpenDeveloper : null,
      onRenameProfile: widget.onRenameProfile,
      notifications: widget.notifications,
      onLogout: widget.onLogout,
    );
  }
}

class _WindowsWorkspaceBackdrop extends CustomPainter {
  const _WindowsWorkspaceBackdrop(this.dark);

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF14101D), Color(0xFF281633), Color(0xFF180D24)]
              : const [Color(0xFFF5FAFE), Color(0xFFECF5FC), Color(0xFFDCECF8)],
          stops: const [0, .59, 1],
        ).createShader(bounds),
    );
    final width = size.width;
    final height = size.height;
    final lowerRibbon = Path()
      ..moveTo(width * .49, height)
      ..cubicTo(
        width * .70,
        height * .89,
        width * .88,
        height * .96,
        width,
        height * .79,
      )
      ..lineTo(width, height)
      ..close();
    final upperRibbon = Path()
      ..moveTo(width * .92, 0)
      ..quadraticBezierTo(width * .94, height * .22, width * .77, height * .41)
      ..quadraticBezierTo(width * .93, height * .36, width, height * .15)
      ..lineTo(width, 0)
      ..close();
    final tint = dark ? const Color(0xFFB76BDC) : const Color(0xFF539ED1);
    final ribbons = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          tint.withValues(alpha: 0),
          tint.withValues(alpha: dark ? .29 : .25),
        ],
      ).createShader(bounds);
    canvas.drawPath(upperRibbon, ribbons);
    canvas.drawPath(lowerRibbon, ribbons);
  }

  @override
  bool shouldRepaint(_WindowsWorkspaceBackdrop old) => old.dark != dark;
}

class _WindowsTopBar extends StatelessWidget {
  const _WindowsTopBar({
    required this.title,
    required this.user,
    required this.onOpenAnalytics,
    required this.canAccessAnalytics,
    required this.canExport,
    required this.onOpenExport,
    required this.onOpenProfile,
    this.onOpenReviews,
    required this.onSearch,
  });

  final String title;
  final AppUser user;
  final VoidCallback onOpenAnalytics;
  final bool canAccessAnalytics;
  final bool canExport;
  final VoidCallback onOpenExport;
  final VoidCallback onOpenProfile;
  final VoidCallback? onOpenReviews;

  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final dark = ForageAppearanceScope.of(context).isDark;
    final foreground = dark ? const Color(0xFFFFF5FF) : AppPalette.text;
    final muted = dark ? const Color(0xFFDDBFE8) : AppPalette.muted;
    return Glass(
      radius: 22,
      accent: AppPalette.primary,
      depth: .75,
      opacity: .84,
      padding: const EdgeInsets.fromLTRB(15, 10, 12, 10),
      child: Row(
        children: [
          SizedBox(
            width: 112,
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(color: foreground, fontWeight: FontWeight.w800),
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 470),
                child: SizedBox(
                  height: 42,
                  child: TextField(
                    readOnly: true,
                    onTap: onSearch,
                    mouseCursor: SystemMouseCursors.click,
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide: BorderSide(
                          color: Theme.of(context).colorScheme.outline
                              .withValues(alpha: .38),
                        ),
                      ),
                      fillColor: dark
                          ? const Color(0x55340B50)
                          : AppPalette.surface.withValues(alpha: .48),
                      hintText: 'Rechercher un produit, une machine, …',
                      hintStyle: TextStyle(
                        color: muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      prefixIcon: const Icon(_WorkspaceIcons.search, size: 20),
                      suffixIcon: SizedBox(
                        width: 58,
                        child: Container(
                          margin: const EdgeInsets.all(7),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color:
                                (dark
                                        ? const Color(0xFFCA69EF)
                                        : AppPalette.primary)
                                    .withValues(alpha: .18),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color:
                                  (dark
                                          ? const Color(0xFFCA69EF)
                                          : AppPalette.primary)
                                      .withValues(alpha: .42),
                            ),
                          ),
                          child: Text(
                            'Ctrl K',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: foreground,
                            ),
                          ),
                        ),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (onOpenReviews case final open?) ...[
            _DashboardHeaderButton(
              label: 'Contrôles de l’atelier',
              onTap: open,
              child: const Icon(_WorkspaceIcons.activity, size: 21),
            ),
            const SizedBox(width: 7),
          ],
          if (canExport)
            _DashboardHeaderButton(
              label: 'Exporter vers Excel',
              onTap: onOpenExport,
              child: const Icon(_WorkspaceIcons.excel, size: 21),
            ),
          if (canAccessAnalytics) ...[
            const SizedBox(width: 7),
            _DashboardHeaderButton(
              label: 'Analyses',
              onTap: onOpenAnalytics,
              child: const Icon(_WorkspaceIcons.analytics, size: 21),
            ),
          ],
          const SizedBox(width: 7),
          _DashboardHeaderButton(
            label: 'Profil',
            onTap: onOpenProfile,
            child: Text(
              (user.fullName.trim().characters.firstOrNull ??
                      user.username.characters.firstOrNull ??
                      '?')
                  .toUpperCase(),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _WindowsNavigationRail extends StatelessWidget {
  const _WindowsNavigationRail({
    required this.user,
    required this.selectedIndex,
    required this.compact,
    required this.onToggle,
    required this.onSelected,
    required this.onOpenProfile,
    required this.onLogout,
    required this.onOpenReviews,
    required this.onOpenCategories,
    required this.onOpenDepots,
    required this.onPurchase,
    required this.onSale,
  });

  final AppUser user;
  final int selectedIndex;
  final bool compact;
  final VoidCallback onToggle;
  final ValueChanged<int> onSelected;
  final VoidCallback onOpenProfile;
  final VoidCallback onLogout;
  final VoidCallback? onOpenReviews;
  final VoidCallback? onOpenCategories;
  final VoidCallback? onOpenDepots;
  final VoidCallback? onPurchase;
  final VoidCallback? onSale;

  static const _entries = [
    _DesktopNavigationEntry('Vue générale', _WorkspaceIcons.home),
    _DesktopNavigationEntry('Produits', _WorkspaceIcons.products),
    _DesktopNavigationEntry('Stock', _WorkspaceIcons.stock),
    _DesktopNavigationEntry('Machines', _WorkspaceIcons.machines),
    _DesktopNavigationEntry('Équipe', _WorkspaceIcons.team),
    _DesktopNavigationEntry('Validations', _WorkspaceIcons.validation),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final accent = dark ? const Color(0xFFDEAEF7) : AppPalette.primaryDark;
    const radius = 25.0;
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: compact ? 78 : 242,
      margin: const EdgeInsets.fromLTRB(12, 12, 0, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showLabels = !compact && constraints.maxWidth >= 222;
          Widget shortcut(String label, IconData icon, VoidCallback onTap) =>
              _DesktopNavigationButton(
                entry: _DesktopNavigationEntry(label, icon),
                selected: false,
                compact: !showLabels,
                onTap: onTap,
              );

          final toggle = IconButton(
            tooltip: compact ? 'Agrandir le menu' : 'Réduire le menu',
            icon: Icon(
              compact
                  ? PhosphorIconsRegular.caretDoubleRight
                  : PhosphorIconsRegular.caretDoubleLeft,
              size: 16,
            ),
            style: IconButton.styleFrom(
              minimumSize: const Size.square(33),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: EdgeInsets.zero,
              foregroundColor: scheme.onSurfaceVariant,
            ),
            onPressed: onToggle,
          );
          return Glass(
            radius: radius,
            accent: accent,
            depth: .83,
            opacity: .90,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  IgnorePointer(
                    child: CustomPaint(painter: _DesktopRailRibbons(accent)),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      showLabels ? 11 : 8,
                      12,
                      showLabels ? 11 : 8,
                      10,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showLabels)
                          Row(
                            children: [
                              const Expanded(child: _DesktopBrand()),
                              const SizedBox(width: 5),
                              toggle,
                            ],
                          )
                        else
                          Column(
                            children: [
                              const _DesktopBrand(compact: true),
                              const SizedBox(height: 5),
                              toggle,
                            ],
                          ),
                        const SizedBox(height: 13),
                        _DesktopRailProfile(
                          user: user,
                          compact: !showLabels,
                          onTap: onOpenProfile,
                        ),
                        Divider(
                          height: 20,
                          color: scheme.onSurface.withValues(alpha: .13),
                        ),
                        if (showLabels)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(5, 0, 5, 7),
                            child: Semantics(
                              header: true,
                              child: Text(
                                'Navigation',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.only(top: 1, bottom: 3),
                            children: [
                              for (final (index, entry) in _entries.indexed)
                                if (user.canAccess(AppPage.values[index])) ...[
                                  _DesktopNavigationButton(
                                    entry: entry,
                                    selected: selectedIndex == index,
                                    compact: !showLabels,
                                    onTap: () => onSelected(index),
                                  ),
                                  if (index == AppPage.products.index)
                                    if (onOpenCategories case final open?)
                                      shortcut(
                                        'Catégories',
                                        _WorkspaceIcons.categories,
                                        open,
                                      ),
                                  if (index == AppPage.stock.index) ...[
                                    if (onOpenDepots case final open?)
                                      shortcut(
                                        'Dépôts',
                                        PhosphorIconsRegular.package,
                                        open,
                                      ),
                                    if (onPurchase case final purchase?)
                                      shortcut(
                                        'Achat',
                                        _WorkspaceIcons.purchase,
                                        purchase,
                                      ),
                                    if (onSale case final sale?)
                                      shortcut(
                                        'Vente',
                                        _WorkspaceIcons.sale,
                                        sale,
                                      ),
                                  ],
                                  if (index == AppPage.machines.index)
                                    if (onOpenReviews case final open?)
                                      shortcut(
                                        'Contrôles',
                                        _WorkspaceIcons.checks,
                                        open,
                                      ),
                                ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 7),
                        _DesktopNavigationButton(
                          entry: const _DesktopNavigationEntry(
                            'Déconnexion',
                            PhosphorIconsRegular.signOut,
                          ),
                          selected: false,
                          compact: !showLabels,
                          footer: true,
                          onTap: onLogout,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DesktopBrand extends StatelessWidget {
  const _DesktopBrand({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final mark = DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: .81),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: scheme.outline.withValues(alpha: .22)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Image.asset(
          dark ? 'assets/app_logo_dark.png' : 'assets/app_logo.png',
          width: 29,
          height: 29,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
        ),
      ),
    );
    if (compact) return mark;

    return Row(
      children: [
        mark,
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  text: 'Forage ',
                  children: [
                    TextSpan(
                      text: 'Zouhour',
                      style: TextStyle(
                        color: dark
                            ? const Color(0xFFE6B9FA)
                            : AppPalette.primaryDark,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                'Panneau de contrôle',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DesktopRailProfile extends StatelessWidget {
  const _DesktopRailProfile({
    required this.user,
    required this.compact,
    required this.onTap,
  });

  final AppUser user;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = user.fullName.trim().isEmpty
        ? user.username
        : user.fullName.trim();
    final accent = scheme.brightness == Brightness.dark
        ? const Color(0xFFDCACEF)
        : AppPalette.primaryDark;
    final avatar = CircleAvatar(
      radius: 16,
      backgroundColor: Color.alphaBlend(
        accent.withValues(alpha: .21),
        scheme.surface,
      ),
      foregroundColor: accent,
      child: Text(
        name.characters.firstOrNull?.toUpperCase() ?? '?',
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
    );
    return Tooltip(
      message: 'Profil de $name',
      child: Glass(
        radius: 15,
        accent: accent,
        depth: .69,
        opacity: .87,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _DashboardReflections(accent, radius: 15),
                ),
              ),
            ),
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(15),
                onTap: onTap,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 0 : 9,
                    vertical: 9,
                  ),
                  child: compact
                      ? Center(child: avatar)
                      : Row(
                          children: [
                            avatar,
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: scheme.onSurface,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    user.effectiveRole.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              PhosphorIconsRegular.caretDown,
                              size: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopRailRibbons extends CustomPainter {
  const _DesktopRailRibbons(this.accent);

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    final height = size.height;
    for (final (rise, alpha) in [(.29, .13), (.17, .19)]) {
      final bounds = Rect.fromLTWH(
        0,
        height * (1 - rise),
        width,
        height * rise,
      );
      final ribbon = Path()
        ..moveTo(0, height)
        ..cubicTo(
          width * .38,
          height * (1 - rise * .22),
          width * .71,
          bounds.top,
          width,
          bounds.top,
        )
        ..lineTo(width, height)
        ..close();
      canvas.drawPath(
        ribbon,
        Paint()
          ..shader = LinearGradient(
            colors: [
              accent.withValues(alpha: .01),
              accent.withValues(alpha: alpha),
            ],
          ).createShader(bounds),
      );
    }
  }

  @override
  bool shouldRepaint(_DesktopRailRibbons old) => old.accent != accent;
}

class _DesktopNavigationEntry {
  const _DesktopNavigationEntry(this.label, this.icon);

  final String label;
  final IconData icon;
}

class _DesktopNavigationButton extends StatelessWidget {
  const _DesktopNavigationButton({
    required this.entry,
    required this.selected,
    required this.compact,
    required this.onTap,
    this.footer = false,
  });

  final _DesktopNavigationEntry entry;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;
  final bool footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final tint = dark ? const Color(0xFFEDC7FF) : AppPalette.primaryDark;
    final ink = selected
        ? Colors.white
        : footer
        ? tint
        : scheme.onSurface;
    final corners = BorderRadius.circular(13);
    final icon = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        color: selected
            ? Colors.white.withValues(alpha: .16)
            : tint.withValues(alpha: dark ? .16 : .09),
      ),
      child: SizedBox.square(
        dimension: 29,
        child: Icon(entry.icon, size: 18, color: selected ? ink : tint),
      ),
    );
    final button = Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: corners,
            border: Border.all(
              color: selected
                  ? tint.withValues(alpha: dark ? .57 : .38)
                  : (dark ? tint : Colors.white).withValues(
                      alpha: dark ? .16 : .74,
                    ),
            ),
            color: selected
                ? null
                : scheme.surface.withValues(alpha: footer ? .55 : .35),
            gradient: selected
                ? LinearGradient(
                    colors: dark
                        ? const [Color(0xFF562478), Color(0xFF8F3CAB)]
                        : const [Color(0xFF104988), Color(0xFF1A78AD)],
                  )
                : null,
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: tint.withValues(alpha: .27),
                      blurRadius: 9,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: InkWell(
            borderRadius: corners,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  compact ? 4 : 7,
                  4,
                  compact ? 4 : 8,
                  4,
                ),
                child: compact
                    ? Center(child: icon)
                    : Row(
                        children: [
                          icon,
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              entry.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: ink,
                                fontSize: 13,
                                fontWeight: selected
                                    ? FontWeight.w800
                                    : FontWeight.w700,
                              ),
                            ),
                          ),
                          if (selected)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1FBFF),
                                borderRadius: BorderRadius.circular(2),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.white.withValues(alpha: .64),
                                    blurRadius: 7,
                                  ),
                                ],
                              ),
                              child: const SizedBox(width: 3, height: 19),
                            ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: footer ? 0 : 5),
      child: compact ? Tooltip(message: entry.label, child: button) : button,
    );
  }
}

class Page extends StatelessWidget {
  const Page({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final isWindows = _usesWorkspaceRail(context);
    return SingleChildScrollView(
      padding: isWindows
          ? const EdgeInsets.fromLTRB(28, 8, 28, 32)
          : const EdgeInsets.fromLTRB(16, 13, 16, 100),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isWindows ? 1260 : 1050),
          // Windows section changes are immediate. Besides feeling more
          // responsive, this prevents a failed entrance animation from
          // leaving the desktop content at zero opacity.
          child: isWindows ? child : AppEntrance(child: child),
        ),
      ),
    );
  }
}

class SectionHero extends StatelessWidget {
  const SectionHero({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final foreground = _atelierForeground(context);
    final muted = _atelierMuted(context);
    return Glass(
      padding: const EdgeInsets.all(17),
      radius: 26,
      accent: AppPalette.primary,
      frosted: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AtelierIcon(icon, size: 47),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: foreground,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: muted,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

class ManagementScreen extends StatelessWidget {
  const ManagementScreen({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    body: Aura(
      child: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                child: _AtelierBackButton(tooltip: 'Retour à $title'),
              ),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    ),
  );
}

/// Animation partagée pour l'entrée douce des écrans et des nouveaux contenus.
class AppEntrance extends StatefulWidget {
  const AppEntrance({super.key, required this.child});
  final Widget child;
  @override
  State<AppEntrance> createState() => _AppEntranceState();
}

class _AppEntranceState extends State<AppEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );
  late final Animation<double> opacity = controller.drive(
    CurveTween(curve: Curves.easeOutCubic),
  );
  late final Animation<Offset> position = controller.drive(
    Tween(
      begin: const Offset(0, .018),
      end: Offset.zero,
    ).chain(CurveTween(curve: Curves.easeOutBack)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.value = 1;
    } else if (controller.isDismissed) {
      controller.forward();
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: opacity,
    child: SlideTransition(position: position, child: widget.child),
  );
}

class Dashboard extends StatelessWidget {
  const Dashboard({
    super.key,
    required this.products,
    required this.depots,
    required this.operations,
    required this.stock,
  });
  final List<Product> products;
  final List<Depot> depots;
  final List<Operation> operations;
  final int Function(String) stock;
  @override
  Widget build(BuildContext context) => Page(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Glass(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Votre atelier, en un seul regard',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              const Text(
                'Gérez les produits, le stock, les machines et les opérations en cours.',
              ),
              const SizedBox(height: 16),
              Text(
                '${operations.where((op) => op.active).length} opération(s) en cours',
                style: const TextStyle(
                  color: Color(0xFF7E22CE),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const Text(
          'Stock disponible',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: products
              .map(
                (p) => SizedBox(
                  width: 185,
                  child: Glass(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          productQuantityLabel(p, stock(p.id)),
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
              .toList(),
        ),
      ],
    ),
  );
}

class ProductsPage extends StatefulWidget {
  const ProductsPage({
    super.key,
    required this.products,
    required this.categories,
    this.catalogFamilies = const [],
    required this.stock,
    required this.depots,
    required this.depotStock,
    required this.canEdit,
    required this.onAdd,
    required this.onAddStock,
    this.onEditProduct,
    required this.onOpenCategories,
    this.onSynchronize,
  });
  final List<Product> products;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final int Function(String) stock;
  final List<Depot> depots;
  final int Function(String, String) depotStock;
  final bool canEdit;
  final VoidCallback onAdd;
  final ValueChanged<Product> onAddStock;
  final ValueChanged<Product>? onEditProduct;
  final VoidCallback onOpenCategories;
  final VoidCallback? onSynchronize;
  @override
  State<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends State<ProductsPage> {
  final search = TextEditingController();
  String? categoryId;
  var showFilters = false;

  bool get hasFilters => categoryId != null || search.text.trim().isNotEmpty;

  List<Product> get filteredProducts {
    final query = search.text.trim().toLowerCase();
    final allowed = categoryId == null
        ? null
        : widget.categories
              .where((category) => category.id == categoryId)
              .expand((category) => category.productIds)
              .toSet();
    return widget.products.where((product) {
      // Produced dimensions belong below their manufacturing template instead
      // of competing with the normal catalogue.
      return !product.isManufacturedVariant &&
          (query.isEmpty ||
              '${product.name} ${product.displayReference}'
                  .toLowerCase()
                  .contains(query)) &&
          (allowed == null || allowed.contains(product.id));
    }).toList();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _buildPage(
    context,
    _CatalogInventory(widget.products, widget.depots, widget.depotStock),
  );

  Widget _buildPage(BuildContext context, _CatalogInventory inventory) => Page(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHero(
          icon: _WorkspaceIcons.products,
          title: 'Catalogue des produits',
          subtitle:
              '${widget.products.where((product) => !product.isManufacturedVariant).length} produits principaux organisés pour votre atelier.',
        ),
        const SizedBox(height: 16),
        const Text(
          'Gérer le catalogue',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            IconButton.filledTonal(
              onPressed: () => setState(() => showFilters = !showFilters),
              icon: Icon(
                showFilters ? Icons.filter_list_off : Icons.tune_rounded,
              ),
              tooltip: 'Filtres',
            ),
            const Spacer(),
            if (widget.onSynchronize case final synchronize?)
              IconButton(
                onPressed: synchronize,
                icon: const Icon(PhosphorIconsRegular.arrowsClockwise),
                tooltip: 'Synchroniser le catalogue',
              ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: widget.onOpenCategories,
              icon: const Icon(_WorkspaceIcons.categories),
              label: const Text('Catégories'),
            ),
            if (widget.canEdit)
              IconButton.filled(
                onPressed: widget.onAdd,
                icon: const Icon(Icons.add),
                tooltip: 'Ajouter un produit',
              ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          child: showFilters
              ? Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Glass(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        TextField(
                          controller: search,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Filtrer par nom de produit',
                            prefixIcon: Icon(_WorkspaceIcons.search),
                          ),
                        ),
                        const SizedBox(height: 10),
                        LiquidSelectFormField<String>(
                          initialValue: categoryId,
                          decoration: const InputDecoration(
                            labelText: 'Filtrer par catégorie',
                            prefixIcon: Icon(_WorkspaceIcons.categories),
                          ),
                          items: [
                            const DropdownMenuItem<String>(
                              value: null,
                              child: Text('Toutes les catégories'),
                            ),
                            ...widget.categories.map(
                              (category) => DropdownMenuItem(
                                value: category.id,
                                child: Text(category.name),
                              ),
                            ),
                          ],
                          onChanged: (value) =>
                              setState(() => categoryId = value),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: 16),
        if (widget.products.isEmpty && widget.categories.isEmpty)
          const Empty(
            icon: PhosphorIconsRegular.images,
            title: 'Aucun produit',
            detail: 'Ajoutez votre premier produit.',
          )
        else if (filteredProducts.isEmpty && hasFilters)
          const Empty(
            icon: Icons.search_off_rounded,
            title: 'Aucun résultat',
            detail: 'Modifiez le nom ou la catégorie sélectionnée.',
          )
        else
          CatalogProductBrowser(
            key: ValueKey((categoryId, search.text.trim().toLowerCase())),
            products: filteredProducts,
            stockProducts: widget.products,
            groupSubtitle: inventory.depotLabel,
            categories: widget.categories,
            catalogFamilies: widget.catalogFamilies,
            showEmptyCategories: !hasFilters,
            buildProducts: (products) => LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 400;
                const spacing = 12.0;
                final cardWidth = compact
                    ? (constraints.maxWidth - spacing) / 2
                    : 180.0;
                return Wrap(
                  spacing: compact ? spacing : 14,
                  runSpacing: compact ? spacing : 14,
                  children: products
                      .map(
                        (product) => SizedBox(
                          width: cardWidth,
                          child: ProductCard(
                            product: product,
                            quantity: inventory.quantity(
                              product.id,
                              widget.stock,
                            ),
                            onTap: () => Navigator.of(context).push(
                              PageRouteBuilder<void>(
                                pageBuilder:
                                    (context, animation, secondaryAnimation) =>
                                        ProductDetailsPage(
                                          product: product,
                                          stockPieces: widget.stock(product.id),
                                          allProducts: widget.products,
                                          stock: widget.stock,
                                          categories: widget.categories,
                                          depots: widget.depots,
                                          depotStock: widget.depotStock,
                                          canEdit: widget.canEdit,
                                          onAddStock: widget.onAddStock,
                                          onEditProduct: widget.onEditProduct,
                                        ),
                                transitionsBuilder:
                                    (
                                      context,
                                      animation,
                                      secondaryAnimation,
                                      child,
                                    ) => FadeTransition(
                                      opacity: animation,
                                      child: ScaleTransition(
                                        scale: Tween<double>(begin: .92, end: 1)
                                            .animate(
                                              CurvedAnimation(
                                                parent: animation,
                                                curve: Curves.easeOutCubic,
                                              ),
                                            ),
                                        child: child,
                                      ),
                                    ),
                              ),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
          ),
      ],
    ),
  );
}

class ProductCard extends StatelessWidget {
  const ProductCard({
    super.key,
    required this.product,
    required this.onTap,
    this.quantity,
  });
  final Product product;
  final VoidCallback onTap;
  final int? quantity;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(28),
    child: Glass(
      padding: const EdgeInsets.all(10),
      child: AspectRatio(
        aspectRatio: .92,
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: Hero(
                  tag: 'product-image-${product.id}',
                  child: ProductImage(
                    product: product,
                    height: 124,
                    square: true,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              product.displayReference,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 3),
            Text(
              productSpecification(product),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _atelierMuted(context), fontSize: 12),
            ),
            if (quantity case final amount?)
              Text(
                productQuantityLabel(product, amount),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class ProductImage extends StatelessWidget {
  const ProductImage({
    super.key,
    required this.product,
    required this.height,
    this.square = false,
  });
  final Product product;
  final double height;
  final bool square;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final thumbnail = _CatalogThumbnail(
      bytes: product.image,
      placeholder: SizedBox.expand(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [scheme.primaryContainer, scheme.surface],
            ),
          ),
          child: Icon(Icons.layers_rounded, color: scheme.primary, size: 44),
        ),
      ),
    );
    return square
        ? ConstrainedBox(
            constraints: BoxConstraints(maxWidth: height, maxHeight: height),
            child: AspectRatio(aspectRatio: 1, child: thumbnail),
          )
        : SizedBox(height: height, width: double.infinity, child: thumbnail);
  }
}

class CategoryImage extends StatelessWidget {
  const CategoryImage({super.key, required this.category, required this.size});
  final ProductCategory category;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: _CatalogThumbnail(
      bytes: category.image,
      placeholder: _AtelierIcon(_WorkspaceIcons.categories, size: size),
    ),
  );
}

class ProductDetailsPage extends StatelessWidget {
  const ProductDetailsPage({
    super.key,
    required this.product,
    required this.stockPieces,
    required this.allProducts,
    required this.stock,
    required this.categories,
    required this.depots,
    required this.depotStock,
    required this.canEdit,
    required this.onAddStock,
    this.onEditProduct,
  });
  final Product product;
  final int stockPieces;
  final List<Product> allProducts;
  final int Function(String) stock;
  final List<ProductCategory> categories;
  final List<Depot> depots;
  final int Function(String, String) depotStock;
  final bool canEdit;
  final ValueChanged<Product> onAddStock;
  final ValueChanged<Product>? onEditProduct;

  @override
  Widget build(BuildContext context) {
    final derivedProducts = allProducts
        .where((item) => item.parentProductId == product.id)
        .toList();
    // A template represents the sum of the sizes manufactured from it. Its
    // own row is only a recipe, so it must not inflate the displayed total.
    final hasMontages = derivedProducts.any((item) => item.isTubeMontage);
    final basePieces = derivedProducts.isEmpty || hasMontages ? stockPieces : 0;
    double unitsInMetres(Product item) =>
        item.isTubeMontage || item.catalogType?.supportsMontages == true
        ? item.width
        : item.lengthMeters;
    final displayedStock = derivedProducts.fold<int>(
      basePieces,
      (total, item) => total + stock(item.id),
    );
    final stockMeters = derivedProducts.fold<double>(
      basePieces * unitsInMetres(product),
      (total, item) => total + stock(item.id) * unitsInMetres(item),
    );
    final stockKilograms = derivedProducts.fold<double>(
      basePieces * product.kilogramsPerPiece,
      (total, item) => total + stock(item.id) * item.kilogramsPerPiece,
    );
    final depotRows = depots
        .map((depot) {
          final pieces = derivedProducts.fold<int>(
            derivedProducts.isEmpty || hasMontages
                ? depotStock(product.id, depot.id)
                : 0,
            (total, item) => total + depotStock(item.id, depot.id),
          );
          return (depot: depot, pieces: pieces);
        })
        .where((row) => row.pieces > 0)
        .toList();

    void openProduct(Product item) => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProductDetailsPage(
          product: item,
          stockPieces: stock(item.id),
          allProducts: allProducts,
          stock: stock,
          categories: categories,
          depots: depots,
          depotStock: depotStock,
          canEdit: canEdit,
          onAddStock: onAddStock,
          onEditProduct: onEditProduct,
        ),
      ),
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Aura(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 18, 8),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        product.name,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 42),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: Glass(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(
                              child: Hero(
                                tag: 'product-image-${product.id}',
                                child: ProductImage(
                                  product: product,
                                  height: 190,
                                  square: true,
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            Text(
                              product.name,
                              style: const TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              product.typeLabel,
                              style: TextStyle(color: _atelierMuted(context)),
                            ),
                            if (product.reference.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              _InfoRow(
                                icon: Icons.tag_rounded,
                                label: 'Référence',
                                value: product.reference,
                              ),
                            ],
                            const SizedBox(height: 10),
                            if (!product.isDiameterBased &&
                                !product.isHose &&
                                !product.isOther)
                              _InfoRow(
                                icon: Icons.science_outlined,
                                label: 'Matière',
                                value: product.hasEnteredProductionDiameter
                                    ? product.material.label
                                    : '${product.material.label} · ${formatNumber(product.material.density)} kg/m³',
                              ),
                            const SizedBox(height: 20),
                            if (product.isOther) ...[
                              if (product.note case final note?)
                                _InfoRow(
                                  icon: Icons.notes_rounded,
                                  label: 'Note',
                                  value: note,
                                ),
                            ] else if (product.isDiameterOnly ||
                                product.hasEnteredProductionDiameter) ...[
                              if (product.hasEnteredProductionDiameter) ...[
                                _InfoRow(
                                  icon: Icons.straighten_rounded,
                                  label: 'Longueur',
                                  value: '${formatNumber(product.width)} m',
                                ),
                                _InfoRow(
                                  icon: Icons.open_in_full_rounded,
                                  label: 'Largeur',
                                  value:
                                      '${formatNumber(product.lengthInChosenUnit)} ${product.lengthUnit.label}',
                                ),
                              ],
                              _InfoRow(
                                icon: Icons.architecture_outlined,
                                label: 'Diamètre',
                                value:
                                    'Ø ${formatNumber(product.diameter ?? 0)} mm',
                              ),
                            ] else if (product.isDiameterBased) ...[
                              _InfoRow(
                                icon: Icons.architecture_outlined,
                                label: product.diameterIsExternal
                                    ? 'Diamètre extérieur saisi'
                                    : 'Diamètre intérieur saisi',
                                value:
                                    'Ø ${formatNumber(product.displayedDiameter ?? 0)} ${product.displayedDiameterUnit}',
                              ),
                              _InfoRow(
                                icon: Icons.open_in_full_rounded,
                                label: 'Diamètre extérieur',
                                value:
                                    'Ø ${formatNumber(product.outsideDiameter ?? 0)} cm',
                              ),
                              _InfoRow(
                                icon: Icons.close_fullscreen_rounded,
                                label: 'Diamètre intérieur',
                                value:
                                    'Ø ${formatNumber(product.insideDiameter ?? 0)} cm',
                              ),
                              _InfoRow(
                                icon: Icons.layers_outlined,
                                label: 'Épaisseur',
                                value: '${formatNumber(product.thickness)} mm',
                              ),
                            ] else if (product.isHose)
                              const _InfoRow(
                                icon: Icons.water_drop_outlined,
                                label: 'Unité de vente',
                                value: 'Mètre',
                              )
                            else ...[
                              _InfoRow(
                                icon: Icons.straighten_rounded,
                                label: 'Largeur',
                                value:
                                    '${formatNumber(product.lengthInChosenUnit)} ${product.lengthUnit.label} (${formatNumber(product.lengthMeters)} m)',
                              ),
                              _InfoRow(
                                icon: Icons.layers_outlined,
                                label: 'Épaisseur',
                                value: '${formatNumber(product.thickness)} mm',
                              ),
                              _InfoRow(
                                icon: Icons.close_fullscreen_rounded,
                                label: 'Diamètre intérieur calculé',
                                value:
                                    'Ø ${formatNumber(product.insideDiameter ?? 0)} cm',
                              ),
                              _InfoRow(
                                icon: Icons.open_in_full_rounded,
                                label: 'Diamètre extérieur calculé',
                                value:
                                    'Ø ${formatNumber(product.outsideDiameter ?? 0)} cm',
                              ),
                              _InfoRow(
                                icon: Icons.view_week_outlined,
                                label: 'Longueur',
                                value: '${formatNumber(product.width)} m',
                              ),
                            ],
                            const Divider(height: 28),
                            const Text(
                              'Stock disponible',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 10),
                            _InfoRow(
                              icon: _WorkspaceIcons.products,
                              label: 'Quantité',
                              value: productQuantityLabel(
                                product,
                                displayedStock,
                              ),
                            ),
                            if (!product.isDiameterBased &&
                                !product.isOther) ...[
                              _InfoRow(
                                icon: Icons.route_outlined,
                                label: 'Longueur totale',
                                value: '${formatNumber(stockMeters)} m',
                              ),
                              if (!product.isHose && product.thickness > 0)
                                _InfoRow(
                                  icon: Icons.scale_outlined,
                                  label: 'Poids estimé',
                                  value: formatWeight(stockKilograms),
                                ),
                            ],
                            const SizedBox(height: 14),
                            const Text(
                              'Répartition par dépôt',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (depotRows.isEmpty)
                              Text(
                                'Aucun stock dans les dépôts.',
                                style: TextStyle(color: _atelierMuted(context)),
                              ),
                            ...depotRows.map((row) {
                              return _InfoRow(
                                icon: _WorkspaceIcons.stock,
                                label: row.depot.name,
                                value: productQuantityLabel(
                                  product,
                                  row.pieces,
                                ),
                              );
                            }),
                            if (derivedProducts.isNotEmpty) ...[
                              const SizedBox(height: 22),
                              Text(
                                hasMontages
                                    ? 'Montages (${derivedProducts.length})'
                                    : 'Produits dérivés (${derivedProducts.length})',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                hasMontages
                                    ? 'Ouvrez un montage pour voir son stock par dépôt.'
                                    : 'Ces dimensions ne figurent pas dans la liste générale. Leur stock est inclus dans le total ci-dessus.',
                                style: TextStyle(
                                  color: _atelierMuted(context),
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 10),
                              ...derivedProducts.map(
                                (item) => Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: _DerivedProductTile(
                                    product: item,
                                    pieces: stock(item.id),
                                    onTap: () => openProduct(item),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            if (canEdit &&
                                onEditProduct != null &&
                                product.parentProductId == null) ...[
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: () {
                                    Navigator.pop(context);
                                    onEditProduct!(product);
                                  },
                                  icon: const Icon(Icons.edit_outlined),
                                  label: const Text('Modifier le produit'),
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            if (canEdit)
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: !product.canBePurchased
                                      ? null
                                      : () {
                                          Navigator.pop(context);
                                          onAddStock(product);
                                        },
                                  icon: const Icon(Icons.add_box_outlined),
                                  label: Text(
                                    !product.canBePurchased
                                        ? 'Ajout automatique par production'
                                        : 'Ajouter au stock',
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DerivedProductTile extends StatelessWidget {
  const _DerivedProductTile({
    required this.product,
    required this.pieces,
    required this.onTap,
  });
  final Product product;
  final int pieces;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Ink(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Theme.of(context).colorScheme.outline),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 46,
                height: 46,
                child: ProductImage(product: product, height: 46),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                product.displayReference,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              productQuantityLabel(product, pieces),
              style: const TextStyle(
                color: Color(0xFF15803D),
                fontWeight: FontWeight.w900,
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: _atelierMuted(context)),
          ],
        ),
      ),
    ),
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });
  final IconData icon;
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Icon(icon, color: const Color(0xFF7E22CE)),
        const SizedBox(width: 10),
        Expanded(child: Text(label)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w900)),
      ],
    ),
  );
}

class StockAddition {
  const StockAddition({
    this.id,
    required this.productId,
    required this.depotId,
    required this.pieces,
    required this.receiptNumber,
    required this.quantity,
    required this.unit,
    required this.images,
    this.supplierId,
    this.returnOfPurchaseId,
    required this.addedAt,
    this.operationDate,
    this.draft = true,
    this.transportCharge = TransportCharge.none,
    this.payments = const [],
  });
  final int? id;
  final String productId;
  final String depotId;
  final int pieces;
  final String receiptNumber;
  final String? supplierId;

  /// Set only for a supplier return. Its quantity is stored as a negative
  /// stock movement and is still validated through the normal workflow.
  final int? returnOfPurchaseId;
  final double quantity;
  final InventoryUnit unit;
  final List<Uint8List> images;
  final DateTime addedAt;
  final DateTime? operationDate;
  final bool draft;
  final TransportCharge transportCharge;
  final List<PaymentAllocation> payments;
}

class AnalyticsPage extends StatelessWidget {
  const AnalyticsPage({
    super.key,
    required this.products,
    required this.operations,
    required this.sales,
    required this.purchases,
    required this.stock,
  });

  final List<Product> products;
  final List<Operation> operations;
  final List<Sale> sales;
  final List<StockAddition> purchases;
  final int Function(String) stock;

  @override
  Widget build(BuildContext context) {
    final totalPieces = products.fold<int>(
      0,
      (total, product) => total + stock(product.id),
    );
    final available = products.where((product) => stock(product.id) > 0).length;
    final activeOperations = operations
        .where((operation) => operation.active)
        .length;
    final produced = operations
        .where((operation) => !operation.active && !operation.completionDraft)
        .fold<int>(
          0,
          (total, operation) => total + (operation.outputPieces ?? 0),
        );
    final sold = sales
        .where((sale) => !sale.draft)
        .fold<int>(0, (total, sale) => total + sale.pieces);
    final topProducts = [...products]
      ..sort((a, b) => stock(b.id).compareTo(stock(a.id)));

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Aura(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 22, 16),
                child: Row(
                  children: [
                    const _AtelierBackButton(),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Analyses',
                        style: TextStyle(
                          color: _atelierForeground(context),
                          fontSize: 23,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Page(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Glass(
                        radius: 28,
                        padding: const EdgeInsets.all(20),
                        accent: AppPalette.secondary,
                        frosted: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                _AtelierIcon(
                                  Icons.insights_rounded,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .secondary,
                                ),
                                const Spacer(),
                                Text(
                                  '$available produits disponibles',
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .secondary,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            Text(
                              'Vue d’ensemble de l’atelier',
                              style: TextStyle(
                                color: _atelierForeground(context),
                                fontSize: 23,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '$totalPieces unités actuellement suivies dans le stock.',
                              style: TextStyle(color: _atelierMuted(context)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          const spacing = 12.0;
                          final metricWidth =
                              (constraints.maxWidth - spacing) / 2;
                          return Wrap(
                            spacing: spacing,
                            runSpacing: spacing,
                            children: [
                              _AnalyticsMetric(
                                width: metricWidth,
                                icon: _WorkspaceIcons.products,
                                value: '$totalPieces',
                                label: 'Unités en stock',
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              _AnalyticsMetric(
                                width: metricWidth,
                                icon: _WorkspaceIcons.machines,
                                value: '$produced',
                                label: 'Unités produites',
                                color: AppPalette.mint,
                              ),
                              _AnalyticsMetric(
                                width: metricWidth,
                                icon: _WorkspaceIcons.sale,
                                value: '$sold',
                                label: 'Unités vendues',
                                color: AppPalette.coral,
                              ),
                              _AnalyticsMetric(
                                width: metricWidth,
                                icon: Icons.play_circle_outline_rounded,
                                value: '$activeOperations',
                                label: 'Opérations en cours',
                                color: Theme.of(context).colorScheme.secondary,
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 22),
                      _PurchaseSaleChart(purchases: purchases, sales: sales),
                      const SizedBox(height: 22),
                      const Text(
                        'Produits les plus disponibles',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (topProducts.isEmpty)
                        const Empty(
                          icon: _WorkspaceIcons.analytics,
                          title: 'Pas encore de données',
                          detail: 'Ajoutez des produits et du stock pour voir les analyses.',
                        )
                      else
                        Glass(
                          child: Column(
                            children: topProducts.take(5).map((product) {
                              final quantity = stock(product.id);
                              return ListTile(
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: 42,
                                    height: 42,
                                    child: ProductImage(
                                      product: product,
                                      height: 42,
                                    ),
                                  ),
                                ),
                                title: Text(
                                  product.displayReference,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                subtitle: Text(product.typeLabel),
                                trailing: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color:
                                        (quantity > 0
                                                ? AppPalette.mint
                                                : AppPalette.coral)
                                            .withValues(alpha: .16),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Text(
                                    productQuantityLabel(product, quantity),
                                    style: TextStyle(
                                      color: quantity > 0
                                          ? _atelierSuccess(context)
                                          : Theme.of(context).colorScheme.error,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PurchaseSaleChart extends StatelessWidget {
  const _PurchaseSaleChart({required this.purchases, required this.sales});

  final List<StockAddition> purchases;
  final List<Sale> sales;

  static const _monthLabels = [
    'Jan',
    'Fév',
    'Mar',
    'Avr',
    'Mai',
    'Juin',
    'Juil',
    'Août',
    'Sep',
    'Oct',
    'Nov',
    'Déc',
  ];

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final scheme = Theme.of(context).colorScheme;
    final months = List.generate(
      6,
      (index) => DateTime(today.year, today.month - 5 + index),
    );
    final purchaseValues = months
        .map(
          (month) => purchases
              .where(
                (item) =>
                    !item.draft &&
                    item.addedAt.year == month.year &&
                    item.addedAt.month == month.month,
              )
              .fold<int>(0, (total, item) => total + item.pieces),
        )
        .toList();
    final saleValues = months
        .map(
          (month) => sales
              .where(
                (item) =>
                    !item.draft &&
                    item.createdAt.year == month.year &&
                    item.createdAt.month == month.month,
              )
              .fold<int>(0, (total, item) => total + item.pieces),
        )
        .toList();
    final purchasesTotal = purchaseValues.fold<int>(
      0,
      (total, value) => total + value,
    );
    final salesTotal = saleValues.fold<int>(0, (total, value) => total + value);

    return Glass(
      padding: const EdgeInsets.fromLTRB(15, 15, 15, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Achats et ventes',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 3),
          Text(
            'Comparaison mensuelle des unités validées — 6 derniers mois.',
            style: TextStyle(color: _atelierMuted(context), fontSize: 12),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _ChartLegend(
                color: const Color(0xFFFF5F7E),
                label: 'Achats · $purchasesTotal unités',
              ),
              _ChartLegend(
                color: const Color(0xFF25A97D),
                label: 'Ventes · $salesTotal unités',
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (purchasesTotal == 0 && salesTotal == 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'Aucun achat ou vente validé sur cette période',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
            )
          else
            SizedBox(
              height: 210,
              width: double.infinity,
              child: CustomPaint(
                painter: _PurchaseSalePainter(
                  purchaseValues: purchaseValues,
                  saleValues: saleValues,
                  labelStyle: DefaultTextStyle.of(context).style.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                  gridColor: scheme.outline.withValues(alpha: .32),
                  labels: months
                      .map((month) => _monthLabels[month.month - 1])
                      .toList(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text(
        label,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
      ),
    ],
  );
}

class _PurchaseSalePainter extends CustomPainter {
  const _PurchaseSalePainter({
    required this.purchaseValues,
    required this.saleValues,
    required this.labels,
    required this.labelStyle,
    required this.gridColor,
  });

  final List<int> purchaseValues;
  final List<int> saleValues;
  final List<String> labels;
  final TextStyle labelStyle;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 7.0;
    const right = 7.0;
    const top = 10.0;
    const bottom = 28.0;
    final chartHeight = size.height - top - bottom;
    final baseline = size.height - bottom;
    final count = labels.length;
    final width = size.width - left - right;
    var highest = 0;
    for (final value in [...purchaseValues, ...saleValues]) {
      if (value > highest) highest = value;
    }
    final scale = highest == 0 ? 1.0 : highest.toDouble();

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var step = 0; step <= 4; step++) {
      final y = top + chartHeight * step / 4;
      canvas.drawLine(
        Offset(left, y),
        Offset(size.width - right, y),
        gridPaint,
      );
    }
    if (highest > 0) {
      _drawSeries(
        canvas: canvas,
        values: purchaseValues,
        color: const Color(0xFFFF5F7E),
        left: left,
        width: width,
        baseline: baseline,
        chartHeight: chartHeight,
        scale: scale,
      );
      _drawSeries(
        canvas: canvas,
        values: saleValues,
        color: const Color(0xFF25A97D),
        left: left,
        width: width,
        baseline: baseline,
        chartHeight: chartHeight,
        scale: scale,
      );
    }
    for (var index = 0; index < count; index++) {
      final x = count == 1
          ? size.width / 2
          : left + width * index / (count - 1);
      final text = TextPainter(
        text: TextSpan(text: labels[index], style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final textX = (x - text.width / 2)
          .clamp(0.0, max(0.0, size.width - text.width))
          .toDouble();
      text.paint(canvas, Offset(textX, baseline + 9));
      text.dispose();
    }
  }

  void _drawSeries({
    required Canvas canvas,
    required List<int> values,
    required Color color,
    required double left,
    required double width,
    required double baseline,
    required double chartHeight,
    required double scale,
  }) {
    Offset pointAt(int index) => Offset(
      values.length == 1
          ? left + width / 2
          : left + width * index / (values.length - 1),
      baseline - values[index] / scale * chartHeight,
    );
    final points = List.generate(values.length, pointAt);
    final area = Path()
      ..moveTo(points.first.dx, baseline)
      ..lineTo(points.first.dx, points.first.dy);
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (var index = 1; index < points.length; index++) {
      final previous = points[index - 1];
      final current = points[index];
      final middleX = (previous.dx + current.dx) / 2;
      line.quadraticBezierTo(
        previous.dx,
        previous.dy,
        middleX,
        (previous.dy + current.dy) / 2,
      );
      area.quadraticBezierTo(
        previous.dx,
        previous.dy,
        middleX,
        (previous.dy + current.dy) / 2,
      );
    }
    line.lineTo(points.last.dx, points.last.dy);
    area
      ..lineTo(points.last.dx, points.last.dy)
      ..lineTo(points.last.dx, baseline)
      ..close();
    canvas.drawPath(area, Paint()..color = color.withValues(alpha: .16));
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    final dotPaint = Paint()..color = color;
    for (final point in points) {
      canvas.drawCircle(point, 4.5, Paint()..color = Colors.white);
      canvas.drawCircle(point, 3, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PurchaseSalePainter oldDelegate) =>
      oldDelegate.purchaseValues != purchaseValues ||
      oldDelegate.saleValues != saleValues ||
      oldDelegate.labels != labels ||
      oldDelegate.labelStyle != labelStyle ||
      oldDelegate.gridColor != gridColor;
}

class _AnalyticsMetric extends StatelessWidget {
  const _AnalyticsMetric({
    required this.width,
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
  });

  final double width;
  final IconData icon;
  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Glass(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: .14),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color),
          ),
          const SizedBox(height: 14),
          Text(
            value,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(color: _atelierMuted(context), fontSize: 12),
          ),
        ],
      ),
    ),
  );
}

class StockPage extends StatelessWidget {
  const StockPage({
    super.key,
    required this.products,
    required this.categories,
    this.catalogFamilies = const [],
    required this.stock,
    required this.draftCount,
    required this.canEdit,
    required this.onPurchase,
    required this.onSale,
    required this.onOpenDepots,
    required this.onOpenRecords,
    required this.onOpenPayments,
    this.onOpenPartners,
    this.onConsume,
    this.onCompleteCaptures,
  });
  final List<Product> products;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final int Function(String) stock;
  final int draftCount;
  final bool canEdit;
  final VoidCallback onPurchase;
  final VoidCallback onSale;
  final VoidCallback onOpenDepots;
  final VoidCallback onOpenRecords;
  final VoidCallback onOpenPayments;
  final VoidCallback? onOpenPartners;
  final VoidCallback? onConsume;
  final VoidCallback? onCompleteCaptures;
  @override
  Widget build(BuildContext context) {
    final muted = _atelierMuted(context);
    final availableProducts = products
        .where((product) => stock(product.id) > 0)
        .length;
    final totalPieces = products.fold<int>(
      0,
      (total, product) => total + stock(product.id),
    );

    return Page(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Glass(
            padding: const EdgeInsets.all(18),
            radius: 28,
            accent: AppPalette.primary,
            frosted: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const _AtelierIcon(_WorkspaceIcons.stock, size: 42),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Inventaire',
                            style: TextStyle(
                              fontSize: 23,
                              letterSpacing: -.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '$availableProducts disponibles sur ${products.length}',
                            style: TextStyle(color: muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 17),
                const Divider(height: 1),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _StockMetric(
                      value: '$totalPieces',
                      label: 'Unités en stock',
                    ),
                    _StockMetric(value: '$draftCount', label: 'En attente'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (onCompleteCaptures case final openCaptures?) ...[
            OutlinedButton.icon(
              onPressed: openCaptures,
              icon: const Icon(PhosphorIconsRegular.camera),
              label: const Text('Opérations à compléter'),
            ),
            const SizedBox(height: 14),
          ],
          if (canEdit) ...[
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Actions rapides',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final compact = onConsume != null && constraints.maxWidth < 550;
                final actions = [
                  _StockActionButton(
                    icon: _WorkspaceIcons.purchase,
                    title: 'Nouvel achat',
                    subtitle: 'Entrée de stock',
                    accent: AppPalette.primary,
                    compact: compact,
                    onTap: onPurchase,
                  ),
                  _StockActionButton(
                    icon: _WorkspaceIcons.sale,
                    title: 'Nouvelle vente',
                    subtitle: 'Sortie de stock',
                    accent: AppPalette.secondary,
                    compact: compact,
                    onTap: onSale,
                  ),
                  if (onConsume case final consume?)
                    _StockActionButton(
                      icon: _consumptionIcon,
                      title: compact ? 'Consommer' : 'Consommation interne',
                      subtitle: 'Utilisation en atelier',
                      accent: AppPalette.mint,
                      compact: compact,
                      onTap: consume,
                    ),
                ];
                const gap = 12.0;
                final columns = constraints.maxWidth >= 266
                    ? actions.length
                    : 2;
                final width =
                    (constraints.maxWidth - (columns - 1) * gap) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final action in actions)
                      SizedBox(width: width, child: action),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),
          ],
          Row(
            children: [
              Expanded(
                child: _StockSecondaryAction(
                  icon: _WorkspaceIcons.stock,
                  label: 'Dépôts',
                  color: AppPalette.mint,
                  onTap: onOpenDepots,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StockSecondaryAction(
                  icon: _WorkspaceIcons.registers,
                  label: 'Registres',
                  color: Theme.of(context).colorScheme.secondary,
                  onTap: onOpenRecords,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _StockSecondaryAction(
            icon: _WorkspaceIcons.payments,
            label: 'Paiements',
            color: Theme.of(context).colorScheme.primary,
            onTap: onOpenPayments,
          ),
          if (onOpenPartners case final openPartners?) ...[
            const SizedBox(height: 12),
            _StockSecondaryAction(
              icon: PhosphorIconsRegular.addressBook,
              label: 'Fournisseurs et clients',
              color: Theme.of(context).colorScheme.primary,
              onTap: openPartners,
            ),
          ],
          if (draftCount > 0) ...[
            const SizedBox(height: 14),
            Glass(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: const BoxDecoration(
                      color: Color(0xFF3A3215),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.edit_note_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      '$draftCount brouillon(s) attendent votre validation.',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Disponibilité des produits',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
            ),
          ),
          const SizedBox(height: 10),
          CatalogProductBrowser(
            products: products,
            groupSubtitle: _CatalogStockTotals(products, stock).label,
            categories: categories,
            catalogFamilies: catalogFamilies,
            buildProducts: (items) => Column(
              children: [
                for (final product in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _StockProductTile(
                      product: product,
                      pieces: stock(product.id),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class TransactionPaymentsPage extends StatefulWidget {
  const TransactionPaymentsPage({
    super.key,
    required this.payments,
    required this.sales,
    required this.purchases,
    required this.products,
    required this.clients,
    required this.suppliers,
    required this.competitors,
    required this.depotName,
    this.onOpenAttachments,
  });
  final OpenTransactionPhotos? onOpenAttachments;
  final List<TransactionPayment> payments;
  final List<Sale> sales;
  final List<StockAddition> purchases;
  final List<Product> products;
  final List<Client> clients;
  final List<Supplier> suppliers;
  final List<Competitor> competitors;
  final String Function(String id) depotName;

  @override
  State<TransactionPaymentsPage> createState() =>
      _TransactionPaymentsPageState();
}

class _TransactionPaymentsPageState extends State<TransactionPaymentsPage> {
  PaymentSource? selectedSource;
  var showSales = true;

  double totalFor(PaymentSource source) => widget.payments
      .where((payment) => payment.source == source)
      .fold(0, (total, payment) => total + payment.amount);

  Sale? saleFor(String? id) {
    for (final sale in widget.sales) {
      if (sale.id == id) return sale;
    }
    return null;
  }

  StockAddition? purchaseFor(int? id) {
    for (final purchase in widget.purchases) {
      if (purchase.id == id) return purchase;
    }
    return null;
  }

  Product? productFor(String id) {
    for (final product in widget.products) {
      if (product.id == id) return product;
    }
    return null;
  }

  String clientName(String id) {
    for (final client in widget.clients) {
      if (client.id == id) {
        return client.company.isEmpty ? client.name : client.company;
      }
    }
    return 'Client inconnu';
  }

  String supplierName(String? id) {
    for (final supplier in widget.suppliers) {
      if (supplier.id == id) {
        return supplier.company.isEmpty ? supplier.name : supplier.company;
      }
    }
    return 'Fournisseur inconnu';
  }

  String competitorName(String? id) {
    for (final competitor in widget.competitors) {
      if (competitor.id == id) return competitor.name;
    }
    return 'Compétiteur';
  }

  void showDetails(TransactionPayment payment) {
    final sale = saleFor(payment.saleId);
    final purchase = purchaseFor(payment.stockAdditionId);
    final bool isSale;
    final String productId;
    final String partner;
    final String depotId;
    final double quantity;
    final InventoryUnit unit;
    final TransportCharge transport;
    final DateTime date;
    final DateTime? operationDate;
    final bool draft;
    final String? receiptNumber;
    if (sale != null) {
      isSale = true;
      productId = sale.productId;
      partner = clientName(sale.clientId);
      depotId = sale.depotId;
      quantity = sale.quantity;
      unit = sale.unit;
      transport = sale.transportCharge;
      date = sale.createdAt;
      operationDate = sale.operationDate;
      draft = sale.draft;
      receiptNumber = null;
    } else if (purchase != null) {
      isSale = false;
      productId = purchase.productId;
      partner = supplierName(purchase.supplierId);
      depotId = purchase.depotId;
      quantity = purchase.quantity;
      unit = purchase.unit;
      transport = purchase.transportCharge;
      date = purchase.addedAt;
      operationDate = purchase.operationDate;
      draft = purchase.draft;
      receiptNumber = purchase.receiptNumber;
    } else {
      return;
    }
    final product = productFor(productId);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isSale ? 'Détails de la vente' : 'Détails de l’achat'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PaymentDetail(
                label: 'Produit',
                value: product?.displayReference ?? 'Produit supprimé',
              ),
              _PaymentDetail(
                label: isSale ? 'Client' : 'Fournisseur',
                value: partner,
              ),
              _PaymentDetail(label: 'Dépôt', value: widget.depotName(depotId)),
              _PaymentDetail(
                label: 'Quantité',
                value: formatQuantity(quantity, unit),
              ),
              _PaymentDetail(label: 'Transport', value: transport.label),
              _PaymentDetail(
                label: 'Date de l’opération',
                value: _operationDayText(operationDate),
              ),
              _PaymentDetail(label: 'Date de création', value: dateText(date)),
              _PaymentDetail(
                label: 'Statut',
                value: draft ? 'Brouillon à valider' : 'Validé',
              ),
              if (!isSale)
                _PaymentDetail(
                  label: 'N° de bon',
                  value: receiptNumber == null || receiptNumber.isEmpty
                      ? 'Non renseigné'
                      : receiptNumber,
                ),
              if (widget.onOpenAttachments case final open?)
                OutlinedButton.icon(
                  onPressed: () => open(
                    context,
                    isSale,
                    sale?.id ?? purchase?.id?.toString(),
                    sale?.images ?? purchase?.images ?? const [],
                  ),
                  icon: const Icon(PhosphorIconsRegular.images),
                  label: const Text('Photos jointes'),
                ),
              _PaymentDetail(
                label: 'Source de paiement',
                value: payment.source.label,
              ),
              if (payment.source == PaymentSource.competitor)
                _PaymentDetail(
                  label: 'Compétiteur',
                  value: competitorName(payment.competitorId),
                ),
              _PaymentDetail(label: 'Mode de paiement', value: payment.mode),
              _PaymentDetail(
                label: 'Montant',
                value: '${formatNumber(payment.amount)} DH',
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fermer'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = selectedSource == null
        ? const <TransactionPayment>[]
        : widget.payments
              .where(
                (payment) =>
                    payment.source == selectedSource &&
                    (showSales
                        ? payment.saleId != null
                        : payment.stockAdditionId != null),
              )
              .toList();
    return FormShell(
      title: selectedSource == null ? 'Paiements' : selectedSource!.label,
      icon: _WorkspaceIcons.payments,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (selectedSource == null) ...[
            Text(
              'Montants enregistrés par source de paiement.',
              style: TextStyle(color: _atelierMuted(context)),
            ),
            const SizedBox(height: 16),
            ...PaymentSource.values.map(
              (source) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _PaymentSourceCard(
                  source: source,
                  total: totalFor(source),
                  onTap: () => setState(() => selectedSource = source),
                ),
              ),
            ),
          ] else ...[
            TextButton.icon(
              onPressed: () => setState(() => selectedSource = null),
              icon: const Icon(Icons.arrow_back_rounded),
              label: const Text('Toutes les sources'),
            ),
            const SizedBox(height: 4),
            Glass(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Icon(
                    _WorkspaceIcons.payments,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Total : ${formatNumber(totalFor(selectedSource!))} DH',
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: true,
                  icon: Icon(_WorkspaceIcons.sale),
                  label: Text('Ventes'),
                ),
                ButtonSegment(
                  value: false,
                  icon: Icon(_WorkspaceIcons.purchase),
                  label: Text('Achats'),
                ),
              ],
              selected: {showSales},
              onSelectionChanged: (value) =>
                  setState(() => showSales = value.first),
            ),
            const SizedBox(height: 14),
            if (visible.isEmpty)
              const Glass(
                padding: EdgeInsets.all(20),
                child: Center(child: Text('Aucune opération pour ce choix.')),
              )
            else
              ...visible.map((payment) {
                final sale = saleFor(payment.saleId);
                final purchase = purchaseFor(payment.stockAdditionId);
                final productId = sale?.productId ?? purchase?.productId;
                final partner = sale != null
                    ? clientName(sale.clientId)
                    : supplierName(purchase?.supplierId);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => showDetails(payment),
                      child: Glass(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Icon(
                              sale != null
                                  ? _WorkspaceIcons.sale
                                  : _WorkspaceIcons.purchase,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    productId == null
                                        ? 'Opération supprimée'
                                        : productFor(productId)
                                                  ?.displayReference ??
                                              'Produit',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '$partner · ${dateText(payment.createdAt)}',
                                    style: TextStyle(
                                      color: _atelierMuted(context),
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    payment.mode,
                                    style: TextStyle(
                                      color: _atelierMuted(context),
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '${formatNumber(payment.amount)} DH',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }
}

class _PaymentSourceCard extends StatelessWidget {
  const _PaymentSourceCard({
    required this.source,
    required this.total,
    required this.onTap,
  });
  final PaymentSource source;
  final double total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: Glass(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: .14),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.payments_rounded,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                source.label,
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
            Text(
              '${formatNumber(total)} DH',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, color: _atelierMuted(context)),
          ],
        ),
      ),
    ),
  );
}

class _PaymentDetail extends StatelessWidget {
  const _PaymentDetail({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(color: _atelierMuted(context), fontSize: 12),
        ),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
      ],
    ),
  );
}

class _StockActionButton extends StatelessWidget {
  const _StockActionButton({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
    this.compact = false,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) => _LiquidTapTarget(
    radius: 22,
    accent: accent,
    onTap: onTap,
    child: Container(
      constraints: BoxConstraints(minHeight: compact ? 95 : 0),
      padding: EdgeInsets.all(compact ? 9 : 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AtelierIcon(icon, color: accent, size: compact ? 29 : 36),
          SizedBox(height: compact ? 8 : 12),
          Text(
            title,
            style: TextStyle(
              color: _atelierForeground(context),
              fontWeight: FontWeight.w800,
              fontSize: compact ? 12 : null,
            ),
          ),
          if (!compact) ...[
            const SizedBox(height: 3),
            Text(
              subtitle,
              style: TextStyle(color: _atelierMuted(context), fontSize: 11),
            ),
          ],
        ],
      ),
    ),
  );
}

class _StockMetric extends StatelessWidget {
  const _StockMetric({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              color: _atelierForeground(context),
              fontSize: 20,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              color: _atelierMuted(context),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );
}

class _StockSecondaryAction extends StatelessWidget {
  const _StockSecondaryAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent =
        scheme.brightness == Brightness.dark &&
            (color == AppPalette.primary || color == AppPalette.secondary)
        ? scheme.primary
        : color;
    return _LiquidTapTarget(
      radius: 20,
      accent: accent,
      onTap: onTap,
      child: SizedBox(
        height: 66,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .16),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: accent, size: 20),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _StockProductTile extends StatelessWidget {
  const _StockProductTile({required this.product, required this.pieces});
  final Product product;
  final int pieces;

  @override
  Widget build(BuildContext context) {
    final isEmpty = pieces <= 0;
    final subtitle =
        product.isHose || product.isDiameterBased || product.isOther
        ? productSpecification(product)
        : '${formatNumber(pieces * product.lengthMeters)} m · ${formatWeight(pieces * product.kilogramsPerPiece)}';

    return Glass(
      padding: const EdgeInsets.all(11),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              width: 58,
              height: 58,
              child: ProductImage(product: product, height: 58),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product.displayReference,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _atelierMuted(context), fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            constraints: const BoxConstraints(maxWidth: 82),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(
              color: isEmpty
                  ? const Color(0xFFFFEDF0)
                  : const Color(0xFFE8F8F4),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              productQuantityLabel(product, pieces),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isEmpty
                    ? const Color(0xFFD85B74)
                    : const Color(0xFF2A9B83),
                fontSize: 11,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

typedef OpenTransactionPhotos = void Function(
  BuildContext context,
  bool sale,
  String? id,
  List<Uint8List> images,
);

void _showTransactionPhotos(
  BuildContext context,
  Future<List<Uint8List>> photos,
) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Photos jointes'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 440),
        child: FutureBuilder<List<Uint8List>>(
          future: photos,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox(
                width: 180,
                height: 100,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.hasError) return const Text('Photos indisponibles.');
            final images = snapshot.data ?? const <Uint8List>[];
            if (images.isEmpty) return const Text('Aucune photo jointe.');
            return SizedBox(
              width: 600,
              height: min(420, MediaQuery.sizeOf(context).height * .52),
              child: ListView.separated(
                itemCount: images.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) => AspectRatio(
                  aspectRatio: 4 / 3,
                  child: InteractiveViewer(
                    child: Image.memory(
                      images[index],
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) =>
                          const Center(child: Text('Photo illisible.')),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    ),
  );
}

class StockRecordsPage extends StatefulWidget {
  const StockRecordsPage({
    super.key,
    required this.products,
    required this.additions,
    required this.sales,
    required this.transfers,
    required this.depots,
    required this.saleReturns,
    required this.suppliers,
    required this.clients,
    required this.depotName,
    required this.canReturn,
    required this.onReturn,
    required this.canReturnPurchase,
    required this.onReturnPurchase,
    this.onOpenAttachments,
    this.onOpenConsumptions,
  });

  final List<Product> products;
  final VoidCallback? onOpenConsumptions;
  final OpenTransactionPhotos? onOpenAttachments;
  final List<StockAddition> additions;
  final List<Sale> sales;
  final List<StockTransfer> transfers;
  final List<Depot> depots;
  final List<SaleReturn> saleReturns;
  final List<Supplier> suppliers;
  final List<Client> clients;
  final String Function(String) depotName;
  final bool canReturn;
  final Future<SaleReturn?> Function(Sale sale, int pieces) onReturn;
  final bool canReturnPurchase;
  final Future<StockAddition?> Function(StockAddition purchase, int pieces)
  onReturnPurchase;

  @override
  State<StockRecordsPage> createState() => _StockRecordsPageState();
}

enum _StockRecordSection { purchases, sales, transfers }

class _StockRecordsPageState extends State<StockRecordsPage> {
  _StockRecordSection section = _StockRecordSection.purchases;
  final activeFilters = <_StockRecordSection>{};
  Set<String> supplierFilter = {};
  Set<String> clientFilter = {};
  String? firstDepot;
  String? secondDepot;
  late List<SaleReturn> saleReturns;
  late List<StockAddition> additions;

  Widget? _recordActions({
    required bool sale,
    required String? id,
    required List<Uint8List> images,
    Widget? returnAction,
  }) {
    final open = widget.onOpenAttachments;
    if (open == null) return returnAction;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Voir les photos jointes',
          onPressed: () => open(context, sale, id, images),
          icon: const Icon(PhosphorIconsRegular.images),
        ),
        ?returnAction,
      ],
    );
  }

  Widget recordFilters() => switch (section) {
    _StockRecordSection.purchases => SearchChoiceField(
      label: 'Fournisseurs',
      options: _choices(
        widget.suppliers,
        (item) => item.id,
        (item) => _partnerLabel(item.name, item.company),
      ),
      selected: supplierFilter,
      multiple: true,
      onChanged: (ids) => setState(() => supplierFilter = ids),
    ),
    _StockRecordSection.sales => SearchChoiceField(
      label: 'Clients',
      options: _choices(
        widget.clients,
        (item) => item.id,
        (item) => _partnerLabel(item.name, item.company),
      ),
      selected: clientFilter,
      multiple: true,
      onChanged: (ids) => setState(() => clientFilter = ids),
    ),
    _StockRecordSection.transfers => _TransferDepotFields(
      depots: widget.depots,
      first: firstDepot,
      second: secondDepot,
      onChanged: (first, second) => setState(() {
        firstDepot = first;
        secondDepot = second;
      }),
    ),
  };

  Widget _transferTile(StockTransfer item) {
    final itemProduct = product(item.productId);
    return ListTile(
      leading: const Icon(Icons.swap_horiz),
      title: Text(itemProduct?.displayReference ?? 'Produit'),
      subtitle: Text(
        '${widget.depotName(item.sourceDepotId)} → ${widget.depotName(item.destinationDepotId)}\n'
        '${dateText(item.createdAt)} · ${item.draft ? 'Brouillon' : 'Validé'}',
      ),
      isThreeLine: true,
      trailing: Text(
        itemProduct == null
            ? '${item.pieces} pièces'
            : productQuantityLabel(itemProduct, item.pieces),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    saleReturns = [...widget.saleReturns];
    additions = [...widget.additions];
  }

  Product? product(String id) {
    for (final item in widget.products) {
      if (item.id == id) return item;
    }
    return null;
  }

  Supplier? supplier(String? id) {
    for (final item in widget.suppliers) {
      if (item.id == id) return item;
    }
    return null;
  }

  Client? client(String id) {
    for (final item in widget.clients) {
      if (item.id == id) return item;
    }
    return null;
  }

  String supplierName(String? id) {
    final item = supplier(id);
    if (item == null) return 'Fournisseur non précisé';
    return item.company.isEmpty ? item.name : item.company;
  }

  String clientName(String id) {
    final item = client(id);
    if (item == null) return 'Client introuvable';
    return item.company.isEmpty ? item.name : item.company;
  }

  @override
  Widget build(BuildContext context) {
    final filtering = activeFilters.contains(section);
    final records = switch (section) {
      _StockRecordSection.purchases =>
        additions
            .where(
              (item) =>
                  !filtering ||
                  supplierFilter.isEmpty ||
                  supplierFilter.contains(item.supplierId),
            )
            .map(_purchaseTile)
            .toList(),
      _StockRecordSection.sales =>
        widget.sales
            .where(
              (item) =>
                  !filtering ||
                  clientFilter.isEmpty ||
                  clientFilter.contains(item.clientId),
            )
            .map(_saleTile)
            .toList(),
      _StockRecordSection.transfers =>
        widget.transfers
            .where(
              (item) =>
                  !filtering ||
                  transferMatchesDepots(item, firstDepot, secondDepot),
            )
            .map(_transferTile)
            .toList(),
    };
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Aura(
        child: SafeArea(
          child: Column(
            children: [
              SizedBox(
                height: 122,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 22, 20),
                  child: Row(
                    children: [
                      const _AtelierBackButton(),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Registres du stock',
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w900,
                                color: _atelierForeground(context),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Achats, ventes et transferts entre dépôts.',
                              style: TextStyle(color: _atelierMuted(context)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Page(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: SegmentedButton<_StockRecordSection>(
                          segments: const [
                            ButtonSegment(
                              value: _StockRecordSection.purchases,
                              label: Text('Achats'),
                            ),
                            ButtonSegment(
                              value: _StockRecordSection.sales,
                              label: Text('Ventes'),
                            ),
                            ButtonSegment(
                              value: _StockRecordSection.transfers,
                              label: Text('Transferts'),
                            ),
                          ],
                          selected: {section},
                          onSelectionChanged: (selection) =>
                              setState(() => section = selection.first),
                        ),
                      ),
                      if (widget.onOpenConsumptions case final open?)
                        Center(
                          child: TextButton.icon(
                            onPressed: open,
                            icon: const Icon(_consumptionIcon),
                            label: const Text('Consommations internes'),
                          ),
                        ),
                      CheckboxListTile(
                        value: filtering,
                        title: const Text('Filtrer cette section'),
                        onChanged: (enabled) => setState(() {
                          if (enabled == true) {
                            activeFilters.add(section);
                          } else {
                            activeFilters.remove(section);
                          }
                        }),
                      ),
                      if (filtering) recordFilters(),
                      const SizedBox(height: 12),
                      if (records.isEmpty)
                        const Empty(
                          icon: _WorkspaceIcons.registers,
                          title: 'Aucun enregistrement',
                          detail: 'Les enregistrements correspondant à cette section apparaîtront ici.',
                        )
                      else
                        Glass(child: Column(children: records)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  int returnedPurchasePieces(StockAddition purchase) => additions
      .where((item) => item.returnOfPurchaseId == purchase.id)
      .fold(0, (total, item) => total + item.pieces.abs());

  Future<void> _returnPurchase(StockAddition purchase) async {
    final maximum = purchase.pieces - returnedPurchasePieces(purchase);
    if (maximum <= 0) return;
    final pieces = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => _ReturnQuantityForm(
          title: 'Retour fournisseur',
          summary: product(purchase.productId)?.displayReference ?? 'Produit',
          maximum: maximum,
        ),
      ),
    );
    if (!mounted) return;
    if (pieces == null) return;
    final request = await widget.onReturnPurchase(purchase, pieces);
    if (mounted && request != null) {
      setState(() => additions = [request, ...additions]);
    }
  }

  Widget _purchaseTile(StockAddition addition) {
    final isReturn = addition.returnOfPurchaseId != null;
    final returnable =
        !isReturn &&
        !addition.draft &&
        addition.pieces - returnedPurchasePieces(addition) > 0;
    return ListTile(
      leading: Icon(
        isReturn
            ? Icons.assignment_return_outlined
            : Icons.add_circle_outline_rounded,
        color: isReturn ? const Color(0xFFB45309) : const Color(0xFF7E22CE),
      ),
      title: Text(
        isReturn
            ? '-${formatQuantity(addition.quantity.abs(), addition.unit)} retourné au fournisseur'
            : '+${formatQuantity(addition.quantity, addition.unit)} acheté',
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      subtitle: Text(
        '${product(addition.productId)?.displayReference ?? 'Produit'} · ${widget.depotName(addition.depotId)}\n'
        '${supplierName(addition.supplierId)} · ${addition.receiptNumber.isEmpty ? 'Sans n° de bon' : 'Bon n° ${addition.receiptNumber}'} · ${addition.draft ? 'Brouillon à valider' : 'Validé'}\n'
        '${isReturn ? dateText(addition.addedAt) : _transactionDatesText('Date de l’achat', addition.operationDate, addition.addedAt)}',
      ),
      isThreeLine: true,
      trailing: _recordActions(
        sale: false,
        id: addition.id?.toString(),
        images: addition.images,
        returnAction: widget.canReturnPurchase && returnable
            ? IconButton(
                tooltip: 'Retourner au fournisseur',
                onPressed: () => _returnPurchase(addition),
                icon: const Icon(
                  Icons.assignment_return_outlined,
                  color: Color(0xFFB45309),
                ),
              )
            : null,
      ),
    );
  }

  int returnedPieces(Sale sale) => saleReturns
      .where(
        (item) =>
            item.saleId == sale.id &&
            item.status != ReturnValidationStatus.rejected,
      )
      .fold(0, (total, item) => total + item.pieces);

  Future<void> _returnSale(Sale sale) async {
    final maximum = sale.pieces - returnedPieces(sale);
    if (maximum <= 0) return;
    final pieces = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => _ReturnQuantityForm(
          title: 'Retour client',
          summary: product(sale.productId)?.displayReference ?? 'Produit',
          maximum: maximum,
        ),
      ),
    );
    if (!mounted) return;
    if (pieces == null) return;
    final returnRequest = await widget.onReturn(sale, pieces);
    if (mounted && returnRequest != null) {
      setState(() => saleReturns = [returnRequest, ...saleReturns]);
    }
  }

  Widget _saleTile(Sale sale) {
    final approved = saleReturns
        .where(
          (item) =>
              item.saleId == sale.id &&
              item.status == ReturnValidationStatus.approved,
        )
        .fold(0, (total, item) => total + item.pieces);
    final pending = saleReturns
        .where(
          (item) =>
              item.saleId == sale.id &&
              item.status == ReturnValidationStatus.pending,
        )
        .fold(0, (total, item) => total + item.pieces);
    final remaining = sale.pieces - approved - pending;
    final canReturnSale = widget.canReturn && !sale.draft && remaining > 0;
    return ListTile(
      leading: const Icon(
        Icons.remove_circle_outline_rounded,
        color: Color(0xFFB91C1C),
      ),
      title: Text(
        '-${formatQuantity(sale.quantity, sale.unit)} vendu',
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      subtitle: Text(
        '${product(sale.productId)?.displayReference ?? 'Produit'} · ${widget.depotName(sale.depotId)}\n'
        '${clientName(sale.clientId)}\n'
        '${_transactionDatesText('Date de la vente', sale.operationDate, sale.createdAt)}'
        '${approved > 0 ? '\nRetour validé : ${product(sale.productId) == null ? approved : productQuantityLabel(product(sale.productId)!, approved)}' : ''}'
        '${pending > 0 ? '\nRetour en attente : ${product(sale.productId) == null ? pending : productQuantityLabel(product(sale.productId)!, pending)}' : ''}',
      ),
      isThreeLine: true,
      trailing: _recordActions(
        sale: true,
        id: sale.id,
        images: sale.images,
        returnAction: canReturnSale
            ? IconButton(
                tooltip: 'Retourner au stock',
                onPressed: () => _returnSale(sale),
                icon: const Icon(
                  Icons.assignment_return_rounded,
                  color: Color(0xFF15803D),
                ),
              )
            : null,
      ),
    );
  }
}

class DepotsPage extends StatelessWidget {
  const DepotsPage({
    super.key,
    required this.depots,
    required this.products,
    required this.categories,
    this.catalogFamilies = const [],
    required this.stock,
    required this.canEdit,
    required this.canTransfer,
    required this.onAdd,
    this.onEdit,
    this.productionChanges,
    this.workInProgress,
    required this.onTransfer,
  });
  final List<Depot> depots;
  final List<Product> products;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final int Function(String, String) stock;
  final bool canEdit;
  final bool canTransfer;
  final VoidCallback onAdd;
  final Future<Depot?> Function(Depot)? onEdit;
  final Listenable? productionChanges;
  final Widget Function(Depot)? workInProgress;
  final VoidCallback onTransfer;

  void _openDepot(BuildContext context, Depot depot) {
    var current = depot;
    final edit = onEdit;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => StatefulBuilder(
          builder: (context, refresh) {
            Widget details() => DepotDetailsPage(
              depot: current,
              products: products,
              categories: categories,
              catalogFamilies: catalogFamilies,
              stock: stock,
              workInProgress: current.type == DepotType.production
                  ? workInProgress?.call(current)
                  : null,
              onEdit: edit == null
                  ? null
                  : () async {
                      final updated = await edit(current);
                      if (updated != null && context.mounted) {
                        refresh(() => current = updated);
                      }
                    },
            );
            if (productionChanges case final changes?) {
              return ListenableBuilder(
                listenable: changes,
                builder: (_, _) => details(),
              );
            }
            return details();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The depot index is an inventory of locations, so empty depots remain
    // visible here. Product details apply their own stock > 0 filter.
    final visibleDepots = depots.toList();
    return Page(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHero(
            icon: _WorkspaceIcons.stock,
            title: 'Dépôts',
            subtitle: 'Consultez les emplacements et le stock disponible.',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canTransfer)
                  IconButton.filledTonal(
                    onPressed: onTransfer,
                    icon: const Icon(Icons.swap_horiz_rounded),
                    tooltip: 'Transférer le stock',
                  ),
                if (canTransfer && canEdit) const SizedBox(width: 8),
                if (canEdit)
                  IconButton.filled(
                    onPressed: onAdd,
                    icon: const Icon(Icons.add),
                    tooltip: 'Ajouter un dépôt',
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (visibleDepots.isEmpty)
            const Empty(
              icon: _WorkspaceIcons.stock,
              title: 'Aucun dépôt',
              detail: 'Ajoutez un dépôt pour commencer à organiser le stock.',
            )
          else
            LayoutBuilder(
              builder: (context, constraints) => Wrap(
                spacing: 14,
                runSpacing: 14,
                children: visibleDepots.map((depot) {
                  return SizedBox(
                    width: constraints.maxWidth < 540
                        ? constraints.maxWidth
                        : 250,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(24),
                      onTap: () => _openDepot(context, depot),
                      child: Glass(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                DepotImage(depot: depot, size: 62),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        depot.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                          fontSize: 17,
                                        ),
                                      ),
                                      if (depot.note case final note?
                                          when note.isNotEmpty)
                                        Tooltip(
                                          message: note,
                                          child: Text(
                                            note,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: _atelierMuted(context),
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      const SizedBox(height: 4),
                                      Text(
                                        (depot.type ?? DepotType.stock).label,
                                        style: TextStyle(
                                          color: _atelierMuted(context),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .surfaceContainerHigh,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.chevron_right_rounded,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }
}

class DepotDetailsPage extends StatelessWidget {
  const DepotDetailsPage({
    super.key,
    required this.depot,
    required this.products,
    required this.categories,
    this.catalogFamilies = const [],
    required this.stock,
    this.onEdit,
    this.workInProgress,
  });
  final Depot depot;
  final List<Product> products;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final int Function(String, String) stock;
  final VoidCallback? onEdit;
  final Widget? workInProgress;

  @override
  Widget build(BuildContext context) {
    final stored = products
        .where((product) => stock(product.id, depot.id) > 0)
        .toList();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Aura(
        child: SafeArea(
          child: Page(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back),
                ),
                Glass(
                  child: Row(
                    children: [
                      DepotImage(depot: depot, size: 82),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              depot.name,
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            Text((depot.type ?? DepotType.stock).label),
                            if (depot.note case final note?
                                when note.isNotEmpty)
                              Text(
                                note,
                                style: TextStyle(color: _atelierMuted(context)),
                              ),
                          ],
                        ),
                      ),
                      if (onEdit != null)
                        IconButton.filledTonal(
                          onPressed: onEdit,
                          icon: const Icon(Icons.edit_outlined),
                          tooltip: 'Modifier le dépôt',
                        ),
                    ],
                  ),
                ),
                ?workInProgress,
                const SizedBox(height: 18),
                const Text(
                  'Produits dans ce dépôt',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                if (stored.isEmpty)
                  const Empty(
                    icon: _WorkspaceIcons.products,
                    title: 'Aucun produit',
                    detail:
                        'Aucun stock n’est actuellement attribué à ce dépôt.',
                  )
                else
                  CatalogProductBrowser(
                    products: stored,
                    categories: categories,
                    catalogFamilies: catalogFamilies,
                    buildProducts: (items) => Glass(
                      child: Column(
                        children: items
                            .map(
                              (product) => ListTile(
                                leading: SizedBox(
                                  width: 48,
                                  child: ProductImage(
                                    product: product,
                                    height: 48,
                                  ),
                                ),
                                title: Text(
                                  product.displayReference,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                subtitle: Text(productSpecification(product)),
                                trailing: Text(
                                  productQuantityLabel(
                                    product,
                                    stock(product.id, depot.id),
                                  ),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DepotImage extends StatelessWidget {
  const DepotImage({super.key, required this.depot, required this.size});
  final Depot depot;
  final double size;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: SizedBox(
      width: size,
      height: size,
      child: depot.image == null
          ? const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFFDDD6FE), Color(0xFF6B21A8)],
                ),
              ),
              child: Icon(_WorkspaceIcons.stock, color: Colors.white),
            )
          : Image.memory(depot.image!, fit: BoxFit.cover),
    ),
  );
}

class MachinesPage extends StatelessWidget {
  const MachinesPage({
    super.key,
    required this.machines,
    required this.operations,
    required this.user,
    required this.userName,
    required this.categoryName,
    required this.productName,
    required this.hasActive,
    required this.onAdd,
    required this.onStart,
    required this.onFinish,
    required this.onManage,
    required this.pendingReviews,
    required this.onOpenReviews,
    this.showReviews = true,
    this.productionSection,
    this.productionMachineCount = 0,
    this.onConfigureOrders,
    this.onAddExternal,
    this.onProductionSettings,
    this.onCaptureOperation,
  });
  final List<FactoryMachine> machines;
  final List<Operation> operations;
  final AppUser user;
  final String Function(String) userName;
  final String Function(String) categoryName;
  final String Function(String) productName;
  final bool hasActive;
  final VoidCallback onAdd;
  final void Function(FactoryMachine, MachineUnit) onStart;
  final ValueChanged<Operation> onFinish;
  final ValueChanged<FactoryMachine> onManage;
  final int pendingReviews;
  final VoidCallback onOpenReviews;
  final bool showReviews;
  final Widget? productionSection;
  final int productionMachineCount;
  final ValueChanged<FactoryMachine>? onConfigureOrders;
  final VoidCallback? onAddExternal;
  final VoidCallback? onProductionSettings;
  final VoidCallback? onCaptureOperation;
  @override
  Widget build(BuildContext context) => Page(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHero(
          icon: _WorkspaceIcons.machines,
          title: 'Machines',
          subtitle:
              '${productionMachineCount + machines.where((machine) => !machine.temporary).length} machine(s) · ${machines.where((machine) => machine.temporary).length} travail(s) externe(s)',
        ),
        const SizedBox(height: 14),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (onCaptureOperation case final capture?)
                FilledButton.icon(
                  onPressed: capture,
                  icon: const Icon(PhosphorIconsRegular.camera),
                  label: const Text('Photographier une opération'),
                ),
              if (showReviews)
                Badge(
                  isLabelVisible: pendingReviews > 0,
                  label: Text('$pendingReviews'),
                  child: Tooltip(
                    message: pendingReviews == 0
                        ? 'Contrôles'
                        : '$pendingReviews contrôle(s) à vérifier',
                    child: OutlinedButton.icon(
                      onPressed: onOpenReviews,
                      icon: const Icon(_WorkspaceIcons.checks),
                      label: const Text('Contrôles'),
                    ),
                  ),
                ),
              if (onAddExternal case final addExternal?)
                IconButton(
                  tooltip: 'Ajouter un travail externe',
                  onPressed: addExternal,
                  icon: const Icon(Icons.local_shipping_outlined),
                ),
              if (onProductionSettings case final openSettings?)
                OutlinedButton.icon(
                  onPressed: openSettings,
                  icon: const Icon(PhosphorIconsRegular.gearSix),
                  label: const Text('Paramètres'),
                ),
              if (user.isAdmin)
                FilledButton.icon(
                  onPressed: onAdd,
                  icon: const Icon(Icons.add),
                  label: const Text('Ajouter'),
                ),
            ],
          ),
        ),
        if (productionSection case final production?) ...[
          const SizedBox(height: 12),
          production,
        ],
        const SizedBox(height: 14),
        if (hasActive)
          Glass(
            padding: const EdgeInsets.all(14),
            child: const Row(
              children: [
                Icon(Icons.engineering_rounded, color: Color(0xFF7E22CE)),
                SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Une opération est en cours. Terminez-la avant d’en démarrer une autre.',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 14),
        if (machines.isEmpty &&
            productionMachineCount == 0 &&
            !user.isMachineManager)
          const Empty(
            icon: _WorkspaceIcons.machines,
            title: 'Aucune machine',
            detail: 'Ajoutez une machine pour enregistrer la production.',
          )
        else if (machines.isNotEmpty)
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: machines
                .expand(
                  (m) => m.units.map((unit) {
                    final allowed =
                        user.isOperator && m.operatorIds.contains(user.id);
                    return SizedBox(
                      width: 330,
                      child: Glass(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!m.temporary && (unit.image ?? m.image) != null)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(17),
                                child: Image.memory(
                                  unit.image ?? m.image!,
                                  height: 130,
                                  width: double.infinity,
                                  fit: BoxFit.cover,
                                ),
                              )
                            else
                              Container(
                                height: 130,
                                width: double.infinity,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: m.temporary
                                      ? Theme.of(context)
                                            .colorScheme
                                            .tertiaryContainer
                                      : Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(17),
                                ),
                                child: Icon(
                                  m.temporary
                                      ? PhosphorIconsRegular.truck
                                      : _WorkspaceIcons.machines,
                                  size: 48,
                                  color: m.temporary
                                      ? Theme.of(context)
                                            .colorScheme
                                            .onTertiaryContainer
                                      : Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                ),
                              ),
                            const SizedBox(height: 10),
                            Text(
                              m.temporary
                                  ? '${m.name} · travail externe'
                                  : '${m.name} · exemplaire n°${unit.number}',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            Text(
                              m.temporary
                                  ? 'Fin prévue : ${m.deadline == null ? 'non définie' : dateText(m.deadline!)} · ${m.type == MachineType.roulage ? 'Roulage' : 'Standard'}'
                                  : 'Exemplaire ${unit.usable ? 'disponible' : 'indisponible'} · ${m.type == MachineType.roulage ? 'Roulage' : 'Standard'}',
                              style: TextStyle(color: _atelierMuted(context)),
                            ),
                            Text(
                              'Catégorie : ${categoryName(m.categoryId)}',
                              style: TextStyle(color: _atelierMuted(context)),
                            ),
                            Text(
                              'Produit fabriqué : ${productName(m.outputId)}',
                              style: TextStyle(
                                color: _atelierSuccess(context),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (m.temporary) ...[
                              Text(
                                'Matière envoyée : ${productName(m.temporaryInputProductId ?? '')} · ${m.temporaryInputPieces ?? 0} pièce(s)',
                                maxLines: 2,
                              ),
                              Text(
                                'Quantité attendue : ${m.plannedPieces ?? 0}${m.hopperPieces == null ? ' pièces' : ' cadous · ${m.hopperPieces} tôle(s)/cadous'}',
                                maxLines: 2,
                              ),
                            ] else
                              Text(
                                'Responsable : ${m.operatorIds.map(userName).join(', ')}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            const SizedBox(height: 12),
                            if (m.temporary)
                              const Text(
                                'À la validation : matière déduite et production ajoutée au stock.',
                                style: TextStyle(
                                  color: Color(0xFFB45309),
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            else if (allowed && unit.usable)
                              FilledButton.icon(
                                onPressed: hasActive
                                    ? null
                                    : () => onStart(m, unit),
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: const Text('Démarrer'),
                              )
                            else if (allowed)
                              const Text(
                                'Cet exemplaire est indisponible',
                                style: TextStyle(
                                  color: Color(0xFFB45309),
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            else
                              Text(
                                'Accès réservé à l’opérateur assigné',
                                style: TextStyle(
                                  color: _atelierMuted(context),
                                  fontSize: 12,
                                ),
                              ),
                            if (user.canWritePage(AppPage.machines) &&
                                !m.temporary)
                              TextButton.icon(
                                onPressed: () => onManage(m),
                                icon: const Icon(Icons.build_circle_outlined),
                                label: const Text('Gérer les exemplaires'),
                              ),
                            if (!m.temporary && onConfigureOrders != null)
                              TextButton.icon(
                                onPressed: () => onConfigureOrders!(m),
                                icon: const Icon(Icons.assignment_outlined),
                                label: const Text('Configurer la production'),
                              ),
                          ],
                        ),
                      ),
                    );
                  }),
                )
                .toList(),
          ),
        const SizedBox(height: 24),
        if (operations.isNotEmpty)
          const Text(
            'Suivi des opérations',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
        const SizedBox(height: 8),
        if (operations.isNotEmpty)
          Glass(
            child: Column(
              children: operations.reversed.map((op) {
                final mine = op.operatorId == user.id;
                return ListTile(
                  leading: Icon(
                    op.active
                        ? Icons.play_circle_fill_rounded
                        : op.completionDraft
                        ? Icons.edit_note_rounded
                        : op.needsReview
                        ? Icons.warning_amber_rounded
                        : Icons.verified_rounded,
                    color: op.active
                        ? const Color(0xFF9333EA)
                        : op.completionDraft
                        ? const Color(0xFFF59E0B)
                        : op.needsReview
                        ? const Color(0xFFB45309)
                        : const Color(0xFF15803D),
                  ),
                  title: Text(
                    op.externalProduction
                        ? 'Travail externe temporaire'
                        : op.active
                        ? 'Opération en cours'
                        : op.completionDraft
                        ? 'Brouillon à valider'
                        : op.needsReview
                        ? 'Contrôle requis'
                        : 'Opération terminée',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    op.externalProduction
                        ? 'À ajouter au stock après validation'
                        : '${userName(op.operatorId)} · début ${dateText(op.startedAt)}',
                  ),
                  trailing: op.active && mine
                      ? FilledButton(
                          onPressed: () => onFinish(op),
                          child: const Text('Terminer'),
                        )
                      : Text(
                          op.active
                              ? 'En cours'
                              : op.completionDraft
                              ? 'En attente de validation'
                              : op.hopperPieces == null
                              ? '${op.outputPieces} pièces'
                              : '${op.outputPieces} cadous',
                        ),
                );
              }).toList(),
            ),
          ),
      ],
    ),
  );
}

class CategoryForm extends StatefulWidget {
  const CategoryForm({super.key, this.initial});
  final ProductCategory? initial;
  @override
  State<CategoryForm> createState() => _CategoryFormState();
}

class _CategoryFormState extends State<CategoryForm> {
  final name = TextEditingController();
  Uint8List? image;
  @override
  void initState() {
    super.initState();
    name.text = widget.initial?.name ?? '';
    if (widget.initial != null && widget.initial!.image.isNotEmpty) {
      image = widget.initial!.image;
    }
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> pickImage() async {
    final photo = await _pickWorkshopPhoto(context, ImageSource.gallery);
    if (photo != null && mounted) setState(() => image = photo);
  }

  void save() {
    if (name.text.trim().isEmpty) {
      message(context, 'Indiquez le nom de la catégorie.');
      return;
    }
    Navigator.pop(
      context,
      ProductCategory(
        id:
            widget.initial?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: name.text.trim(),
        productIds: widget.initial?.productIds ?? const [],
        image: image ?? Uint8List(0),
        models: widget.initial?.models ?? const [],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: widget.initial == null
        ? 'Ajouter une catégorie'
        : 'Modifier la catégorie',
    icon: _WorkspaceIcons.categories,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: name,
          decoration: const InputDecoration(
            labelText: 'Nom de la catégorie *',
            prefixIcon: Icon(_WorkspaceIcons.categories, size: 19),
          ),
        ),
        const SizedBox(height: 14),
        ImageInput(
          bytes: image,
          label: 'Photo de la catégorie',
          onTap: pickImage,
        ),
        if (image != null)
          TextButton.icon(
            onPressed: () => setState(() => image = null),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Retirer la photo'),
          ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: save,
            child: const Text('Enregistrer la catégorie'),
          ),
        ),
      ],
    ),
  );
}

class MachineUnitsPage extends StatefulWidget {
  const MachineUnitsPage({super.key, required this.machine});
  final FactoryMachine machine;
  @override
  State<MachineUnitsPage> createState() => _MachineUnitsPageState();
}

class _MachineUnitsPageState extends State<MachineUnitsPage> {
  late List<MachineUnit> units;
  @override
  void initState() {
    super.initState();
    units = [...widget.machine.units];
  }

  Future<void> changeState(MachineUnit unit) async {
    final choice = await showModalBottomSheet<MachineUnitState>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(
                Icons.check_circle_outline,
                color: Color(0xFF15803D),
              ),
              title: const Text('Disponible'),
              onTap: () => Navigator.pop(context, MachineUnitState.ready),
            ),
            ListTile(
              leading: const Icon(
                _WorkspaceIcons.pending,
                color: Color(0xFFB45309),
              ),
              title: const Text('Panne temporaire (24 h)'),
              onTap: () => Navigator.pop(
                context,
                MachineUnitState.temporarilyUnavailable,
              ),
            ),
            ListTile(
              leading: const Icon(
                Icons.block_outlined,
                color: Color(0xFFB42318),
              ),
              title: const Text('Retiré définitivement'),
              onTap: () => Navigator.pop(context, MachineUnitState.retired),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    var unavailableUntil = choice == MachineUnitState.temporarilyUnavailable
        ? DateTime.now().add(const Duration(hours: 24))
        : null;
    if (choice == MachineUnitState.temporarilyUnavailable) {
      final hours = TextEditingController(text: '24');
      final duration = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Durée de la panne'),
          content: TextField(
            controller: hours,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Nombre d’heures'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, int.tryParse(hours.text)),
              child: const Text('Confirmer'),
            ),
          ],
        ),
      );
      if (!mounted || duration == null || duration <= 0) return;
      unavailableUntil = DateTime.now().add(Duration(hours: duration));
    }
    setState(() {
      final index = units.indexOf(unit);
      units[index] = MachineUnit(
        number: unit.number,
        image: unit.image,
        state: choice,
        unavailableUntil: unavailableUntil,
      );
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Aura(
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  Expanded(
                    child: Text(
                      'Exemplaires · ${widget.machine.name}',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: units.map((unit) {
                  final usable = unit.usable;
                  final text = usable
                      ? 'Disponible'
                      : unit.state == MachineUnitState.retired
                      ? 'Retiré définitivement'
                      : 'En panne jusqu’au ${dateText(unit.unavailableUntil!)}';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Glass(
                      child: ListTile(
                        leading: Icon(
                          usable
                              ? Icons.check_circle_rounded
                              : Icons.warning_amber_rounded,
                          color: usable
                              ? const Color(0xFF15803D)
                              : const Color(0xFFB45309),
                        ),
                        title: Text(
                          'Exemplaire n°${unit.number}',
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                        subtitle: Text(text),
                        trailing: const Icon(PhosphorIconsRegular.pencilSimple),
                        onTap: () => changeState(unit),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(
                    context,
                    FactoryMachine(
                      id: widget.machine.id,
                      name: widget.machine.name,
                      type: widget.machine.type,
                      categoryId: widget.machine.categoryId,
                      outputId: widget.machine.outputId,
                      units: units,
                      operatorIds: widget.machine.operatorIds,
                      image: widget.machine.image,
                      temporary: widget.machine.temporary,
                      deadline: widget.machine.deadline,
                      plannedPieces: widget.machine.plannedPieces,
                      hopperPieces: widget.machine.hopperPieces,
                      temporaryInputProductId:
                          widget.machine.temporaryInputProductId,
                      temporarySourceDepotId:
                          widget.machine.temporarySourceDepotId,
                      temporaryInputPieces: widget.machine.temporaryInputPieces,
                    ),
                  ),
                  child: const Text('Enregistrer les états'),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class ReviewsPage extends StatefulWidget {
  const ReviewsPage({
    super.key,
    required this.operations,
    required this.product,
    required this.userName,
    required this.depots,
    required this.admin,
    required this.onApprove,
  });
  final List<Operation> operations;
  final Product? Function(String) product;
  final String Function(String) userName;
  final List<Depot> depots;
  final bool admin;
  final Future<void> Function(Operation operation, String depotId) onApprove;

  @override
  State<ReviewsPage> createState() => _ReviewsPageState();
}

class _ReviewsPageState extends State<ReviewsPage> {
  final selectedDepots = <String, String>{};

  @override
  Widget build(BuildContext context) {
    final pendingOperations = widget.operations
        .where((operation) => operation.needsReview)
        .toList();
    return Page(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHero(
            icon: pendingOperations.isEmpty
                ? Icons.verified_rounded
                : _WorkspaceIcons.checks,
            title: 'Contrôles',
            subtitle: pendingOperations.isEmpty
                ? 'Tout est vérifié. Aucune action n’est nécessaire.'
                : '${pendingOperations.length} opération(s) demandent votre attention.',
          ),
          const SizedBox(height: 18),
          if (pendingOperations.isEmpty)
            Glass(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
              child: Center(
                child: Column(
                  children: [
                    const Icon(
                      Icons.task_alt_rounded,
                      color: Color(0xFF16A34A),
                      size: 48,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Aucun contrôle en attente',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Les opérations à contrôler apparaîtront ici.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _atelierMuted(context)),
                    ),
                  ],
                ),
              ),
            )
          else
            ...pendingOperations.reversed.map(
              (operation) => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Glass(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            color: Color(0xFFB45309),
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Pièces restantes à contrôler',
                            style: TextStyle(fontWeight: FontWeight.w900),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '${widget.product(operation.productId)?.displayReference ?? 'Produit'} · ${operation.pieces - (operation.outputPieces ?? 0)} pièce(s) · ${widget.userName(operation.operatorId)}',
                      ),
                      if (operation.remainderImage != null) ...[
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.memory(
                            operation.remainderImage!,
                            height: 150,
                            width: double.infinity,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ],
                      if (widget.admin) ...[
                        const SizedBox(height: 12),
                        LiquidSelectFormField<String>(
                          initialValue: selectedDepots[operation.id],
                          decoration: const InputDecoration(
                            labelText:
                                'Dépôt qui reçoit les pièces restantes *',
                          ),
                          items: widget.depots
                              .map(
                                (depot) => DropdownMenuItem(
                                  value: depot.id,
                                  child: Text(depot.name),
                                ),
                              )
                              .toList(),
                          onChanged: (value) => setState(
                            () => selectedDepots[operation.id] = value!,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: selectedDepots[operation.id] == null
                                ? null
                                : () async {
                                    await widget.onApprove(
                                      operation,
                                      selectedDepots[operation.id]!,
                                    );
                                    if (mounted) setState(() {});
                                  },
                            icon: const Icon(Icons.task_alt_rounded),
                            label: const Text(
                              'Accepter et terminer l’opération',
                            ),
                          ),
                        ),
                      ] else
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            'En attente de l’approbation du responsable.',
                            style: TextStyle(color: _atelierMuted(context)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class ValidationPage extends StatelessWidget {
  const ValidationPage({
    super.key,
    required this.products,
    required this.depots,
    required this.stockDrafts,
    required this.saleDrafts,
    required this.returnDrafts,
    required this.operationDrafts,
    required this.transferDrafts,
    required this.onApproveStock,
    required this.onEditStock,
    required this.onCancelStock,
    required this.onApproveSale,
    required this.onEditSale,
    required this.onCancelSale,
    required this.onApproveReturn,
    required this.onEditReturn,
    required this.onRejectReturn,
    required this.onCancelReturn,
    required this.onApproveOperation,
    required this.onEditOperation,
    required this.onCancelOperation,
    required this.onApproveTransfer,
    required this.onEditTransfer,
    required this.onCancelTransfer,
  });
  final List<Product> products;
  final List<Depot> depots;
  final List<StockAddition> stockDrafts;
  final List<Sale> saleDrafts;
  final List<SaleReturn> returnDrafts;
  final List<Operation> operationDrafts;
  final List<StockTransfer> transferDrafts;
  final Future<void> Function(StockAddition) onApproveStock;
  final Future<void> Function(StockAddition) onEditStock;
  final Future<void> Function(StockAddition) onCancelStock;
  final Future<void> Function(Sale) onApproveSale;
  final Future<void> Function(Sale) onEditSale;
  final Future<void> Function(Sale) onCancelSale;
  final Future<void> Function(SaleReturn) onApproveReturn;
  final Future<void> Function(SaleReturn) onEditReturn;
  final Future<void> Function(SaleReturn) onRejectReturn;
  final Future<void> Function(SaleReturn) onCancelReturn;
  final Future<void> Function(Operation) onApproveOperation;
  final Future<void> Function(Operation) onEditOperation;
  final Future<void> Function(Operation) onCancelOperation;
  final Future<void> Function(StockTransfer) onApproveTransfer;
  final Future<void> Function(StockTransfer) onEditTransfer;
  final Future<void> Function(StockTransfer) onCancelTransfer;

  Product? _product(String id) {
    for (final product in products) {
      if (product.id == id) return product;
    }
    return null;
  }

  String _depotName(String id) =>
      depots
          .where((depot) => depot.id == id)
          .map((depot) => depot.name)
          .firstOrNull ??
      'Dépôt inconnu';

  Widget _draftCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String detail,
    VoidCallback? onEdit,
    required Future<void> Function() onApprove,
    Future<void> Function()? onReject,
    Future<void> Function()? onCancel,
  }) => Glass(
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: const Color(0xFFF59E0B)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  Text(detail, style: TextStyle(color: _atelierMuted(context))),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (onReject != null)
              OutlinedButton.icon(
                onPressed: () async => onReject(),
                icon: const Icon(Icons.block_outlined, size: 18),
                label: const Text('Refuser'),
              ),
            if (onCancel != null)
              OutlinedButton.icon(
                onPressed: () async => onCancel(),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppPalette.coral,
                ),
                icon: const Icon(Icons.cancel_outlined, size: 18),
                label: const Text('Annuler'),
              ),
            if (onEdit != null)
              OutlinedButton.icon(
                onPressed: onEdit,
                icon: const Icon(PhosphorIconsRegular.pencilSimple, size: 18),
                label: const Text('Modifier'),
              ),
            FilledButton.icon(
              onPressed: () async => onApprove(),
              icon: const Icon(Icons.task_alt_rounded, size: 18),
              label: const Text('Valider'),
            ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final total =
        stockDrafts.length +
        saleDrafts.length +
        returnDrafts.length +
        operationDrafts.length +
        transferDrafts.length;
    return Page(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHero(
            icon: _WorkspaceIcons.validation,
            title: 'Validations',
            subtitle: total == 0
                ? 'Toutes les opérations sont à jour.'
                : '$total brouillon(s) attendent votre contrôle.',
          ),
          const SizedBox(height: 16),
          Text(
            'Brouillons à valider ($total)',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          Text(
            'Chaque brouillon peut être corrigé, validé ou annulé. Une annulation ne modifie pas le stock.',
            style: TextStyle(color: _atelierMuted(context)),
          ),
          const SizedBox(height: 16),
          if (total == 0)
            const Empty(
              icon: Icons.task_alt_rounded,
              title: 'Aucun brouillon',
              detail: 'Toutes les opérations sont validées.',
            )
          else ...[
            ...stockDrafts.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _draftCard(
                  context,
                  icon: item.returnOfPurchaseId == null
                      ? Icons.shopping_cart_checkout_rounded
                      : Icons.assignment_return_outlined,
                  title:
                      '${item.returnOfPurchaseId == null ? 'Achat' : 'Retour fournisseur'} · ${_product(item.productId)?.displayReference ?? 'Produit'}',
                  detail:
                      '${formatQuantity(item.quantity.abs(), item.unit)} · Bon ${item.receiptNumber}',
                  onEdit: () => onEditStock(item),
                  onCancel: () => onCancelStock(item),
                  onApprove: () => onApproveStock(item),
                ),
              ),
            ),
            ...saleDrafts.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _draftCard(
                  context,
                  icon: _WorkspaceIcons.sale,
                  title:
                      'Vente · ${_product(item.productId)?.displayReference ?? 'Produit'}',
                  detail: formatQuantity(item.quantity, item.unit),
                  onEdit: () => onEditSale(item),
                  onCancel: () => onCancelSale(item),
                  onApprove: () => onApproveSale(item),
                ),
              ),
            ),
            ...returnDrafts.map((item) {
              final product = _product(item.productId);
              final quantity = product == null
                  ? '${item.pieces} pièce(s)'
                  : productQuantityLabel(product, item.pieces);
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _draftCard(
                  context,
                  icon: Icons.assignment_return_rounded,
                  title:
                      'Retour client · ${product?.displayReference ?? 'Produit'}',
                  detail: '$quantity · en attente',
                  onEdit: () => onEditReturn(item),
                  onApprove: () => onApproveReturn(item),
                  onReject: () => onRejectReturn(item),
                  onCancel: () => onCancelReturn(item),
                ),
              );
            }),
            ...operationDrafts.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _draftCard(
                  context,
                  icon: item.externalProduction
                      ? PhosphorIconsRegular.truck
                      : _WorkspaceIcons.machines,
                  title: item.externalProduction
                      ? 'Travail externe · ${_product(item.outputProductId ?? item.productId)?.displayReference ?? 'Produit'}'
                      : 'Production · ${_product(item.productId)?.displayReference ?? 'Produit'}',
                  detail: item.externalProduction
                      ? '${item.outputPieces ?? 0} à ajouter au stock · sans opérateur'
                      : '${item.outputPieces ?? 0} fabriquées · ${item.remainderPieces} restantes · ${item.scrapPieces} déchet(s)',
                  onEdit: () => onEditOperation(item),
                  onCancel: () => onCancelOperation(item),
                  onApprove: () => onApproveOperation(item),
                ),
              ),
            ),
            ...transferDrafts.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _draftCard(
                  context,
                  icon: Icons.swap_horiz_rounded,
                  title:
                      'Transfert · ${_product(item.productId)?.displayReference ?? 'Produit'}',
                  detail:
                      '${item.pieces} pièce(s) · ${_depotName(item.sourceDepotId)} → ${_depotName(item.destinationDepotId)}',
                  onEdit: () => onEditTransfer(item),
                  onCancel: () => onCancelTransfer(item),
                  onApprove: () => onApproveTransfer(item),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class PayrollPage extends StatefulWidget {
  const PayrollPage({
    super.key,
    required this.users,
    required this.products,
    required this.operations,
    required this.payments,
    required this.meterRate,
    required this.onPay,
    required this.onRateChanged,
    this.productionPayroll,
  });

  final List<AppUser> users;
  final List<Product> products;
  final List<Operation> operations;
  final List<OperatorPayment> payments;
  final double meterRate;
  final Future<void> Function(String operatorId, double amount) onPay;
  final Future<void> Function(double rate) onRateChanged;
  final Widget? productionPayroll;

  @override
  State<PayrollPage> createState() => _PayrollPageState();
}

class _PayrollPageState extends State<PayrollPage> {
  late double meterRate = widget.meterRate;

  Product? _product(String id) {
    for (final product in widget.products) {
      if (product.id == id) return product;
    }
    return null;
  }

  double _meters(Operation operation) =>
      operation.pieces * (_product(operation.productId)?.lengthMeters ?? 0);

  bool _inMonth(DateTime value, DateTime month) =>
      value.year == month.year && value.month == month.month;

  Future<void> _pay(BuildContext context, AppUser operator) async {
    final amount = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Paiement · ${operator.fullName}'),
        content: TextField(
          controller: amount,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Montant payé (DH)'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    final value = number(amount.text);
    if (confirmed != true || value <= 0) return;
    await widget.onPay(operator.id, value);
  }

  Future<void> _changeRate() async {
    final value = TextEditingController(text: formatNumber(meterRate));
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Modifier le prix du mètre'),
        content: TextField(
          controller: value,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Prix par mètre (DH)'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    final rate = number(value.text);
    if (confirmed != true || rate <= 0) return;
    await widget.onRateChanged(rate);
    if (mounted) setState(() => meterRate = rate);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final operators = widget.users
        .where(
          (user) =>
              user.isOperator &&
              (widget.productionPayroll == null ||
                  widget.operations.any((item) => item.operatorId == user.id) ||
                  widget.payments.any((item) => item.operatorId == user.id)),
        )
        .toList();
    if (operators.isEmpty) {
      if (widget.productionPayroll case final production?) {
        return Page(child: production);
      }
    }
    return Page(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.productionPayroll case final production?) ...[
            production,
            const SizedBox(height: 24),
          ],
          SectionHero(
            icon: Icons.payments_rounded,
            title: widget.productionPayroll == null
                ? 'Paie des opérateurs'
                : 'Ancienne paie des opérateurs',
            subtitle:
                'Seules les opérations validées comptent · ${formatNumber(meterRate)} DH par mètre.',
            trailing: OutlinedButton.icon(
              onPressed: _changeRate,
              icon: const Icon(PhosphorIconsRegular.pencilSimple),
              label: const Text('Prix'),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Le paiement est facultatif : un montant supérieur crée une avance, un montant inférieur laisse un reste à payer.',
            style: TextStyle(color: _atelierMuted(context)),
          ),
          const SizedBox(height: 16),
          if (operators.isEmpty)
            const Empty(
              icon: Icons.engineering_outlined,
              title: 'Aucun opérateur',
              detail: 'Ajoutez un utilisateur avec le rôle Opérateur.',
            )
          else
            ...operators.map((operator) {
              final approved = widget.operations
                  .where(
                    (operation) =>
                        operation.operatorId == operator.id &&
                        operation.validatedAt != null &&
                        !operation.completionDraft,
                  )
                  .toList();
              final meters = approved.fold<double>(
                0,
                (total, operation) => total + _meters(operation),
              );
              final monthMeters = approved
                  .where((operation) => _inMonth(operation.validatedAt!, now))
                  .fold<double>(
                    0,
                    (total, operation) => total + _meters(operation),
                  );
              final earned = meters * meterRate;
              final paid = widget.payments
                  .where((payment) => payment.operatorId == operator.id)
                  .fold<double>(0, (total, payment) => total + payment.amount);
              final balance = earned - paid;
              final showWarning = now.day >= 25 && balance > 0;
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Glass(
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .primaryContainer,
                            foregroundColor: Theme.of(context)
                                .colorScheme
                                .onPrimaryContainer,
                            child: Text(
                              operator.fullName.substring(0, 1).toUpperCase(),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              operator.fullName,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: () => _pay(context, operator),
                            icon: const Icon(Icons.add_card_rounded),
                            label: const Text('Payer'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Ce mois : ${formatNumber(monthMeters)} m · ${formatNumber(monthMeters * meterRate)} DH',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        'Total validé : ${formatNumber(meters)} m · ${formatNumber(earned)} DH',
                      ),
                      Text('Total payé : ${formatNumber(paid)} DH'),
                      const SizedBox(height: 8),
                      if (balance > 0)
                        Text(
                          'Reste à payer : ${formatNumber(balance)} DH',
                          style: TextStyle(
                            color: _atelierWarning(context),
                            fontWeight: FontWeight.w900,
                          ),
                        )
                      else if (balance < 0)
                        Text(
                          'Avance : ${formatNumber(-balance)} DH · équivaut à ${formatNumber((-balance) / meterRate)} m',
                          style: TextStyle(
                            color: _atelierSuccess(context),
                            fontWeight: FontWeight.w900,
                          ),
                        )
                      else
                        Text(
                          'Solde réglé',
                          style: TextStyle(
                            color: _atelierSuccess(context),
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      if (showWarning) ...[
                        const SizedBox(height: 9),
                        const Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              color: Color(0xFFF59E0B),
                            ),
                            SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                'Fin de mois : reste de paie à suivre.',
                                style: TextStyle(
                                  color: Color(0xFF92400E),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class DeveloperModePage extends StatefulWidget {
  const DeveloperModePage({
    super.key,
    required this.products,
    required this.categories,
    required this.depots,
    required this.purchases,
    required this.sales,
    required this.machines,
    required this.operations,
    required this.transfers,
    required this.returns,
    required this.database,
    required this.onChanged,
    required this.available,
    this.users = const [],
    this.clients = const [],
    this.suppliers = const [],
    this.catalogFamilies = const [],
    this.onAddClient,
    this.onAddSupplier,
    this.onAddUser,
    this.scrapVariant,
    this.onManageCatalog,
    this.signInWithEmail = true,
    this.productionTeams,
    this.productionMachines,
    this.hiddenLegacyMachineIds,
    this.editProductionTeam,
    this.refreshProduction,
  });
  final List<Product> products;
  final List<ProductCategory> categories;
  final List<Depot> depots;
  final List<StockAddition> purchases;
  final List<Sale> sales;
  final List<FactoryMachine> machines;
  final List<Operation> operations;
  final List<StockTransfer> transfers;
  final List<SaleReturn> returns;
  final AppDatabase database;
  final Future<void> Function() onChanged;
  final int Function(String productId, String depotId) available;
  final List<AppUser> users;
  final List<Client> clients;
  final List<Supplier> suppliers;
  final List<CatalogFamily> catalogFamilies;
  final Future<Client?> Function()? onAddClient;
  final Future<Supplier?> Function()? onAddSupplier;
  final Future<AppUser> Function(AppUser)? onAddUser;
  final Product Function(Product)? scrapVariant;
  final Future<List<ProductCategory>> Function()? onManageCatalog;
  final bool signInWithEmail;
  final List<({String id, String name})> Function()? productionTeams;
  final List<({String id, String name, String? legacyId})> Function()?
  productionMachines;
  final Set<String> Function()? hiddenLegacyMachineIds;
  final Future<void> Function(String id)? editProductionTeam;
  final Future<void> Function()? refreshProduction;
  @override
  State<DeveloperModePage> createState() => _DeveloperModePageState();
}

class _DeveloperModePageState extends State<DeveloperModePage> {
  Future<({String id, String name})?> _selectProductionTeam(
    String title,
  ) async {
    if (widget.productionTeams == null ||
        widget.database.cloudSync is! SupabaseCloudSyncClient) {
      message(context, 'Connectez-vous à l’atelier pour gérer les équipes.');
      return null;
    }
    await widget.refreshProduction?.call();
    if (!mounted) return null;
    final teams = widget.productionTeams!();
    if (teams.isEmpty) {
      message(context, 'Aucune équipe de production.');
      return null;
    }
    return _select(title: title, values: teams, label: (team) => team.name);
  }

  Future<void> _editTeam() async {
    final team = await _selectProductionTeam('Modifier une équipe');
    if (team == null || !mounted) return;
    await widget.editProductionTeam?.call(team.id);
  }

  Future<void> _deleteTeam() async {
    final team = await _selectProductionTeam('Supprimer une équipe');
    if (team == null || !mounted) return;
    if (!await _confirm(
      'Supprimer ${team.name} de la liste des équipes ? Son historique sera conservé.',
    )) {
      return;
    }
    final cloud = widget.database.cloudSync;
    if (cloud is! SupabaseCloudSyncClient || !mounted) return;
    try {
      await cloud.archiveProductionTeam(team.id);
      await widget.refreshProduction?.call();
      if (mounted) message(context, 'Équipe supprimée.');
    } on PostgrestException catch (error) {
      if (!mounted) return;
      message(context, switch (error.message) {
        'Team is assigned to a machine' =>
          'Réaffectez d’abord les machines liées à cette équipe.',
        _ => 'Impossible de supprimer cette équipe. Vérifiez vos droits et la configuration du serveur.',
      });
    } catch (_) {
      if (mounted) {
        message(context, 'Impossible de supprimer cette équipe. Réessayez.');
      }
    }
  }

  Future<T?> _select<T>({
    required String title,
    required List<T> values,
    required String Function(T) label,
  }) async {
    T? selected;
    var filter = '';
    return showDialog<T>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final visible = values
              .where(
                (value) =>
                    label(value)
                        .toLowerCase()
                        .contains(filter.trim().toLowerCase()),
              )
              .toList();
          return AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    autofocus: true,
                    onChanged: (value) => setDialogState(() => filter = value),
                    decoration: const InputDecoration(
                      labelText: 'Rechercher',
                      prefixIcon: Icon(PhosphorIconsRegular.magnifyingGlass),
                    ),
                  ),
                  const SizedBox(height: 12),
                  LiquidSelectFormField<T>(
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Élément'),
                    items: visible
                        .map(
                          (value) => DropdownMenuItem(
                            value: value,
                            child: Text(
                              label(value),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setDialogState(() => selected = value),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Annuler'),
              ),
              FilledButton(
                onPressed: selected == null
                    ? null
                    : () => Navigator.pop(context, selected),
                style: _criticalActionStyle,
                child: const Text('Continuer'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<bool> _confirm(String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirmer l’action irréversible'),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: _criticalActionStyle,
              child: const Text('Supprimer'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _finish(String text) async {
    await widget.onChanged();
    if (!mounted) return;
    message(context, text);
    Navigator.pop(context);
  }

  Future<T?> _openForm<T>(Widget form) =>
      Navigator.push<T>(context, MaterialPageRoute(builder: (_) => form));

  Future<void> _saveEdit(Future<void> Function() save, String success) async {
    try {
      await save();
      if (mounted) await _finish(success);
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    } on Exception {
      if (mounted) {
        message(context, 'Impossible d’enregistrer la modification.');
      }
    }
  }

  Future<ValidationDraftPhotos?> _editPhotos(
    String id,
    List<Uint8List> local, {
    required bool sale,
  }) async {
    try {
      final cloud = widget.database.cloudSync;
      final images = local.isEmpty && cloud is SupabaseCloudSyncClient
          ? await cloud
                .loadTransactionPhotos(sale: sale, id: id)
                .timeout(const Duration(seconds: 12))
          : local;
      return ValidationDraftPhotos(count: images.length, previews: images);
    } catch (_) {
      if (mounted) {
        message(
          context,
          'Les photos existantes sont indisponibles. Réessayez après la synchronisation.',
        );
      }
      return null;
    }
  }

  List<Uint8List> _savedPhotos(
    ValidationDraftPhotos previous,
    List<Uint8List> added,
  ) => [
    for (final (index, image) in previous.previews.indexed)
      if (!previous.removed.contains(index)) image,
    ...added,
  ];

  Future<void> _deleteProduct() async {
    final product = await _select(
      title: 'Supprimer un produit',
      values: widget.products,
      label: (item) => item.displayReference,
    );
    if (product == null ||
        !await _confirm(
          'Le produit et tous ses achats, ventes, transferts et opérations associés seront supprimés.',
        )) {
      return;
    }
    try {
      await widget.database.deleteProductAndHistory(product.id);
      await _finish('Produit supprimé.');
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    }
  }

  Future<void> _deleteCategory() async {
    final category = await _select(
      title: 'Supprimer une catégorie',
      values: widget.categories,
      label: (item) => item.name,
    );
    if (category == null ||
        !await _confirm('La catégorie sera supprimée définitivement.')) {
      return;
    }
    await widget.database.deleteCategory(category.id);
    await _finish('Catégorie supprimée.');
  }

  Future<(ProductCategory, ProductModel)?> _selectModel(String title) {
    final models = [
      for (final category in widget.categories)
        for (final model in category.models) (category, model),
    ];
    if (models.isEmpty) {
      message(context, 'Aucun modèle à gérer.');
      return Future.value();
    }
    return _select(
      title: title,
      values: models,
      label: (item) => '${item.$1.name} · ${item.$2.name}',
    );
  }

  Future<void> _editModel() async {
    final selected = await _selectModel('Modifier un modèle');
    if (selected == null || !mounted) return;
    final (category, model) = selected;
    final updated = await Navigator.push<ProductModel>(
      context,
      MaterialPageRoute(
        builder: (_) => _CatalogModelEditor(
          category: category,
          initial: model,
          products: widget.products,
        ),
      ),
    );
    if (updated == null || !mounted) return;
    try {
      await widget.database.saveCatalogModel(category.id, updated);
      if (mounted) await _finish('Modèle modifié.');
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    }
  }

  Future<void> _deleteModel() async {
    final selected = await _selectModel('Supprimer un modèle');
    if (selected == null || !mounted) return;
    final (category, model) = selected;
    if (!await _confirm(
      'Supprimer « ${model.name} » ? Ses produits resteront dans « ${category.name} », sous « Sans modèle ».',
    )) {
      return;
    }
    try {
      await widget.database.deleteCatalogModel(category.id, model.id);
      if (mounted) await _finish('Modèle supprimé.');
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    }
  }

  Future<void> _editSupplier() async {
    final supplier = await _select(
      title: 'Modifier un fournisseur',
      values: widget.suppliers,
      label: (item) => item.company.trim().isEmpty
          ? item.name
          : '${item.name} · ${item.company}',
    );
    if (supplier == null || !mounted) return;
    final updated = await _openForm<Supplier>(SupplierForm(initial: supplier));
    if (updated == null || !mounted) return;
    await _saveEdit(
      () => widget.database.updateSupplier(updated),
      'Fournisseur modifié.',
    );
  }

  Future<void> _deleteSupplier() async {
    final supplier = await _select(
      title: 'Supprimer un fournisseur',
      values: widget.suppliers,
      label: (item) => item.company.trim().isEmpty
          ? item.name
          : '${item.name} · ${item.company}',
    );
    if (supplier == null ||
        !await _confirm('Supprimer définitivement cette fiche fournisseur ?')) {
      return;
    }
    try {
      await widget.database.deleteSupplier(supplier.id);
      await _finish('Fournisseur supprimé.');
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    }
  }

  Future<void> _editClient() async {
    final client = await _select(
      title: 'Modifier un client',
      values: widget.clients,
      label: (item) => item.company.trim().isEmpty
          ? item.name
          : '${item.name} · ${item.company}',
    );
    if (client == null || !mounted) return;
    final updated = await _openForm<Client>(ClientForm(initial: client));
    if (updated == null || !mounted) return;
    await _saveEdit(
      () => widget.database.updateClient(updated),
      'Client modifié.',
    );
  }

  Future<void> _deleteClient() async {
    final client = await _select(
      title: 'Supprimer un client',
      values: widget.clients,
      label: (item) => item.company.trim().isEmpty
          ? item.name
          : '${item.name} · ${item.company}',
    );
    if (client == null ||
        !await _confirm('Supprimer définitivement cette fiche client ?')) {
      return;
    }
    try {
      await widget.database.deleteClient(client.id);
      await _finish('Client supprimé.');
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    }
  }

  Future<void> _deletePurchase() async {
    final purchase = await _select(
      title: 'Supprimer un achat',
      values: widget.purchases,
      label: (item) => 'Achat #${item.id ?? '—'} · ${item.pieces} pièce(s)',
    );
    if (purchase?.id == null ||
        !await _confirm('Cet achat sera supprimé définitivement.')) {
      return;
    }
    await widget.database.deleteStockAddition(purchase!.id!);
    await _finish('Achat supprimé.');
  }

  Future<void> _editPurchase() async {
    final item = await _select(
      title: 'Modifier un achat',
      values: widget.purchases,
      label: (item) => 'Achat #${item.id ?? '—'} · ${item.pieces} pièce(s)',
    );
    if (item == null || item.id == null || !mounted) return;
    if (item.returnOfPurchaseId != null) {
      await _editSupplierReturn(item);
      return;
    }
    if (item.pieces < 0 || item.receiptNumber == 'Correction développeur') {
      message(context, 'Ce mouvement est une correction de stock.');
      return;
    }
    final photos = await _editPhotos(
      item.id.toString(),
      item.images,
      sale: false,
    );
    if (photos == null || !mounted) return;
    final updated = await _openForm<StockAddition>(
      StockForm(
        products: widget.products
            .where(
              (product) =>
                  product.canBePurchased || product.id == item.productId,
            )
            .toList(),
        categories: widget.categories,
        catalogFamilies: widget.catalogFamilies,
        stock: (id) => widget.depots.fold(
          0,
          (total, depot) => total + widget.available(id, depot.id),
        ),
        depots: widget.depots,
        suppliers: widget.suppliers,
        onAddSupplier: widget.onAddSupplier,
        canPreviewAttachments: true,
        photoSync: widget.database.cloudSync,
        initialDraft: item,
        existingPhotos: photos,
      ),
    );
    if (updated == null || !mounted) return;
    final returns = widget.purchases.where(
      (entry) => entry.returnOfPurchaseId == item.id,
    );
    final movesStock =
        item.productId != updated.productId || item.depotId != updated.depotId;
    final changesSupplier = item.supplierId != updated.supplierId;
    if (returns.isNotEmpty &&
        (movesStock ||
            changesSupplier ||
            updated.pieces <
                returns.fold(0, (sum, entry) => sum + entry.pieces.abs()))) {
      return message(
        context,
        'Cet achat a des retours liés. Le produit, le dépôt, le fournisseur et la quantité retournée doivent rester cohérents.',
      );
    }
    final decrease = movesStock ? item.pieces : item.pieces - updated.pieces;
    if (!item.draft &&
        decrease > 0 &&
        decrease > widget.available(item.productId, item.depotId)) {
      return message(
        context,
        'La modification laisserait un stock négatif dans le dépôt d’origine.',
      );
    }
    await _saveEdit(
      () => widget.database.updateStockAddition(
        StockAddition(
          id: item.id,
          productId: updated.productId,
          depotId: updated.depotId,
          supplierId: updated.supplierId,
          receiptNumber: updated.receiptNumber,
          pieces: updated.pieces,
          quantity: updated.quantity,
          unit: updated.unit,
          images: _savedPhotos(photos, updated.images),
          addedAt: item.addedAt,
          operationDate: updated.operationDate,
          draft: item.draft,
          transportCharge: updated.transportCharge,
        ),
        replaceDetails: true,
      ),
      'Achat modifié.',
    );
  }

  Future<void> _editSupplierReturn(StockAddition item) async {
    final origin = widget.purchases
        .where((entry) => entry.id == item.returnOfPurchaseId)
        .firstOrNull;
    if (origin == null) return message(context, 'Achat d’origine introuvable.');
    final others = widget.purchases
        .where(
          (entry) =>
              entry.returnOfPurchaseId == origin.id && entry.id != item.id,
        )
        .fold(0, (sum, entry) => sum + entry.pieces.abs());
    final available =
        widget.available(item.productId, item.depotId) +
        (item.draft ? 0 : item.pieces.abs());
    var receipt = item.receiptNumber;
    final pieces = await _openForm<int>(
      _ReturnQuantityForm(
        title: 'Modifier le retour fournisseur',
        summary:
            widget.products
                .where((p) => p.id == item.productId)
                .firstOrNull
                ?.displayReference ??
            'Produit',
        maximum: min(origin.pieces - others, available),
        initial: item.pieces.abs(),
        receipt: receipt,
        onSaveReceipt: (value) => receipt = value,
      ),
    );
    if (pieces == null || !mounted) return;
    await _saveEdit(
      () => widget.database.updateStockAddition(
        StockAddition(
          id: item.id,
          productId: item.productId,
          depotId: item.depotId,
          supplierId: item.supplierId,
          returnOfPurchaseId: item.returnOfPurchaseId,
          receiptNumber: receipt,
          pieces: -pieces,
          quantity: -pieces.toDouble(),
          unit: item.unit,
          images: item.images,
          addedAt: item.addedAt,
          draft: item.draft,
          transportCharge: item.transportCharge,
        ),
      ),
      'Retour fournisseur modifié.',
    );
  }

  Future<void> _deleteSale() async {
    final sale = await _select(
      title: 'Supprimer une vente',
      values: widget.sales,
      label: (item) =>
          'Vente · ${item.pieces} pièce(s) · ${dateText(item.createdAt)}',
    );
    if (sale == null ||
        !await _confirm(
          'La vente et ses éventuels retours seront supprimés définitivement.',
        )) {
      return;
    }
    await widget.database.deleteSaleAndReturns(sale.id);
    await _finish('Vente supprimée.');
  }

  Future<void> _editSale() async {
    final item = await _select(
      title: 'Modifier une vente',
      values: widget.sales,
      label: (item) =>
          'Vente · ${item.pieces} pièce(s) · ${dateText(item.createdAt)}',
    );
    if (item == null || !mounted) return;
    final photos = await _editPhotos(item.id, item.images, sale: true);
    if (photos == null || !mounted) return;
    final updated = await _openForm<Sale>(
      SaleForm(
        products: widget.products,
        categories: widget.categories,
        catalogFamilies: widget.catalogFamilies,
        depots: widget.depots,
        clients: widget.clients,
        available: (product, depot) =>
            widget.available(product, depot) +
            (!item.draft && item.productId == product && item.depotId == depot
                ? item.pieces
                : 0),
        onAddClient: widget.onAddClient,
        canPreviewAttachments: true,
        photoSync: widget.database.cloudSync,
        initialDraft: item,
        existingPhotos: photos,
      ),
    );
    if (updated == null || !mounted) return;
    final returns = widget.returns.where((entry) => entry.saleId == item.id);
    if (returns.isNotEmpty &&
        (item.productId != updated.productId ||
            item.depotId != updated.depotId ||
            item.clientId != updated.clientId ||
            updated.pieces <
                returns
                    .where(
                      (entry) =>
                          entry.status != ReturnValidationStatus.rejected,
                    )
                    .fold(0, (sum, entry) => sum + entry.pieces))) {
      return message(
        context,
        'Cette vente a des retours liés. Le produit, le dépôt, le client et la quantité retournée doivent rester cohérents.',
      );
    }
    await _saveEdit(
      () => widget.database.updateSale(
        Sale(
          id: item.id,
          productId: updated.productId,
          depotId: updated.depotId,
          clientId: updated.clientId,
          pieces: updated.pieces,
          quantity: updated.quantity,
          unit: updated.unit,
          images: _savedPhotos(photos, updated.images),
          createdAt: item.createdAt,
          operationDate: updated.operationDate,
          draft: item.draft,
          transportCharge: updated.transportCharge,
        ),
      ),
      'Vente modifiée.',
    );
  }

  Future<void> _editCategory() async {
    final item = await _select(
      title: 'Modifier une catégorie',
      values: widget.categories,
      label: (item) => item.name,
    );
    if (item == null || !mounted) return;
    final updated = await _openForm<ProductCategory>(
      CategoryForm(initial: item),
    );
    if (updated == null || !mounted) return;
    await _saveEdit(
      () => widget.database.updateCategory(updated),
      'Catégorie modifiée.',
    );
  }

  Future<void> _editProduct() async {
    final item = await _select(
      title: 'Modifier un produit',
      values: widget.products,
      label: (item) => item.displayReference,
    );
    if (item == null || !mounted) return;
    final updated = await _openForm<ProductCreation>(
      ProductForm(
        kind: item.kind,
        catalogType: item.catalogType,
        depots: widget.depots,
        categories: widget.categories,
        catalogFamilies: widget.catalogFamilies,
        onManageCatalog: widget.onManageCatalog,
        initial: item,
        existingMontages: _tubeMontages(widget.products, item.id),
      ),
    );
    if (updated == null || !mounted) return;
    await _saveEdit(
      () => widget.database.updateCatalogProduct(updated),
      'Produit modifié.',
    );
  }

  Future<void> _editDepot() async {
    final item = await _select(
      title: 'Modifier un dépôt',
      values: widget.depots,
      label: (item) => item.name,
    );
    if (item == null || !mounted) return;
    final updated = await _openForm<Depot>(DepotForm(initial: item));
    if (updated == null || !mounted) return;
    await _saveEdit(
      () => widget.database.updateDepot(updated),
      'Dépôt modifié.',
    );
  }

  Future<void> _deleteDepot() async {
    final item = await _select(
      title: 'Supprimer un dépôt',
      values: widget.depots
          .where((item) => item.id != 'general-depot')
          .toList(),
      label: (item) => item.name,
    );
    if (item == null ||
        !await _confirm(
          'Ce dépôt sera supprimé. Vérifiez qu’aucun stock ou historique ne l’utilise encore.',
        )) {
      return;
    }
    try {
      await widget.database.deleteDepot(item.id);
      await _finish('Dépôt supprimé.');
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    }
  }

  Future<void> _deleteMachine() async {
    await widget.refreshProduction?.call();
    if (!mounted) return;
    final hiddenLegacyIds = widget.hiddenLegacyMachineIds?.call() ?? {};
    final available = [
      for (final item in widget.machines)
        if (!hiddenLegacyIds.contains(item.id))
          (id: item.id, name: item.name, production: false),
      for (final item in widget.productionMachines?.call() ?? [])
        (id: item.id, name: item.name, production: true),
    ];
    if (available.isEmpty) {
      message(context, 'Aucune machine à supprimer.');
      return;
    }
    final item = await _select(
      title: 'Supprimer une machine',
      values: available,
      label: (item) => item.name,
    );
    if (item == null ||
        !mounted ||
        !await _confirm(
          'La machine sera supprimée. Les opérations restent dans l’historique.',
        )) {
      return;
    }
    if (!mounted) return;
    if (item.production) {
      final cloud = widget.database.cloudSync;
      if (cloud is! SupabaseCloudSyncClient) {
        message(
          context,
          'Connectez-vous à l’atelier pour gérer cette machine.',
        );
        return;
      }
      try {
        await cloud.archiveProductionMachine(item.id);
        await widget.refreshProduction?.call();
        if (mounted) message(context, 'Machine supprimée.');
      } on PostgrestException catch (error) {
        if (!mounted) return;
        message(context, switch (error.message) {
          'Machine has an open production order' =>
            'Clôturez les productions de cette machine avant de la supprimer.',
          'Machine has an open legacy operation' => 'Terminez et validez les opérations de cette machine avant de la supprimer.',
          _ => 'Impossible de supprimer la machine. Vérifiez vos droits et la configuration du serveur.',
        });
      } catch (_) {
        if (mounted) {
          message(context, 'Impossible de supprimer la machine. Réessayez.');
        }
      }
    } else {
      await widget.database.deleteMachine(item.id);
      await _finish('Machine supprimée.');
    }
  }

  Future<void> _editMachine() async {
    final item = await _select(
      title: 'Modifier une machine',
      values: widget.machines,
      label: (item) => item.name,
    );
    if (item == null || !mounted) return;
    final updated = await _openForm<FactoryMachine>(
      MachineForm(
        categories: widget.categories,
        products: widget.products,
        users: widget.users,
        onUserAdded: widget.onAddUser,
        canManageUsers: widget.onAddUser != null,
        canCreateTemporary: true,
        allowGallery: false,
        depots: widget.depots,
        available: widget.available,
        signInWithEmail: widget.signInWithEmail,
        initial: item,
      ),
    );
    if (updated == null || !mounted) return;
    final related = widget.operations.where((op) => op.machineId == item.id);
    final numbers = updated.units.map((unit) => unit.number).toSet();
    if (related.any((op) => !numbers.contains(op.machineUnitNumber))) {
      return message(
        context,
        'Des opérations utilisent un exemplaire retiré. Conservez cet exemplaire pour préserver l’historique.',
      );
    }
    if (related.any((op) => op.active || op.completionDraft) &&
        (updated.type != item.type ||
            updated.outputId != item.outputId ||
            updated.temporary != item.temporary)) {
      return message(
        context,
        'Terminez les opérations en cours avant de changer le type ou le produit fabriqué.',
      );
    }
    await _saveEdit(
      () => widget.database.updateMachine(updated),
      'Machine modifiée.',
    );
  }

  Future<void> _deleteOperation() async {
    final item = await _select(
      title: 'Supprimer une opération',
      values: widget.operations,
      label: (item) => '${item.id} · ${item.pieces} pièce(s)',
    );
    if (item == null ||
        !await _confirm(
          'Cette opération sera supprimée et sa réservation de stock sera annulée.',
        )) {
      return;
    }
    await widget.database.deleteOperation(item.id);
    await _finish('Opération supprimée.');
  }

  Future<void> _editOperation() async {
    final item = await _select(
      title: 'Modifier une opération',
      values: widget.operations,
      label: (item) => '${item.id} · ${item.pieces} pièce(s)',
    );
    if (item == null || !mounted) return;
    final machine = widget.machines
        .where((entry) => entry.id == item.machineId)
        .firstOrNull;
    if (machine == null) {
      return message(context, 'La machine de cette opération est introuvable.');
    }
    if (item.active) {
      final updated = await _openForm<Operation>(
        StartOperation(
          machine: machine,
          available: (product, depot) =>
              widget.available(product, depot) +
              (item.productId == product && item.sourceDepotId == depot
                  ? item.pieces
                  : 0),
          operatorId: item.operatorId,
          category: _lookupMachineCategory(
            machine.categoryId,
            widget.categories,
            widget.products,
          ),
          products: widget.products,
          depots: widget.depots,
          unitNumber: item.machineUnitNumber,
          initial: item,
        ),
      );
      if (updated == null || !mounted) return;
      await _saveEdit(
        () => widget.database.updateOperation(updated),
        'Opération modifiée.',
      );
      return;
    }

    final output = widget.products
        .where(
          (entry) => entry.id == (item.outputProductId ?? machine.outputId),
        )
        .firstOrNull;
    if (output == null) {
      return message(
        context,
        'Le produit fabriqué de cette opération est introuvable.',
      );
    }
    final result = await _openForm<Completion>(
      FinishOperation(
        operation: item,
        machine: machine,
        output: output,
        depots: widget.depots,
        editing: true,
      ),
    );
    if (result == null || !mounted) return;
    final source = widget.products
        .where((entry) => entry.id == item.productId)
        .firstOrNull;
    final scrap =
        result.scrapPieces > 0 && item.scrapProductId == null && source != null
        ? widget.scrapVariant?.call(source)
        : null;
    final scrapId = result.scrapPieces == 0
        ? null
        : item.scrapProductId ?? scrap?.id;
    if (result.scrapPieces > 0 && scrapId == null) {
      return message(context, 'Le produit des déchets est introuvable.');
    }
    if (!item.completionDraft) {
      bool reducesAvailable(
        int previous,
        String? oldDepot,
        int updated,
        String? newDepot,
        String productId,
      ) =>
          oldDepot != null &&
          previous - (oldDepot == newDepot ? updated : 0) >
              widget.available(productId, oldDepot);
      if (reducesAvailable(
            item.outputPieces ?? 0,
            item.outputDepotId,
            result.outputPieces,
            result.outputDepotId,
            output.id,
          ) ||
          reducesAvailable(
            item.remainderPieces,
            item.remainderDepotId,
            result.remainderPieces,
            result.remainderDepotId,
            item.productId,
          ) ||
          (item.scrapProductId != null &&
              reducesAvailable(
                item.scrapPieces,
                item.scrapDepotId,
                result.scrapPieces,
                result.scrapDepotId,
                item.scrapProductId!,
              ))) {
        return message(
          context,
          'Une partie de la production a déjà quitté le dépôt. Cette correction laisserait un stock négatif.',
        );
      }
    }
    await _saveEdit(
      () => widget.database._updateOperationCompletion(
        item,
        result,
        scrapId,
        scrap,
      ),
      'Opération modifiée.',
    );
  }

  Future<void> _deleteTransfer() async {
    final item = await _select(
      title: 'Supprimer un transfert',
      values: widget.transfers,
      label: (item) => '${item.pieces} pièce(s) · ${dateText(item.createdAt)}',
    );
    if (item == null ||
        !await _confirm('Ce transfert sera supprimé définitivement.')) {
      return;
    }
    await widget.database.deleteStockTransfer(item.id);
    await _finish('Transfert supprimé.');
  }

  Future<void> _editTransfer() async {
    final item = await _select(
      title: 'Modifier un transfert',
      values: widget.transfers,
      label: (item) => '${item.pieces} pièce(s) · ${dateText(item.createdAt)}',
    );
    if (item == null || !mounted) return;
    final updated = await _openForm<StockTransfer>(
      StockTransferForm(
        products: widget.products,
        categories: widget.categories,
        catalogFamilies: widget.catalogFamilies,
        depots: widget.depots,
        available: (product, depot) =>
            widget.available(product, depot) +
            (!item.draft &&
                    item.productId == product &&
                    item.sourceDepotId == depot
                ? item.pieces
                : 0),
        initialDraft: item,
      ),
    );
    if (updated == null || !mounted) return;
    if (!item.draft) {
      final sameDestination =
          item.productId == updated.productId &&
          item.destinationDepotId == updated.destinationDepotId;
      final decrease = sameDestination
          ? item.pieces - updated.pieces
          : item.pieces;
      if (decrease > 0 &&
          decrease >
              widget.available(item.productId, item.destinationDepotId)) {
        return message(
          context,
          'Le dépôt d’arrivée n’a plus assez de stock pour modifier ce transfert.',
        );
      }
    }
    await _saveEdit(
      () => widget.database.updateStockTransfer(updated),
      'Transfert modifié.',
    );
  }

  Future<void> _deleteReturn() async {
    final item = await _select(
      title: 'Supprimer un retour client',
      values: widget.returns,
      label: (item) => '${item.pieces} pièce(s) · ${dateText(item.createdAt)}',
    );
    if (item == null ||
        !await _confirm('Ce retour sera supprimé définitivement.')) {
      return;
    }
    await widget.database.deleteSaleReturn(item.id);
    await _finish('Retour supprimé.');
  }

  Future<void> _editReturn() async {
    final item = await _select(
      title: 'Modifier un retour client',
      values: widget.returns,
      label: (item) => '${item.pieces} pièce(s) · ${dateText(item.createdAt)}',
    );
    if (item == null || !mounted) return;
    final sale = widget.sales
        .where((entry) => entry.id == item.saleId)
        .firstOrNull;
    if (sale == null) return message(context, 'Vente d’origine introuvable.');
    final otherReturns = widget.returns
        .where(
          (entry) =>
              entry.saleId == item.saleId &&
              entry.id != item.id &&
              entry.status != ReturnValidationStatus.rejected,
        )
        .fold(0, (sum, entry) => sum + entry.pieces);
    final pieces = await _openForm<int>(
      _ReturnQuantityForm(
        title: 'Modifier le retour client',
        summary:
            widget.products
                .where((p) => p.id == item.productId)
                .firstOrNull
                ?.displayReference ??
            'Produit',
        maximum: max(0, sale.pieces - otherReturns),
        initial: item.pieces,
      ),
    );
    if (pieces == null || !mounted) return;
    if (item.status == ReturnValidationStatus.approved &&
        pieces < item.pieces &&
        item.pieces - pieces > widget.available(item.productId, item.depotId)) {
      return message(
        context,
        'La modification laisserait un stock négatif dans ce dépôt.',
      );
    }
    await _saveEdit(
      () => widget.database.updateSaleReturn(
        SaleReturn(
          id: item.id,
          saleId: item.saleId,
          productId: item.productId,
          depotId: item.depotId,
          pieces: pieces,
          createdAt: item.createdAt,
          status: item.status,
        ),
      ),
      'Retour modifié.',
    );
  }

  Future<void> _adjustStock() async {
    Product? product;
    Depot? depot;
    final quantity = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Correction exceptionnelle du stock'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LiquidSelectFormField<Product>(
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Produit'),
                items: widget.products
                    .map(
                      (item) => DropdownMenuItem(
                        value: item,
                        child: Text(
                          item.displayReference,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setDialogState(() => product = value),
              ),
              const SizedBox(height: 12),
              LiquidSelectFormField<Depot>(
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Dépôt'),
                items: widget.depots
                    .map(
                      (item) =>
                          DropdownMenuItem(value: item, child: Text(item.name)),
                    )
                    .toList(),
                onChanged: (value) => setDialogState(() => depot = value),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: quantity,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Écart en pièces (+ ou -)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    final delta = int.tryParse(quantity.text);
    if (accepted != true ||
        product == null ||
        depot == null ||
        delta == null ||
        delta == 0) {
      return;
    }
    await widget.database.adjustStock(
      productId: product!.id,
      depotId: depot!.id,
      pieces: delta,
    );
    await _finish('Correction de stock enregistrée.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Aura(
      child: SafeArea(
        child: Page(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: Icon(
                  Icons.arrow_back,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              Text(
                'Mode développeur',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  color: _atelierForeground(context),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Gérez les éléments de l’atelier. Vérifiez les détails avant chaque suppression.',
                style: TextStyle(color: AppPalette.coral),
              ),
              const SizedBox(height: 22),
              Glass(
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier une équipe de production'),
                      onTap: _editTeam,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.group_remove_outlined,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer une équipe de production'),
                      onTap: _deleteTeam,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.tune_rounded,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Corriger le stock'),
                      subtitle: const Text(
                        'Ajoute ou retire un écart traçable.',
                      ),
                      onTap: _adjustStock,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier un produit'),
                      onTap: _editProduct,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.delete_forever_rounded,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer un produit'),
                      onTap: _deleteProduct,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        Icons.edit_location_alt_outlined,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier un dépôt'),
                      onTap: _editDepot,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.delete_sweep_outlined,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer un dépôt'),
                      onTap: _deleteDepot,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier une catégorie'),
                      onTap: _editCategory,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        _WorkspaceIcons.categories,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer une catégorie'),
                      onTap: _deleteCategory,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(PhosphorIconsRegular.pencilSimple),
                      title: const Text('Modifier un modèle'),
                      onTap: _editModel,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.delete_outline_rounded,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer un modèle'),
                      subtitle: const Text(
                        'Les produits restent dans la catégorie.',
                      ),
                      onTap: _deleteModel,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier un fournisseur'),
                      onTap: _editSupplier,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.person_remove_alt_1_rounded,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer un fournisseur'),
                      onTap: _deleteSupplier,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier un client'),
                      onTap: _editClient,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.person_remove_alt_1_rounded,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer un client'),
                      onTap: _deleteClient,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.shopping_cart_checkout_rounded,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer un achat'),
                      onTap: _deletePurchase,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier un achat'),
                      onTap: _editPurchase,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        _WorkspaceIcons.sale,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer une vente'),
                      onTap: _deleteSale,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier une vente'),
                      onTap: _editSale,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        _WorkspaceIcons.machines,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer une machine'),
                      onTap: _deleteMachine,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier une machine'),
                      onTap: _editMachine,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.pending_actions_outlined,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer une opération'),
                      onTap: _deleteOperation,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier une opération'),
                      onTap: _editOperation,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.swap_horiz_rounded,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer un transfert'),
                      onTap: _deleteTransfer,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier un transfert'),
                      onTap: _editTransfer,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(
                        Icons.assignment_return_outlined,
                        color: Color(0xFFB91C1C),
                      ),
                      title: const Text('Supprimer un retour client'),
                      onTap: _deleteReturn,
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.pencilSimple,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: const Text('Modifier un retour client'),
                      onTap: _editReturn,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class DeviceRequestsPage extends StatefulWidget {
  const DeviceRequestsPage({
    super.key,
    required this.userName,
    this.loadRequests = SupabaseAccounts.pendingDeviceRequests,
    this.loadDevices = SupabaseAccounts.trustedDevices,
    this.loadPresence = SupabaseAccounts.devicePresence,
    this.setStatus = SupabaseAccounts.setDeviceStatus,
    this.userId,
  });

  final String Function(String userId) userName;
  final Future<List<DeviceAccessRequest>> Function() loadRequests;
  final Future<List<TrustedDevice>> Function() loadDevices;
  final Future<List<DevicePresence>> Function() loadPresence;
  final Future<void> Function(String deviceId, String status) setStatus;
  final String? userId;

  @override
  State<DeviceRequestsPage> createState() => _DeviceRequestsPageState();
}

class _DeviceRequestsPageState extends State<DeviceRequestsPage> {
  late Future<List<DeviceAccessRequest>> requests;
  late Future<List<TrustedDevice>> devices;
  late Future<List<DevicePresence>> presence;

  @override
  void initState() {
    super.initState();
    requests = widget.loadRequests();
    devices = widget.loadDevices();
    presence = widget.loadPresence();
  }

  void reload() => setState(() {
    requests = widget.loadRequests();
    devices = widget.loadDevices();
    presence = widget.loadPresence();
  });

  Future<void> changeStatus(TrustedDevice device, String status) async {
    try {
      await widget.setStatus(device.id, status);
      if (mounted) reload();
    } catch (_) {
      if (mounted) message(context, 'Impossible de modifier cet appareil.');
    }
  }

  Future<void> decide(
    DeviceAccessRequest request, {
    required bool approve,
    bool makePrimary = false,
  }) async {
    try {
      await SupabaseAccounts.decideDeviceRequest(
        request,
        approve: approve,
        makePrimary: makePrimary,
      );
      if (mounted) {
        message(
          context,
          approve
              ? (makePrimary
                    ? 'Appareil principal approuvé.'
                    : 'Appareil secondaire autorisé.')
              : 'Appareil refusé.',
        );
      }
      reload();
    } catch (_) {
      if (mounted) {
        message(
          context,
          'Impossible de traiter la demande. Vérifiez la limite de deux appareils principaux.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Demandes d’appareil'),
      actions: [
        IconButton(onPressed: reload, icon: const Icon(Icons.refresh_rounded)),
      ],
    ),
    body: Aura(child: _buildBody()),
  );

  Widget _buildBody() => FutureBuilder<List<DeviceAccessRequest>>(
    future: requests,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return Center(
          child: FilledButton.icon(
            onPressed: reload,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Réessayer'),
          ),
        );
      }
      final values = (snapshot.data ?? const <DeviceAccessRequest>[])
          .where(
            (request) =>
                widget.userId == null || request.userId == widget.userId,
          )
          .toList();
      return ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: values.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          if (index == values.length) {
            return FutureBuilder<List<TrustedDevice>>(
              future: devices,
              builder: (context, deviceSnapshot) {
                final items = (deviceSnapshot.data ?? const <TrustedDevice>[])
                    .where(
                      (device) =>
                          widget.userId == null ||
                          device.userId == widget.userId,
                    )
                    .toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Appareils',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (items.isEmpty) const Text('Aucun appareil approuvé.'),
                    ...items.map(
                      (device) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Glass(
                          radius: 22,
                          frosted: true,
                          padding: const EdgeInsets.all(4),
                          child: ListTile(
                            leading: FutureBuilder<List<DevicePresence>>(
                              future: presence,
                              builder: (context, snapshot) {
                                final matches = snapshot.data?.where(
                                  (item) => item.deviceId == device.id,
                                );
                                final online = matches?.firstOrNull?.online;
                                return Icon(
                                  Icons.circle,
                                  size: 14,
                                  color: online == null
                                      ? Theme.of(context).colorScheme.outline
                                      : online
                                      ? const Color(0xff24ae60)
                                      : Colors.grey,
                                );
                              },
                            ),
                            title: Text(device.label),
                            subtitle: Text(
                              '${device.email}\n'
                              '${device.primary ? 'Principal' : 'Secondaire'} · ${device.status}\n'
                              'Entrée : ${device.lastLoginAt == null ? '—' : dateText(device.lastLoginAt!)} · '
                              'Sortie : ${device.lastLogoutAt == null ? '—' : dateText(device.lastLogoutAt!)}',
                            ),
                            isThreeLine: true,
                            trailing: PopupMenuButton<String>(
                              onSelected: (value) =>
                                  changeStatus(device, value),
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'active',
                                  child: Text('Autoriser'),
                                ),
                                PopupMenuItem(
                                  value: 'suspended',
                                  child: Text('Suspendre'),
                                ),
                                PopupMenuItem(
                                  value: 'blocked',
                                  child: Text('Bloquer'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          }
          final request = values[index];
          return Glass(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.phonelink_lock_outlined),
                    title: Text(widget.userName(request.userId)),
                    subtitle: Text(
                      '${request.deviceLabel}\nDemandé le ${dateText(request.requestedAt)}',
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => decide(request, approve: false),
                        icon: const Icon(Icons.close_rounded),
                        label: const Text('Refuser'),
                      ),
                      FilledButton.icon(
                        onPressed: () => decide(request, approve: true),
                        icon: const Icon(Icons.check_rounded),
                        label: const Text('Autoriser cet appareil'),
                      ),
                      FilledButton.icon(
                        onPressed: () =>
                            decide(request, approve: true, makePrimary: true),
                        icon: const Icon(Icons.star_rounded),
                        label: const Text('Rendre principal'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

class UsersPage extends StatefulWidget {
  const UsersPage({
    super.key,
    required this.users,
    required this.admin,
    required this.onAdd,
    required this.onUpdate,
    required this.onLoadSessions,
    required this.onOpenPayroll,
    required this.onOpenDeviceRequests,
    this.signInWithEmail = true,
    this.loadLocalSecurityEvents,
    this.loadPresence,
  });
  final List<AppUser> users;
  final bool admin;
  final Future<AppUser> Function(AppUser) onAdd;
  final Future<void> Function(AppUser) onUpdate;
  final Future<List<UserSession>> Function(String) onLoadSessions;
  final VoidCallback onOpenPayroll;
  final VoidCallback onOpenDeviceRequests;
  final bool signInWithEmail;
  final Future<List<Map<String, dynamic>>> Function()? loadLocalSecurityEvents;
  final Future<List<DevicePresence>> Function()? loadPresence;
  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  List<DevicePresence>? presence;
  Timer? presenceTimer;
  bool presenceLoading = false;

  @override
  void initState() {
    super.initState();
    if (widget.loadPresence != null) {
      unawaited(refreshPresence());
      presenceTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => unawaited(refreshPresence()),
      );
    }
  }

  Future<void> refreshPresence() async {
    if (presenceLoading || widget.loadPresence == null) return;
    presenceLoading = true;
    try {
      final value = await widget.loadPresence!().timeout(
        const Duration(seconds: 10),
      );
      if (mounted) setState(() => presence = value);
    } catch (_) {
      if (mounted) setState(() => presence = null);
    } finally {
      presenceLoading = false;
    }
  }

  @override
  void dispose() {
    presenceTimer?.cancel();
    super.dispose();
  }

  Future<void> add() async {
    final user = await Navigator.push<AppUser>(
      context,
      MaterialPageRoute(
        builder: (_) => UserForm(signInWithEmail: widget.signInWithEmail),
      ),
    );
    if (user != null) {
      try {
        await widget.onAdd(user);
        if (mounted) setState(() {});
      } on StateError catch (error) {
        if (mounted) message(context, error.message);
      }
    }
  }

  Future<void> open(AppUser user) async {
    final changed = await Navigator.push<AppUser>(
      context,
      MaterialPageRoute(
        builder: (_) => UserDetailsPage(
          user: user,
          canManage: widget.admin,
          loadSessions: widget.onLoadSessions,
          canManageDevices: widget.admin && widget.loadPresence != null,
        ),
      ),
    );
    if (changed != null) {
      try {
        await widget.onUpdate(changed);
        if (mounted) setState(() {});
      } on StateError catch (error) {
        if (mounted) message(context, error.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleUsers = widget.admin
        ? widget.users
        : widget.users.where((user) => !user.isPrivateOwner).toList();
    final connectedDevices = presence?.where((item) => item.online).length;
    final scheme = Theme.of(context).colorScheme;
    return Page(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHero(
            icon: _WorkspaceIcons.team,
            title: 'Équipe',
            subtitle: '${visibleUsers.length} membre(s) de l’atelier.',
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Gérer les membres',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
              if (widget.admin) ...[
                OutlinedButton.icon(
                  onPressed: widget.onOpenPayroll,
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Paie'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: widget.onOpenDeviceRequests,
                  icon: const Icon(Icons.phonelink_lock_outlined),
                  label: const Text('Appareils'),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SecurityActivityPage(
                        loadLocalEvents: widget.loadLocalSecurityEvents,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.security_rounded),
                  label: const Text('Sécurité'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: add,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Ajouter'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          if (widget.loadPresence != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                connectedDevices == null
                    ? 'État de connexion indisponible'
                    : '$connectedDevices appareil(s) connecté(s)',
              ),
            ),
          Glass(
            child: Column(
              children: visibleUsers
                  .map(
                    (u) => ListTile(
                      onTap: () => open(u),
                      leading: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          CircleAvatar(
                            backgroundColor: scheme.primary.withValues(
                              alpha: .16,
                            ),
                            foregroundColor:
                                scheme.brightness == Brightness.dark
                                ? scheme.onPrimaryContainer
                                : AppPalette.primaryDark,
                            child: Text(
                              u.fullName.substring(0, 1).toUpperCase(),
                            ),
                          ),
                          if (presence != null)
                            Positioned(
                              right: -1,
                              bottom: -1,
                              child: Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color:
                                      presence!.any(
                                        (item) =>
                                            item.userId == u.id && item.online,
                                      )
                                      ? const Color(0xff24ae60)
                                      : Colors.grey,
                                  border: Border.all(
                                    color: scheme.surface,
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      title: Text(
                        u.fullName,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        presence == null
                            ? '@${u.username} · ${u.status.label}'
                            : '@${u.username} · ${presence!.where((item) => item.userId == u.id && item.online).length} appareil(s) connecté(s)',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }
}

class DepotForm extends StatefulWidget {
  const DepotForm({super.key, this.initial});
  final Depot? initial;
  @override
  State<DepotForm> createState() => _DepotFormState();
}

class StockTransferForm extends StatefulWidget {
  const StockTransferForm({
    super.key,
    required this.products,
    required this.categories,
    this.catalogFamilies = const [],
    required this.depots,
    required this.available,
    this.initialDraft,
  });
  final List<Product> products;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final List<Depot> depots;
  final int Function(String productId, String depotId) available;
  final StockTransfer? initialDraft;
  @override
  State<StockTransferForm> createState() => _StockTransferFormState();
}

class _StockTransferFormState extends State<StockTransferForm> {
  final form = GlobalKey<FormState>();
  final pieces = TextEditingController();
  String? productId;
  String? sourceDepotId;
  String? destinationDepotId;

  @override
  void initState() {
    super.initState();
    final draft = widget.initialDraft;
    if (draft == null) return;
    productId = draft.productId;
    sourceDepotId = draft.sourceDepotId;
    destinationDepotId = draft.destinationDepotId;
    pieces.text = '${draft.pieces}';
  }

  @override
  void dispose() {
    pieces.dispose();
    super.dispose();
  }

  void save() {
    if (!(form.currentState?.validate() ?? false)) return;
    if (productId == null) {
      message(context, 'Choisissez un produit.');
      return;
    }
    final quantity = int.tryParse(pieces.text) ?? 0;
    if (sourceDepotId == null ||
        destinationDepotId == null ||
        sourceDepotId == destinationDepotId ||
        quantity <= 0 ||
        quantity > widget.available(productId!, sourceDepotId!)) {
      message(context, 'Vérifiez les dépôts et la quantité disponible.');
      return;
    }
    Navigator.pop(
      context,
      StockTransfer(
        id:
            widget.initialDraft?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        productId: productId!,
        sourceDepotId: sourceDepotId!,
        destinationDepotId: destinationDepotId!,
        pieces: quantity,
        createdAt: widget.initialDraft?.createdAt ?? DateTime.now(),
        draft: widget.initialDraft?.draft ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: widget.initialDraft == null
        ? 'Transférer le stock'
        : 'Modifier le transfert',
    icon: PhosphorIconsRegular.arrowsLeftRight,
    subtitle: widget.initialDraft?.draft == false
        ? null
        : 'Le transfert reste en brouillon jusqu’à sa validation.',
    child: Form(
      key: form,
      child: Column(
        children: [
          CatalogProductBrowser(
            products: widget.products,
            categories: widget.categories,
            initialProductId: widget.initialDraft?.productId,
            catalogFamilies: widget.catalogFamilies,
            buildProducts: (products) => ProductPicker(
              products: products,
              selected: productId == null ? <String>{} : {productId!},
              onTap: (product) => setState(() => productId = product.id),
            ),
          ),
          if (widget.products
                  .where((product) => product.id == productId)
                  .firstOrNull
              case final product?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Produit sélectionné : ${product.displayReference}'),
            ),
          const SizedBox(height: 12),
          LiquidSelectFormField<String>(
            initialValue: sourceDepotId,
            decoration: const InputDecoration(labelText: 'Dépôt de départ *'),
            items: widget.depots
                .map(
                  (item) =>
                      DropdownMenuItem(value: item.id, child: Text(item.name)),
                )
                .toList(),
            onChanged: (value) => setState(() => sourceDepotId = value),
            validator: (value) =>
                value == null ? 'Choisissez le dépôt de départ.' : null,
          ),
          const SizedBox(height: 12),
          LiquidSelectFormField<String>(
            initialValue: destinationDepotId,
            decoration: const InputDecoration(labelText: 'Dépôt d’arrivée *'),
            items: widget.depots
                .map(
                  (item) =>
                      DropdownMenuItem(value: item.id, child: Text(item.name)),
                )
                .toList(),
            onChanged: (value) => setState(() => destinationDepotId = value),
            validator: (value) =>
                value == null ? 'Choisissez le dépôt d’arrivée.' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: pieces,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: 'Quantité (pièces) *',
              helperText: productId != null && sourceDepotId != null
                  ? 'Disponible : ${widget.available(productId!, sourceDepotId!)} pièce(s)'
                  : null,
            ),
            validator: (value) => (int.tryParse(value ?? '') ?? 0) > 0
                ? null
                : 'Indiquez une quantité valide.',
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: save,
              icon: const Icon(Icons.send_rounded),
              label: Text(
                widget.initialDraft == null
                    ? 'Envoyer à la validation'
                    : 'Enregistrer les modifications',
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _DepotFormState extends State<DepotForm> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.initial?.name);
  late final note = TextEditingController(text: widget.initial?.note);
  late Uint8List? image = widget.initial?.image;
  late DepotType? type = widget.initial == null
      ? null
      : widget.initial?.type ?? DepotType.stock;

  @override
  void dispose() {
    name.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    final source = await _chooseWorkshopPhotoSource(context);
    if (source == null || !mounted) return;
    final photo = await _pickWorkshopPhoto(context, source);
    if (photo != null && mounted) setState(() => image = photo);
  }

  void save() {
    if (!(form.currentState?.validate() ?? false)) return;
    if (widget.initial == null && image == null) {
      message(context, 'Prenez une photo du dépôt avant de continuer.');
      return;
    }
    final description = note.text.trim();
    Navigator.pop(
      context,
      Depot(
        id:
            widget.initial?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: name.text.trim(),
        image: image,
        type: type,
        // Omission means an older client never saw the note. An empty string
        // explicitly clears a note that this device could edit.
        note: description.isEmpty && widget.initial?.note == null
            ? null
            : description,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: widget.initial == null ? 'Ajouter un dépôt' : 'Modifier le dépôt',
    icon: _WorkspaceIcons.stock,
    child: Form(
      key: form,
      child: Column(
        children: [
          TextFormField(
            controller: name,
            decoration: const InputDecoration(
              labelText: 'Nom du dépôt *',
              prefixIcon: Icon(_WorkspaceIcons.stock, size: 19),
            ),
            validator: required,
          ),
          const SizedBox(height: 12),
          LiquidSelectFormField<DepotType>(
            initialValue: type,
            decoration: const InputDecoration(labelText: 'Type de dépôt *'),
            items: [
              for (final type in DepotType.values)
                DropdownMenuItem(value: type, child: Text(type.label)),
            ],
            onChanged: (value) => setState(() => type = value),
            validator: (value) =>
                value == null ? 'Choisissez le type de dépôt.' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: note,
            maxLength: Depot.noteMaxLength,
            maxLines: 1,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Note (facultative)',
              hintText: 'Ex. À côté de l’entrée principale',
              prefixIcon: Icon(Icons.notes_rounded, size: 19),
            ),
            validator: (value) {
              final text = value?.trim() ?? '';
              if (text.runes.length > Depot.noteMaxLength) {
                return 'Limitez la note à ${Depot.noteMaxLength} caractères.';
              }
              if (RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]').hasMatch(text)) {
                return 'La note doit tenir sur une seule ligne.';
              }
              return null;
            },
          ),
          const SizedBox(height: 14),
          ImageInput(
            bytes: image,
            label: widget.initial == null
                ? 'Photo du dépôt *'
                : 'Photo du dépôt',
            onTap: pick,
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: save,
              child: const Text('Enregistrer le dépôt'),
            ),
          ),
        ],
      ),
    ),
  );
}

class ProductKindPage extends StatelessWidget {
  const ProductKindPage({super.key});

  static const _types = [
    CatalogProductType.sheet,
    CatalogProductType.trsTube,
    CatalogProductType.pvcTube,
    CatalogProductType.other,
  ];

  @override
  Widget build(BuildContext context) => FormShell(
    title: 'Type de produit',
    icon: _WorkspaceIcons.products,
    subtitle: 'Choisissez le type avant de renseigner le produit.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _types
          .map(
            (type) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => Navigator.pop(context, type),
                child: Glass(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Icon(
                        type == CatalogProductType.sheet
                            ? Icons.layers_outlined
                            : _WorkspaceIcons.products,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          type.label,
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                ),
              ),
            ),
          )
          .toList(),
    ),
  );
}

class ProductForm extends StatefulWidget {
  const ProductForm({
    super.key,
    required this.kind,
    required this.depots,
    required this.categories,
    this.catalogFamilies = const [],
    this.catalogType,
    this.initialCategoryId,
    this.initialModelId,
    this.lockClassification = false,
    this.existingMontages = const [],
    this.allowInitialStockEdit = true,
    this.photoSync,
    this.onManageCatalog,
    this.initial,
  });
  final ProductKind kind;
  final Product? initial;
  final List<Depot> depots;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final CatalogProductType? catalogType;
  final String? initialCategoryId;
  final String? initialModelId;
  final bool lockClassification;
  final List<Product> existingMontages;
  final bool allowInitialStockEdit;
  final CloudSyncClient? photoSync;
  final Future<List<ProductCategory>> Function()? onManageCatalog;

  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> {
  final form = GlobalKey<FormState>();
  final productNameInput = TextEditingController();
  final reference = TextEditingController();
  final length = TextEditingController();
  final width = TextEditingController();
  final metersPerPiece = TextEditingController();
  final thickness = TextEditingController();
  final diameter = TextEditingController();
  final note = TextEditingController();
  final initialStock = TextEditingController(text: '0');
  final _montageDrafts = <int, _MontageDraft>{};
  final _customMontages = <int>{};
  Uint8List? image;
  bool _pickingPhoto = false;
  String? initialDepotId;
  String? categoryId;
  String? modelId;
  late var _categories = widget.categories;
  late MaterialType material =
      widget.catalogType?.fixedMaterial ??
      (isManufactured ? MaterialType.pvc : MaterialType.steel);
  late bool productionInput = hasStandardMeasurements && !isPerforatedSheet;
  late bool productionOutput = isManufactured || isPerforatedSheet;
  LengthUnit lengthUnit = LengthUnit.meter;
  LengthUnit widthUnit = LengthUnit.meter;
  ThicknessUnit thicknessUnit = ThicknessUnit.millimeter;
  HoseUnit hoseUnit = HoseUnit.piece;
  InventoryUnit stockUnit = InventoryUnit.piece;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial == null) {
      categoryId = widget.initialCategoryId;
      modelId = widget.initialModelId;
      return;
    }
    productNameInput.text = initial.name;
    reference.text = initial.reference;
    lengthUnit = initial.lengthUnit;
    length.text = (initial.lengthMeters / lengthUnit.metres).toString();
    width.text = initial.width.toString();
    thickness.text = initial.thickness.toString();
    diameter.text = initial.diameter?.toString() ?? '';
    metersPerPiece.text = (initial.metersPerPiece ?? initial.lengthMeters)
        .toString();
    note.text = initial.note ?? '';
    initialStock.text = initial.initialStock.toString();
    initialDepotId =
        widget.depots.any((depot) => depot.id == initial.initialDepotId)
        ? initial.initialDepotId
        : null;
    image = initial.image;
    material = initial.material;
    hoseUnit = initial.hoseUnit;
    stockUnit = initial.stockUnit;
    productionInput = initial.canBeUsedInMachine;
    productionOutput = initial.productionOutput ?? initial.manufactured;
    final id = _catalogMembershipId(initial);
    final candidates = widget.categories.where(
      (category) => category.productIds.contains(id),
    );
    final category =
        candidates.where((item) => item.id != _legacyCategoryId).firstOrNull ??
        candidates.firstOrNull;
    categoryId = category?.id;
    modelId = category?.models
        .where((model) => model.productIds.contains(id))
        .firstOrNull
        ?.id;
  }

  @override
  void dispose() {
    productNameInput.dispose();
    reference.dispose();
    length.dispose();
    width.dispose();
    metersPerPiece.dispose();
    thickness.dispose();
    diameter.dispose();
    note.dispose();
    initialStock.dispose();
    super.dispose();
  }

  bool get isManufactured => widget.kind == ProductKind.manufactured;
  bool get usesMontages =>
      widget.initial?.isTubeMontage != true &&
      widget.catalogType?.supportsMontages == true;
  bool get showsBaseStock =>
      !usesMontages || (widget.initial?.initialStock ?? 0) > 0;
  bool get isOther => widget.catalogType == CatalogProductType.other;
  bool get isPerforatedSheet =>
      widget.catalogType == CatalogProductType.perforatedSheet;
  bool get hasStandardMeasurements =>
      widget.kind == ProductKind.standard && !isOther;
  bool get isHose => widget.kind == ProductKind.hose;
  bool get isDiameterBased => widget.kind == ProductKind.diameter;
  bool get usesDimensionFields => hasStandardMeasurements || isManufactured;
  double get lengthMeters => isHose
      ? (hoseUnit == HoseUnit.piece ? number(metersPerPiece.text) : 1)
      : number(length.text) * lengthUnit.metres;
  double get widthMeters => number(width.text) * widthUnit.metres;
  double get thicknessMillimetres =>
      number(thickness.text) * thicknessUnit.millimetres;
  // The field bound to [length] is intentionally labelled "Largeur" in the
  // form. Use one explicit canonical unit for the diameter formulas.
  double get enteredLengthCentimetres => widthMeters * 100;
  double get enteredWidthCentimetres => lengthMeters * 100;
  double get enteredThicknessCentimetres => thicknessMillimetres / 10;
  double get estimatedKilograms => kilogramsForDimensions(
    widthMeters: widthMeters,
    lengthMeters: lengthMeters,
    thicknessMillimetres: thicknessMillimetres,
    densityKilogramsPerCubicMeter: material.density,
  );
  double? get calculatedOutsideDiameter =>
      hasStandardMeasurements && number(length.text) > 0
      ? enteredWidthCentimetres / 3.14
      : null;
  double? get calculatedInsideDiameter => calculatedOutsideDiameter == null
      ? null
      : calculatedOutsideDiameter! - (2 * enteredThicknessCentimetres);
  ProductCategory? get selectedCategory =>
      _categories.where((category) => category.id == categoryId).firstOrNull;

  Future<void> _manageCatalog() async {
    final refreshed = await widget.onManageCatalog!();
    if (!mounted) return;
    setState(() {
      _categories = refreshed;
      final category = selectedCategory;
      if (category == null) categoryId = null;
      if (category?.models.any((model) => model.id == modelId) != true) {
        modelId = null;
      }
    });
  }

  String get productName => productNameInput.text.trim();

  Future<void> pick() async {
    if (_pickingPhoto) return;
    _pickingPhoto = true;
    try {
      final Uint8List? photo;
      if (widget.initial == null) {
        photo = await _captureFormPhoto(
          context,
          widget.photoSync,
          _PhonePhotoPurpose.product,
        );
      } else {
        final source = await _chooseWorkshopPhotoSource(context);
        if (source == null || !mounted) return;
        photo = await _pickWorkshopPhoto(context, source);
      }
      if (photo != null && mounted) setState(() => image = photo);
    } finally {
      _pickingPhoto = false;
    }
  }

  void save() {
    final validFields = form.currentState?.validate() ?? false;
    final category = selectedCategory;
    if (!validFields || category == null) {
      message(context, 'Remplissez les champs obligatoires.');
      return;
    }
    if (usesMontages && widget.initial == null && _montageDrafts.isEmpty) {
      message(context, 'Sélectionnez au moins une longueur de montage.');
      return;
    }
    final product = Product(
      id:
          widget.initial?.id ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      name: productName,
      reference: widget.catalogType != null
          ? widget.initial?.reference ?? ''
          : hasStandardMeasurements && widget.initial != null
          ? widget.initial!.reference
          : reference.text.trim().isEmpty
          ? productName
          : reference.text.trim(),
      width: widget.initial?.isTubeMontage == true
          ? widget.initial!.width
          : usesDimensionFields
          ? widthMeters
          : widget.initial?.width ?? 0,
      lengthMeters: lengthMeters,
      lengthUnit: isHose ? LengthUnit.meter : lengthUnit,
      thickness: hasStandardMeasurements
          ? thicknessMillimetres
          : widget.initial?.thickness ?? 0,
      kind: widget.kind,
      hoseUnit: hoseUnit,
      metersPerPiece: isHose && hoseUnit == HoseUnit.piece
          ? lengthMeters
          : null,
      diameter: isDiameterBased || isManufactured
          ? number(diameter.text)
          : widget.initial?.diameter,
      diameterIsExternal: widget.initial?.diameterIsExternal ?? true,
      diameterCalculatedFromDimensions:
          widget.initial?.diameterCalculatedFromDimensions ?? false,
      parentProductId: widget.initial?.parentProductId,
      initialStock: !widget.allowInitialStockEdit && widget.initial != null
          ? widget.initial!.initialStock
          : showsBaseStock
          ? int.parse(initialStock.text)
          : 0,
      initialDepotId: !widget.allowInitialStockEdit && widget.initial != null
          ? widget.initial!.initialDepotId
          : initialDepotId ?? 'general-depot',
      material: isHose
          ? widget.initial?.material ?? MaterialType.pvc
          : material,
      productionInput: isOther
          ? false
          : (usesDimensionFields
                ? productionInput
                : widget.initial?.productionInput),
      productionOutput: isOther
          ? false
          : (usesDimensionFields
                ? productionOutput
                : widget.initial?.productionOutput),
      catalogType: widget.catalogType,
      note: isOther ? note.text.trim() : widget.initial?.note,
      stockUnit: isOther
          ? stockUnit
          : widget.initial?.stockUnit ?? InventoryUnit.piece,
      image: image,
    );
    Navigator.pop(
      context,
      ProductCreation(
        categoryId: category.id,
        modelId: modelId,
        product: product,
        montages: [
          for (final entry in _montageDrafts.entries)
            _tubeMontageProduct(
              product,
              entry.key,
              widget.allowInitialStockEdit
                  ? int.parse(entry.value.quantity)
                  : 0,
              entry.value.depotId ?? 'general-depot',
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSpecifications =
        isHose || usesDimensionFields || isDiameterBased || isOther;
    return FormShell(
      title: widget.initial == null
          ? 'Ajouter un produit'
          : 'Modifier le produit',
      icon: _WorkspaceIcons.products,
      subtitle: widget.catalogType?.label ?? widget.kind.label,
      maxWidth: 900,
      child: Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _FormSection(
              title: 'Identification',
              icon: PhosphorIconsRegular.tag,
              child: _FormPair(
                minWidth: 640,
                secondFlex: 2,
                first: ImageInput(
                  bytes: image,
                  label: 'Photo du produit (facultative)',
                  hint: widget.initial != null
                      ? null
                      : Platform.isWindows
                      ? 'Photographier par QR'
                      : 'Prendre une photo',
                  onTap: pick,
                ),
                second: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: productNameInput,
                      maxLength: 120,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Nom du produit *',
                        prefixIcon: Icon(_WorkspaceIcons.products, size: 19),
                      ),
                      validator: required,
                    ),
                    const SizedBox(height: 12),
                    ..._classificationFields(),
                    if (widget.catalogType == null &&
                        !hasStandardMeasurements) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: reference,
                        decoration: const InputDecoration(
                          labelText: 'Référence *',
                        ),
                        validator: required,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (hasSpecifications) ...[
              const SizedBox(height: 14),
              _FormSection(
                title: 'Caractéristiques',
                icon: PhosphorIconsRegular.slidersHorizontal,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isHose) ..._hoseFields(context),
                    if (usesDimensionFields) ..._dimensionFields(context),
                    if (isDiameterBased || isManufactured) ...[
                      if (isManufactured) const SizedBox(height: 12),
                      TextFormField(
                        controller: diameter,
                        decoration: const InputDecoration(
                          labelText: 'Diamètre (mm) *',
                          prefixIcon: Icon(
                            PhosphorIconsRegular.ruler,
                            size: 19,
                          ),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        validator: positive,
                      ),
                    ],
                    if (isOther)
                      TextFormField(
                        controller: note,
                        decoration: const InputDecoration(labelText: 'Note *'),
                        minLines: 2,
                        maxLines: 4,
                        maxLength: 1000,
                        validator: (value) =>
                            required(value) ??
                            (RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]')
                                    .hasMatch(value ?? '')
                                ? 'La note contient un caractère invalide.'
                                : null),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (usesMontages) ...[
              _FormSection(
                title: 'Montages et stock de départ',
                icon: Icons.straighten_rounded,
                child: _montageFields(),
              ),
              if (showsBaseStock) const SizedBox(height: 14),
            ],
            if (showsBaseStock)
              _FormSection(
                title: usesMontages
                    ? 'Stock existant sans montage'
                    : 'Stock de départ',
                icon: _WorkspaceIcons.stock,
                child: _initialInventory(),
              ),
            const SizedBox(height: 18),
            _FormSubmit(onPressed: save, label: 'Enregistrer le produit'),
          ],
        ),
      ),
    );
  }

  List<Widget> _hoseFields(BuildContext context) => [
    const Text(
      'Unité du tuyau *',
      style: TextStyle(fontWeight: FontWeight.w700),
    ),
    const SizedBox(height: 8),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: SegmentedButton<HoseUnit>(
        segments: const [
          ButtonSegment(value: HoseUnit.piece, label: Text('Pièce')),
          ButtonSegment(value: HoseUnit.meter, label: Text('Mètre')),
        ],
        selected: {hoseUnit},
        onSelectionChanged: (value) => setState(() => hoseUnit = value.first),
      ),
    ),
    if (hoseUnit == HoseUnit.piece) ...[
      const SizedBox(height: 12),
      TextFormField(
        controller: metersPerPiece,
        decoration: const InputDecoration(
          labelText: 'Mètres dans chaque pièce *',
        ),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: positive,
      ),
    ],
    const SizedBox(height: 10),
    Text(
      hoseUnit == HoseUnit.piece
          ? 'Le stock sera saisi en pièces et le total en mètres sera calculé automatiquement.'
          : 'Le stock sera saisi directement en mètres.',
      style: Theme.of(context).textTheme.bodySmall,
    ),
  ];

  List<Widget> _dimensionFields(BuildContext context) => [
    if (widget.catalogType?.fixedMaterial == null) ...[
      const Text(
        'Matière du produit *',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: SegmentedButton<MaterialType>(
          segments: [
            ButtonSegment(
              value: isManufactured ? MaterialType.trs : MaterialType.steel,
              label: Text(isManufactured ? 'TRS' : 'Fer / acier'),
            ),
            const ButtonSegment(value: MaterialType.pvc, label: Text('PVC')),
          ],
          selected: {material},
          onSelectionChanged: (value) => setState(() {
            material = value.first;
            if (isManufactured && material == MaterialType.trs) {
              productionInput = false;
            }
          }),
        ),
      ),
      const SizedBox(height: 8),
    ],
    _FormPair(
      first: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Matière première'),
        subtitle: const Text('Peut être consommée par une machine.'),
        value: productionInput,
        onChanged: material == MaterialType.trs
            ? null
            : (value) => setState(() => productionInput = value),
      ),
      second: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Produit fini'),
        subtitle: const Text('Peut être choisi comme sortie de production.'),
        value: productionOutput,
        onChanged: isManufactured
            ? null
            : (value) => setState(() => productionOutput = value),
      ),
    ),
    const SizedBox(height: 12),
    _FormPair(
      first: _dimensionInput(
        controller: width,
        label: 'Longueur *',
        unit: widthUnit,
        units: LengthUnit.values,
        unitLabel: (value) => value.label,
        onUnitChanged: (value) => widthUnit = value,
        locked: widget.initial?.isTubeMontage == true,
      ),
      second: _dimensionInput(
        controller: length,
        label: 'Largeur *',
        unit: lengthUnit,
        units: LengthUnit.values,
        unitLabel: (value) => value.label,
        onUnitChanged: (value) => lengthUnit = value,
      ),
    ),
    if (hasStandardMeasurements) ...[
      const SizedBox(height: 12),
      _FormPair(
        first: _dimensionInput(
          controller: thickness,
          label: 'Épaisseur *',
          unit: thicknessUnit,
          units: ThicknessUnit.values,
          unitLabel: (value) => value.label,
          onUnitChanged: (value) => thicknessUnit = value,
        ),
        second: _dimensionSummary(context),
      ),
    ],
  ];

  Widget _dimensionInput<T>({
    required TextEditingController controller,
    required String label,
    required T unit,
    required List<T> units,
    required String Function(T) unitLabel,
    required ValueChanged<T> onUnitChanged,
    bool locked = false,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: TextFormField(
          controller: controller,
          readOnly: locked,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: label),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: positive,
        ),
      ),
      const SizedBox(width: 8),
      SizedBox(
        width: 92,
        child: LiquidSelectFormField<T>(
          initialValue: unit,
          decoration: const InputDecoration(labelText: 'Unité'),
          items: [
            for (final value in units)
              DropdownMenuItem(value: value, child: Text(unitLabel(value))),
          ],
          onChanged: locked
              ? null
              : (value) {
                  if (value != null) setState(() => onUnitChanged(value));
                },
        ),
      ),
    ],
  );

  Widget _dimensionSummary(BuildContext context) {
    final outside = calculatedOutsideDiameter;
    final inside = calculatedInsideDiameter;
    final color = Theme.of(context).colorScheme;
    final details = outside == null || inside == null
        ? 'Saisissez les dimensions pour afficher les diamètres et le poids.'
        : 'Conversions utilisées\n'
              'Longueur : ${formatNumber(number(width.text))} ${widthUnit.label} = ${formatNumber(enteredLengthCentimetres)} cm\n'
              'Largeur : ${formatNumber(number(length.text))} ${lengthUnit.label} = ${formatNumber(enteredWidthCentimetres)} cm\n'
              'Épaisseur : ${formatNumber(number(thickness.text))} ${thicknessUnit.label} = ${formatNumber(enteredThicknessCentimetres)} cm\n\n'
              'Diamètre extérieur : ${formatNumber(enteredWidthCentimetres)} ÷ π = Ø ${formatNumber(outside)} cm\n'
              'Diamètre intérieur : ${formatNumber(outside)} − (2 × ${formatNumber(enteredThicknessCentimetres)}) = Ø ${formatNumber(inside)} cm\n\n'
              'Nom du produit : $productName\n'
              'Poids estimé : ${formatWeight(estimatedKilograms)} / pièce';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(PhosphorIconsRegular.info, size: 17, color: color.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              details,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: color.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _initialInventory() => _FormPair(
    first: isOther
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: initialStock,
                      enabled: widget.allowInitialStockEdit,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Quantité initiale *',
                      ),
                      validator: (value) {
                        final count = int.tryParse(value ?? '');
                        return count == null || count < 0
                            ? 'Indiquez une quantité valide.'
                            : null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 145,
                    child: LiquidSelectFormField<InventoryUnit>(
                      initialValue: stockUnit,
                      decoration: const InputDecoration(labelText: 'Unité *'),
                      items: [
                        for (final value in InventoryUnit.values)
                          DropdownMenuItem(
                            value: value,
                            child: Text(value.label),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => stockUnit = value);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Cette unité sera utilisée pour le stock, les achats et les ventes.',
              ),
            ],
          )
        : TextFormField(
            controller: initialStock,
            enabled: widget.allowInitialStockEdit,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: isHose && hoseUnit == HoseUnit.meter
                  ? 'Stock initial (mètres) *'
                  : 'Stock initial (pièces) *',
              helperText: isManufactured
                  ? 'Quantité déjà disponible avant les nouvelles productions.'
                  : null,
            ),
            validator: (value) {
              final count = int.tryParse(value ?? '');
              return count == null || count < 0
                  ? 'Indiquez une quantité valide.'
                  : null;
            },
          ),
    second: LiquidSelectFormField<String>(
      initialValue: initialDepotId,
      decoration: const InputDecoration(
        labelText: 'Dépôt du stock initial *',
        prefixIcon: Icon(_WorkspaceIcons.stock, size: 19),
      ),
      items: [
        for (final depot in widget.depots)
          DropdownMenuItem(value: depot.id, child: Text(depot.name)),
      ],
      onChanged: widget.allowInitialStockEdit
          ? (value) => setState(() => initialDepotId = value)
          : null,
      validator: (value) => value == null ? 'Choisissez un dépôt.' : null,
    ),
  );

  Widget _montageFields() {
    final saved = {
      for (final montage in widget.existingMontages)
        (montage.width * 1000).round(): montage,
    };
    final options = {
      ..._standardTubeMontages,
      ..._customMontages,
      ...saved.keys,
    };
    final lengths = options.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Choisissez une ou plusieurs longueurs de montage.'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final length in lengths)
              FilterChip(
                label: Text(_montageLabel(length)),
                selected:
                    saved.containsKey(length) ||
                    _montageDrafts.containsKey(length),
                onSelected: saved.containsKey(length)
                    ? null
                    : (selected) {
                        setState(() {
                          if (selected) {
                            _montageDrafts[length] = _MontageDraft();
                          } else {
                            _montageDrafts.remove(length);
                          }
                        });
                      },
              ),
            OutlinedButton.icon(
              onPressed: () async {
                final length = await _askMontageLength(context, options);
                if (length == null || !mounted) return;
                setState(() {
                  _customMontages.add(length);
                  _montageDrafts[length] = _MontageDraft();
                });
              },
              icon: const Icon(Icons.add),
              label: const Text('Ajouter un montage'),
            ),
          ],
        ),
        for (final length in lengths)
          if (_montageDrafts[length] case final draft?)
            Padding(
              key: ValueKey(length),
              padding: const EdgeInsets.only(top: 12),
              child: _FormPair(
                first: TextFormField(
                  initialValue: draft.quantity,
                  enabled: widget.allowInitialStockEdit,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText:
                        'Stock initial · ${_montageLabel(length)} (pièces)',
                  ),
                  onChanged: (value) => draft.quantity = value,
                  validator: (value) {
                    final count = int.tryParse(value ?? '');
                    return count == null ||
                            count < 0 ||
                            count > 9007199254740991
                        ? 'Indiquez une quantité valide.'
                        : null;
                  },
                ),
                second: LiquidSelectFormField<String>(
                  initialValue: draft.depotId,
                  decoration: const InputDecoration(labelText: 'Dépôt'),
                  items: [
                    for (final depot in widget.depots)
                      DropdownMenuItem(
                        value: depot.id,
                        child: Text(depot.name),
                      ),
                  ],
                  onChanged: widget.allowInitialStockEdit
                      ? (value) => draft.depotId = value
                      : null,
                  validator: (value) =>
                      (int.tryParse(draft.quantity) ?? 0) > 0 && value == null
                      ? 'Choisissez un dépôt.'
                      : null,
                ),
              ),
            ),
      ],
    );
  }

  List<Widget> _classificationFields() {
    final category = selectedCategory;
    final models = category?.models ?? const <ProductModel>[];
    return [
      _FormPair(
        minWidth: 440,
        first: LiquidSelectFormField<String>(
          key: ValueKey(categoryId),
          initialValue: categoryId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Catégorie *',
            prefixIcon: Icon(_WorkspaceIcons.categories, size: 19),
          ),
          items: [
            for (final item in _categories)
              DropdownMenuItem(value: item.id, child: Text(item.name)),
          ],
          onChanged: widget.lockClassification || _categories.isEmpty
              ? null
              : (value) => setState(() {
                  categoryId = value;
                  modelId = null;
                }),
          validator: (value) => _categories.any((item) => item.id == value)
              ? null
              : 'Choisissez une catégorie.',
        ),
        second: LiquidSelectFormField<String>(
          key: ValueKey((category?.id, modelId)),
          initialValue: modelId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Modèle (facultatif)',
            prefixIcon: Icon(PhosphorIconsRegular.stack, size: 19),
          ),
          items: [
            for (final model in models)
              DropdownMenuItem(value: model.id, child: Text(model.name)),
          ],
          onChanged: widget.lockClassification || models.isEmpty
              ? null
              : (value) => setState(() => modelId = value),
          validator: (_) => null,
        ),
      ),
      if (_categories.isEmpty) ...[
        const SizedBox(height: 8),
        Text('Créez une catégorie pour ajouter un produit.'),
        if (widget.onManageCatalog != null)
          TextButton(
            onPressed: _manageCatalog,
            child: const Text('Gérer les catégories'),
          ),
      ],
    ];
  }
}

class StockForm extends StatefulWidget {
  const StockForm({
    super.key,
    required this.products,
    required this.categories,
    this.catalogFamilies = const [],
    required this.stock,
    required this.depots,
    required this.suppliers,
    required this.onAddSupplier,
    this.canPreviewAttachments = false,
    this.photoSync,
    this.receiptScanner,
    this.onSavePurchases,
    this.onNewReceiptSupplier,
    this.initialProductId,
    this.initialDraft,
    this.existingPhotos,
    this.capturePreview,
    this.capturedPhotoCount = 0,
  });
  final List<Product> products;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final int Function(String) stock;
  final List<Depot> depots;
  final List<Supplier> suppliers;
  final Future<Supplier?> Function()? onAddSupplier;
  final bool canPreviewAttachments;
  final CloudSyncClient? photoSync;
  final PurchaseReceiptScanner? receiptScanner;
  final Future<void> Function(List<StockAddition>)? onSavePurchases;
  final Future<Supplier?> Function(String company, String ice)?
  onNewReceiptSupplier;
  final String? initialProductId;
  final StockAddition? initialDraft;
  final ValidationDraftPhotos? existingPhotos;
  final Widget? capturePreview;
  final int capturedPhotoCount;

  @override
  State<StockForm> createState() => _StockFormState();
}

class SupplierForm extends StatefulWidget {
  const SupplierForm({
    super.key,
    this.initial,
    this.company = '',
    this.ice = '',
  });

  final String company;
  final String ice;

  final Supplier? initial;

  @override
  State<SupplierForm> createState() => _SupplierFormState();
}

class _SupplierFormState extends State<SupplierForm> {
  final name = TextEditingController();
  final company = TextEditingController();
  final phone = TextEditingController();
  final fax = TextEditingController();
  final ice = TextEditingController();
  final images = <Uint8List>[];

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial == null) {
      company.text = widget.company;
      ice.text = widget.ice;
      return;
    }
    name.text = initial.name;
    company.text = initial.company;
    phone.text = initial.contact;
    fax.text = initial.fax;
    ice.text = initial.ice;
    images.addAll(initial.images);
  }

  @override
  void dispose() {
    name.dispose();
    company.dispose();
    phone.dispose();
    fax.dispose();
    ice.dispose();
    super.dispose();
  }

  Future<void> pickImages() async {
    final available = 10 - images.length;
    if (available <= 0) return message(context, 'Maximum : 10 photos.');
    final picked = await ImagePicker().pickMultiImage(
      imageQuality: 82,
      maxWidth: 1600,
    );
    if (picked.isEmpty) return;
    final selected = await Future.wait(
      picked
          .take(available)
          .map((file) => readAcceptedImage(file, maximumBytes: 120 * 1024)),
    );
    final bytes = selected.whereType<Uint8List>().toList();
    if (bytes.isEmpty) return;
    if (mounted) setState(() => images.addAll(bytes));
    if (picked.length > available && mounted) {
      message(context, 'Maximum : 10 photos.');
    }
  }

  void save() {
    final personalName = name.text.trim();
    final companyName = company.text.trim();
    if (personalName.isEmpty && companyName.isEmpty) {
      message(
        context,
        'Indiquez au moins le nom ou la société du fournisseur.',
      );
      return;
    }
    Navigator.pop(
      context,
      Supplier(
        id:
            widget.initial?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: personalName,
        company: companyName,
        contact: personalName.isEmpty ? '' : phone.text.trim(),
        fax: companyName.isEmpty ? '' : fax.text.trim(),
        ice: companyName.isEmpty ? '' : ice.text.trim(),
        images: images,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: widget.initial == null
        ? 'Ajouter un fournisseur'
        : 'Modifier un fournisseur',
    icon: PhosphorIconsRegular.truck,
    child: Column(
      children: [
        TextField(
          controller: name,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Nom',
            prefixIcon: Icon(PhosphorIconsRegular.identificationCard, size: 19),
          ),
        ),
        if (name.text.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'N° de téléphone (facultatif)',
              prefixIcon: Icon(PhosphorIconsRegular.phone, size: 19),
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: company,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Nom de société',
            prefixIcon: Icon(PhosphorIconsRegular.buildings, size: 19),
          ),
        ),
        if (company.text.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          TextField(
            controller: fax,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Fax (facultatif)',
              prefixIcon: Icon(PhosphorIconsRegular.phone, size: 19),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ice,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'ICE (facultatif)',
              prefixIcon: Icon(
                PhosphorIconsRegular.identificationCard,
                size: 19,
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        MultiImageInput(
          images: images,
          label: 'Photos du fournisseur (${images.length}/10)',
          onTap: pickImages,
          onRemove: (index) => setState(() => images.removeAt(index)),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: save,
            child: Text(
              widget.initial == null
                  ? 'Enregistrer le fournisseur'
                  : 'Enregistrer les modifications',
            ),
          ),
        ),
      ],
    ),
  );
}

class ClientForm extends StatefulWidget {
  const ClientForm({super.key, this.initial});

  final Client? initial;

  @override
  State<ClientForm> createState() => _ClientFormState();
}

class _ClientFormState extends State<ClientForm> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController();
  final company = TextEditingController();
  final phone = TextEditingController();
  final ice = TextEditingController();
  final images = <Uint8List>[];

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial == null) return;
    name.text = initial.name;
    company.text = initial.company;
    phone.text = initial.phone;
    ice.text = initial.ice;
    images.addAll(initial.images);
  }

  @override
  void dispose() {
    name.dispose();
    company.dispose();
    phone.dispose();
    ice.dispose();
    super.dispose();
  }

  Future<void> pickImages() async {
    final available = 10 - images.length;
    if (available <= 0) return message(context, 'Maximum : 10 photos.');
    final picked = await ImagePicker().pickMultiImage(
      imageQuality: 82,
      maxWidth: 1600,
    );
    if (picked.isEmpty) return;
    final selected = await Future.wait(
      picked
          .take(available)
          .map((file) => readAcceptedImage(file, maximumBytes: 120 * 1024)),
    );
    final bytes = selected.whereType<Uint8List>().toList();
    if (bytes.isEmpty) return;
    if (mounted) setState(() => images.addAll(bytes));
    if (picked.length > available && mounted) {
      message(context, 'Maximum : 10 photos.');
    }
  }

  void save() {
    if (name.text.trim().isEmpty && company.text.trim().isEmpty) {
      message(context, 'Indiquez au moins le nom ou la société du client.');
      return;
    }
    Navigator.pop(
      context,
      Client(
        id:
            widget.initial?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: name.text.trim(),
        company: company.text.trim(),
        phone: phone.text.trim(),
        ice: ice.text.trim(),
        images: images,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: widget.initial == null ? 'Ajouter un client' : 'Modifier un client',
    icon: PhosphorIconsRegular.identificationCard,
    child: Form(
      key: form,
      child: Column(
        children: [
          TextFormField(
            controller: name,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Nom',
              prefixIcon: Icon(
                PhosphorIconsRegular.identificationCard,
                size: 19,
              ),
            ),
          ),
          if (name.text.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'N° de téléphone (facultatif)',
                prefixIcon: Icon(PhosphorIconsRegular.phone, size: 19),
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextFormField(
            controller: company,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'Société',
              labelText: 'Nom de société',
              prefixIcon: Icon(PhosphorIconsRegular.buildings, size: 19),
            ),
          ),
          if (company.text.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            TextField(
              controller: ice,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'ICE (facultatif)',
                prefixIcon: Icon(
                  PhosphorIconsRegular.identificationCard,
                  size: 19,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          MultiImageInput(
            images: images,
            label: 'Photos du client (${images.length}/10)',
            onTap: pickImages,
            onRemove: (index) => setState(() => images.removeAt(index)),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: save,
              child: Text(
                widget.initial == null
                    ? 'Enregistrer le client'
                    : 'Enregistrer les modifications',
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class SaleForm extends StatefulWidget {
  const SaleForm({
    super.key,
    required this.products,
    required this.categories,
    this.catalogFamilies = const [],
    required this.depots,
    required this.clients,
    required this.available,
    required this.onAddClient,
    this.canPreviewAttachments = false,
    this.photoSync,
    this.initialDraft,
    this.existingPhotos,
    this.capturePreview,
    this.capturedPhotoCount = 0,
    this.onSaveCapture,
  });
  final List<Product> products;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final List<Depot> depots;
  final List<Client> clients;
  final int Function(String, String) available;
  final Future<Client?> Function()? onAddClient;
  final bool canPreviewAttachments;
  final CloudSyncClient? photoSync;
  final Sale? initialDraft;
  final ValidationDraftPhotos? existingPhotos;
  final Widget? capturePreview;
  final int capturedPhotoCount;
  final Future<void> Function(Sale)? onSaveCapture;

  @override
  State<SaleForm> createState() => _SaleFormState();
}

class _SaleFormState extends State<SaleForm> {
  String? productId;
  String? openedProductFamilyId;
  String? depotId;
  String? clientId;
  DateTime? operationDate;
  final quantity = TextEditingController();
  final images = <Uint8List>[];
  InventoryUnit unit = InventoryUnit.piece;
  TransportCharge transportCharge = TransportCharge.none;
  bool saving = false;

  int get photoCount =>
      (widget.existingPhotos?.remaining ?? 0) +
      widget.capturedPhotoCount +
      images.length;
  bool get requiresPhoto => _requiresTransactionPhoto(
    widget.initialDraft?.draft,
    widget.existingPhotos,
  );

  @override
  void initState() {
    super.initState();
    final draft = widget.initialDraft;
    if (draft == null) return;
    productId = draft.productId;
    openedProductFamilyId = selectedProduct?.parentProductId;
    depotId = draft.depotId;
    clientId = draft.clientId;
    operationDate = draft.operationDate;
    quantity.text = draft.quantity.toString();
    unit = selectedProduct?.isOther == true
        ? selectedProduct!.stockUnit
        : draft.unit;
    transportCharge = draft.transportCharge;
  }

  @override
  void dispose() {
    quantity.dispose();
    super.dispose();
  }

  Product? get selectedProduct {
    for (final product in widget.products) {
      if (product.id == productId) return product;
    }
    return null;
  }

  Product? get openedProductFamily {
    for (final product in widget.products) {
      if (product.id == openedProductFamilyId) return product;
    }
    return null;
  }

  List<Product> get catalogProducts => widget.products
      .where((product) => !product.isManufacturedVariant)
      .toList();

  List<Product> derivedFrom(Product product) => widget.products
      .where((item) => item.parentProductId == product.id)
      .toList();

  void chooseProduct(Product product) {
    final variants = derivedFrom(product);
    if (openedProductFamilyId == null && variants.isNotEmpty) {
      setState(() {
        // Selecting a manufactured base product is navigation, not a sale:
        // only one of its actual dimensions can be sold.
        openedProductFamilyId = product.id;
        productId = null;
        depotId = null;
        quantity.clear();
      });
      return;
    }
    setState(() {
      productId = product.id;
      depotId = null;
      unit = product.isOther
          ? product.stockUnit
          : product.hoseManagedByMeter
          ? InventoryUnit.meter
          : InventoryUnit.piece;
    });
  }

  int get pieces => selectedProduct == null
      ? 0
      : piecesForQuantity(selectedProduct!, number(quantity.text), unit);

  List<InventoryUnit> get availableUnits {
    final product = selectedProduct;
    if (product?.isOther == true) {
      return [product!.stockUnit];
    }
    if (product?.catalogType == CatalogProductType.drillBit) {
      return const [InventoryUnit.piece];
    }
    if (product?.isHose != true) {
      return const [
        InventoryUnit.piece,
        InventoryUnit.meter,
        InventoryUnit.centimeter,
        InventoryUnit.kilogram,
      ];
    }
    return product!.hoseManagedByMeter
        ? const [InventoryUnit.meter]
        : const [InventoryUnit.piece];
  }

  Future<void> addClient() async {
    final added = await widget.onAddClient?.call();
    if (added != null && mounted) setState(() => clientId = added.id);
  }

  Future<void> save() async {
    if (saving) return;
    final entered = number(quantity.text);
    if (operationDate == null) {
      return message(context, 'Choisissez la date de la vente.');
    }
    if (productId == null ||
        depotId == null ||
        clientId == null ||
        entered <= 0 ||
        pieces <= 0) {
      return message(
        context,
        'Choisissez un client, un produit, un dépôt et une quantité valide.',
      );
    }
    if (requiresPhoto && photoCount == 0) {
      return message(context, _transactionPhotoRequired);
    }
    if (pieces > widget.available(productId!, depotId!)) {
      return message(
        context,
        'La quantité demandée dépasse le stock disponible dans ce dépôt.',
      );
    }
    final sale = Sale(
      id:
          widget.initialDraft?.id ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      productId: productId!,
      depotId: depotId!,
      clientId: clientId!,
      pieces: pieces,
      quantity: entered,
      unit: unit,
      images: images,
      createdAt: widget.initialDraft?.createdAt ?? DateTime.now(),
      operationDate: operationDate,
      transportCharge: transportCharge,
    );
    if (widget.onSaveCapture case final saveCapture?) {
      setState(() => saving = true);
      try {
        await saveCapture(sale);
      } on StateError catch (error) {
        if (mounted) message(context, error.message);
        return;
      } catch (_) {
        if (mounted) {
          message(
            context,
            'Enregistrement impossible. Vos saisies sont conservées.',
          );
        }
        return;
      } finally {
        if (mounted) setState(() => saving = false);
      }
    }
    if (mounted) Navigator.pop(context, sale);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: IgnorePointer(ignoring: saving, child: _form(context)),
  );

  Widget _form(BuildContext context) => FormShell(
    title: widget.initialDraft == null ? 'Vente' : 'Modifier la vente',
    icon: _WorkspaceIcons.sale,
    subtitle: requiresPhoto ? 'Au moins une photo est obligatoire.' : null,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.capturePreview case final preview?) ...[
          preview,
          const SizedBox(height: 12),
        ],
        _OperationDateField(
          label: 'Date de la vente',
          date: operationDate,
          onChanged: (date) => setState(() => operationDate = date),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SearchChoiceField(
                label: 'Client *',
                options: _choices(
                  widget.clients,
                  (client) => client.id,
                  (client) => _partnerLabel(client.name, client.company),
                ),
                selected: {?clientId},
                allowClear: false,
                onChanged: (ids) => setState(() => clientId = ids.first),
              ),
            ),
            if (widget.onAddClient != null) ...[
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: addClient,
                icon: const Icon(Icons.person_add_alt_1_rounded),
                tooltip: 'Ajouter un client',
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                openedProductFamily == null
                    ? 'Produit à vendre *'
                    : 'Dimensions de ${openedProductFamily!.displayReference}',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
            if (openedProductFamily != null)
              TextButton.icon(
                onPressed: () => setState(() {
                  openedProductFamilyId = null;
                  productId = null;
                  depotId = null;
                  quantity.clear();
                }),
                icon: const Icon(Icons.arrow_back),
                label: const Text('Produits'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Visibility(
          visible: openedProductFamily == null,
          maintainState: true,
          child: CatalogProductBrowser(
            products: catalogProducts,
            categories: widget.categories,
            catalogFamilies: widget.catalogFamilies,
            buildProducts: (products) => ProductPicker(
              products: products,
              selected: productId == null ? <String>{} : {productId!},
              onTap: chooseProduct,
            ),
          ),
        ),
        if (openedProductFamily case final product?)
          ProductPicker(
            products: [
              if (product.catalogType?.supportsMontages == true &&
                  widget.depots.any(
                    (depot) => widget.available(product.id, depot.id) > 0,
                  ))
                product,
              ...derivedFrom(product),
            ],
            selected: productId == null ? <String>{} : {productId!},
            onTap: chooseProduct,
          ),
        if (selectedProduct case final product?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Produit sélectionné : ${product.displayReference}'),
          ),
        if (productId != null) ...[
          const SizedBox(height: 12),
          LiquidSelectFormField<String>(
            initialValue: depotId,
            decoration: const InputDecoration(labelText: 'Dépôt de sortie *'),
            items: widget.depots
                .map(
                  (depot) => DropdownMenuItem(
                    value: depot.id,
                    child: Text(
                      '${depot.name} (${productQuantityLabel(selectedProduct!, widget.available(productId!, depot.id))})',
                    ),
                  ),
                )
                .toList(),
            onChanged: (value) => setState(() => depotId = value),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: quantity,
                onChanged: (_) => setState(() {}),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: selectedProduct?.isHose == true
                    ? [FilteringTextInputFormatter.digitsOnly]
                    : null,
                decoration: InputDecoration(
                  labelText: selectedProduct?.isHose == true
                      ? selectedProduct!.hoseManagedByMeter
                            ? 'Longueur vendue (m) *'
                            : 'Pièces vendues *'
                      : 'Quantité vendue *',
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 145,
              child: LiquidSelectFormField<InventoryUnit>(
                initialValue: unit,
                decoration: const InputDecoration(labelText: 'Unité'),
                items: availableUnits
                    .map(
                      (value) => DropdownMenuItem(
                        value: value,
                        child: Text(value.label),
                      ),
                    )
                    .toList(),
                onChanged: selectedProduct?.isHose == true
                    ? null
                    : (value) => setState(() => unit = value!),
              ),
            ),
          ],
        ),
        if (selectedProduct != null && number(quantity.text) > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              selectedProduct?.isOther == true
                  ? 'Sortie de stock : ${formatQuantity(number(quantity.text), unit)}'
                  : selectedProduct?.hoseManagedByMeter == true
                  ? 'Sortie de stock : $pieces mètre(s)'
                  : selectedProduct?.isHose == true
                  ? 'Sortie de stock : $pieces pièce(s) = ${formatNumber(pieces * selectedProduct!.lengthMeters)} m'
                  : 'Sortie de stock : $pieces pièce(s)',
              style: TextStyle(
                color: _atelierMuted(context),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        const SizedBox(height: 12),
        LiquidSelectFormField<TransportCharge>(
          initialValue: transportCharge,
          decoration: const InputDecoration(labelText: 'Transport *'),
          items: TransportCharge.values
              .map(
                (value) =>
                    DropdownMenuItem(value: value, child: Text(value.label)),
              )
              .toList(),
          onChanged: (value) => setState(() => transportCharge = value!),
        ),
        const SizedBox(height: 12),
        if (widget.existingPhotos case final photos?)
          _ExistingDraftPhotos(
            photos: photos,
            onRemove: (index) => setState(() => photos.removed.add(index)),
          ),
        _TransactionPhotoInput(
          images: images,
          count: photoCount,
          cloud: widget.photoSync,
          purpose: _PhonePhotoPurpose.sale,
          showPreviews: widget.canPreviewAttachments,
          onAdd: (photo) => setState(() => images.add(photo)),
          onRemove: (index) => setState(() => images.removeAt(index)),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: saving ? null : save,
            icon: const Icon(_WorkspaceIcons.sale),
            label: Text(
              saving
                  ? 'Enregistrement…'
                  : widget.initialDraft == null
                  ? 'Enregistrer la vente'
                  : 'Enregistrer les modifications',
            ),
          ),
        ),
      ],
    ),
  );
}

class _CompetitorPaymentLine {
  _CompetitorPaymentLine(this.competitorId);
  String? competitorId;
  final mode = TextEditingController();
  final amount = TextEditingController();

  void dispose() {
    mode.dispose();
    amount.dispose();
  }
}

/// The payment step is shared by purchases and sales. Each selected source
/// gets its own mode and amount, which makes split payments explicit.

class PaymentForm extends StatefulWidget {
  const PaymentForm({
    super.key,
    required this.competitors,
    this.confirmedUnpaid = false,
  });
  final bool confirmedUnpaid;
  final List<Competitor> competitors;

  @override
  State<PaymentForm> createState() => _PaymentFormState();
}

class _PaymentFormState extends State<PaymentForm> {
  late bool? paid = widget.confirmedUnpaid ? false : null;
  var forageSelected = false;
  var sousseSelected = false;
  final forageMode = TextEditingController();
  final forageAmount = TextEditingController();
  final sousseMode = TextEditingController();
  final sousseAmount = TextEditingController();
  final addedCompetitors = <Competitor>[];
  final competitorLines = <_CompetitorPaymentLine>[];

  List<Competitor> get allCompetitors => [
    ...widget.competitors,
    ...addedCompetitors,
  ];

  @override
  void dispose() {
    forageMode.dispose();
    forageAmount.dispose();
    sousseMode.dispose();
    sousseAmount.dispose();
    for (final line in competitorLines) {
      line.dispose();
    }
    super.dispose();
  }

  Future<void> addCompetitor() async {
    final name = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(PhosphorIconsRegular.buildings),
        title: const Text('Ajouter un compétiteur'),
        content: TextField(
          controller: name,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Nom du compétiteur *',
            prefixIcon: Icon(PhosphorIconsRegular.buildings, size: 19),
          ),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, name.text.trim()),
            child: const Text('Ajouter'),
          ),
        ],
      ),
    );
    name.dispose();
    if (result == null || result.isEmpty) return;
    final competitor = Competitor(
      id: 'competitor-${DateTime.now().microsecondsSinceEpoch}',
      name: result,
    );
    if (!mounted) return;
    setState(() {
      addedCompetitors.add(competitor);
      competitorLines.add(_CompetitorPaymentLine(competitor.id));
    });
  }

  Widget accountPaymentFields({
    required String title,
    required TextEditingController mode,
    required TextEditingController amount,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Glass(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          TextField(
            controller: mode,
            decoration: const InputDecoration(labelText: 'Mode de paiement *'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Montant *'),
          ),
        ],
      ),
    ),
  );

  void save() {
    if (paid == null) return;
    if (paid == false) {
      Navigator.pop(
        context,
        const PaymentEntryResult(allocations: [], newCompetitors: []),
      );
      return;
    }
    final allocations = <PaymentAllocation>[];
    bool addAccount(
      bool selected,
      PaymentSource source,
      TextEditingController mode,
      TextEditingController amount,
    ) {
      if (!selected) return true;
      final value = number(amount.text);
      if (mode.text.trim().isEmpty || value <= 0) return false;
      allocations.add(
        PaymentAllocation(
          source: source,
          mode: mode.text.trim(),
          amount: value,
        ),
      );
      return true;
    }

    if (!addAccount(
          forageSelected,
          PaymentSource.forageZouhour,
          forageMode,
          forageAmount,
        ) ||
        !addAccount(
          sousseSelected,
          PaymentSource.sousseUrban,
          sousseMode,
          sousseAmount,
        )) {
      return message(context, 'Indiquez le mode de paiement et le montant.');
    }
    for (final line in competitorLines) {
      final value = number(line.amount.text);
      if (line.competitorId == null ||
          line.mode.text.trim().isEmpty ||
          value <= 0) {
        return message(
          context,
          'Chaque compétiteur doit avoir un nom, un mode et un montant.',
        );
      }
      allocations.add(
        PaymentAllocation(
          source: PaymentSource.competitor,
          competitorId: line.competitorId,
          mode: line.mode.text.trim(),
          amount: value,
        ),
      );
    }
    if (allocations.isEmpty) {
      return message(context, 'Choisissez au moins une source de paiement.');
    }
    Navigator.pop(
      context,
      PaymentEntryResult(
        allocations: allocations,
        newCompetitors: addedCompetitors,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: 'Paiement',
    icon: _WorkspaceIcons.payments,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Statut du paiement',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('Payé')),
            ButtonSegment(value: false, label: Text('Non payé')),
          ],
          emptySelectionAllowed: true,
          selected: {?paid},
          onSelectionChanged: (values) =>
              setState(() => paid = values.firstOrNull),
        ),
        const SizedBox(height: 14),
        if (paid == false)
          const Text(
            'Aucun montant ne sera enregistré. Vous pourrez saisir le paiement plus tard.',
          ),
        if (paid == true) ...[
          const Text(
            'Vous pouvez répartir le paiement entre plusieurs sources.',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          CheckboxListTile(
            value: forageSelected,
            contentPadding: EdgeInsets.zero,
            title: const Text('Forage Zouhour'),
            onChanged: (value) =>
                setState(() => forageSelected = value ?? false),
          ),
          if (forageSelected)
            accountPaymentFields(
              title: 'Forage Zouhour',
              mode: forageMode,
              amount: forageAmount,
            ),
          CheckboxListTile(
            value: sousseSelected,
            contentPadding: EdgeInsets.zero,
            title: const Text('Sousse Urban'),
            onChanged: (value) =>
                setState(() => sousseSelected = value ?? false),
          ),
          if (sousseSelected)
            accountPaymentFields(
              title: 'Sousse Urban',
              mode: sousseMode,
              amount: sousseAmount,
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Paiement par compétiteur',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
              TextButton.icon(
                onPressed: addCompetitor,
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: const Text('Ajouter compétiteur'),
              ),
            ],
          ),
          ...competitorLines.asMap().entries.map((entry) {
            final index = entry.key;
            final line = entry.value;
            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Glass(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: LiquidSelectFormField<String>(
                            initialValue: line.competitorId,
                            decoration: const InputDecoration(
                              labelText: 'Compétiteur *',
                            ),
                            items: allCompetitors
                                .map(
                                  (competitor) => DropdownMenuItem(
                                    value: competitor.id,
                                    child: Text(competitor.name),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) =>
                                setState(() => line.competitorId = value),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Retirer',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(() {
                            competitorLines.removeAt(index).dispose();
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: line.mode,
                      decoration: const InputDecoration(
                        labelText: 'Mode de paiement *',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: line.amount,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(labelText: 'Montant *'),
                    ),
                  ],
                ),
              ),
            );
          }),
          TextButton.icon(
            onPressed: allCompetitors.isEmpty
                ? addCompetitor
                : () => setState(
                    () => competitorLines.add(_CompetitorPaymentLine(null)),
                  ),
            icon: const Icon(Icons.add_circle_outline_rounded),
            label: const Text('Ajouter un paiement compétiteur'),
          ),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: paid == null ? null : save,
            icon: const Icon(Icons.check_rounded),
            label: Text(
              paid == true ? 'Confirmer le paiement' : 'Enregistrer le statut',
            ),
          ),
        ),
      ],
    ),
  );
}

class MachineForm extends StatefulWidget {
  const MachineForm({
    super.key,
    required this.categories,
    required this.products,
    required this.users,
    required this.onUserAdded,
    required this.canManageUsers,
    required this.canCreateTemporary,
    required this.allowGallery,
    required this.depots,
    required this.available,
    this.signInWithEmail = true,
    this.initial,
    this.externalOnly = false,
  });
  final List<ProductCategory> categories;
  final List<Product> products;
  final List<AppUser> users;
  final Future<AppUser> Function(AppUser)? onUserAdded;
  final FactoryMachine? initial;
  final bool canManageUsers;
  final bool canCreateTemporary;
  final bool allowGallery;
  final List<Depot> depots;
  final int Function(String, String) available;
  final bool signInWithEmail;
  final bool externalOnly;
  @override
  State<MachineForm> createState() => _MachineFormState();
}

class _MachineFormState extends State<MachineForm> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController();
  final copies = TextEditingController(text: '1');
  final plannedPieces = TextEditingController();
  final temporaryInputPieces = TextEditingController();
  final hopperPieces = TextEditingController();
  final operators = <String>{};
  String? categoryId;
  String? outputId;
  String? temporaryInputProductId;
  String? temporarySourceDepotId;
  List<Uint8List?> unitImages = [null];
  MachineType type = MachineType.standard;
  bool temporary = false;
  DateTime? deadline;
  late final List<AppUser> availableUsers;

  @override
  void initState() {
    super.initState();
    // This form stays open while the administrator creates an operator.
    // Keep a local list so that the new operator becomes selectable
    // immediately, without waiting for the parent page to be rebuilt.
    availableUsers = List<AppUser>.of(widget.users);
    temporary = widget.externalOnly;
    final initial = widget.initial;
    if (initial == null) return;
    name.text = initial.name;
    copies.text = max(1, initial.copies).toString();
    plannedPieces.text = initial.plannedPieces?.toString() ?? '';
    temporaryInputPieces.text = initial.temporaryInputPieces?.toString() ?? '';
    hopperPieces.text = initial.hopperPieces?.toString() ?? '';
    operators.addAll(initial.operatorIds);
    categoryId = initial.categoryId;
    outputId = initial.outputId;
    temporaryInputProductId = initial.temporaryInputProductId;
    temporarySourceDepotId = initial.temporarySourceDepotId;
    unitImages = initial.units.isEmpty
        ? [initial.image]
        : [for (final unit in initial.units) unit.image ?? initial.image];
    type = initial.type;
    temporary = initial.temporary;
    deadline = initial.deadline;
  }

  @override
  void dispose() {
    name.dispose();
    copies.dispose();
    plannedPieces.dispose();
    temporaryInputPieces.dispose();
    hopperPieces.dispose();
    super.dispose();
  }

  List<Product> get manufacturedProducts {
    final tubesWithMontages = {
      if (temporary)
        for (final product in widget.products)
          if (product.isTubeMontage) product.parentProductId!,
    };
    return [
      for (final product in widget.products)
        if (product.id == widget.initial?.outputId ||
            (temporary && product.isTubeMontage) ||
            (product.isManufacturedTemplate &&
                !tubesWithMontages.contains(product.id)))
          product,
    ];
  }

  List<Product> get temporaryMaterials => widget.products
      .where(
        (product) =>
            product.canBeUsedInMachine &&
            product.id != outputId &&
            (widget.categories
                .where((category) => category.id == categoryId)
                .expand((category) => category.productIds)
                .contains(_catalogMembershipId(product))),
      )
      .toList();

  void syncUnitImages() {
    final count = int.tryParse(copies.text) ?? 1;
    unitImages = List.generate(
      count,
      (index) => index < unitImages.length ? unitImages[index] : null,
    );
  }

  Future<void> pickUnitImage(int index) async {
    final source = widget.allowGallery && !temporary
        ? await _chooseWorkshopPhotoSource(context)
        : ImageSource.camera;
    if (source == null || !mounted) return;
    final bytes = await _pickWorkshopPhoto(context, source);
    if (bytes != null && mounted && index < unitImages.length) {
      setState(() => unitImages[index] = bytes);
    }
  }

  Future<void> selectDeadline() async {
    final today = DateTime.now();
    final saved = deadline;
    final value = await showDatePicker(
      context: context,
      initialDate: saved ?? today,
      firstDate: saved != null && saved.isBefore(today)
          ? saved
          : today.subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (value != null && mounted) setState(() => deadline = value);
  }

  Future<void> addUser() async {
    final add = widget.onUserAdded;
    if (!widget.canManageUsers || add == null) return;
    final user = await Navigator.push<AppUser>(
      context,
      MaterialPageRoute(
        builder: (_) => UserForm(signInWithEmail: widget.signInWithEmail),
      ),
    );
    if (user != null && mounted) {
      final created = await add(user);
      if (!mounted) return;
      if (!created.isOperator) {
        message(
          context,
          'Seul un utilisateur avec le rôle Opérateur peut être affecté à une machine.',
        );
        return;
      }
      setState(() {
        if (!availableUsers.any((item) => item.id == created.id)) {
          availableUsers.add(created);
        }
        operators.add(created.id);
      });
    }
  }

  void save() {
    if (!(form.currentState?.validate() ?? false)) return;
    syncUnitImages();
    final initial = widget.initial;
    final oldUnits = initial?.units ?? const <MachineUnit>[];
    final count = temporary ? 1 : int.parse(copies.text);
    final missing = <String>[
      if (Iterable<int>.generate(
        count,
      ).any((index) => index >= oldUnits.length && unitImages[index] == null))
        'photo de chaque exemplaire',
      if (categoryId == null) 'catégorie',
      if (outputId == null) 'produit fabriqué',
      if (temporary && _tubeMontages(widget.products, outputId).isNotEmpty)
        'montage fabriqué',
      if (!temporary && operators.isEmpty) 'opérateur',
      if (temporary && deadline == null) 'date de fin',
      if (temporary && (int.tryParse(plannedPieces.text) ?? 0) <= 0)
        'quantité à recevoir',
      if (temporary && temporaryInputProductId == null) 'matière première',
      if (temporary && temporarySourceDepotId == null) 'dépôt de départ',
      if (temporary && (int.tryParse(temporaryInputPieces.text) ?? 0) <= 0)
        'quantité de matière première envoyée',
      if (temporary &&
          type == MachineType.roulage &&
          (int.tryParse(hopperPieces.text) ?? 0) <= 0)
        'tôles par cadous',
    ];
    if (missing.isNotEmpty) {
      message(context, 'Il manque : ${missing.join(', ')}.');
      return;
    }
    final unchangedInput =
        initial?.temporary == true &&
        initial!.temporaryInputProductId == temporaryInputProductId &&
        initial.temporarySourceDepotId == temporarySourceDepotId &&
        initial.temporaryInputPieces == int.tryParse(temporaryInputPieces.text);
    if (temporary &&
        !unchangedInput &&
        int.parse(temporaryInputPieces.text) >
            widget.available(
              temporaryInputProductId!,
              temporarySourceDepotId!,
            )) {
      message(
        context,
        'La quantité de matière première dépasse le stock disponible dans ce dépôt.',
      );
      return;
    }
    Navigator.pop(
      context,
      FactoryMachine(
        id: initial?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name: name.text.trim(),
        type: type,
        categoryId: categoryId ?? '',
        outputId: outputId!,
        units: List.generate(count, (index) {
          final old = index < oldUnits.length ? oldUnits[index] : null;
          final lastNumber = oldUnits.fold(
            0,
            (number, unit) => max(number, unit.number),
          );
          return MachineUnit(
            number: old?.number ?? lastNumber + index - oldUnits.length + 1,
            image: unitImages[index],
            state: old?.state ?? MachineUnitState.ready,
            unavailableUntil: old?.unavailableUntil,
          );
        }),
        operatorIds: operators.toList(),
        image: unitImages.first,
        temporary: temporary,
        deadline: deadline,
        plannedPieces: temporary ? int.parse(plannedPieces.text) : null,
        hopperPieces: temporary && type == MachineType.roulage
            ? int.parse(hopperPieces.text)
            : null,
        temporaryInputProductId: temporary ? temporaryInputProductId : null,
        temporarySourceDepotId: temporary ? temporarySourceDepotId : null,
        temporaryInputPieces: temporary
            ? int.parse(temporaryInputPieces.text)
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FormShell(
      title: widget.externalOnly
          ? 'Ajouter un travail externe'
          : widget.initial == null
          ? 'Ajouter une machine'
          : 'Modifier la machine',
      icon: _WorkspaceIcons.machines,
      child: Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.canCreateTemporary && !widget.externalOnly)
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Machine normale')),
                  ButtonSegment(
                    value: true,
                    label: Text('Travail externe temporaire'),
                  ),
                ],
                selected: {temporary},
                onSelectionChanged: (value) => setState(() {
                  temporary = value.first;
                  if (!manufacturedProducts.any(
                    (item) => item.id == outputId,
                  )) {
                    outputId = null;
                  }
                }),
              ),
            const SizedBox(height: 14),
            TextFormField(
              controller: name,
              decoration: const InputDecoration(
                labelText: 'Nom de la machine *',
                prefixIcon: Icon(_WorkspaceIcons.machines, size: 19),
              ),
              validator: required,
            ),
            const SizedBox(height: 12),
            if (!temporary) ...[
              Text(
                'Chaque exemplaire a sa propre photo et sa propre carte.',
                style: TextStyle(color: _atelierMuted(context)),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: copies,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Nombre d’exemplaires *',
                ),
                validator: positive,
                onChanged: (_) => setState(syncUnitImages),
              ),
              const SizedBox(height: 12),
              ...List.generate(
                unitImages.length,
                (index) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ImageInput(
                    bytes: unitImages[index],
                    label: widget.allowGallery
                        ? 'Photo de l’exemplaire n°${index + 1} *'
                        : 'Photo de l’exemplaire n°${index + 1} * (caméra)',
                    onTap: () => pickUnitImage(index),
                  ),
                ),
              ),
            ] else ...[
              Text(
                'À utiliser quand des pièces sont envoyées chez un voisin. Une photo est requise ; le stock ne sera crédité qu’après validation.',
                style: TextStyle(color: _atelierMuted(context)),
              ),
              const SizedBox(height: 12),
              ImageInput(
                bytes: unitImages.first,
                label: 'Photo du travail externe * (caméra)',
                onTap: () => pickUnitImage(0),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: plannedPieces,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Quantité attendue au retour *',
                ),
                validator: positive,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: selectDeadline,
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  deadline == null
                      ? 'Choisir la date de fin *'
                      : 'Fin prévue : ${dateText(deadline!)}',
                ),
              ),
            ],
            const SizedBox(height: 14),
            SegmentedButton<MachineType>(
              segments: const [
                ButtonSegment(
                  value: MachineType.standard,
                  label: Text('Standard'),
                ),
                ButtonSegment(
                  value: MachineType.roulage,
                  label: Text('Roulage'),
                ),
              ],
              selected: {type},
              onSelectionChanged: (v) => setState(() => type = v.first),
            ),
            if (temporary && type == MachineType.roulage) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: hopperPieces,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Nombre de tôles par cadous *',
                ),
                validator: positive,
              ),
            ],
            const SizedBox(height: 20),
            Text(
              temporary
                  ? 'Catégorie de la matière première *'
                  : 'Catégorie traitée *',
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            CategoryPicker(
              categories: widget.categories,
              selected: categoryId,
              onTap: (category) => setState(() {
                categoryId = category.id;
                temporaryInputProductId = null;
                temporarySourceDepotId = null;
              }),
            ),
            const SizedBox(height: 6),
            Text(
              temporary
                  ? 'Choisissez ensuite la matière envoyée : elle sera déduite du stock à la validation.'
                  : 'Le travailleur choisira le produit de cette catégorie au démarrage.',
              style: TextStyle(fontSize: 12, color: _atelierMuted(context)),
            ),
            if (temporary && categoryId != null) ...[
              const SizedBox(height: 16),
              const Text(
                'Matière première envoyée *',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              if (temporaryMaterials.isEmpty)
                const Text(
                  'Cette catégorie ne contient aucune matière première utilisable.',
                  style: TextStyle(
                    color: Color(0xFFB45309),
                    fontWeight: FontWeight.w700,
                  ),
                )
              else
                ProductPicker(
                  products: temporaryMaterials,
                  selected: temporaryInputProductId == null
                      ? <String>{}
                      : {temporaryInputProductId!},
                  onTap: (product) => setState(() {
                    temporaryInputProductId = product.id;
                    temporarySourceDepotId = null;
                  }),
                ),
              if (temporaryInputProductId != null) ...[
                const SizedBox(height: 12),
                LiquidSelectFormField<String>(
                  initialValue: temporarySourceDepotId,
                  decoration: const InputDecoration(
                    labelText: 'Dépôt de départ *',
                  ),
                  items: widget.depots
                      .map(
                        (depot) => DropdownMenuItem(
                          value: depot.id,
                          child: Text(
                            '${depot.name} (${widget.available(temporaryInputProductId!, depot.id)} pièces)',
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setState(() => temporarySourceDepotId = value),
                ),
              ],
              if (temporaryInputProductId != null &&
                  temporarySourceDepotId != null) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: temporaryInputPieces,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: 'Quantité envoyée *',
                    helperText:
                        'Disponible : ${widget.available(temporaryInputProductId!, temporarySourceDepotId!)} pièce(s)',
                  ),
                  validator: positive,
                ),
              ],
            ],
            const SizedBox(height: 18),
            const Text(
              'Produit fabriqué par la machine *',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            if (manufacturedProducts.isEmpty)
              const Text(
                'Créez d’abord un produit marqué « fabriqué en usine », puis sélectionnez-le ici comme résultat de cette machine.',
                style: TextStyle(
                  color: Color(0xFFB45309),
                  fontWeight: FontWeight.w700,
                ),
              )
            else
              ProductPicker(
                products: manufacturedProducts,
                selected: outputId == null ? <String>{} : {outputId!},
                onTap: (product) => setState(() {
                  outputId = product.id;
                  if (temporaryInputProductId == outputId) {
                    temporaryInputProductId = null;
                  }
                }),
              ),
            const SizedBox(height: 18),
            if (!temporary)
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Opérateur responsable *',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                  if (widget.canManageUsers)
                    TextButton.icon(
                      onPressed: addUser,
                      icon: const Icon(Icons.person_add_alt_1),
                      label: const Text('Ajouter'),
                    ),
                ],
              ),
            if (!temporary)
              ...availableUsers
                  .where((u) => u.isOperator)
                  .map(
                    (u) => CheckboxListTile(
                      value: operators.contains(u.id),
                      contentPadding: EdgeInsets.zero,
                      title: Text(u.fullName),
                      subtitle: Text('@${u.username}'),
                      onChanged: (v) => setState(
                        () => v == true
                            ? operators.add(u.id)
                            : operators.remove(u.id),
                      ),
                    ),
                  ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: save,
                child: Text(
                  temporary
                      ? 'Envoyer à la validation'
                      : 'Enregistrer la machine',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ProductPicker extends StatelessWidget {
  const ProductPicker({
    super.key,
    required this.products,
    required this.selected,
    required this.onTap,
  });
  final List<Product> products;
  final Set<String> selected;
  final ValueChanged<Product> onTap;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: products.map((product) {
      final isSelected = selected.contains(product.id);
      final scheme = Theme.of(context).colorScheme;
      return SizedBox(
        width: 145,
        child: InkWell(
          onTap: () => onTap(product),
          borderRadius: BorderRadius.circular(18),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: isSelected
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHigh.withValues(alpha: .56),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isSelected ? scheme.primary : scheme.outline,
                width: isSelected ? 2 : 1,
              ),
            ),
            child: AnimatedScale(
              duration: const Duration(milliseconds: 220),
              scale: isSelected ? 1.02 : 1,
              child: Column(
                children: [
                  ProductImage(product: product, height: 68),
                  const SizedBox(height: 5),
                  Text(
                    product.displayReference,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }).toList(),
  );
}

class CatalogProductBrowser extends StatefulWidget {
  const CatalogProductBrowser({
    super.key,
    required this.products,
    required this.categories,
    this.catalogFamilies = const [],
    required this.buildProducts,
    this.groupSubtitle,
    this.stockProducts,
    this.initialProductId,
    this.showEmptyCategories = false,
  });

  final List<Product> products;
  final List<ProductCategory> categories;
  final List<CatalogFamily> catalogFamilies;
  final Widget Function(List<Product> products) buildProducts;
  final String Function(Iterable<String> productIds)? groupSubtitle;

  /// The full inventory when the displayed products are filtered.
  final List<Product>? stockProducts;
  final String? initialProductId;
  final bool showEmptyCategories;

  @override
  State<CatalogProductBrowser> createState() => _CatalogProductBrowserState();
}

class _CatalogProductBrowserState extends State<CatalogProductBrowser> {
  String? familyId;
  String? categoryId;
  String? modelId;

  List<_CatalogGroup> get groups => _catalogGroups(
    widget.categories,
    widget.catalogFamilies,
    products: widget.stockProducts ?? widget.products,
  );

  @override
  void initState() {
    super.initState();
    final product = widget.products
        .where((item) => item.id == widget.initialProductId)
        .firstOrNull;
    if (product == null) return;
    for (final group in groups) {
      final section = group.sections
          .where(
            (item) => item.productIds.contains(_catalogMembershipId(product)),
          )
          .firstOrNull;
      if (section == null) continue;
      familyId = group.id;
      categoryId = section.category.id;
      modelId = section.models
          .where(
            (model) => model.productIds.contains(_catalogMembershipId(product)),
          )
          .firstOrNull
          ?.id;
      break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final availableIds = widget.products.map(_catalogMembershipId).toSet();
    final groupSubtitle = widget.groupSubtitle;
    final allGroups = groups;
    final family = allGroups.where((group) => group.id == familyId).firstOrNull;
    if (family == null) {
      return _catalogCards([
        for (final group in allGroups)
          if (widget.showEmptyCategories ||
              group.sections.any(
                (section) => section.productIds.any(availableIds.contains),
              ))
            _CatalogGroupCard(
              name: group.name,
              image: group.sections.single.category.image,
              subtitle: groupSubtitle?.call(group.sections.single.productIds),
              onTap: () => setState(() {
                familyId = group.id;
                categoryId = group.sections.single.category.id;
                modelId = null;
              }),
            ),
      ]);
    }
    final section = family.sections
        .where((item) => item.category.id == categoryId)
        .firstOrNull;
    final models = section?.models ?? const <ProductModel>[];
    final model = models.where((item) => item.id == modelId).firstOrNull;
    final members = model?.productIds.toSet();
    final products = members == null
        ? const <Product>[]
        : widget.products
              .where((item) => members.contains(_catalogMembershipId(item)))
              .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          icon: const Icon(Icons.arrow_back_rounded),
          label: Text(model != null ? 'Modèles' : 'Catégories'),
          onPressed: () => setState(() {
            if (model != null) {
              modelId = null;
            } else {
              familyId = null;
              categoryId = null;
              modelId = null;
            }
          }),
        ),
        Text(
          [section?.category.name ?? family.name, ?model?.name].join(' · '),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        if (groupSubtitle != null && section != null)
          Text(
            groupSubtitle(members ?? section.productIds),
            style: TextStyle(color: _atelierMuted(context)),
          ),
        const SizedBox(height: 10),
        if (model != null)
          if (products.isEmpty)
            const Text('Aucun produit dans ce modèle.')
          else
            widget.buildProducts(products)
        else if (section != null)
          if (models.isEmpty)
            const Text('Aucun modèle dans cette catégorie.')
          else
            _catalogCards([
              for (final item in models)
                if (widget.showEmptyCategories ||
                    item.productIds.any(availableIds.contains))
                  _CatalogGroupCard(
                    name: item.name,
                    icon: _WorkspaceIcons.products,
                    image: item.image,
                    subtitle: groupSubtitle?.call(item.productIds),
                    onTap: () => setState(() => modelId = item.id),
                  ),
            ])
        else if (family.sections.isEmpty)
          const Text('Aucune catégorie dans cette famille.')
        else
          _catalogCards([
            for (final item in family.sections)
              if (widget.showEmptyCategories ||
                  item.productIds.any(availableIds.contains))
                _CatalogGroupCard(
                  name: item.category.name,
                  image: item.category.image,
                  subtitle: groupSubtitle?.call(item.productIds),
                  onTap: () => setState(() {
                    categoryId = item.category.id;
                    modelId = null;
                  }),
                ),
          ]),
      ],
    );
  }

  Widget _catalogCards(List<_CatalogGroupCard> cards) => cards.isEmpty
      ? const Text('Aucun produit disponible.')
      : LayoutBuilder(
          builder: (context, constraints) {
            const gap = 12.0;
            final width = min(144.0, (constraints.maxWidth - gap) / 2);
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final card in cards) SizedBox(width: width, child: card),
              ],
            );
          },
        );
}

class _CatalogGroupCard extends StatelessWidget {
  const _CatalogGroupCard({
    required this.name,
    required this.onTap,
    this.icon = _WorkspaceIcons.categories,
    this.image,
    this.subtitle,
  });

  final String name;
  final VoidCallback onTap;
  final IconData icon;
  final Uint8List? image;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(16),
    child: Column(
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: Glass(
            radius: 22,
            accent: AppPalette.primary,
            padding: const EdgeInsets.all(8),
            child: _CatalogThumbnail(
              bytes: image,
              placeholder: _AtelierIcon(icon, size: 38),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          name,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
        if (subtitle case final label?)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(color: _atelierMuted(context), fontSize: 12),
            ),
          ),
      ],
    ),
  );
}

class CategoryPicker extends StatelessWidget {
  const CategoryPicker({
    super.key,
    required this.categories,
    required this.selected,
    required this.onTap,
  });
  final List<ProductCategory> categories;
  final String? selected;
  final ValueChanged<ProductCategory> onTap;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: categories.map((category) {
      final isSelected = category.id == selected;
      return SizedBox(
        width: 145,
        child: _LiquidTapTarget(
          radius: 18,
          selected: isSelected,
          accent: isSelected ? AppPalette.primary : AppPalette.secondary,
          onTap: () => onTap(category),
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Column(
              children: [
                CategoryImage(category: category, size: 68),
                const SizedBox(height: 5),
                Text(
                  category.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
        ),
      );
    }).toList(),
  );
}

class StartOperation extends StatefulWidget {
  const StartOperation({
    super.key,
    required this.machine,
    required this.available,
    required this.operatorId,
    this.initial,
    required this.category,
    required this.products,
    required this.depots,
    required this.unitNumber,
  });
  final FactoryMachine machine;
  final int Function(String, String) available;
  final String operatorId;
  final Operation? initial;
  final ProductCategory? category;
  final List<Product> products;
  final List<Depot> depots;
  final int unitNumber;
  @override
  State<StartOperation> createState() => _StartOperationState();
}

class _StartOperationState extends State<StartOperation> {
  final pieces = TextEditingController();
  final hopper = TextEditingController();
  String? productId;
  String? depotId;
  String? montageId;
  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial == null) return;
    pieces.text = initial.pieces.toString();
    hopper.text = initial.hopperPieces?.toString() ?? '';
    productId = initial.productId;
    depotId = initial.sourceDepotId;
    montageId = initial.outputProductId;
  }

  @override
  void dispose() {
    pieces.dispose();
    hopper.dispose();
    super.dispose();
  }

  List<Product> get categoryProducts => widget.products
      .where(
        (product) =>
            product.id == widget.initial?.productId ||
            (product.canBeUsedInMachine &&
                product.id != widget.machine.outputId &&
                !(product.isTubeMontage &&
                    product.parentProductId == widget.machine.outputId) &&
                (widget.category?.productIds.contains(
                      _catalogMembershipId(product),
                    ) ??
                    false)),
      )
      .toList();

  Product? get outputProduct {
    for (final product in widget.products) {
      if (product.id == widget.machine.outputId) return product;
    }
    return null;
  }

  List<Product> get montages =>
      _tubeMontages(widget.products, widget.machine.outputId);
  String? get selectedMontage {
    final options = montages;
    if (options.any((item) => item.id == montageId)) return montageId;
    return options.length == 1 ? options.single.id : null;
  }

  void start() {
    final montage = selectedMontage;
    if (montages.isNotEmpty && montage == null) {
      message(context, 'Choisissez le montage à fabriquer.');
      return;
    }
    final n = int.tryParse(pieces.text);
    final h = int.tryParse(hopper.text);
    if (n == null ||
        n <= 0 ||
        productId == null ||
        depotId == null ||
        n > widget.available(productId!, depotId!) ||
        (widget.machine.type == MachineType.roulage && (h == null || h <= 0))) {
      message(
        context,
        'Vérifiez la quantité disponible et la capacité du chariot.',
      );
      return;
    }
    Navigator.pop(
      context,
      Operation(
        id:
            widget.initial?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        machineId: widget.machine.id,
        operatorId: widget.operatorId,
        pieces: n,
        productId: productId!,
        sourceDepotId: depotId!,
        machineUnitNumber: widget.unitNumber,
        hopperPieces: widget.machine.type == MachineType.roulage ? h : null,
        startedAt: widget.initial?.startedAt ?? DateTime.now(),
        outputProductId:
            montage ??
            (montages.isEmpty ? widget.initial?.outputProductId : null),
        externalProduction: widget.initial?.externalProduction ?? false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: widget.initial == null
        ? 'Démarrer une opération'
        : 'Modifier l’opération',
    icon: PhosphorIconsRegular.playCircle,
    subtitle: widget.machine.name,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Choisissez le produit de la catégorie puis la quantité à travailler.',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 14),
        if (widget.category != null) ...[
          Glass(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                CategoryImage(category: widget.category!, size: 50),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Catégorie : ${widget.category!.name}',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        Glass(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              const Icon(_WorkspaceIcons.products, color: Color(0xFF15803D)),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Produit qui sera fabriqué : ${outputProduct?.displayReference ?? 'Non défini'}',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (montages.isNotEmpty) ...[
          LiquidSelectFormField<String>(
            initialValue: selectedMontage,
            decoration: const InputDecoration(
              labelText: 'Montage à fabriquer *',
              prefixIcon: Icon(Icons.straighten_rounded),
            ),
            items: [
              for (final montage in montages)
                DropdownMenuItem(
                  value: montage.id,
                  child: Text(_montageLabel((montage.width * 1000).round())),
                ),
            ],
            onChanged: (value) => setState(() => montageId = value),
          ),
          const SizedBox(height: 14),
        ],
        if (categoryProducts.isEmpty)
          const Text(
            'Cette catégorie ne contient encore aucun produit.',
            style: TextStyle(
              color: Color(0xFFB45309),
              fontWeight: FontWeight.w800,
            ),
          )
        else ...[
          const Text(
            'Produit à travailler *',
            style: TextStyle(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          ProductPicker(
            products: categoryProducts,
            selected: productId == null ? <String>{} : {productId!},
            onTap: (product) => setState(() {
              productId = product.id;
              depotId = null;
            }),
          ),
          if (productId != null) ...[
            const SizedBox(height: 12),
            LiquidSelectFormField<String>(
              initialValue: depotId,
              decoration: const InputDecoration(
                labelText: 'Dépôt où se trouve le produit *',
              ),
              items: widget.depots
                  .map(
                    (depot) => DropdownMenuItem(
                      value: depot.id,
                      child: Text(
                        '${depot.name} (${widget.available(productId!, depot.id)} pièces)',
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (value) => setState(() => depotId = value),
            ),
          ],
          if (productId != null && depotId != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Stock disponible dans ce dépôt : ${widget.available(productId!, depotId!)} pièce(s)',
                style: TextStyle(color: _atelierMuted(context)),
              ),
            ),
        ],
        const SizedBox(height: 12),
        Glass(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              const Icon(_WorkspaceIcons.machines),
              const SizedBox(width: 8),
              Text(
                'Exemplaire n°${widget.unitNumber}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: pieces,
          onChanged: (_) => setState(() {}),
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: 'Nombre de pièces à travailler *',
          ),
        ),
        if (widget.machine.type == MachineType.roulage) ...[
          const SizedBox(height: 12),
          TextField(
            controller: hopper,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Nombre de tôles dans le cadous *',
            ),
          ),
          if ((int.tryParse(hopper.text) ?? 0) > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Longueur calculée du cadous : ${formatNumber((int.parse(hopper.text)) * Operation.hopperSheetLengthMeters)} m '
                '(${hopper.text} tôle(s) × ${formatNumber(Operation.hopperSheetLengthMeters)} m)',
                style: TextStyle(
                  color: _atelierMuted(context),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if ((int.tryParse(hopper.text) ?? 0) > 0 &&
              (int.tryParse(pieces.text) ?? 0) > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Avec ${pieces.text} tôle(s) et ${hopper.text} tôle(s) par cadous : maximum ${int.parse(pieces.text) ~/ int.parse(hopper.text)} cadous, avec ${int.parse(pieces.text) % int.parse(hopper.text)} tôle(s) restante(s).',
                style: const TextStyle(
                  color: Color(0xFF15803D),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
        const SizedBox(height: 14),
        Text(
          'Le stock sera réservé immédiatement et l’opération sera affichée comme « en cours ».',
          style: TextStyle(fontSize: 12, color: _atelierMuted(context)),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: start,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Démarrer le travail'),
          ),
        ),
      ],
    ),
  );
}

class Completion {
  const Completion({
    required this.outputPieces,
    this.image,
    required this.finishedAt,
    required this.outputDepotId,
    required this.scrapPieces,
    required this.remainderPieces,
    this.remainderImage,
    this.remainderDepotId,
    this.scrapImage,
    this.scrapDepotId,
  });
  final int outputPieces;
  final Uint8List? image;
  final DateTime finishedAt;
  final Uint8List? remainderImage;
  final String outputDepotId;
  final String? remainderDepotId;
  final int scrapPieces;
  final int remainderPieces;
  final Uint8List? scrapImage;
  final String? scrapDepotId;
}

class FinishOperation extends StatefulWidget {
  const FinishOperation({
    super.key,
    required this.operation,
    required this.machine,
    required this.output,
    required this.depots,
    this.editing = false,
  });
  final Operation operation;
  final FactoryMachine machine;
  final Product output;
  final List<Depot> depots;
  final bool editing;
  @override
  State<FinishOperation> createState() => _FinishOperationState();
}

class _FinishOperationState extends State<FinishOperation> {
  final pieces = TextEditingController();
  final remainderPieces = TextEditingController(text: '0');
  final scrapPieces = TextEditingController(text: '0');
  Uint8List? image;
  Uint8List? remainderImage;
  Uint8List? scrapImage;
  String? outputDepotId;
  String? remainderDepotId;
  String? scrapDepotId;
  int step = 0;

  @override
  void initState() {
    super.initState();
    if (!widget.editing) return;
    final draft = widget.operation;
    pieces.text = '${draft.outputPieces ?? 0}';
    remainderPieces.text = '${draft.remainderPieces}';
    scrapPieces.text = '${draft.scrapPieces}';
    image = draft.finalImage;
    remainderImage = draft.remainderImage;
    scrapImage = draft.scrapImage;
    outputDepotId = draft.outputDepotId;
    remainderDepotId = draft.remainderDepotId;
    scrapDepotId = draft.scrapDepotId;
  }

  @override
  void dispose() {
    pieces.dispose();
    remainderPieces.dispose();
    scrapPieces.dispose();
    super.dispose();
  }

  bool get external => widget.operation.externalProduction;

  Future<void> pick(ValueChanged<Uint8List> onPicked) async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 82,
      maxWidth: 1600,
    );
    if (file != null) {
      final bytes = await readAcceptedImage(file, maximumBytes: 600 * 1024);
      if (!mounted) return;
      if (bytes == null) {
        return message(
          context,
          'Cette image est trop grande. Choisissez-en une autre.',
        );
      }
      setState(() => onPicked(bytes));
    }
  }

  void finish() {
    final n = int.tryParse(pieces.text);
    final remainder = int.tryParse(remainderPieces.text) ?? -1;
    final scrap = int.tryParse(scrapPieces.text) ?? 0;
    final isRoulage = widget.machine.type == MachineType.roulage;
    final hopperSize = widget.operation.hopperPieces;
    final used = n == null
        ? -1
        : isRoulage
        ? n * (hopperSize ?? 0)
        : n;
    final balanced =
        n != null &&
        n >= 0 &&
        used >= 0 &&
        (external || used + remainder + scrap == widget.operation.pieces);
    final outputComplete =
        n == 0 || (outputDepotId != null && (external || image != null));
    final remainderComplete =
        remainder == 0 || (remainderDepotId != null && remainderImage != null);
    final scrapComplete =
        scrap == 0 || (scrapDepotId != null && scrapImage != null);
    if (!balanced ||
        remainder < 0 ||
        scrap < 0 ||
        !outputComplete ||
        !remainderComplete ||
        !scrapComplete) {
      setState(() => step = 0);
      message(
        context,
        'Les calculs ou les informations de dépôt sont incomplets. Revenez aux pages : fabriqué + restant + déchets doit égaler ${widget.operation.pieces}.',
      );
      return;
    }
    Navigator.pop(
      context,
      Completion(
        outputPieces: n,
        image: n == 0 ? null : image,
        finishedAt: widget.editing
            ? widget.operation.finishedAt!
            : DateTime.now(),
        outputDepotId: outputDepotId ?? 'general-depot',
        scrapPieces: scrap,
        remainderPieces: remainder,
        remainderImage: remainder == 0 ? null : remainderImage,
        remainderDepotId: remainder == 0 ? null : remainderDepotId,
        scrapImage: scrap == 0 ? null : scrapImage,
        scrapDepotId: scrap == 0 ? null : scrapDepotId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final made = int.tryParse(pieces.text) ?? 0;
    final remaining = int.tryParse(remainderPieces.text) ?? 0;
    final waste = int.tryParse(scrapPieces.text) ?? 0;
    final used = widget.machine.type == MachineType.roulage
        ? made * (widget.operation.hopperPieces ?? 0)
        : made;
    final difference = widget.operation.pieces - used - remaining - waste;
    final body = switch (step) {
      0 => Column(
        children: [
          TextField(
            controller: pieces,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: widget.machine.type == MachineType.roulage
                  ? 'Nombre de cadous fabriqués *'
                  : 'Quantité de ${widget.output.name} fabriquée *',
            ),
          ),
          if (made > 0) ...[
            const SizedBox(height: 12),
            LiquidSelectFormField<String>(
              initialValue: outputDepotId,
              decoration: InputDecoration(
                labelText: 'Dépôt du produit fini ${widget.output.name} *',
              ),
              items: widget.depots
                  .map(
                    (depot) => DropdownMenuItem(
                      value: depot.id,
                      child: Text(depot.name),
                    ),
                  )
                  .toList(),
              onChanged: (value) => setState(() => outputDepotId = value),
            ),
            const SizedBox(height: 14),
            ImageInput(
              bytes: image,
              label: external
                  ? 'Photo du produit fabriqué'
                  : 'Photo du produit fabriqué *',
              onTap: () => pick((value) => image = value),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Indiquez une quantité fabriquée supérieure à zéro pour choisir son dépôt et sa photo.',
                style: TextStyle(color: _atelierMuted(context)),
              ),
            ),
        ],
      ),
      1 => Column(
        children: [
          const Text(
            'Déclarez uniquement les pièces non travaillées. Elles retourneront au stock de matière première.',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: remainderPieces,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Pièces restantes non travaillées',
            ),
          ),
          if (remaining > 0) ...[
            const SizedBox(height: 12),
            LiquidSelectFormField<String>(
              initialValue: remainderDepotId,
              decoration: const InputDecoration(
                labelText: 'Dépôt qui reçoit les pièces restantes *',
              ),
              items: widget.depots
                  .map(
                    (depot) => DropdownMenuItem(
                      value: depot.id,
                      child: Text(depot.name),
                    ),
                  )
                  .toList(),
              onChanged: (value) => setState(() => remainderDepotId = value),
            ),
            const SizedBox(height: 14),
            ImageInput(
              bytes: remainderImage,
              label: 'Photo des pièces dans le dépôt *',
              onTap: () => pick((value) => remainderImage = value),
            ),
          ],
        ],
      ),
      _ => Column(
        children: [
          const Text(
            'Les déchets sont stockés comme un produit « Déchets » séparé.',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: scrapPieces,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Quantité de déchets'),
          ),
          if (waste > 0) ...[
            const SizedBox(height: 12),
            LiquidSelectFormField<String>(
              initialValue: scrapDepotId,
              decoration: const InputDecoration(
                labelText: 'Dépôt qui reçoit les déchets *',
              ),
              items: widget.depots
                  .map(
                    (depot) => DropdownMenuItem(
                      value: depot.id,
                      child: Text(depot.name),
                    ),
                  )
                  .toList(),
              onChanged: (value) => setState(() => scrapDepotId = value),
            ),
            const SizedBox(height: 14),
            ImageInput(
              bytes: scrapImage,
              label: 'Photo des déchets dans le dépôt *',
              onTap: () => pick((value) => scrapImage = value),
            ),
          ],
          const SizedBox(height: 14),
          Glass(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(
                  difference == 0
                      ? Icons.task_alt_rounded
                      : Icons.calculate_outlined,
                  color: difference == 0
                      ? const Color(0xFF15803D)
                      : const Color(0xFFB45309),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Fabriqué : $used + restant : $remaining + déchets : $waste = ${used + remaining + waste} sur ${widget.operation.pieces}${difference == 0 ? ' · équilibre exact' : ' · écart : $difference'}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    };
    return FormShell(
      icon: _WorkspaceIcons.machines,
      title: external
          ? 'Modifier le travail externe'
          : '${widget.editing ? 'Modifier la production' : 'Terminer l’opération'} · ${step + 1}/3',
      subtitle: widget.machine.name,
      child: Column(
        children: [
          Text(
            widget.machine.type == MachineType.roulage
                ? 'Matière initiale : ${widget.operation.pieces} tôles · ${widget.operation.hopperPieces} tôles par cadous'
                : 'Quantité initiale : ${widget.operation.pieces} pièce(s)',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 16),
          body,
          const SizedBox(height: 20),
          Row(
            children: [
              if (step > 0)
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => setState(() => step--),
                    child: const Text('Précédent'),
                  ),
                ),
              if (step > 0) const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: external || step == 2
                      ? finish
                      : () => setState(() => step++),
                  icon: Icon(
                    step == 2
                        ? Icons.task_alt_rounded
                        : Icons.arrow_forward_rounded,
                  ),
                  label: Text(
                    external || step == 2
                        ? (widget.editing
                              ? 'Enregistrer les modifications'
                              : 'Vérifier et terminer')
                        : 'Continuer',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class Receipt extends StatelessWidget {
  const Receipt({
    super.key,
    required this.operation,
    required this.machine,
    required this.output,
    required this.operator,
  });
  final Operation operation;
  final FactoryMachine machine;
  final Product output;
  final AppUser operator;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      children: [
        Icon(
          _WorkspaceIcons.registers,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 8),
        const Text('Bon de production'),
      ],
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            machine.name,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
          ),
          const Divider(),
          Text('Opérateur : ${operator.fullName}'),
          Text('Début : ${dateText(operation.startedAt)}'),
          Text('Fin : ${dateText(operation.finishedAt!)}'),
          Text('Matière réservée : ${operation.pieces} pièce(s)'),
          if (operation.hopperPieces != null)
            Text(
              'Cadous : ${operation.hopperPieces} tôle(s) · '
              '${formatNumber(operation.hopperLengthMeters!)} m',
            ),
          Text('Produit fini : ${output.name}'),
          Text(
            operation.hopperPieces == null
                ? 'Fabriquées : ${operation.outputPieces} · restantes : ${operation.remainderPieces} · déchets : ${operation.scrapPieces}'
                : 'Cadous fabriqués : ${operation.outputPieces} · tôles restantes : ${operation.remainderPieces} · déchets : ${operation.scrapPieces}',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          if (operation.needsReview) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _atelierWarning(context).withValues(alpha: .16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: _atelierWarning(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${operation.pieces - (operation.outputPieces ?? 0)} pièce(s) restante(s) photographiée(s) et envoyée(s) au contrôle.',
                      style: TextStyle(
                        color: _atelierWarning(context),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (operation.finalImage != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.memory(
                operation.finalImage!,
                height: 150,
                width: 270,
                fit: BoxFit.cover,
              ),
            ),
          ],
          if (operation.remainderImage != null) ...[
            const SizedBox(height: 10),
            const Text(
              'Photo des pièces restantes',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.memory(
                operation.remainderImage!,
                height: 120,
                width: 270,
                fit: BoxFit.cover,
              ),
            ),
          ],
          if (operation.scrapImage != null) ...[
            const SizedBox(height: 10),
            const Text(
              'Photo des déchets',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.memory(
                operation.scrapImage!,
                height: 120,
                width: 270,
                fit: BoxFit.cover,
              ),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Fermer'),
      ),
    ],
  );
}

class UserDetailsPage extends StatefulWidget {
  const UserDetailsPage({
    super.key,
    required this.user,
    required this.canManage,
    required this.loadSessions,
    this.canManageDevices = false,
  });
  final AppUser user;
  final bool canManage;
  final Future<List<UserSession>> Function(String) loadSessions;
  final bool canManageDevices;
  @override
  State<UserDetailsPage> createState() => _UserDetailsPageState();
}

class _UserDetailsPageState extends State<UserDetailsPage> {
  late Set<UserRole> roles;
  late Set<AppPage> pages;
  late Set<AppPage> writablePages;
  late UserStatus status;
  DateTime? leaveUntil;
  late bool canExport;
  String? loginStartTime;
  String? loginEndTime;
  String? pendingPassword;
  late Future<List<UserSession>> sessions;

  @override
  void initState() {
    super.initState();
    roles = {...widget.user.roles};
    pages = {...widget.user.allowedPages};
    writablePages = {...widget.user.writablePages};
    status = widget.user.status;
    leaveUntil = widget.user.leaveUntil;
    canExport = widget.user.canExport;
    loginStartTime = widget.user.loginStartTime;
    loginEndTime = widget.user.loginEndTime;
    sessions = widget.loadSessions(widget.user.id);
  }

  Future<void> setLeave() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: leaveUntil ?? DateTime.now().add(const Duration(days: 7)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (selected != null) {
      setState(() {
        status = UserStatus.onLeave;
        leaveUntil = selected;
      });
    }
  }

  Future<void> setLoginTime(bool isStart) async {
    final current = isStart ? loginStartTime : loginEndTime;
    final parts = current?.split(':');
    final initial = parts?.length == 3
        ? TimeOfDay(hour: int.parse(parts![0]), minute: int.parse(parts[1]))
        : const TimeOfDay(hour: 8, minute: 0);
    final value = await showTimePicker(context: context, initialTime: initial);
    if (value == null) return;
    final text =
        '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}:00';
    setState(() {
      if (isStart) {
        loginStartTime = text;
      } else {
        loginEndTime = text;
      }
    });
  }

  String displayTime(String? value) =>
      value == null ? 'Non défini' : value.substring(0, 5);

  Future<void> setPassword() async {
    final password = TextEditingController();
    final confirmation = TextEditingController();
    final pattern = <int>[];
    final confirmedPattern = <int>[];
    var usePattern = false;
    var preparing = false;
    String? error;
    final next = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Nouveau mot de passe'),
          content: SizedBox(
            width: 400,
            height: min(
              usePattern ? 560.0 : 210.0,
              MediaQuery.sizeOf(context).height * .65,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Définissez un nouveau mot de passe pour ${widget.user.fullName}.',
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Mot de passe')),
                      ButtonSegment(value: true, label: Text('Schéma')),
                    ],
                    selected: {usePattern},
                    onSelectionChanged: preparing
                        ? null
                        : (value) => setDialogState(() {
                            usePattern = value.first;
                            error = null;
                          }),
                  ),
                  const SizedBox(height: 12),
                  if (usePattern) ...[
                    PatternPad(
                      pattern: pattern,
                      size: 150,
                      instruction: 'Dessinez le nouveau schéma.',
                      onChanged: preparing
                          ? null
                          : (value) => setDialogState(() {
                              pattern
                                ..clear()
                                ..addAll(value);
                            }),
                    ),
                    PatternPad(
                      pattern: confirmedPattern,
                      size: 150,
                      instruction: 'Confirmez le schéma.',
                      onChanged: preparing
                          ? null
                          : (value) => setDialogState(() {
                              confirmedPattern
                                ..clear()
                                ..addAll(value);
                            }),
                    ),
                  ] else ...[
                    _GlassPasswordField(
                      controller: password,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Nouveau mot de passe',
                      ),
                    ),
                    const SizedBox(height: 10),
                    _GlassPasswordField(
                      controller: confirmation,
                      decoration: const InputDecoration(
                        labelText: 'Confirmer le mot de passe',
                      ),
                    ),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style: const TextStyle(color: AppPalette.coral),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: preparing
                  ? null
                  : () async {
                      if (usePattern) {
                        if (pattern.length < 4 ||
                            !listEquals(pattern, confirmedPattern)) {
                          setDialogState(
                            () => error = 'Dessinez deux schémas identiques de 4 points minimum.',
                          );
                          return;
                        }
                        final identifier = widget.user.email.isNotEmpty
                            ? widget.user.email
                            : widget.user.username;
                        setDialogState(() => preparing = true);
                        try {
                          final secret = await passwordFromPattern(
                            identifier,
                            pattern,
                          );
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, secret);
                          }
                        } catch (_) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              preparing = false;
                              error = 'Impossible de préparer le schéma. Réessayez.';
                            });
                          }
                        }
                        return;
                      }
                      final validation = securePasswordValidator(password.text);
                      if (validation != null) {
                        setDialogState(() => error = validation);
                        return;
                      }
                      if (password.text != confirmation.text) {
                        setDialogState(
                          () =>
                              error = 'Les mots de passe ne correspondent pas.',
                        );
                        return;
                      }
                      Navigator.pop(dialogContext, password.text);
                    },
              child: const Text('Définir'),
            ),
          ],
        ),
      ),
    );
    password.dispose();
    confirmation.dispose();
    if (next != null && mounted) setState(() => pendingPassword = next);
  }

  void save() {
    if (roles.isEmpty) {
      message(context, 'Choisissez au moins un rôle pour cet utilisateur.');
      return;
    }
    Navigator.pop(
      context,
      widget.user.copyWith(
        password: pendingPassword ?? widget.user.password,
        roles: roles,
        allowedPages: roles.contains(UserRole.accountant) ? {} : pages,
        writablePages: roles.contains(UserRole.accountant) ? {} : writablePages,
        status: status,
        leaveUntil: leaveUntil,
        clearLeaveUntil: status != UserStatus.onLeave,
        canExport: canExport && !roles.contains(UserRole.accountant),
        loginStartTime: loginStartTime,
        loginEndTime: loginEndTime,
        clearLoginSchedule: loginStartTime == null || loginEndTime == null,
      ),
    );
  }

  Widget accessCheck(AppPage page) => CheckboxListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    value: pages.contains(page),
    title: Text(page.label),
    subtitle: Text(
      writablePages.contains(page)
          ? 'Accès et ajout/modification'
          : 'Consultation seulement',
    ),
    onChanged: !widget.canManage
        ? null
        : (value) => setState(() {
            if (value ?? false) {
              pages.add(page);
            } else {
              pages.remove(page);
              writablePages.remove(page);
            }
          }),
    secondary: IconButton(
      tooltip: 'Autoriser l’ajout et la modification',
      onPressed: !widget.canManage || !pages.contains(page)
          ? null
          : () => setState(() {
              if (writablePages.contains(page)) {
                writablePages.remove(page);
              } else {
                writablePages.add(page);
              }
            }),
      icon: Icon(
        writablePages.contains(page)
            ? Icons.edit_rounded
            : PhosphorIconsRegular.eye,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Fiche utilisateur')),
    body: Aura(child: _buildBody(context)),
  );

  Widget _buildBody(BuildContext context) => SafeArea(
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Glass(
          child: ListTile(
            leading: CircleAvatar(
              child: Text(widget.user.fullName.substring(0, 1).toUpperCase()),
            ),
            title: Text(
              widget.user.fullName,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            subtitle: Text('@${widget.user.username}'),
          ),
        ),
        if (widget.canManage) ...[
          if (widget.canManageDevices) ...[
            const SizedBox(height: 12),
            Glass(
              child: ListTile(
                leading: const Icon(Icons.phonelink_lock_outlined),
                title: const Text('Appareils du compte'),
                subtitle: const Text(
                  'Voir et bloquer les appareils de cet utilisateur.',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => DeviceRequestsPage(
                      userId: widget.user.id,
                      userName: (_) => widget.user.fullName,
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Glass(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.lock_reset_rounded,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: const Text('Mot de passe'),
              subtitle: Text(
                pendingPassword == null
                    ? 'Définir un nouveau mot de passe pour cet utilisateur.'
                    : 'Un nouveau mot de passe sera enregistré.',
              ),
              trailing: OutlinedButton(
                onPressed: setPassword,
                child: Text(pendingPassword == null ? 'Modifier' : 'Changer'),
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        const Text(
          'Rôles (cumulables)',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
        ),
        ...UserRole.values
            .where((role) => role != UserRole.operator)
            .map(
              (role) => CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(role.label),
                value: roles.contains(role),
                onChanged: !widget.canManage
                    ? null
                    : (value) => setState(() {
                        if (value ?? false) {
                          if (role == UserRole.accountant) {
                            roles.clear();
                            pages.clear();
                            writablePages.clear();
                            canExport = false;
                          } else {
                            roles.remove(UserRole.accountant);
                          }
                          roles.remove(UserRole.operator);
                          roles.add(role);
                          if (role == UserRole.machineManager) {
                            pages.add(AppPage.machines);
                            writablePages.add(AppPage.machines);
                          }
                        } else {
                          roles.remove(role);
                        }
                      }),
              ),
            ),
        const SizedBox(height: 8),
        const Text(
          'Pages et droit d’ajout',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
        ),
        Text(
          'L’icône œil signifie lecture seule ; le crayon autorise aussi les ajouts et modifications.',
          style: TextStyle(color: _atelierMuted(context), fontSize: 12),
        ),
        const SizedBox(height: 6),
        if (roles.contains(UserRole.accountant))
          const Text(
            'Accès réservé aux paiements des ventes, achats et équipes.',
          )
        else
          ...AppPage.values.map(accessCheck),
        if (!roles.contains(UserRole.accountant))
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Autoriser la modification des produits'),
            subtitle: const Text(
              'Permet de modifier les produits depuis leur fiche.',
            ),
            value:
                pages.contains(AppPage.products) &&
                writablePages.contains(AppPage.products),
            onChanged: !widget.canManage
                ? null
                : (value) => setState(() {
                    if (value) {
                      pages.add(AppPage.products);
                      writablePages.add(AppPage.products);
                    } else {
                      writablePages.remove(AppPage.products);
                    }
                  }),
          ),
        if (widget.canManage) ...[
          const SizedBox(height: 18),
          const Text(
            'Export Excel',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: canExport,
            title: const Text('Autoriser l’export Excel'),
            subtitle: const Text('L’administrateur a toujours ce droit.'),
            onChanged: roles.contains(UserRole.accountant)
                ? null
                : (value) => setState(() => canExport = value),
          ),
          const SizedBox(height: 12),
          const Text(
            'Plage quotidienne de connexion',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
          ),
          Text(
            'En dehors de cette plage, le compte ne peut pas accéder à l’application.',
            style: TextStyle(color: _atelierMuted(context), fontSize: 12),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => setLoginTime(true),
                icon: const Icon(_WorkspaceIcons.pending),
                label: Text('Début ${displayTime(loginStartTime)}'),
              ),
              OutlinedButton.icon(
                onPressed: () => setLoginTime(false),
                icon: const Icon(_WorkspaceIcons.pending),
                label: Text('Fin ${displayTime(loginEndTime)}'),
              ),
              TextButton(
                onPressed: () => setState(() {
                  loginStartTime = null;
                  loginEndTime = null;
                }),
                child: const Text('Retirer la limite'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        const Text(
          'Statut du compte',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
        ),
        ListTile(
          leading: const Icon(Icons.event_available_outlined),
          title: Text(
            status == UserStatus.onLeave && leaveUntil != null
                ? 'En congé jusqu’au ${dateText(leaveUntil!)}'
                : status.label,
          ),
          trailing: widget.canManage
              ? OutlinedButton(
                  onPressed: setLeave,
                  child: const Text('Donner congé'),
                )
              : null,
        ),
        if (widget.canManage)
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => setState(() {
                  status = UserStatus.active;
                  leaveUntil = null;
                }),
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Réactiver'),
              ),
              OutlinedButton.icon(
                onPressed: () => setState(() {
                  status = UserStatus.dismissed;
                  leaveUntil = null;
                }),
                icon: const Icon(Icons.person_off_outlined),
                label: const Text('Licencier définitivement'),
              ),
            ],
          ),
        const SizedBox(height: 20),
        const Text(
          'Historique de connexion',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
        ),
        FutureBuilder<List<UserSession>>(
          future: sessions,
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.data!.isEmpty) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Aucune connexion enregistrée.'),
              );
            }
            return Glass(
              child: Column(
                children: snapshot.data!
                    .map(
                      (session) => ListTile(
                        leading: const Icon(Icons.login_rounded),
                        title: Text('Entrée : ${dateText(session.loggedInAt)}'),
                        subtitle: Text(
                          session.loggedOutAt == null
                              ? 'Session en cours'
                              : 'Sortie : ${dateText(session.loggedOutAt!)}',
                        ),
                      ),
                    )
                    .toList(),
              ),
            );
          },
        ),
        if (widget.canManage) ...[
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Enregistrer les droits'),
          ),
        ],
      ],
    ),
  );
}

class UserForm extends StatefulWidget {
  const UserForm({super.key, this.signInWithEmail = true});

  final bool signInWithEmail;
  @override
  State<UserForm> createState() => _UserFormState();
}

class _UserFormState extends State<UserForm> {
  final form = GlobalKey<FormState>();
  final patternField = GlobalKey<FormFieldState<List<int>>>();
  final full = TextEditingController();
  final email = TextEditingController();
  final user = TextEditingController();
  final password = TextEditingController();
  UserRole role = UserRole.accountant;
  var usesPattern = false;
  var saving = false;

  @override
  void dispose() {
    full.dispose();
    email.dispose();
    user.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving || !(form.currentState?.validate() ?? false)) return;
    final draft = AppUser(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      username: user.text.trim(),
      password: usesPattern ? '' : password.text,
      fullName: full.text.trim(),
      email: email.text.trim().toLowerCase(),
      role: role,
    );
    if (!usesPattern) {
      Navigator.pop(context, draft);
      return;
    }
    final pattern = List<int>.of(patternField.currentState!.value!);
    setState(() => saving = true);
    try {
      final identifier = widget.signInWithEmail ? draft.email : draft.username;
      final secret = await passwordFromPattern(identifier, pattern);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, draft.copyWith(password: secret));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => saving = false);
      message(context, 'Impossible de préparer le schéma. Réessayez.');
    }
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: 'Ajouter un utilisateur',
    icon: PhosphorIconsRegular.userPlus,
    child: Form(
      key: form,
      child: Column(
        children: [
          TextFormField(
            controller: full,
            decoration: const InputDecoration(labelText: 'Nom réel *'),
            validator: required,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: user,
            decoration: const InputDecoration(labelText: 'Nom d’utilisateur *'),
            validator: usernameValidator,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Adresse e-mail *',
              prefixIcon: Icon(PhosphorIconsRegular.envelopeSimple, size: 19),
            ),
            validator: emailValidator,
          ),
          const SizedBox(height: 18),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Méthode de connexion *',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            expandedInsets: EdgeInsets.zero,
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Mot de passe')),
              ButtonSegment(value: true, label: Text('Schéma')),
            ],
            selected: {usesPattern},
            onSelectionChanged: saving
                ? null
                : (value) => setState(() => usesPattern = value.first),
          ),
          const SizedBox(height: 12),
          if (usesPattern) ...[
            _patternInput(
              key: patternField,
              instruction:
                  'Dessinez un schéma de connexion (4 points minimum).',
              validator: (value) =>
                  (value?.length ?? 0) < 4 ? 'Reliez au moins 4 points.' : null,
            ),
            const SizedBox(height: 12),
            _patternInput(
              instruction: 'Redessinez le même schéma pour le confirmer.',
              validator: (value) =>
                  listEquals(value, patternField.currentState?.value) &&
                      value != null &&
                      value.length >= 4
                  ? null
                  : 'Les deux schémas doivent être identiques.',
            ),
          ] else
            _GlassPasswordField(
              controller: password,
              decoration: const InputDecoration(
                labelText: 'Mot de passe *',
                prefixIcon: Icon(PhosphorIconsRegular.lockSimple, size: 19),
              ),
              validator: securePasswordValidator,
            ),
          const SizedBox(height: 18),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Rôle *',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) => SegmentedButton<UserRole>(
              direction: constraints.maxWidth < 500
                  ? Axis.vertical
                  : Axis.horizontal,
              segments: [
                for (final option in UserRole.values.where(
                  (option) =>
                      option != UserRole.admin && option != UserRole.operator,
                ))
                  ButtonSegment(value: option, label: Text(option.label)),
              ],
              selected: {role},
              onSelectionChanged: saving
                  ? null
                  : (value) => setState(() => role = value.first),
            ),
          ),
          const SizedBox(height: 18),
          _FormSubmit(
            onPressed: saving ? null : save,
            label: 'Créer l’utilisateur',
          ),
        ],
      ),
    ),
  );

  Widget _patternInput({
    Key? key,
    required String instruction,
    required FormFieldValidator<List<int>> validator,
  }) => FormField<List<int>>(
    key: key,
    validator: validator,
    builder: (field) => Glass(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 5),
      child: Column(
        children: [
          PatternPad(
            pattern: field.value ?? const [],
            onChanged: saving ? null : field.didChange,
            instruction: instruction,
            size: 180,
          ),
          if (field.errorText case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(
                    color: Theme.of(field.context).colorScheme.error,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Nine-point pattern input drawn with one continuous finger gesture.
class PatternPad extends StatefulWidget {
  const PatternPad({
    super.key,
    required this.pattern,
    required this.onChanged,
    this.instruction = 'Glissez le doigt entre les points (4 minimum).',
    this.size = 230,
  });
  final List<int> pattern;
  final ValueChanged<List<int>>? onChanged;
  final String instruction;
  final double size;

  @override
  State<PatternPad> createState() => _PatternPadState();
}

class _PatternPadState extends State<PatternPad> {
  final trace = <int>[];
  int? pointer;

  int? _pointAt(Offset offset, double side) {
    const count = 3;
    final gap = side / count;
    for (var index = 0; index < 9; index++) {
      final center = Offset(
        (index % count + .5) * gap,
        (index ~/ count + .5) * gap,
      );
      if ((offset - center).distance <= gap * .3) return index;
    }
    return null;
  }

  void _add(Offset offset, double side) {
    final point = _pointAt(offset, side);
    if (point == null || trace.contains(point)) return;
    trace.add(point);
    widget.onChanged?.call(List<int>.of(trace));
  }

  void _finish(int completedPointer) {
    if (pointer == completedPointer) pointer = null;
  }

  @override
  Widget build(BuildContext context) {
    final dark = ForageAppearanceScope.of(context).isDark;
    final enabled = widget.onChanged != null;
    return Column(
      children: [
        Text(
          widget.instruction,
          textAlign: TextAlign.center,
          style: TextStyle(color: dark ? const Color(0xFFE4C7EE) : null),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final side = min(widget.size, constraints.maxWidth);
            return SizedBox.square(
              dimension: side,
              child: RawGestureDetector(
                // A pattern can begin vertically inside the scrolling form.
                gestures: {
                  if (enabled)
                    EagerGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          EagerGestureRecognizer
                        >(EagerGestureRecognizer.new, (_) {}),
                },
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: enabled
                      ? (event) {
                          if (pointer != null) return;
                          pointer = event.pointer;
                          trace.clear();
                          _add(event.localPosition, side);
                          if (trace.isEmpty) widget.onChanged?.call(const []);
                        }
                      : null,
                  onPointerMove: enabled
                      ? (event) {
                          if (pointer == event.pointer) {
                            _add(event.localPosition, side);
                          }
                        }
                      : null,
                  onPointerUp: (event) => _finish(event.pointer),
                  onPointerCancel: (event) => _finish(event.pointer),
                  child: CustomPaint(
                    painter: _PatternPadPainter(
                      List<int>.of(widget.pattern),
                      dark: dark,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            );
          },
        ),
        TextButton.icon(
          onPressed: enabled ? () => widget.onChanged?.call(const []) : null,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Effacer le schéma'),
        ),
      ],
    );
  }
}

class _PatternPadPainter extends CustomPainter {
  const _PatternPadPainter(this.pattern, {required this.dark});
  final List<int> pattern;
  final bool dark;

  Offset _center(int index, double side) =>
      Offset((index % 3 + .5) * side / 3, (index ~/ 3 + .5) * side / 3);

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final accent = dark ? const Color(0xFFE46AFF) : AppPalette.primary;
    final idleFill = dark ? const Color(0xFF30103F) : AppPalette.soft;
    final idleBorder = dark ? const Color(0xFFE7B5FF) : AppPalette.line;
    final line = Paint()
      ..color = accent
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    final path = Path();
    for (var i = 0; i < pattern.length; i++) {
      final point = _center(pattern[i], side);
      i == 0
          ? path.moveTo(point.dx, point.dy)
          : path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(path, line);
    for (var i = 0; i < 9; i++) {
      final selected = pattern.contains(i);
      final point = _center(i, side);
      canvas.drawCircle(
        point,
        side / 11,
        Paint()..color = selected ? accent : idleFill,
      );
      canvas.drawCircle(
        point,
        side / 11,
        Paint()
          ..color = selected ? accent : idleBorder
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_PatternPadPainter oldDelegate) =>
      !listEquals(pattern, oldDelegate.pattern) || oldDelegate.dark != dark;
}

class ImageInput extends StatelessWidget {
  const ImageInput({
    super.key,
    required this.bytes,
    required this.label,
    required this.onTap,
    this.hint,
  });
  final Uint8List? bytes;
  final String label;
  final VoidCallback onTap;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final image = bytes;
    return Semantics(
      button: true,
      label: image == null ? null : label,
      child: _LiquidTapTarget(
        onTap: onTap,
        radius: 20,
        accent: scheme.primary,
        idleOpacity: .86,
        child: AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          child: image == null
              ? Container(
                  constraints: const BoxConstraints(minHeight: 105),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      _DashboardGlassIcon(
                        PhosphorIconsRegular.imageSquare,
                        scheme.primary,
                        size: 49,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              hint ?? 'Touchez pour choisir une image',
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 9),
                      Icon(
                        PhosphorIconsRegular.plus,
                        size: 19,
                        color: scheme.primary,
                      ),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(3),
                  child: SizedBox(
                    height: 168,
                    width: double.infinity,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(17),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            image,
                            fit: BoxFit.cover,
                            excludeFromSemantics: true,
                          ),
                          const Positioned(
                            right: 10,
                            bottom: 10,
                            child: _AtelierIcon(
                              PhosphorIconsRegular.pencilSimple,
                              size: 36,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class MultiImageInput extends StatelessWidget {
  const MultiImageInput({
    super.key,
    required this.images,
    required this.label,
    required this.onTap,
    required this.onRemove,
    this.icon = PhosphorIconsRegular.paperclip,
    this.showPreviews = true,
    this.onPreview,
  });
  final List<Uint8List> images;
  final String label;
  final VoidCallback? onTap;
  final ValueChanged<int> onRemove;
  final IconData icon;
  final bool showPreviews;
  final VoidCallback? onPreview;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 19),
          label: Text(label),
          style: OutlinedButton.styleFrom(
            alignment: AlignmentDirectional.centerStart,
            minimumSize: const Size(0, 49),
          ),
        ),
      ),
      if (images.isNotEmpty && !showPreviews)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: List.generate(
              images.length,
              (index) => InputChip(
                label: Text('Photo ${index + 1}'),
                onDeleted: () => onRemove(index),
              ),
            ),
          ),
        ),
      if (images.isNotEmpty && showPreviews) ...[
        const SizedBox(height: 8),
        SizedBox(
          height: 92,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: images.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) => Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    onTap: onPreview,
                    child: Image.memory(
                      images[index],
                      width: 92,
                      height: 92,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                Positioned(
                  top: 2,
                  right: 2,
                  child: IconButton(
                    tooltip: 'Retirer la photo ${index + 1}',
                    onPressed: () => onRemove(index),
                    icon: const Icon(PhosphorIconsRegular.x, size: 17),
                    style: IconButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                      minimumSize: const Size.square(36),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ],
  );
}

class Empty extends StatelessWidget {
  const Empty({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
  });
  final IconData icon;
  final String title;
  final String detail;
  @override
  Widget build(BuildContext context) => Glass(
    padding: const EdgeInsets.all(32),
    child: Center(
      child: Column(
        children: [
          Icon(icon, size: 46, color: const Color(0xFF7E22CE)),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 5),
          Text(detail, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}

void message(BuildContext context, String value) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
String? required(String? value) =>
    value == null || value.trim().isEmpty ? 'Champ obligatoire' : null;

String? usernameValidator(String? value) {
  final name = value?.trim() ?? '';
  if (!RegExp(r'^[a-zA-Z0-9._-]{3,32}$').hasMatch(name)) {
    return '3 à 32 caractères : lettres, chiffres, point, tiret ou _.';
  }
  return null;
}

String? emailValidator(String? value) {
  final email = value?.trim() ?? '';
  if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
    return 'Adresse e-mail invalide.';
  }
  return null;
}

String? securePasswordValidator(String? value) {
  final password = value ?? '';
  if (password.length < 12) return 'Utilisez au moins 12 caractères.';
  if (password.length > 128) return 'Utilisez au plus 128 caractères.';
  if (utf8.encode(password).length > 72) {
    return 'Ce mot de passe est trop long en octets (72 maximum).';
  }
  if (!RegExp(r'[a-z]').hasMatch(password) ||
      !RegExp(r'[A-Z]').hasMatch(password) ||
      !RegExp(r'[0-9]').hasMatch(password)) {
    return 'Utilisez au moins une minuscule, une majuscule et un chiffre.';
  }
  return null;
}

String? positive(String? value) =>
    number(value ?? '') <= 0 ? 'Nombre invalide' : null;
double number(String value) => double.tryParse(value.replaceAll(',', '.')) ?? 0;
String formatNumber(num value) {
  final rounded = value.toStringAsFixed(2);
  return rounded
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

String formatWeight(num kilograms) => kilograms >= 1000
    ? '${formatNumber(kilograms / 1000)} t'
    : '${formatNumber(kilograms)} kg';

String productQuantityLabel(Product product, int quantity) {
  if (product.isOther) {
    return formatQuantity(quantity.toDouble(), product.stockUnit);
  }
  if (product.hoseManagedByMeter) {
    return '$quantity m';
  }
  if (product.isHose) {
    return '$quantity pièce(s) · ${formatNumber(quantity * product.lengthMeters)} m';
  }
  return '$quantity pièce(s)';
}

String productSpecification(Product product) {
  if (product.isOther) {
    return '${product.typeLabel} · unité : ${product.stockUnit.label}';
  }
  if (product.isHose) {
    return product.hoseManagedByMeter
        ? 'Tuyau au mètre'
        : 'Tuyau à la pièce · ${formatNumber(product.lengthMeters)} m / pièce';
  }
  if (product.isDiameterOnly || product.hasEnteredProductionDiameter) {
    return 'Ø ${formatNumber(product.diameter ?? 0)} mm';
  }
  if (product.isDiameterBased) {
    return 'Ø ext. ${formatNumber(product.outsideDiameter ?? 0)} cm · '
        'int. ${formatNumber(product.insideDiameter ?? 0)} cm · '
        '${formatNumber(product.thickness)} mm';
  }
  return 'Ø ext. ${formatNumber(product.outsideDiameter ?? 0)} cm · '
      'int. ${formatNumber(product.insideDiameter ?? 0)} cm';
}

String dateText(DateTime value) =>
    '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year} · ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
