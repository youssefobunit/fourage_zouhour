import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/biometric_login.dart';
import 'package:forage/main.dart';

class FakeBiometricLogin implements BiometricLogin {
  bool available = true;
  bool enabled = true;
  bool forgotten = false;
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
  Future<void> decline(String identifier) async {}
  @override
  Future<void> enroll(String identifier, String credential) async {}
  @override
  Future<String?> unlock(String identifier) async => secret;
  @override
  Future<void> forget(String identifier) async => forgotten = true;
}

void main() {
  Future<void> showLogin(
    WidgetTester tester,
    FakeBiometricLogin biometric,
    Future<LoginResult> Function(String, String) onLogin,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme(),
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

  testWidgets('biometric unlock still uses the regular device approval flow', (
    tester,
  ) async {
    final biometric = FakeBiometricLogin();
    (String, String)? submitted;
    await showLogin(tester, biometric, (email, password) async {
      submitted = (email, password);
      return const LoginResult.failure(LoginFailure.deviceRejected);
    });

    await tester.tap(find.text('Connexion biométrique'));
    await tester.pumpAndSettle();
    expect(submitted, ('user@example.com', 'saved-password'));
    expect(
      find.text('Cet appareil a été refusé par l’administrateur.'),
      findsOneWidget,
    );
    expect(find.text('Connexion'), findsOneWidget);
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
    expect(find.text('Connexion'), findsOneWidget);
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
