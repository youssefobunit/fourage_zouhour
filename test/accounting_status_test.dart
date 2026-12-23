import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/cloud_sync_client.dart';
import 'package:forage/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'atelier_glass_test.dart' show testLiquidStage;

class _UnusedSupabase extends Fake implements SupabaseClient {}

class _AccountingCloud extends SupabaseCloudSyncClient {
  _AccountingCloud() : super(_UnusedSupabase());

  List<Map<String, Object?>>? lines;

  @override
  Future<Map<String, dynamic>> readAccountingPayments({
    required bool paid,
    required int offset,
  }) async => {
    'competitors': <String>[],
    'operations': [
      if (paid == (lines?.isNotEmpty ?? false))
        {
          'kind': 'purchase',
          'id': '10',
          'product': 'Tôle',
          'quantity': 3,
          'unit': 'piece',
          'created_at': 1700000000000,
          'confirmed_unpaid': lines?.isEmpty ?? false,
          'allocations': lines,
        },
    ],
  };

  @override
  Future<void> saveAccountingPayment({
    required String kind,
    required String id,
    required int createdAt,
    required List<Map<String, Object?>> allocations,
  }) async {
    expect((kind, id, createdAt), ('purchase', '10', 1700000000000));
    lines = allocations;
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  for (final local in [false, true]) {
    testWidgets(
      'accountant confirms unpaid then settles a ${local ? 'local sale' : 'cloud purchase'}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final cloud = _AccountingCloud();

        final db = AppDatabase(
          databasePath: inMemoryDatabasePath,
          cloudSync: local ? null : cloud,
        );
        if (local) {
          sqfliteFfiInit();
          databaseFactory = databaseFactoryFfiNoIsolate;
          await db.insertSale(
            Sale(
              id: 'sale',
              productId: 'tube',
              depotId: 'general-depot',
              clientId: 'client',
              pieces: 1,
              quantity: 1,
              unit: InventoryUnit.piece,
              images: const [],
              createdAt: DateTime(2026, 12, 22),
            ),
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: atelierTheme(),
            builder: testLiquidStage,
            home: AccountingPaymentsPage(database: db),
          ),
        );
        await tester.pumpAndSettle();
        final edit = find.byTooltip('Choisir le statut du paiement');
        expect(find.textContaining('Statut à confirmer'), findsOneWidget);
        await _tap(tester, edit);
        expect(find.text('Statut du paiement'), findsOneWidget);
        await _tap(tester, find.text('Payé'));
        await _tap(tester, find.text('Forage Zouhour'));
        await _tap(tester, find.text('Non payé'));
        expect(find.text('Montant *'), findsNothing);
        await _tap(tester, find.text('Enregistrer le statut'));
        if (!local) expect(cloud.lines, isEmpty);
        await _tap(tester, find.byTooltip('Actualiser'));
        expect(find.textContaining('Non payé · confirmé'), findsOneWidget);
        await _tap(tester, edit);
        await _tap(tester, find.text('Payé'));
        await _tap(tester, find.text('Forage Zouhour'));
        await tester.enterText(
          find.widgetWithText(TextField, 'Mode de paiement *'),
          'Espèces',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Montant *'),
          '125',
        );
        await _tap(tester, find.text('Confirmer le paiement'));
        expect(edit, findsNothing);
        await _tap(tester, find.text('Payé'));
        await _tap(tester, find.byType(ExpansionTile));
        expect(find.text('Espèces'), findsOneWidget);
        if (!local) {
          expect(cloud.lines!.single, {
            'source': 'forageZouhour',
            'mode': 'Espèces',
            'amount': 125.0,
          });
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        if (local) await db.close();
      },
    );
  }
}
