import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart';

import 'atelier_glass_test.dart' show testLiquidStage;

void main() {
  testWidgets('shows connected devices for each account', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final users = [
      AppUser(id: 'one', username: 'one', password: '', fullName: 'Fatima'),
      AppUser(id: 'two', username: 'two', password: '', fullName: 'Rkia'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => testLiquidStage(context, child!),
        home: Scaffold(body: UsersPage(
          users: users,
          admin: true,
          onAdd: (user) async => user,
          onUpdate: (_) async {},
          onLoadSessions: (_) async => [],
          onOpenPayroll: () {},
          onOpenDeviceRequests: () {},
          loadPresence: () async => [
            (deviceId: 'a', userId: 'one', online: true),
            (deviceId: 'b', userId: 'one', online: true),
            (deviceId: 'c', userId: 'two', online: false),
          ],
        )),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 appareil(s) connecté(s)'), findsOneWidget);
    expect(find.text('@one · 2 appareil(s) connecté(s)'), findsOneWidget);
    expect(find.text('@two · 0 appareil(s) connecté(s)'), findsOneWidget);
  });

  testWidgets('filters account devices and blocks the selected device', (
    tester,
  ) async {
    String? blockedId;
    String? blockedStatus;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => testLiquidStage(context, child!),
        home: DeviceRequestsPage(
          userId: 'one',
          userName: (_) => 'Fatima',
          loadRequests: () async => [],
          loadDevices: () async => const [
            TrustedDevice(
              id: 'a',
              userId: 'one',
              label: 'Téléphone',
              primary: false,
              status: 'active',
              email: 'one@example.com',
            ),
            TrustedDevice(
              id: 'b',
              userId: 'two',
              label: 'Autre appareil',
              primary: false,
              status: 'active',
              email: 'two@example.com',
            ),
          ],
          loadPresence: () async => [
            (deviceId: 'a', userId: 'one', online: true),
          ],
          setStatus: (id, status) async {
            blockedId = id;
            blockedStatus = status;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Téléphone'), findsOneWidget);
    expect(find.text('Autre appareil'), findsNothing);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bloquer'));
    await tester.pumpAndSettle();
    expect(blockedId, 'a');
    expect(blockedStatus, 'blocked');
  });
}
