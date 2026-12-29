import 'dart:typed_data';

import 'package:flutter/material.dart' hide MaterialType;
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/cloud_sync_client.dart';
import 'package:forage/main.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'atelier_glass_test.dart' show testLiquidStage;

void main() {
  testWidgets('developer deletion lists production machines and archives selection', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final cloud = _PayrollCloud();
    await tester.pumpWidget(MaterialApp(
      theme: atelierTheme(),
      builder: testLiquidStage,
      home: DeveloperModePage(
        products: const [], categories: const [], depots: const [],
        purchases: const [], sales: const [], machines: const [],
        operations: const [], transfers: const [], returns: const [],
        database: _Workshop(cloudSync: cloud), onChanged: () async {},
        available: (_, _) => 0,
        productionMachines: () => [
          (id: 'production-1', name: 'ROULEUSE', legacyId: null),
          (id: 'production-2', name: 'machin', legacyId: null),
        ],
        refreshProduction: () async {},
      ),
    ));
    await tester.pumpAndSettle();
    final action = find.widgetWithText(ListTile, 'Supprimer une machine');
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sélectionner…'));
    await tester.pumpAndSettle();
    expect(find.text('ROULEUSE'), findsOneWidget);
    expect(find.text('machin'), findsOneWidget);
    await tester.tap(find.text('ROULEUSE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continuer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    expect(cloud.archivedMachine, 'production-1');
  });

  testWidgets('developer mode edits and removes production teams', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final cloud = _PayrollCloud();
    String? edited;
    var refreshed = 0;
    await tester.pumpWidget(MaterialApp(
      theme: atelierTheme(),
      builder: testLiquidStage,
      home: DeveloperModePage(
        products: const [], categories: const [], depots: const [],
        purchases: const [], sales: const [], machines: const [],
        operations: const [], transfers: const [], returns: const [],
        database: _Workshop(cloudSync: cloud), onChanged: () async {},
        available: (_, _) => 0,
        productionTeams: () => [(id: 'team', name: 'Équipe A')],
        editProductionTeam: (id) async => edited = id,
        refreshProduction: () async { refreshed++; },
      ),
    ));
    await tester.pumpAndSettle();

    Future<void> chooseTeam(String action) async {
      await tester.tap(find.widgetWithText(ListTile, action));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sélectionner…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Équipe A').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continuer'));
      await tester.pumpAndSettle();
    }

    await chooseTeam('Modifier une équipe de production');
    expect(edited, 'team');
    await chooseTeam('Supprimer une équipe de production');
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    expect(cloud.archivedTeam, 'team');
    expect(refreshed, 3);
  });

  testWidgets('team payment chooses a rate and deducts paid metres', (tester) async {
    final cloud = _PayrollCloud();
    await _openMachines(tester, _Workshop(cloudSync: cloud));
    await tester.tap(find.descendant(
      of: find.byType(MobileGlassNavigation), matching: find.text('Équipe')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paie'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajouter une équipe'));
    await tester.pumpAndSettle();
    expect(find.text('Nom de l’équipe ou du bénéficiaire *'), findsOneWidget);
    expect(find.text('Tarif par mètre (DH) *'), findsNothing);
    Navigator.of(tester.element(find.text('Ajouter une équipe'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Équipe A'));
    await tester.pumpAndSettle();
    expect(find.textContaining('100 m produits · 100 m restants'), findsOneWidget);
    await tester.tap(find.text('Enregistrer un paiement'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Tarif par mètre (DH) *'), '8');
    await tester.enterText(find.widgetWithText(TextField, 'Montant payé (DH) *'), '200');
    await tester.pump();
    expect(find.textContaining('Mètres payés : 25 m · 75 m restants'), findsOneWidget);
    await tester.tap(find.text('Enregistrer le paiement'));
    await tester.pumpAndSettle();
    expect(cloud.recordedAmount, 200);
    expect(cloud.recordedRate, 8);
    expect(find.textContaining('100 m produits · 75 m restants'), findsOneWidget);
    await tester.tap(find.text('Enregistrer un paiement'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Tarif par mètre (DH) *'), '10');
    await tester.enterText(find.widgetWithText(TextField, 'Montant payé (DH) *'), '100');
    await tester.pump();
    expect(find.textContaining('Mètres payés : 10 m · 65 m restants'), findsOneWidget);
    await tester.tap(find.text('Enregistrer le paiement'));
    await tester.pumpAndSettle();
    expect(find.textContaining('100 m produits · 65 m restants'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('accountant pays a team without team management access', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final cloud = _PayrollCloud();
    await tester.pumpWidget(MaterialApp(
      theme: atelierTheme(),
      builder: testLiquidStage,
      home: AccountingTeamPayrollPage(database: _Workshop(cloudSync: cloud)),
    ));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Ajouter une équipe'), findsNothing);
    await tester.tap(find.text('Équipe A'));
    await tester.pumpAndSettle();
    expect(find.text('Modifier l’équipe'), findsNothing);
    expect(find.textContaining('100 m produits · 100 m restants'), findsOneWidget);
    await tester.tap(find.text('Enregistrer un paiement'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Tarif par mètre (DH) *'), '8');
    await tester.enterText(find.widgetWithText(TextField, 'Montant payé (DH) *'), '200');
    await tester.tap(find.text('Enregistrer le paiement'));
    await tester.pumpAndSettle();
    expect(cloud.recordedAmount, 200);
    expect(cloud.recordedRate, 8);
    expect(find.textContaining('100 m produits · 75 m restants'), findsOneWidget);
  });

  testWidgets('machine setup has no individual responsible selector', (
    tester,
  ) async {
    await _openMachines(tester, _Workshop());
    await tester.tap(find.widgetWithText(FilledButton, 'Ajouter'));
    await tester.pumpAndSettle();
    expect(find.text('Ajouter une machine'), findsOneWidget);
    expect(find.text('Responsable de la machine *'), findsNothing);
    expect(find.text('Dépôt de production *'), findsOneWidget);
    expect(find.text('Équipe de production *'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'machine category settings filter materials and finished products',
    (tester) async {
      final cloud = _ProductionCloud();
      await _openMachines(tester, _Workshop(cloudSync: cloud));

      expect(find.text('Nouvel ordre'), findsNothing);
      expect(find.text('Saisir la production'), findsNothing);
      expect(find.text('Lier une tôle'), findsNothing);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Paramètres'));
      await tester.pumpAndSettle();
      expect(find.text('Paramètres de production'), findsOneWidget);
      expect(find.text('Roulage'), findsOneWidget);

      Future<void> chooseCategories(String label, List<String> names) async {
        final field = find.widgetWithText(SearchChoiceField, label);
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pumpAndSettle();
        for (final name in names) {
          await tester.tap(find.widgetWithText(CheckboxListTile, name));
          await tester.pump();
        }
        await tester.tap(find.text('Appliquer'));
        await tester.pumpAndSettle();
      }

      await chooseCategories('Catégories de matières premières', [
        'Tôles',
        'Tôles crépinées',
      ]);
      await chooseCategories('Catégories de produits finis', ['Tubes roulés']);
      await tester.tap(find.text('Enregistrer les paramètres'));
      await tester.pumpAndSettle();
      expect(cloud.rules.single, {
        'process': 'roulage',
        'input_category_ids': ['sheets', 'perforated'],
        'output_category_ids': ['tubes'],
      });

      final waste = find.widgetWithText(
        SearchChoiceField,
        'Dépôt des déchets de roulage',
      );
      await tester.ensureVisible(waste);
      await tester.tap(waste);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Déchets'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enregistrer le dépôt des déchets'));
      await tester.pumpAndSettle();
      expect(cloud.wasteDepot, 'waste');
      final link = find.text('Lier une tôle à des tubes');
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SearchChoiceField, 'Tôle *'));
      await tester.pumpAndSettle();
      expect(find.text('Tôle brute'), findsOneWidget);
      expect(find.text('Tôle perforée'), findsOneWidget);
      expect(find.text('Vis hors production'), findsNothing);
      await tester.tap(find.text('Tôle brute'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(SearchChoiceField, 'Dépôt des tôles *'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Atelier'), findsNothing);
      expect(find.text('Déchets'), findsNothing);
      await tester.tap(find.text('Magasin'));
      await tester.pumpAndSettle();
      await chooseCategories('Tubes associés', ['Tube rond', 'Tube carré']);
      await tester.tap(find.text('Enregistrer les liaisons'));
      await tester.pumpAndSettle();
      expect(cloud.links.first, _tubeLink);
      expect(cloud.links.last['tube_id'], 'tube-square');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('manager records tubes and whole-sheet scrap in one step', (
    tester,
  ) async {
    final cloud = _ProductionCloud()
      ..wasteDepot = 'waste'
      ..links.add(_tubeLink);
    await _openMachines(tester, _Workshop(cloudSync: cloud), manager: true);
    expect(find.textContaining('ordre'), findsNothing);
    expect(find.text('Lier une tôle'), findsNothing);
    await tester.tap(find.text('Saisir la production'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('Déchets vers Déchets'), findsOneWidget);
    await tester.tap(find.widgetWithText(SearchChoiceField, 'Tube *'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tube rond'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(LiquidSelectFormField<String>, 'Montage *'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 m'));
    await tester.pumpAndSettle();
    final submit = find.widgetWithText(
      FilledButton,
      'Enregistrer la production',
    );
    final quantity = find.widgetWithText(TextField, 'Nombre de tubes *');
    await tester.enterText(quantity, '3');
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre de tôles perdues *'),
      '1',
    );
    await tester.pumpAndSettle();
    expect(find.text('Stock insuffisant'), findsOneWidget);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.enterText(quantity, '2');
    await tester.pumpAndSettle();
    expect(find.text('2 × 2 + 1 = 5 tôle(s) à déduire'), findsOneWidget);
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(cloud.recorded, ('rolling', 'revision', 'tube-montage-3000', 2, 1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('read-only manager cannot submit production', (tester) async {
    final cloud = _ProductionCloud()..links.add(_tubeLink);
    await _openMachines(
      tester,
      _Workshop(cloudSync: cloud),
      manager: true,
      readOnly: true,
    );
    expect(find.text('Rouleuse'), findsOneWidget);
    expect(find.text('Saisir la production'), findsNothing);
    expect(find.text('Lier une tôle'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

const _tubeLink = {
  'process': 'roulage',
  'tube_id': 'tube',
  'sheet_id': 'sheet',
  'source_id': 'stock',
  'sheet_counts': {'tube-montage-3000': 2},
  'revision': 'revision',
};

Future<void> _openMachines(
  WidgetTester tester,
  _Workshop database, {
  bool manager = false,
  bool readOnly = false,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final admin = AppUser(
    id: 'admin',
    username: 'admin',
    fullName: 'Administrateur',
    password: '',
    role: manager ? UserRole.machineManager : UserRole.admin,
    allowedPages: manager ? {AppPage.machines} : null,
    writablePages: readOnly ? {} : null,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: atelierTheme(),
      builder: testLiquidStage,
      home: ForageHome(
        user: admin,
        users: [admin],
        database: database,
        onUserAdded: (user) async => user,
        onUserUpdated: (_) async {},
        onLogout: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (manager) return;
  await tester.tap(
    find.descendant(
      of: find.byType(MobileGlassNavigation),
      matching: find.text('Machines'),
    ),
  );
  await tester.pumpAndSettle();
}

class _Workshop extends AppDatabase {
  _Workshop({super.cloudSync});

  @override
  Future<double> meterRate() async => 7;

  @override
  Future<void> setAutomaticBackupsEnabled(bool enabled) async {}

  @override
  Future<WorkshopData> loadWorkshop() async => WorkshopData(
    products: [
      for (final (_, _, id, name) in _catalog)
        Product(
          id: id,
          name: name,
          width: 1,
          lengthMeters: 2,
          lengthUnit: LengthUnit.meter,
          thickness: 1,
          kind: id.startsWith('tube')
              ? ProductKind.manufactured
              : ProductKind.standard,
          catalogType: id.startsWith('tube')
              ? CatalogProductType.trsTube
              : null,
          initialStock: 5,
          initialDepotId: 'stock',
          material: MaterialType.steel,
        ),
      for (final id in ['tube', 'tube-square'])
        Product(
          id: '$id-montage-3000',
          parentProductId: id,
          name: 'Tube rond · Montage 3 m',
          width: 3,
          lengthMeters: 2,
          lengthUnit: LengthUnit.meter,
          thickness: 1,
          kind: ProductKind.manufactured,
          catalogType: CatalogProductType.trsTube,
          initialStock: 0,
          initialDepotId: 'production',
          material: MaterialType.trs,
        ),
    ],
    depots: const [
      Depot(id: 'stock', name: 'Magasin', type: DepotType.stock),
      Depot(id: 'production', name: 'Atelier', type: DepotType.production),
      Depot(id: 'waste', name: 'Déchets', type: DepotType.stock),
    ],
    categories: [
      for (final (id, name, productId, _) in _catalog)
        if (productId != 'tube-square')
          ProductCategory(
            id: id,
            name: name,
            productIds: [productId, if (productId == 'tube') 'tube-square'],
            image: Uint8List(0),
          ),
    ],
    catalogFamilies: [],
    machines: [],
    operations: [],
    stockAdditions: [],
    suppliers: [],
    clients: [],
    sales: [],
    stockTransfers: [],
    saleReturns: [],
    payments: [],
    received: {},
  );
}

const _catalog = [
  ('sheets', 'Tôles', 'sheet', 'Tôle brute'),
  ('perforated', 'Tôles crépinées', 'perforated-sheet', 'Tôle perforée'),
  ('tubes', 'Tubes roulés', 'tube', 'Tube rond'),
  ('tube-square-entry', 'Tube carré', 'tube-square', 'Tube carré'),
  ('sundries', 'Quincaillerie', 'screw', 'Vis hors production'),
];

class _ProductionCloud extends SupabaseCloudSyncClient {
  _ProductionCloud() : super(_UnusedSupabase());

  final rules = <Map<String, Object?>>[];
  final links = <Map<String, Object?>>[];
  String? wasteDepot;
  (String, String, String, int, int)? recorded;

  @override
  Future<void> saveRoulageTubeLinks({
    required String sheetId,
    required String sourceId,
    required Map<String, Map<String, int>> tubeCounts,
    required Map<String, String> expectedRevisions,
  }) async {
    for (final entry in tubeCounts.entries) {
      links.add({
        'process': 'roulage',
        'tube_id': entry.key,
        'sheet_id': sheetId,
        'source_id': sourceId,
        'sheet_counts': entry.value,
        'revision': 'revision',
      });
    }
  }

  @override
  Future<void> saveRoulageWasteDepot(String depotId) async {
    wasteDepot = depotId;
  }

  @override
  Future<void> recordTubeProduction({
    required String id,
    required String machineId,
    required String linkRevision,
    required String montageId,
    required int tubes,
    required int scrap,
  }) async {
    recorded = (machineId, linkRevision, montageId, tubes, scrap);
  }

  @override
  String get accountId => 'admin';

  @override
  Future<Map<String, dynamic>> readProduction(
    String account,
    String? revision,
  ) async => {
    'revision': 'settings-${rules.length}',
    'machines': [
      {
        'id': 'rolling',
        'name': 'Rouleuse',
        'process': 'roulage',
        'depot_id': 'production',
        'team_id': 'team',
        'team_name': 'Équipe A',
        'photo': 'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
      },
    ],
    'orders': [],
    'teams': [],
    'movements': [],
    'payments': [],
    'category_rules': [...rules],
    'tube_links': [...links],
    'roulage_waste_depot_id': wasteDepot,
  };

  @override
  Future<void> saveProductionCategories(
    String process,
    Set<String> inputCategoryIds,
    Set<String> outputCategoryIds,
  ) async {
    rules.add({
      'process': process,
      'input_category_ids': inputCategoryIds.toList(),
      'output_category_ids': outputCategoryIds.toList(),
    });
  }
}

class _PayrollCloud extends _ProductionCloud {
  String? archivedTeam;
  String? archivedMachine;
  double? recordedAmount;
  double? recordedRate;
  final payments = <Map<String, Object?>>[];

  @override
  Future<Map<String, dynamic>> readTeamPayroll() => readProduction('admin', null);

  @override
  Future<void> archiveProductionTeam(String id) async {
    archivedTeam = id;
  }

  @override
  Future<void> archiveProductionMachine(String id) async {
    archivedMachine = id;
  }

  @override
  Future<Map<String, dynamic>> readProduction(String account, String? revision) async {
    final data = await super.readProduction(account, revision);
    data['revision'] = 'payroll-${payments.length}';
    data['teams'] = [{'id': 'team', 'name': 'Équipe A', 'meter_rate': 7}];
    data['orders'] = [{
      'id': '01234567890123456789012345678901',
      'team_id': 'team', 'state': 'completed', 'produced_meters': 100,
      'machine_name': 'Rouleuse', 'process': 'roulage', 'team_name': 'Équipe A',
      'input_name': 'Tôle brute', 'input_unit': 'piece', 'input_quantity': 2,
      'source_id': 'stock', 'source_name': 'Magasin',
      'production_depot_id': 'production', 'production_depot_name': 'Atelier',
      'output_name': 'Tube rond', 'output_unit': 'piece', 'output_length': 2,
      'created_at': '2026-12-14T10:00:00Z',
    }];
    data['payments'] = payments;
    return data;
  }

  @override
  Future<void> payProductionTeam(String id, String team, double amount, double rate) async {
    recordedAmount = amount;
    recordedRate = rate;
    payments.add({
      'team_id': team, 'amount': amount, 'meter_rate': rate,
      'meters_paid': amount / rate, 'paid_at': '2026-12-14T10:00:00Z',
    });
  }
}

class _UnusedSupabase extends Fake implements SupabaseClient {}
