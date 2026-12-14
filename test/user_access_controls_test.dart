import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart';

import 'atelier_glass_test.dart' show testLiquidStage;

void main() {
  testWidgets('sets a pattern and grants product editing', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    AppUser? saved;
    final user = AppUser(
      id: 'member',
      username: 'member',
      email: 'member@example.com',
      password: '',
      fullName: 'Membre',
      role: UserRole.visitor,
    );
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => testLiquidStage(context, child!),
      home: Builder(builder: (context) => TextButton(
        onPressed: () async {
          saved = await Navigator.push<AppUser>(context, MaterialPageRoute(
            builder: (_) => UserDetailsPage(
              user: user,
              canManage: true,
              loadSessions: (_) async => [],
            ),
          ));
        },
        child: const Text('Open'),
      )),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Modifier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schéma'));
    await tester.pumpAndSettle();

    Future<void> draw(Finder pad) async {
      final target = find.descendant(of: pad, matching: find.byType(RawGestureDetector)).first;
      final rect = tester.getRect(target);
      final y = rect.top + rect.height / 6;
      final gesture = await tester.startGesture(Offset(rect.left + rect.width / 6, y));
      await gesture.moveTo(Offset(rect.left + rect.width / 2, y));
      await gesture.moveTo(Offset(rect.left + rect.width * 5 / 6, y));
      await gesture.moveTo(Offset(rect.left + rect.width * 5 / 6, rect.center.dy));
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await draw(find.byType(PatternPad).first);
    await tester.ensureVisible(find.byType(PatternPad).last);
    await draw(find.byType(PatternPad).last);
    await tester.tap(find.text('Définir'));
    await tester.pumpAndSettle();
    final permission = find.text('Autoriser la modification des produits');
    await tester.scrollUntilVisible(permission, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(permission);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Enregistrer les droits'));
    await tester.tap(find.text('Enregistrer les droits'));
    await tester.pumpAndSettle();

    expect(saved!.password, await passwordFromPattern(user.email, [0, 1, 2, 5]));
    expect(saved!.canWritePage(AppPage.products), isTrue);
    expect(saved!.canAccess(AppPage.products), isTrue);
  });
}
