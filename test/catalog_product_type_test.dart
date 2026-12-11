import 'dart:typed_data';

import 'package:flutter/material.dart' hide MaterialType;
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('choosing a catalogue type opens the correct entry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    CatalogProductType? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                chosen = await Navigator.push<CatalogProductType>(
                  context,
                  MaterialPageRoute(builder: (_) => const ProductKindPage()),
                );
              },
              child: const Text('Ajouter un produit'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ajouter un produit'));
    await tester.pumpAndSettle();
    for (final label in ['Tôles', 'Tube TRS', 'Tube PVC', 'Autre']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('Tôles crépinées'), findsNothing);
    expect(find.text('Foret'), findsNothing);
    expect(find.text('Produit standard'), findsNothing);
    await tester.tap(find.text('Autre'));
    await tester.pumpAndSettle();
    expect(chosen, CatalogProductType.other);
  });

  for (final type in CatalogProductType.values) {
    testWidgets('${type.label} displays its own product fields', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(900, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: ProductForm(
            kind: type.kind,
            catalogType: type,
            depots: const [Depot(id: 'general-depot', name: 'Stock général')],
            categories: const [],
          ),
        ),
      );
      for (final label in [
        'Nom du produit *',
        'Photo du produit (facultative)',
        'Catégorie *',
        'Modèle (facultatif)',
        if (!type.supportsMontages) 'Dépôt du stock initial *',
        if (type.supportsMontages) ...[
          'Montages et stock de départ',
          '1.5 m',
          '3 m',
          '4.5 m',
          '6 m',
          'Ajouter un montage',
        ] else if (type == CatalogProductType.other) ...[
          'Quantité initiale *',
          'Unité *',
        ] else
          'Stock initial (pièces) *',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      final measured =
          type != CatalogProductType.drillBit &&
          type != CatalogProductType.other;
      expect(find.text('Longueur *'), measured ? findsOneWidget : findsNothing);
      expect(find.text('Largeur *'), measured ? findsOneWidget : findsNothing);
      final sheet =
          type == CatalogProductType.sheet ||
          type == CatalogProductType.perforatedSheet;
      expect(find.text('Épaisseur *'), sheet ? findsOneWidget : findsNothing);
      final hasDiameter =
          type.fixedMaterial != null || type == CatalogProductType.drillBit;
      expect(
        find.text('Diamètre (mm) *'),
        hasDiameter ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Note *'),
        type == CatalogProductType.other ? findsOneWidget : findsNothing,
      );
      expect(find.text('Référence *'), findsNothing);
      expect(find.text('Classement (facultatif)'), findsNothing);
      if (type.fixedMaterial != null) {
        expect(find.byType(SegmentedButton<MaterialType>), findsNothing);
        final raw = tester.widget<SwitchListTile>(
          find.widgetWithText(SwitchListTile, 'Matière première'),
        );
        expect(raw.onChanged != null, type == CatalogProductType.pvcTube);
      }
    });
  }

  test(
    'the type, stock and multiline note survive the local snapshot',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final database = AppDatabase(databasePath: inMemoryDatabasePath);
      addTearDown(database.close);
      const note = 'Accessoires < 30 mm\nBoîte bleue';
      const product = Product(
        id: 'accessories',
        name: 'Accessoires',
        width: 0,
        lengthMeters: 0,
        lengthUnit: LengthUnit.meter,
        thickness: 0,
        kind: ProductKind.standard,
        catalogType: CatalogProductType.other,
        note: note,
        initialStock: 7,
        initialDepotId: 'general-depot',
        material: MaterialType.steel,
      );
      await database.insertCategory(
        ProductCategory(
          id: 'parts',
          name: 'Pièces',
          productIds: const [],
          image: Uint8List(0),
          models: const [
            ProductModel(id: 'accessories-model', name: 'Accessoires'),
          ],
        ),
      );
      await expectLater(
        database.insertCatalogProduct(product, 'parts', 'wrong-model'),
        throwsStateError,
      );
      expect((await database.loadWorkshop()).products, isEmpty);
      await database.insertCatalogProduct(
        product,
        'parts',
        'accessories-model',
      );
      await database.replaceFromSyncSnapshot(
        await database.exportSyncSnapshot(),
      );
      final workshop = await database.loadWorkshop();
      final saved = workshop.products.single;
      expect(saved.typeLabel, 'Autre');
      expect(saved.note, note);
      expect(saved.initialStock, 7);
      expect(saved.initialDepotId, 'general-depot');
      expect(saved.canBeUsedInMachine, isFalse);
      expect(saved.outsideDiameter, isNull);
      final category = workshop.categories.singleWhere(
        (item) => item.id == 'parts',
      );
      expect(category.models.single.productIds, [product.id]);
    },
  );
}
