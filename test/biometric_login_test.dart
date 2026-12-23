import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/biometric_login.dart';
import 'package:forage/main.dart';

class FakeBiometricLogin implements BiometricLogin {
  bool available = true;
  bool enabled = true;
  bool forgotten = false;
  bool cancelEnrollment = false;
  String? removedAccount;
  String? declinedAccount;
  (String, String)? enrollment;
  String? secret = 'saved-password';

  @override
  Future<bool> isAvailable() async => available;
  @override
  Future<String?> lastIdentifier() async => 'user@example.com';
  @override
  Future<bool> wasAsked(String identifier) async => true;
  @override
  Future<bool> isEnabled(String identifier) async => enabled;
  @override
  Future<void> remember(String identifier) async {}
  @override
  Future<void> decline(String identifier) async {
    declinedAccount = identifier;
  }

  @override
  Future<void> enroll(String identifier, String credential) async {
    if (cancelEnrollment) throw StateError('Cancelled');
    enabled = true;
    enrollment = (identifier, credential);
    secret = credential;
  }

  @override
  Future<String?> unlock(String identifier) async => secret;
  @override
  Future<void> forget(String identifier) async {
    forgotten = true;
    removedAccount = identifier;
    enabled = false;
    secret = null;
  }
}

void main() {
  test('removing biometric login affects only the selected account', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
    final login = DeviceBiometricLogin();
    await login.enroll('first@example.com', 'first');
    await login.enroll('second@example.com', 'second');

    await login.forget(' First@Example.com ');
    await login.decline('first@example.com');
    expect(await login.isEnabled('first@example.com'), isFalse);
    expect(await login.wasAsked('first@example.com'), isTrue);
    expect(await login.unlock('first@example.com'), isNull);
    expect(await login.lastIdentifier(), 'second@example.com');
    expect(await login.unlock('second@example.com'), 'second');

    await login.forget('second@example.com');
    expect(await login.lastIdentifier(), isNull);
  });

  Future<void> showLogin(
    WidgetTester tester,
    FakeBiometricLogin biometric,
    Future<LoginResult> Function(String, String) onLogin, {
    Size size = const Size(1100, 900),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme().copyWith(platform: TargetPlatform.android),
        builder: (_, child) => ForageAppearanceScope(
          appearance: ForageAppearance.light,
          onChanged: (_) {},
          child: AtelierLiquidStage(dark: false, child: child!),
        ),
        home: LoginPage(
          biometricLogin: biometric,
          onLogin: onLogin,
          onApprovedDeviceLogin: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> showSettings(
    WidgetTester tester,
    FakeBiometricLogin login, {
    String expected = 'correct',
    Size size = const Size(390, 844),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme().copyWith(platform: TargetPlatform.android),
        builder: (_, child) => ForageAppearanceScope(
          appearance: ForageAppearance.light,
          onChanged: (_) {},
          child: AtelierLiquidStage(dark: false, child: child!),
        ),
        home: SettingsPage(
          user: AppUser(
            id: 'account-1',
            username: 'atelier',
            fullName: 'Utilisateur',
            email: ' User@Example.com ',
            password: '',
            role: UserRole.admin,
          ),
          biometricLogin: login,
          verifyBiometricCredential: (user, credential) async =>
              user.id == 'account-1' && credential == expected,
          onOpenTeam: () {},
          onOpenBackups: () {},
          onLogout: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'settings verifies the current account before enabling biometrics',
    (tester) async {
      final biometric = FakeBiometricLogin()..enabled = false;
      await showSettings(tester, biometric);
      await tap(tester, 'Ajouter une empreinte');
      final field = find.widgetWithText(TextField, 'Mot de passe actuel');
      await tester.enterText(field, 'incorrect');
      await tap(tester, 'Activer');
      expect(find.text('Mot de passe incorrect.'), findsOneWidget);
      expect(biometric.enrollment, isNull);

      await tester.enterText(field, 'correct');
      await tap(tester, 'Activer');
      expect(biometric.enrollment, ('user@example.com', 'correct'));
      expect(find.text('Retirer l’empreinte'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings accepts the same pattern as the login page', (
    tester,
  ) async {
    final biometric = FakeBiometricLogin()..enabled = false;
    const points = [0, 1, 2, 5, 8];
    final expected = await passwordFromPattern('user@example.com', points);
    await showSettings(tester, biometric, expected: expected);
    await tap(tester, 'Ajouter une empreinte');
    await tap(tester, 'Schéma');
    await tap(tester, 'Activer');
    expect(find.text('Reliez au moins 4 points.'), findsOneWidget);
    final board = find
        .descendant(
          of: find.byType(PatternPad),
          matching: find.byType(CustomPaint),
        )
        .first;
    await tester.ensureVisible(board);
    final bounds = tester.getRect(board);
    Offset point(int i) =>
        bounds.topLeft +
        Offset(
          (i % 3 + .5) * bounds.width / 3,
          (i ~/ 3 + .5) * bounds.height / 3,
        );
    final gesture = await tester.startGesture(point(points.first));
    for (final index in points.skip(1)) {
      await gesture.moveTo(point(index));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    await tap(tester, 'Activer');
    expect(biometric.enrollment, ('user@example.com', expected));
    expect(find.text('Retirer l’empreinte'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('device cancellation leaves the login disabled', (tester) async {
    final biometric = FakeBiometricLogin()
      ..enabled = false
      ..cancelEnrollment = true;
    await showSettings(tester, biometric);
    await tap(tester, 'Ajouter une empreinte');
    await tester.enterText(find.byType(TextField), 'correct');
    await tap(tester, 'Activer');
    expect(
      find.text('Activation annulée ou biométrie indisponible.'),
      findsOneWidget,
    );
    await tap(tester, 'Annuler');
    expect(find.text('Ajouter une empreinte'), findsOneWidget);
    expect(biometric.enabled, isFalse);
  });

  testWidgets('removal is confirmed and works without an available sensor', (
    tester,
  ) async {
    final biometric = FakeBiometricLogin()..available = false;
    await showSettings(tester, biometric, size: const Size(892, 842));
    await tap(tester, 'Retirer l’empreinte');
    await tap(tester, 'Annuler');
    expect(biometric.forgotten, isFalse);
    await tap(tester, 'Retirer l’empreinte');
    await tap(tester, 'Retirer');
    expect(biometric.removedAccount, 'user@example.com');
    expect(biometric.declinedAccount, 'user@example.com');
    expect(biometric.secret, isNull);
    expect(find.textContaining('Biométrie indisponible'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a disabled account cannot be reopened from a stale device preference',
    (tester) async {
      final biometric = FakeBiometricLogin()..enabled = false;
      await showLogin(
        tester,
        biometric,
        (_, _) async =>
            const LoginResult.failure(LoginFailure.invalidCredentials),
      );
      expect(find.text('Connexion biométrique'), findsNothing);
      expect(find.text('Adresse e-mail'), findsOneWidget);
    },
  );

  testWidgets('biometric unlock still uses the regular device approval flow', (
    tester,
  ) async {
    final biometric = FakeBiometricLogin();
    (String, String)? submitted;
    await showLogin(tester, biometric, (email, password) async {
      submitted = (email, password);
      return const LoginResult.failure(LoginFailure.deviceRejected);
    });

    expect(find.text('Adresse e-mail'), findsNothing);
    expect(find.text('Mot de passe'), findsNothing);
    await tester.tap(find.text('Connexion biométrique'));
    await tester.pumpAndSettle();
    expect(submitted, ('user@example.com', 'saved-password'));
    expect(
      find.text('Cet appareil a été refusé par l’administrateur.'),
      findsOneWidget,
    );
    expect(find.text('Utiliser un mot de passe ou un schéma'), findsOneWidget);
  });

  testWidgets('cancelled biometric does not authenticate', (tester) async {
    final biometric = FakeBiometricLogin()..secret = null;
    var calls = 0;
    await showLogin(tester, biometric, (_, _) async {
      calls++;
      return const LoginResult.failure(LoginFailure.invalidCredentials);
    });

    await tester.tap(find.text('Connexion biométrique'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('Utiliser un mot de passe ou un schéma'));
    await tester.pumpAndSettle();
    expect(find.text('Connexion'), findsOneWidget);
    expect(find.text('Adresse e-mail'), findsOneWidget);
    expect(find.text('Schéma'), findsOneWidget);
  });

  testWidgets('password remains available without biometrics', (tester) async {
    final biometric = FakeBiometricLogin()..available = false;
    await showLogin(
      tester,
      biometric,
      (_, _) async =>
          const LoginResult.failure(LoginFailure.invalidCredentials),
    );
    expect(find.text('Connexion biométrique'), findsNothing);
    expect(find.text('Mot de passe'), findsWidgets);
  });

  testWidgets('saved biometric login fits a phone without an email field', (
    tester,
  ) async {
    await showLogin(
      tester,
      FakeBiometricLogin(),
      (_, _) async => const LoginResult.failure(LoginFailure.deviceRejected),
      size: const Size(390, 844),
    );
    expect(find.text('Adresse e-mail'), findsNothing);
    expect(find.text('Connexion biométrique'), findsOneWidget);
    await tester.tap(find.text('Connexion biométrique'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('biometric always opens the saved account after manual entry', (
    tester,
  ) async {
    final biometric = FakeBiometricLogin();
    String? submitted;
    await showLogin(tester, biometric, (email, _) async {
      submitted = email;
      return const LoginResult.failure(LoginFailure.deviceRejected);
    });
    await tester.tap(find.text('Utiliser un mot de passe ou un schéma'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Adresse e-mail'),
      'other@example.com',
    );
    await tester.tap(find.text('Retour à la biométrie'));
    await tester.pumpAndSettle();
    expect(find.text('Adresse e-mail'), findsNothing);
    await tester.tap(find.text('Connexion biométrique'));
    await tester.pumpAndSettle();
    expect(submitted, 'user@example.com');
  });

  testWidgets('invalid saved credentials require the normal password', (
    tester,
  ) async {
    final biometric = FakeBiometricLogin();
    await showLogin(
      tester,
      biometric,
      (_, _) async =>
          const LoginResult.failure(LoginFailure.invalidCredentials),
    );
    await tester.tap(find.text('Connexion biométrique'));
    await tester.pumpAndSettle();
    expect(biometric.forgotten, isTrue);
    expect(find.text('Connexion biométrique'), findsNothing);
    expect(find.text('Connexion'), findsOneWidget);
  });
}
