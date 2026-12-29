import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart' as forage;
import 'package:image/image.dart' as image;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('transaction attachment controls require the admin action', (
    tester,
  ) async {
    final date = DateTime(2026, 11, 25);
    final opened = <(bool, String?)>[];
    Future<void> openRecords(forage.OpenTransactionPhotos? open) async {
      await tester.pumpWidget(
        MaterialApp(
          home: forage.StockRecordsPage(
            key: ValueKey(open != null),
            products: const [],
            additions: [
              forage.StockAddition(
                id: 42,
                productId: 'bit',
                depotId: 'depot',
                pieces: 3,
                quantity: 3,
                unit: forage.InventoryUnit.piece,
                receiptNumber: 'A-42',
                images: const [],
                addedAt: date,
              ),
            ],
            sales: [
              forage.Sale(
                id: 'sale-42',
                productId: 'bit',
                clientId: 'client',
                depotId: 'depot',
                pieces: 1,
                quantity: 1,
                unit: forage.InventoryUnit.piece,
                images: const [],
                createdAt: date,
              ),
            ],
            transfers: const [],
            depots: const [],
            saleReturns: const [],
            suppliers: const [],
            clients: const [],
            depotName: (id) => id,
            canReturn: false,
            onReturn: (_, _) async => null,
            canReturnPurchase: false,
            onReturnPurchase: (_, _) async => null,
            onOpenAttachments: open,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final attachment = find.byTooltip('Voir les photos jointes');
    await openRecords(null);
    expect(attachment, findsNothing);
    await tester.tap(find.text('Ventes'));
    await tester.pumpAndSettle();
    expect(attachment, findsNothing);

    await openRecords((_, sale, id, _) => opened.add((sale, id)));
    await tester.tap(attachment);
    await tester.tap(find.text('Ventes'));
    await tester.pumpAndSettle();
    await tester.tap(attachment);
    expect(opened, [(false, '42'), (true, 'sale-42')]);
  });

  final category = forage.ProductCategory(
    id: 'drilling',
    name: 'Forage',
    image: Uint8List(0),
    productIds: const ['hammer', 'dth', 'tricone', 'accessory'],
    families: const [
      forage.ProductFamily(id: 'a', name: 'Marteaux', productIds: ['hammer']),
      forage.ProductFamily(id: 'b', name: 'Taillants', productIds: ['dth']),
      forage.ProductFamily(id: 'c', name: 'Tricônes', productIds: ['tricone']),
    ],
  );

  test(
    'persists the product membership in SQLite and the sync snapshot',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final database = forage.AppDatabase(databasePath: inMemoryDatabasePath);
      addTearDown(database.close);
      await database.insertCategory(category);
      final added = catalogItem('new-item', 'TRI-01');
      await database.insertCatalogProduct(added, category.id, 'c');
      await database.saveCatalogFamily(
        forage.CatalogFamily(
          id: 'root',
          name: 'Forage',
          categoryIds: [category.id],
        ),
      );
      await database.saveCatalogFamily(
        forage.CatalogFamily(
          id: 'root-2',
          name: 'Pièces',
          categoryIds: [category.id],
        ),
      );
      await database.insertCategoryInFamily(
        testCategory('new', 'Marteaux', []),
        'root',
      );

      final snapshot = await database.exportSyncSnapshot();
      await database.replaceFromSyncSnapshot(snapshot);
      final workshop = await database.loadWorkshop();
      final stored = workshop.categories.singleWhere(
        (item) => item.id == category.id,
      );
      expect(stored.productIds, contains(added.id));
      expect(stored.families.last.productIds, ['tricone', added.id]);
      expect(
        workshop.catalogFamilies
            .singleWhere((item) => item.id == 'root')
            .categoryIds,
        ['new'],
      );
      expect(
        workshop.catalogFamilies
            .singleWhere((item) => item.id == 'root-2')
            .categoryIds,
        [category.id],
      );
      expect(
        workshop.products.map((product) => product.id),
        contains(added.id),
      );

      await database.saveCatalogModel(
        category.id,
        forage.ProductModel(
          id: 'tri-new',
          name: 'DTH série 2',
          productIds: [added.id],
        ),
      );
      final modelSnapshot = await database.exportSyncSnapshot();
      await database.replaceFromSyncSnapshot(modelSnapshot);
      final reorganized = (await database.loadWorkshop()).categories
          .singleWhere((item) => item.id == category.id);
      expect(
        reorganized.models.singleWhere((model) => model.id == 'c').productIds,
        ['tricone'],
      );
      expect(reorganized.models.last.productIds, [added.id]);
      expect(reorganized.productIds, stored.productIds);

      snapshot['categories']!
          .singleWhere((item) => item['id'] == category.id)
          .remove('families');
      await database.replaceFromSyncSnapshot(snapshot);
      final restored = (await database.loadWorkshop()).categories.singleWhere(
        (item) => item.id == category.id,
      );
      expect(restored.families, isEmpty);

      await database.insertCategory(
        forage.ProductCategory(
          id: 'legacy-category',
          name: 'Produits existants',
          image: Uint8List(0),
          productIds: [added.id, 'unclassified'],
          models: [
            forage.ProductModel(
              id: 'legacy-model',
              name: 'Ancien modèle',
              productIds: [added.id],
            ),
          ],
        ),
      );
      await database.saveCatalogModel(
        'new',
        const forage.ProductModel(id: 'target', name: 'Série 2'),
      );
      await database.updateCatalogProduct(
        forage.ProductCreation(
          product: catalogItem(added.id, 'Nouvelle référence'),
          categoryId: 'new',
          modelId: 'target',
        ),
      );
      final moved = await database.loadWorkshop();
      expect(
        moved.products.singleWhere((product) => product.id == added.id).name,
        'Nouvelle référence',
      );
      expect(
        moved.categories
            .singleWhere((item) => item.id == 'new')
            .models
            .single
            .productIds,
        [added.id],
      );
      final legacy = moved.categories.singleWhere(
        (item) => item.id == 'legacy-category',
      );
      expect(legacy.productIds, ['unclassified']);
      expect(legacy.models.single.productIds, isEmpty);
    },
  );

  testWidgets('catalogue lists stocked depots and shows product quantities', (
    tester,
  ) async {
    final template = catalogItem('template', 'TEMPLATE');
    final variant = catalogItem('variant', 'VARIANT', parentId: template.id);
    final weighted = catalogItem(
      'weighted',
      'WEIGHTED',
      stockUnit: forage.InventoryUnit.kilogram,
    );
    final otherModel = catalogItem('other', 'OTHER');
    const stockByProduct = {
      'template': {'recipe': 100},
      'variant': {'production': 12},
      'weighted': {'warehouse': 8},
      'other': {'annex': 3},
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: forage.ProductsPage(
            products: [template, variant, weighted, otherModel],
            depots: const [
              forage.Depot(id: 'warehouse', name: 'Magasin'),
              forage.Depot(id: 'production', name: 'Atelier'),
              forage.Depot(id: 'annex', name: 'Annexe'),
              forage.Depot(id: 'recipe', name: 'Recettes'),
            ],
            stock: (id) => stockByProduct[id]!.values.fold(0, (a, b) => a + b),
            depotStock: (id, depot) => stockByProduct[id]?[depot] ?? 0,
            canEdit: false,
            onAdd: () {},
            onAddStock: (_) {},
            onOpenCategories: () {},
            categories: [
              forage.ProductCategory(
                id: 'consumables',
                name: 'Consommables',
                image: Uint8List(0),
                productIds: [template.id, weighted.id, otherModel.id],
                models: [
                  forage.ProductModel(
                    id: 'first',
                    name: 'Série A',
                    productIds: [template.id, weighted.id],
                  ),
                  forage.ProductModel(
                    id: 'second',
                    name: 'Série B',
                    productIds: [otherModel.id],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    const categoryDepots = 'Magasin · Atelier · Annexe';
    const modelDepots = 'Magasin · Atelier';
    expect(find.text(categoryDepots), findsOneWidget);
    await tester.tap(find.text('Consommables'));
    await tester.pumpAndSettle();
    expect(find.text(categoryDepots), findsOneWidget);
    expect(find.text(modelDepots), findsOneWidget);
    await tester.ensureVisible(find.text('Série A'));
    await tester.tap(find.text('Série A'));
    await tester.pumpAndSettle();
    expect(find.text(modelDepots), findsOneWidget);
    expect(find.text('TEMPLATE'), findsOneWidget);
    expect(find.text('12 pièce(s)'), findsOneWidget);
    expect(find.text('8 kg'), findsOneWidget);
  });

  testWidgets(
    'opens a model within a category and retains unclassified products',
    (tester) async {
      final categoryPhoto = image.encodePng(image.Image(width: 6, height: 3));
      final modelPhoto = image.encodePng(image.Image(width: 3, height: 7));
      final productPhoto = image.encodePng(image.Image(width: 8, height: 3));

      void expectSquarePhoto(Uint8List bytes) {
        final photo = find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is MemoryImage &&
              identical((widget.image as MemoryImage).bytes, bytes),
        );
        expect(photo, findsOneWidget);
        final size = tester.getSize(photo);
        expect(size.width, greaterThan(74));
        expect(size.width, closeTo(size.height, .01));
      }

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: forage.CatalogProductBrowser(
                products: [
                  catalogItem('hammer', 'HAM-001', photo: productPhoto),
                  catalogItem('dth', 'DTH-115'),
                  catalogItem('tricone', 'TRI-17', photo: productPhoto),
                  catalogItem('legacy', 'OLD-001'),
                ],
                categories: [
                  testCategory('legacy-category', 'Produits existants', [
                    'tricone',
                    'legacy',
                  ]),
                  testCategory('h', 'Marteaux', ['hammer']),
                  testCategory('d', 'Taillants', ['dth']),
                  forage.ProductCategory(
                    id: 't',
                    name: 'Tricônes',
                    image: categoryPhoto,
                    productIds: const ['tricone'],
                    models: [
                      forage.ProductModel(
                        id: 'tri',
                        name: 'Série TRI',
                        productIds: const ['tricone'],
                        image: modelPhoto,
                      ),
                    ],
                  ),
                ],
                buildProducts: (items) => Column(
                  children: [
                    for (final item in items)
                      SizedBox(
                        width: 170,
                        child: forage.ProductCard(
                          product: item,
                          quantity: 3,
                          totalWeight: 42,
                          onTap: () {},
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Marteaux'), findsOne);
      expect(find.text('Taillants'), findsOne);
      expect(find.text('Tricônes'), findsOne);
      expect(find.text('TRI-17'), findsNothing);
      expectSquarePhoto(categoryPhoto);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is MemoryImage &&
              identical((widget.image as MemoryImage).bytes, productPhoto),
        ),
        findsNothing,
      );
      expect(find.text('Produits existants'), findsNothing);
      await tester.tap(find.text('Tricônes'));
      await tester.pump();
      expect(find.text('TRI-17'), findsNothing);
      expectSquarePhoto(modelPhoto);
      await tester.tap(find.text('Série TRI'));
      await tester.pump();
      final tooltip = tester.widget<Tooltip>(
        find.descendant(
          of: find.byType(forage.ProductCard),
          matching: find.byType(Tooltip),
        ),
      );
      expect(tooltip.message, contains('TRI-17'));
      expect(tooltip.message, contains('Stock total : 3'));
      expect(tooltip.message, contains('Poids total : 42 kg'));
      expect(find.text('TRI-17'), findsOne);
      expectSquarePhoto(productPhoto);
      final productCrop = find.descendant(
        of: find.byType(forage.ProductImage),
        matching: find.byType(ClipRRect),
      );
      expect(
        tester.widget<ClipRRect>(productCrop).borderRadius,
        BorderRadius.circular(12),
      );
      expect(find.text('HAM-001'), findsNothing);
      await tester.tap(find.text('Modèles'));
      await tester.pump();
      await tester.tap(find.text('Catégories'));
      await tester.pump();
      await tester.tap(find.text('Sans catégorie'));
      await tester.pump();
      await tester.tap(find.text('Sans modèle'));
      await tester.pump();
      expect(find.text('OLD-001'), findsOne);
    },
  );

  testWidgets('product editing prefills and preserves the existing entry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const original = forage.Product(
      id: 'hammer-4',
      name: 'Marteau 4',
      reference: 'HAM-4',
      width: 0,
      lengthMeters: 0,
      lengthUnit: forage.LengthUnit.meter,
      thickness: 0,
      kind: forage.ProductKind.standard,
      catalogType: forage.CatalogProductType.other,
      note: 'Pièce en attente',
      initialStock: 7,
      initialDepotId: 'depot',
      material: forage.MaterialType.steel,
    );
    forage.ProductCreation? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: forage.atelierTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context)
                    .push<forage.ProductCreation>(
                      MaterialPageRoute(
                        builder: (_) => forage.ProductForm(
                          kind: original.kind,
                          catalogType: original.catalogType,
                          depots: const [
                            forage.Depot(id: 'depot', name: 'Dépôt A'),
                          ],
                          initial: original,
                          categories: [
                            forage.ProductCategory(
                              id: 'marteaux',
                              name: 'Marteaux',
                              image: Uint8List(0),
                              productIds: const ['hammer-4'],
                              models: const [
                                forage.ProductModel(
                                  id: 'dth',
                                  name: 'Série DTH',
                                  productIds: ['hammer-4'],
                                ),
                              ],
                            ),
                          ],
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
    expect(find.text('Modifier le produit'), findsOneWidget);
    expect(find.text('Marteaux'), findsOneWidget);
    expect(find.text('Série DTH'), findsOneWidget);
    expect(find.text('Pièce en attente'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nom du produit *'),
      'Marteau 4 · DTH',
    );
    final save = find.text('Enregistrer le produit');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(result?.product.id, original.id);
    expect(result?.product.name, 'Marteau 4 · DTH');
    expect(result?.product.note, original.note);
    expect(result?.product.initialStock, original.initialStock);
    expect(result?.product.reference, original.reference);
    expect(result?.product.initialDepotId, original.initialDepotId);
    expect(result?.modelId, 'dth');
  });

  testWidgets('changing category clears the selected model', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: forage.ProductForm(
          kind: forage.ProductKind.diameter,
          depots: const [],
          categories: [
            forage.ProductCategory(
              id: 'a',
              name: 'Forets',
              productIds: const [],
              image: Uint8List(0),
              models: const [forage.ProductModel(id: 'a1', name: 'Série 1')],
            ),
            testCategory('b', 'Raccords', []),
          ],
        ),
      ),
    );

    Future<void> choose(String field, String option) async {
      await tester.tap(
        find.widgetWithText(forage.LiquidSelectFormField<String>, field),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(option).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    expect(find.text('Catégorie *'), findsOne);
    await choose('Catégorie *', 'Forets');
    expect(find.text('Forets'), findsOne);
    await choose('Modèle (facultatif)', 'Série 1');
    expect(find.text('Série 1'), findsOne);
    await choose('Catégorie *', 'Raccords');
    expect(find.text('Série 1'), findsNothing);
    expect(find.text('Raccords'), findsOne);
    expect(
      find.text('Créez un modèle dans cette catégorie pour continuer.'),
      findsOneWidget,
    );
    expect(tester.state<FormState>(find.byType(Form)).validate(), isFalse);
    await tester.pump();
    expect(find.text('Choisissez un modèle.'), findsOneWidget);
  });

  testWidgets('creates a model and assigns an existing category product', (
    tester,
  ) async {
    var current = testCategory('drilling', 'Tricônes', ['bit']);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: forage.CatalogFamiliesPage(
            loadCategories: () => [current],
            loadProducts: () => [catalogItem('bit', 'TRI-17')],
            admin: true,
            onAddCategory: () async {},
            onEditCategory: (_) async {},
            onSaveModel: (categoryId, model) async {
              expect(categoryId, current.id);
              current = current.withModel(model);
            },
          ),
        ),
      ),
    );

    Future<void> tap(String label) async {
      final result = find.text(label);
      await tester.ensureVisible(result);
      await tester.tap(result);
      await tester.pumpAndSettle();
    }

    await tap('Tricônes');
    await tap('Ajouter un modèle');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nom du modèle *'),
      'Série TRI',
    );
    await tester.tap(
      find.widgetWithText(forage.SearchChoiceField, 'Produits du modèle'),
    );
    await tester.pumpAndSettle();
    await tap('TRI-17');
    await tap('Appliquer');
    await tap('Enregistrer le modèle');

    expect(current.models.single.name, 'Série TRI');
    expect(current.models.single.productIds, ['bit']);
    await tap('Série TRI');
    expect(find.text('TRI-17'), findsOneWidget);
  });

  test('transfer filter matches one depot or both, in either direction', () {
    final item = forage.StockTransfer(
      id: 'transfer',
      productId: 'foret',
      sourceDepotId: 'a',
      destinationDepotId: 'b',
      pieces: 3,
      createdAt: DateTime(2026),
    );
    expect(forage.transferMatchesDepots(item, 'a', null), isTrue);
    expect(forage.transferMatchesDepots(item, 'b', null), isTrue);
    expect(forage.transferMatchesDepots(item, 'b', 'a'), isTrue);
    expect(forage.transferMatchesDepots(item, 'a', 'c'), isFalse);
  });

  testWidgets(
    'Excel exports company-only suppliers and internal consumption details',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      List<forage.ExcelSheetData>? saved;
      final created = DateTime(2026, 12, 14, 11, 41);
      final consumption = forage.StockConsumption.fromRow({
        'id': '0123456789abcdef0123456789abcdef',
        'product_id': 'product', 'product_name': 'LUNETTE NOIR',
        'depot_id': 'depot', 'depot_name': 'MAGASIN 1',
        'machine_id': null, 'machine_name': null,
        'beneficiary': 'Atelier', 'actor_id': 'user', 'actor_name': 'Rkia',
        'pieces': 4, 'unit': 'piece',
        'created_at': created.millisecondsSinceEpoch,
        'operation_date': '2026-12-12', 'photo_count': 1, 'images': '[]',
      });
      final otherConsumption = forage.StockConsumption.fromRow({
        'id': 'abcdef0123456789abcdef0123456789',
        'product_id': 'product', 'product_name': 'LUNETTE NOIR',
        'depot_id': 'other', 'depot_name': 'ZONE 2',
        'machine_id': 'machine', 'machine_name': 'ROULEUSE',
        'beneficiary': null, 'actor_id': 'user', 'actor_name': 'Rkia',
        'pieces': 2, 'unit': 'piece',
        'created_at': created.millisecondsSinceEpoch,
        'operation_date': null, 'photo_count': 1, 'images': '[]',
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: forage.ExcelExportDialog(
          products: const [], categories: const [], depots: const [],
          stockAdditions: [forage.StockAddition(
            productId: 'product', depotId: 'depot', pieces: 10,
            receiptNumber: '18198', quantity: 10,
            unit: forage.InventoryUnit.piece, images: const [],
            supplierId: 'atlas', addedAt: created,
          )],
          consumptions: [consumption, otherConsumption],
          sales: const [], operations: const [], transfers: const [],
          returns: const [], machines: const [],
          suppliers: const [forage.Supplier(
            id: 'atlas', name: '', company: 'ATLAS SOUDAGE',
            contact: '', images: [],
          )],
          clients: const [], productName: (id) => id, depotName: (id) => id,
          clientName: (id) => id, supplierName: (_) => '',
          saveSheets: (sheets) async => saved = sheets,
        )),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Achats'));
      await tester.pumpAndSettle();
      final consumptionOption = find.widgetWithText(CheckboxListTile, 'Consommations internes');
      await tester.ensureVisible(consumptionOption);
      await tester.tap(consumptionOption);
      await tester.pumpAndSettle();
      final depotFilter = find.widgetWithText(forage.SearchChoiceField, 'Dépôts');
      await tester.ensureVisible(depotFilter);
      await tester.tap(depotFilter);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'MAGASIN 1'));
      await tester.tap(find.text('Appliquer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Créer le fichier Excel'));
      await tester.pumpAndSettle();
      expect(saved!.firstWhere((sheet) => sheet.name == 'Achats').rows.single[7], 'ATLAS SOUDAGE');
      final sheet = saved!.firstWhere((sheet) => sheet.name == 'Consommations internes');
      expect(sheet.rows.single, [
        'CON-01234567', DateTime(2026, 12, 12), created,
        'LUNETTE NOIR', 'MAGASIN 1', 4, 'pièce(s)', '', 'Atelier', 'Rkia',
      ]);
    },
  );

  testWidgets(
    'Excel applies one period and the selected partners to the exported sheets',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      List<forage.ExcelSheetData>? saved;
      final start = DateTime(2025, 1, 1);
      final end = DateTime(2025, 1, 2, 23, 59);
      final outside = DateTime(2025, 1, 3);
      forage.Sale sold(String client, DateTime date) => forage.Sale(
        id: 'sale-$client-${date.day}',
        productId: 'drill',
        depotId: 'depot',
        clientId: client,
        pieces: 1,
        quantity: 1,
        unit: forage.InventoryUnit.piece,
        images: const [],
        createdAt: date,
      );
      forage.Client buyer(String id, String name) => forage.Client(
        id: id,
        name: name,
        company: '',
        phone: '',
        ice: '',
        images: const [],
      );
      forage.StockAddition purchase(String? supplier, DateTime date) =>
          forage.StockAddition(
            productId: 'drill',
            depotId: 'depot',
            pieces: 1,
            receiptNumber: 'BON-${supplier ?? 'sans-fournisseur'}',
            quantity: 1,
            unit: forage.InventoryUnit.piece,
            images: const [],
            supplierId: supplier,
            addedAt: date,
          );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: forage.ExcelExportDialog(
              products: [
                catalogItem('drill', 'DRILL'),
                catalogItem('hose', 'HOSE'),
              ],
              categories: [
                testCategory('a', 'Forets', ['drill']),
                testCategory('b', 'Tuyaux', ['hose']),
              ],
              depots: const [],
              stockAdditions: [
                purchase('primary', end),
                purchase('primary', outside),
                purchase('secondary', start),
                purchase(null, start),
              ],
              sales: [
                sold('one', start),
                sold('two', end),
                sold('one', outside),
                sold('three', start),
              ],
              operations: const [],
              transfers: const [],
              returns: const [],
              machines: const [],
              suppliers: const [
                forage.Supplier(
                  id: 'secondary',
                  name: 'Souss',
                  company: '',
                  contact: '',
                  images: [],
                ),
              ],
              clients: [buyer('one', 'Ali'), buyer('three', 'Fatima')],
              productName: (id) => id,
              depotName: (id) => id,
              clientName: (id) => id == 'two' ? 'Atelier Étoile' : id,
              supplierName: (id) => id == 'primary' ? 'Atlas' : id,
              saveSheets: (sheets) async {
                saved = sheets;
              },
            ),
          ),
        ),
      );

      final categoryFilter = find.widgetWithText(
        forage.SearchChoiceField,
        'Catégories',
      );
      final clientFilter = find.widgetWithText(
        forage.SearchChoiceField,
        'Clients',
      );
      final supplierFilter = find.widgetWithText(
        forage.SearchChoiceField,
        'Fournisseurs',
      );
      expect(categoryFilter, findsNothing);
      expect(clientFilter, findsNothing);
      expect(supplierFilter, findsNothing);
      final allDates = find.text('Toutes les dates');
      expect(allDates, findsOneWidget);
      expect(
        tester.getTopLeft(allDates).dy,
        lessThan(tester.getTopLeft(find.text('Produits')).dy),
      );
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Produits'));
      await tester.pumpAndSettle();
      await tester.tap(categoryFilter);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Forets'));
      await tester.tap(find.text('Appliquer'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Achats'));
      await tester.pumpAndSettle();
      await tester.tap(supplierFilter);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Atlas'));
      await tester.tap(find.text('Appliquer'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Ventes'));
      await tester.pumpAndSettle();
      await tester.tap(clientFilter);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Ali'));
      await tester.enterText(find.byType(TextField), 'etoil');
      await tester.pump();
      expect(find.widgetWithText(CheckboxListTile, 'Fatima'), findsNothing);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Atelier Étoile'));
      await tester.tap(find.text('Appliquer'));
      await tester.pumpAndSettle();
      expect(allDates, findsOneWidget);
      await tester.tap(allDates);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(DateRangePickerDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.first, '01/01/2025');
      await tester.enterText(fields.last, '01/02/2025');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Effacer la période'), findsOneWidget);
      await tester.tap(find.text('Créer le fichier Excel'));
      await tester.pumpAndSettle();

      expect(saved!.map((sheet) => sheet.name), [
        'Produits',
        'Achats',
        'Ventes',
      ]);
      expect(saved!.first.rows.single[0], 'DRILL');
      expect(saved![1].rows.single[7], 'Atlas');
      expect(saved![1].rows.single[0], end);
      expect(saved!.last.rows.map((row) => row[3]), ['one', 'Atelier Étoile']);
      expect(saved!.last.rows.map((row) => row[0]), [start, end]);
    },
  );

  testWidgets(
    'Excel exports products from the selected families, categories and models',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      List<forage.ExcelSheetData>? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: forage.ExcelExportDialog(
              products: [
                catalogItem('drill', 'DRILL'),
                catalogItem('drill-made', 'DRILL-MADE', parentId: 'drill'),
                catalogItem('hose', 'HOSE'),
                catalogItem('legacy-a', 'OLD-A'),
                catalogItem('legacy-b', 'OLD-B'),
                catalogItem('loose', 'LOOSE'),
              ],
              categories: [
                testCategory('drill', 'Forets', ['drill']),
                testCategory('hose', 'Tuyaux', ['hose']),
                forage.ProductCategory(
                  id: 'old',
                  name: 'Pièces anciennes',
                  image: Uint8List(0),
                  productIds: const ['legacy-a', 'legacy-b'],
                  families: const [
                    forage.ProductFamily(
                      id: 'a',
                      name: 'Série A',
                      productIds: ['legacy-a'],
                    ),
                    forage.ProductFamily(
                      id: 'b',
                      name: 'Série B',
                      productIds: ['legacy-b'],
                    ),
                  ],
                ),
              ],
              catalogFamilies: const [
                forage.CatalogFamily(
                  id: 'forage',
                  name: 'Forage',
                  categoryIds: ['drill'],
                ),
                forage.CatalogFamily(
                  id: 'tubes',
                  name: 'Tuyauterie',
                  categoryIds: ['hose'],
                ),
              ],
              depots: const [],
              stockAdditions: const [],
              sales: const [],
              operations: const [],
              transfers: const [],
              returns: const [],
              machines: const [],
              suppliers: const [],
              clients: const [],
              productName: (id) => id,
              depotName: (id) => id,
              clientName: (id) => id,
              supplierName: (id) => id,
              saveSheets: (sheets) async => saved = sheets,
            ),
          ),
        ),
      );

      final families = find.widgetWithText(
        forage.SearchChoiceField,
        'Familles',
      );
      final categories = find.widgetWithText(
        forage.SearchChoiceField,
        'Catégories',
      );
      final models = find.widgetWithText(forage.SearchChoiceField, 'Modèles');
      Finder choice(String text) => find.widgetWithText(CheckboxListTile, text);
      Future<void> open(Finder field) async {
        await tester.tap(field);
        await tester.pumpAndSettle();
      }

      expect(families, findsNothing);
      await open(choice('Achats'));
      expect(find.text('Aucun fournisseur disponible'), findsOneWidget);
      await open(choice('Achats'));
      await open(choice('Ventes'));
      expect(find.text('Aucun client disponible'), findsOneWidget);
      await open(choice('Ventes'));
      await open(choice('Produits'));
      await open(categories);
      await tester.tap(choice('Tuyaux'));
      await open(find.text('Appliquer'));
      await open(families);
      for (final family in ['Forage', 'Tuyauterie', 'Sans famille']) {
        expect(choice(family), findsOneWidget);
      }
      await tester.tap(choice('Forage'));
      await tester.tap(choice('Sans famille'));
      await open(find.text('Appliquer'));
      expect(find.text('Tuyaux'), findsNothing);
      await open(categories);
      expect(choice('Tuyaux'), findsNothing);
      await tester.tap(choice('Forets'));
      await tester.tap(choice('Pièces anciennes'));
      await open(find.text('Appliquer'));
      await tester.ensureVisible(models);
      await open(models);
      await tester.tap(choice('Forets · Sans modèle'));
      await tester.tap(choice('Pièces anciennes · Série A'));
      await open(find.text('Appliquer'));
      await open(find.text('Créer le fichier Excel'));

      expect(saved!.single.rows.map((row) => row[0]), [
        'DRILL',
        'DRILL-MADE',
        'OLD-A',
      ]);
      expect(saved!.single.headers, contains('Modèle'));
      expect(saved!.single.rows.last[3], 'Série A');
    },
  );
}

forage.ProductCategory testCategory(
  String id,
  String name,
  List<String> products,
) => forage.ProductCategory(
  id: id,
  name: name,
  productIds: products,
  image: Uint8List(0),
);

forage.Product catalogItem(
  String id,
  String reference, {
  String? parentId,
  Uint8List? photo,
  forage.InventoryUnit? stockUnit,
}) => forage.Product(
  id: id,
  name: reference,
  reference: reference,
  width: 0,
  lengthMeters: 0,
  lengthUnit: forage.LengthUnit.meter,
  thickness: 0,
  kind: parentId == null
      ? forage.ProductKind.diameter
      : forage.ProductKind.manufactured,
  parentProductId: parentId,
  catalogType: stockUnit == null ? null : forage.CatalogProductType.other,
  stockUnit: stockUnit ?? forage.InventoryUnit.piece,
  image: photo,
  initialStock: 0,
  initialDepotId: 'general-depot',
  material: forage.MaterialType.steel,
);
