import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' hide MaterialType;
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/cloud_sync_client.dart';
import 'package:forage/main.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'atelier_glass_test.dart' show testLiquidStage;

class _EmptyWorkshopDatabase extends AppDatabase {
  @override
  Future<WorkshopData> loadWorkshop() async => const WorkshopData(
    products: [],
    depots: [],
    categories: [],
    catalogFamilies: [],
    machines: [],
    operations: [],
    stockAdditions: [],
    suppliers: [],
    clients: [],
    competitors: [],
    transactionPayments: [],
    sales: [],
    stockTransfers: [],
    saleReturns: [],
    payments: [],
    received: {},
  );

  @override
  Future<double> meterRate() async => 7;

  @override
  Future<void> setAutomaticBackupsEnabled(bool enabled) async {}
}

class _Cloud implements CloudSyncClient {
  @override
  String? accountId = 'test-account';
  SyncSnapshot? snapshot;
  int writes = 0;
  Future<void> Function()? afterWrite;
  String? get revision => snapshot == null ? null : 'revision-$writes';

  @override
  Future<CloudWorkshop> read(String account, {String? knownRevision}) async => (
    revision: revision,
    snapshot: knownRevision == revision ? null : snapshot,
    unchanged: knownRevision == revision,
  );

  @override
  Future<CloudWorkshop?> write(
    String account,
    SyncSnapshot snapshot, {
    required String? expectedRevision,
  }) async {
    expect(account, accountId);
    if (expectedRevision != revision) return null;
    this.snapshot = snapshot;
    writes++;
    final saved = (revision: revision, snapshot: snapshot, unchanged: false);
    await afterWrite?.call();
    return saved;
  }
}

const _categoryId = 'category';
const _modelId = 'model';

Product _product(String id, [String? name]) => Product(
  id: id,
  name: name ?? id,
  width: 1,
  lengthMeters: 1,
  lengthUnit: LengthUnit.meter,
  thickness: 2,
  kind: ProductKind.standard,
  initialStock: 0,
  initialDepotId: 'general-depot',
  material: MaterialType.steel,
);

Future<void> _seed(AppDatabase database, String id) async {
  await database.insertCategory(
    ProductCategory(
      id: _categoryId,
      name: 'Catégorie',
      productIds: const [],
      image: Uint8List(0),
      models: const [ProductModel(id: _modelId, name: 'Modèle')],
    ),
  );
  await database.insertCatalogProduct(_product(id), _categoryId, _modelId);
}

void main() {
  testWidgets('opening Équipe displays a member added on another device', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final database = _EmptyWorkshopDatabase();
    var showMember = false;
    final admin = AppUser(
      id: 'admin',
      username: 'admin',
      password: '',
      fullName: 'Administrateur',
      admin: true,
    );
    final member = AppUser(
      id: 'new-member',
      username: 'new.member',
      password: '',
      fullName: 'Nouveau membre',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme(),
        builder: testLiquidStage,
        home: StatefulBuilder(
          builder: (_, setState) => ForageHome(
            user: admin,
            users: showMember ? [admin, member] : [admin],
            database: database,
            onUserAdded: (user) async => user,
            onUserUpdated: (_) async {},
            onRefreshUsers: () async => setState(() => showMember = true),
            onLogout: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(MobileGlassNavigation),
        matching: find.text('Équipe'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(member.fullName), findsOneWidget);
  });

  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory folder;
  late _Cloud cloud;
  late AppDatabase desktop;
  late AppDatabase phone;

  setUp(() async {
    cloud = _Cloud();
    folder = await Directory.systemTemp.createTemp('forage-sync-test-');
    desktop = AppDatabase(
      databasePath: path.join(folder.path, 'desktop.db'),
      cloudSync: cloud,
    );
    phone = AppDatabase(
      databasePath: path.join(folder.path, 'phone.db'),
      cloudSync: cloud,
    );
  });

  tearDown(() async {
    await desktop.close();
    await phone.close();
    await folder.delete(recursive: true);
  });

  test(
    'a populated phone downloads new products and their model membership',
    () async {
      await desktop.synchronizeWithCloud();
      await _seed(desktop, 'existing');
      await desktop.synchronizeWithCloud();
      await phone.synchronizeWithCloud();
      await desktop.insertCatalogProduct(
        _product('new'),
        _categoryId,
        _modelId,
      );
      await desktop.synchronizeWithCloud();
      expect(await phone.synchronizeWithCloud(), isTrue);
      final data = await phone.loadWorkshop();
      expect(
        data.products.map((p) => p.id),
        unorderedEquals(['existing', 'new']),
      );
      expect(
        data.categories.single.models.single.productIds,
        unorderedEquals(['existing', 'new']),
      );
      expect(await phone.synchronizeWithCloud(), isFalse);
      expect(cloud.writes, 2);
    },
  );

  test(
    'concurrent additions to the same model preserve both products',
    () async {
      await desktop.synchronizeWithCloud();
      await _seed(desktop, 'existing');
      await desktop.synchronizeWithCloud();
      await phone.synchronizeWithCloud();
      await desktop.insertCatalogProduct(
        _product('desktop'),
        _categoryId,
        _modelId,
      );
      await phone.insertCatalogProduct(
        _product('phone'),
        _categoryId,
        _modelId,
      );
      await desktop.synchronizeWithCloud();
      await phone.synchronizeWithCloud();
      await desktop.synchronizeWithCloud();
      final data = await desktop.loadWorkshop();
      expect(
        data.products.map((p) => p.id),
        unorderedEquals(['existing', 'desktop', 'phone']),
      );
      expect(
        data.categories.single.models.single.productIds,
        unorderedEquals(['existing', 'desktop', 'phone']),
      );
    },
  );

  test(
    'an upgrade preserves existing catalog data and unsynced edits',
    () async {
      await desktop.synchronizeWithCloud();
      await _seed(desktop, 'saved-before-upgrade');
      await desktop.synchronizeWithCloud();
      await desktop.insertCatalogProduct(
        _product('pending-before-upgrade'),
        _categoryId,
        _modelId,
      );
      await desktop.close();

      final filename = path.join(folder.path, 'desktop.db');
      // Match the previous schema before the two catalog columns were added.
      final oldSchema = await databaseFactory.openDatabase(filename);
      try {
        await oldSchema.execute(
          'ALTER TABLE products DROP COLUMN catalog_type',
        );
        await oldSchema.execute('ALTER TABLE products DROP COLUMN note');
        await oldSchema.setVersion(38);
      } finally {
        await oldSchema.close();
      }
      desktop = AppDatabase(databasePath: filename, cloudSync: cloud);

      final reopened = await desktop.loadWorkshop();
      const expected = ['saved-before-upgrade', 'pending-before-upgrade'];
      expect(
        reopened.products.map((product) => product.id),
        unorderedEquals(expected),
      );
      expect(
        reopened.categories.single.models.single.productIds,
        unorderedEquals(expected),
      );
      expect(cloud.writes, 1);

      await desktop.synchronizeWithCloud();
      await phone.synchronizeWithCloud();
      final downloaded = await phone.loadWorkshop();
      expect(
        downloaded.products.map((product) => product.id),
        unorderedEquals(expected),
      );
      expect(
        downloaded.categories.single.models.single.productIds,
        unorderedEquals(expected),
      );
      expect(cloud.writes, 2);
    },
  );

  test(
    'an old category is not recreated after deletion and reopening',
    () async {
      final filename = path.join(folder.path, 'desktop.db');
      await desktop.insertProduct(_product('unclassified'));
      await desktop.insertCategory(
        ProductCategory(
          id: 'legacy-category',
          name: 'Produits existants',
          productIds: const ['unclassified'],
          image: Uint8List(0),
        ),
      );
      await desktop.deleteCategory('legacy-category');
      await desktop.close();
      desktop = AppDatabase(databasePath: filename, cloudSync: cloud);
      final data = await desktop.loadWorkshop();
      expect(
        data.categories.any((category) => category.id == 'legacy-category'),
        isFalse,
      );
      expect(
        data.products.map((product) => product.id),
        contains('unclassified'),
      );
    },
  );

  test('an edit made during upload is sent during the next sync', () async {
    await desktop.synchronizeWithCloud();
    await _seed(desktop, 'existing');
    cloud.afterWrite = () async {
      cloud.afterWrite = null;
      await desktop.updateProduct(_product('existing', 'Edited during upload'));
    };
    await desktop.synchronizeWithCloud();
    await desktop.synchronizeWithCloud();
    await phone.synchronizeWithCloud();
    expect(
      (await phone.loadWorkshop()).products.single.name,
      'Edited during upload',
    );
  });

  test(
    'conflicting edits are retained locally and never overwrite the server',
    () async {
      await desktop.synchronizeWithCloud();
      await _seed(desktop, 'existing');
      await desktop.synchronizeWithCloud();
      await phone.synchronizeWithCloud();
      await desktop.updateProduct(_product('existing', 'Desktop'));
      await phone.updateProduct(_product('existing', 'Phone'));
      await desktop.synchronizeWithCloud();
      await expectLater(phone.synchronizeWithCloud(), throwsException);
      expect((await phone.loadWorkshop()).products.single.name, 'Phone');
      expect(cloud.snapshot!['products']!.single['name'], 'Desktop');
    },
  );

  test(
    'a legacy Windows import keeps cloud data and adds the local product',
    () async {
      await phone.synchronizeWithCloud();
      await _seed(phone, 'remote');
      await phone.synchronizeWithCloud();
      await _seed(desktop, 'local');
      await expectLater(desktop.synchronizeWithCloud(), throwsException);
      expect((await desktop.loadWorkshop()).products.single.id, 'local');
      expect(cloud.snapshot!['products']!.single['id'], 'remote');
      await desktop.synchronizeWithCloud(importLegacy: true);
      await phone.synchronizeWithCloud();
      final data = await phone.loadWorkshop();
      expect(
        data.products.map((p) => p.id),
        unorderedEquals(['local', 'remote']),
      );
      expect(
        data.categories
            .singleWhere((category) => category.id == _categoryId)
            .models
            .singleWhere((model) => model.id == _modelId)
            .productIds,
        unorderedEquals(['local', 'remote']),
      );
    },
  );

  test('pending changes cannot be published by a different account', () async {
    await desktop.synchronizeWithCloud();
    await _seed(desktop, 'local');
    cloud.accountId = 'different-account';
    await expectLater(desktop.synchronizeWithCloud(), throwsException);
    expect(cloud.writes, 0);
    expect((await desktop.loadWorkshop()).products.single.id, 'local');
  });
}
