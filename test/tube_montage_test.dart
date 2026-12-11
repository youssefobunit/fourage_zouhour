import 'dart:typed_data';

import 'package:flutter/material.dart' hide MaterialType;
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _depot = Depot(id: 'general-depot', name: 'Dépôt atelier');
const _source = Product(
  id: 'sheet',
  name: 'Tôle brute',
  width: 1.5,
  lengthMeters: 1,
  lengthUnit: LengthUnit.meter,
  thickness: 1,
  kind: ProductKind.standard,
  initialStock: 20,
  initialDepotId: 'general-depot',
  material: MaterialType.steel,
);

ProductCategory _category() => ProductCategory(
  id: 'tubes',
  name: 'Tubes atelier',
  productIds: [_source.id],
  image: Uint8List(0),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('saves different montage stocks and selects a machine output', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(850, 1280));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final category = _category();
    ProductCreation? created;
    Widget launcher<T>(Widget screen, ValueChanged<T?> onReturn) => MaterialApp(
      theme: atelierTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => onReturn(
              await Navigator.of(context)
                  .push<T>(MaterialPageRoute(builder: (_) => screen)),
            ),
            child: const Text('Ouvrir'),
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      launcher<ProductCreation>(
        ProductForm(
          kind: ProductKind.manufactured,
          catalogType: CatalogProductType.pvcTube,
          categories: [category],
          initialCategoryId: category.id,
          depots: const [_depot],
        ),
        (value) => created = value,
      ),
    );
    await _tap(tester, find.text('Ouvrir'));
    await _type(tester, 'Nom du produit *', 'Tube de test');
    await _type(tester, 'Longueur *', '1');
    await _type(tester, 'Largeur *', '2');
    await _type(tester, 'Diamètre (mm) *', '80');
    await _tap(tester, find.text('1.5 m'));
    await _tap(tester, find.text('Ajouter un montage'));
    await _type(tester, 'Longueur (m)', '7,125');
    await _tap(tester, find.text('Ajouter'));

    await _type(tester, 'Stock initial · 1.5 m (pièces)', '7');
    await _type(tester, 'Stock initial · 7.125 m (pièces)', '11');
    for (var i = 0; i < 2; i++) {
      await _tap(
        tester,
        find.widgetWithText(LiquidSelectFormField<String>, 'Dépôt').at(i),
      );
      await _tap(tester, find.text(_depot.name).last);
    }
    await _tap(tester, find.text('Enregistrer le produit'));

    final creation = created!;
    expect(creation.product.initialStock, 0);
    expect(creation.montages.map((item) => item.width), [1.5, 7.125]);
    expect(creation.montages.map((item) => item.initialStock), [7, 11]);
    expect(
      creation.montages.every((item) => item.initialDepotId == _depot.id),
      isTrue,
    );
    await tester.runAsync(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final database = AppDatabase(databasePath: inMemoryDatabasePath);
      try {
        await database.insertProduct(_source);
        await database.insertCategory(category);
        final updated = await database.insertCatalogProduct(
          creation.product,
          category.id,
          null,
          montages: creation.montages,
        );
        expect(updated.productIds, [_source.id, creation.product.id]);
        await database.replaceFromSyncSnapshot(
          await database.exportSyncSnapshot(),
        );
        final saved =
            (await database.loadWorkshop()).products
                .where((item) => item.isTubeMontage)
                .toList()
              ..sort((a, b) => a.width.compareTo(b.width));
        expect(saved.map((item) => item.initialStock), [7, 11]);
        expect(
          saved.map((item) => item.parentProductId),
          everyElement(creation.product.id),
        );
      } finally {
        await database.close();
      }
    });

    Operation? operation;
    await tester.pumpWidget(
      launcher<Operation>(
        StartOperation(
          machine: FactoryMachine(
            id: 'machine',
            name: 'Machine',
            type: MachineType.standard,
            categoryId: category.id,
            outputId: creation.product.id,
            units: const [MachineUnit(number: 1)],
            operatorIds: const ['worker'],
          ),
          available: (product, depot) => 20,
          operatorId: 'worker',
          category: category,
          products: [_source, creation.product, ...creation.montages],
          depots: const [_depot],
          unitNumber: 1,
        ),
        (value) => operation = value,
      ),
    );
    await _tap(tester, find.text('Ouvrir'));
    await _tap(
      tester,
      find.widgetWithText(
        LiquidSelectFormField<String>,
        'Montage à fabriquer *',
      ),
    );
    await _tap(tester, find.text('7.125 m'));
    await _tap(tester, find.text(_source.displayReference));
    await _tap(
      tester,
      find.widgetWithText(
        LiquidSelectFormField<String>,
        'Dépôt où se trouve le produit *',
      ),
    );
    await _tap(tester, find.text('Dépôt atelier (20 pièces)'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre de pièces à travailler *'),
      '2',
    );
    await _tap(tester, find.text('Démarrer le travail'));
    expect(operation!.outputProductId, creation.montages.last.id);
    expect(operation!.productId, _source.id);
  });

  testWidgets('returns to the model chooser with a new product checked', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 920));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var category = _category().copyWith(productIds: []);
    ProductModel? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: CatalogFamiliesPage(
              loadCategories: () => [category],
              loadProducts: () => [
                if (category.productIds.contains(_source.id)) _source,
              ],
              admin: true,
              onAddCategory: () async {},
              onEditCategory: (_) async {},
              onAddProduct: (current, model) async {
                expect(current.id, category.id);
                expect(model, isNull);
                final created = await Navigator.of(context).push<Product>(
                  MaterialPageRoute(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => Navigator.pop(context, _source),
                        child: const Text('Terminer la création'),
                      ),
                    ),
                  ),
                );
                if (created != null) {
                  category = category.withProductInModel(created.id, null);
                }
                return created;
              },
              onSaveModel: (_, model) async {
                saved = model;
                category = category.withModel(model);
              },
            ),
          ),
        ),
      ),
    );
    await _tap(tester, find.text(category.name));
    await _tap(tester, find.text('Ajouter un modèle'));
    await _type(tester, 'Nom du modèle *', 'Nouveau modèle');
    await _tap(
      tester,
      find.widgetWithText(SearchChoiceField, 'Produits du modèle'),
    );
    await _tap(tester, find.text('Ajouter un produit'));
    await _tap(tester, find.text('Terminer la création'));
    final checked = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, _source.name),
    );
    expect(checked.value, isTrue);
    await _tap(tester, find.text('Appliquer'));
    await _tap(tester, find.text('Enregistrer le modèle'));
    expect(saved!.productIds, [_source.id]);
  });
}
