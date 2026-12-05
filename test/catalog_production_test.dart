import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart' as forage;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('drill forms only ask for a diameter as a measurement', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: forage.ProductForm(
          kind: forage.ProductKind.diameter,
          depots: [],
          categories: [],
        ),
      ),
    );
    expect(find.text('Diamètre (mm) *'), findsOneWidget);
    for (final label in ['Longueur *', 'Largeur *', 'Épaisseur *']) {
      expect(find.text(label), findsNothing);
    }
  });

  testWidgets('PVC can be both production input and output', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: forage.ProductForm(
          kind: forage.ProductKind.manufactured,
          depots: [],
          categories: [],
        ),
      ),
    );
    for (final label in [
      'Nom du produit *',
      'Longueur *',
      'Largeur *',
      'Diamètre (mm) *',
      'PVC',
      'TRS',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('Épaisseur *'), findsNothing);
    final input = find.widgetWithText(SwitchListTile, 'Matière première');
    final output = find.widgetWithText(SwitchListTile, 'Produit fini');
    await tester.tap(input);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(input).value, isTrue);
    expect(tester.widget<SwitchListTile>(output).value, isTrue);
    await tester.tap(find.text('TRS'));
    await tester.pump();
    expect(tester.widget<SwitchListTile>(input).value, isFalse);
    expect(tester.widget<SwitchListTile>(input).onChanged, isNull);
  });

  test('production roles and model photos survive sync; deleting a model keeps its products', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final database = forage.AppDatabase(databasePath: inMemoryDatabasePath);
    addTearDown(database.close);
    await database.insertCategory(
      forage.ProductCategory(
        id: 'workshop',
        name: 'Atelier',
        productIds: [],
        image: Uint8List(0),
        models: const [forage.ProductModel(id: 'tubes', name: 'Tubes')],
      ),
    );
    const product = forage.Product(
      id: 'pvc',
      name: 'PVC',
      width: 2,
      lengthMeters: 1,
      lengthUnit: forage.LengthUnit.meter,
      thickness: 0,
      kind: forage.ProductKind.manufactured,
      initialStock: 4,
      initialDepotId: 'general-depot',
      material: forage.MaterialType.pvc,
      diameter: 80,
      productionInput: true,
      productionOutput: true,
    );
    await database.insertCatalogProduct(product, 'workshop', 'tubes');
    final photo = Uint8List.fromList([1, 2, 3]);
    await database.saveCatalogModel(
      'workshop',
      forage.ProductModel(
        id: 'tubes',
        name: 'Tubes',
        productIds: ['pvc'],
        image: photo,
      ),
    );
    await database.replaceFromSyncSnapshot(await database.exportSyncSnapshot());
    var data = await database.loadWorkshop();
    final saved = data.products.single;
    expect(saved.canBeUsedInMachine, isTrue);
    expect(saved.isManufacturedTemplate, isTrue);
    expect(saved.canBePurchased, isTrue);
    expect(saved.hasFixedProductionOutput, isTrue);
    expect(saved.outsideDiameter, 8);
    expect(
      data.categories
          .singleWhere((item) => item.id == 'workshop')
          .models
          .single
          .image,
      photo,
    );
    await database.deleteCatalogModel('workshop', 'tubes');
    final snapshot = await database.exportSyncSnapshot();
    expect(
      snapshot['categories']!.singleWhere(
        (row) => row['id'] == 'workshop',
      )['families'],
      '[]',
    );
    data = await database.loadWorkshop();
    final remaining = data.categories.singleWhere(
      (item) => item.id == 'workshop',
    );
    expect(remaining.productIds, ['pvc']);
    expect(remaining.models, isEmpty);
    expect(data.products.single.initialStock, 4);
  });
}
