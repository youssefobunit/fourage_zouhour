import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('depot notes stay on one line under the card title', (
    tester,
  ) async {
    const note = 'Au fond du magasin, à côté de la deuxième porte';
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme(),
        home: Scaffold(
          body: DepotsPage(
            depots: const [Depot(id: 'depot', name: 'Magasin', note: note)],
            products: const [],
            categories: const [],
            stock: (_, _) => 0,
            canEdit: false,
            canTransfer: false,
            onAdd: () {},
            onTransfer: () {},
          ),
        ),
      ),
    );
    final noteText = tester.widget<Text>(find.text(note));
    expect(noteText.maxLines, 1);
    expect(noteText.overflow, TextOverflow.ellipsis);
    expect(
      tester.getTopLeft(find.text(note)).dy,
      greaterThan(tester.getBottomLeft(find.text('Magasin')).dy - 1),
    );
    expect(find.text('0 produit(s)'), findsNothing);
    expect(find.text('Dépôt de stock'), findsOneWidget);
  });

  testWidgets('depot form pre-fills the note and limits the input', (
    tester,
  ) async {
    Depot? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                saved = await Navigator.of(context).push<Depot>(
                  MaterialPageRoute(
                    builder: (_) => const DepotForm(
                      initial: Depot(
                        id: 'depot',
                        name: 'Magasin',
                        note: 'Ancienne note',
                      ),
                    ),
                  ),
                );
              },
              child: const Text('Ouvrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    expect(find.text('Ancienne note'), findsOneWidget);
    await tester.tap(find.text('Type de dépôt *'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dépôt de production'));
    await tester.pumpAndSettle();
    final input = find.widgetWithText(TextFormField, 'Note (facultative)');
    await tester.enterText(input, 'a' * 80);
    final save = find.text('Enregistrer le dépôt');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved?.note, 'a' * Depot.noteMaxLength);
    expect(saved?.type, DepotType.production);
  });

  test('notes and explicit clears survive a workshop snapshot', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final database = AppDatabase(databasePath: inMemoryDatabasePath);
    addTearDown(database.close);

    await database.insertDepot(
      const Depot(
        id: 'one',
        name: 'Avec note',
        note: 'À gauche',
        type: DepotType.production,
      ),
    );
    await database.insertDepot(const Depot(id: 'two', name: 'Sans note'));
    final snapshot = await database.exportSyncSnapshot();
    final oldDepot = snapshot['depots']!.singleWhere(
      (row) => row['id'] == 'two',
    );
    expect(oldDepot, isNot(contains('note')));
    expect(oldDepot, isNot(contains('depot_type')));
    await database.replaceFromSyncSnapshot(snapshot);
    final restored = (await database.loadWorkshop()).depots.singleWhere(
      (depot) => depot.id == 'one',
    );
    expect(restored.note, 'À gauche');
    expect(restored.type, DepotType.production);

    await database.updateDepot(
      const Depot(
        id: 'one',
        name: 'Avec note',
        note: '',
        type: DepotType.stock,
      ),
    );
    expect(
      (await database.exportSyncSnapshot())['depots']!.singleWhere(
        (row) => row['id'] == 'one',
      )['note'],
      '',
    );
  });
}
