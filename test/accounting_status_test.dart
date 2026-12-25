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

  bool? status;

  @override
  Future<Map<String, dynamic>> readAccountingPayments({
    required bool paid,
    required int offset,
  }) async => {
    'operations': [
      if (paid == (status ?? false))
        {
          'kind': 'purchase',
          'id': '10',
          'product': 'Tôle',
          'quantity': 3,
          'unit': 'piece',
          'created_at': 1700000000000,
          'confirmed_unpaid': status == false,
        },
    ],
  };

  @override
  Future<void> saveAccountingPaymentStatus({
    required String kind,
    required String id,
    required int createdAt,
    required bool paid,
  }) async {
    expect((kind, id, createdAt), ('purchase', '10', 1700000000000));
    status = paid;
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
      'accountant can change the status of a ${local ? 'local sale' : 'cloud purchase'}',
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
        final edit = find.byTooltip('Modifier le statut du règlement');
        Finder option(String label) =>
            find.widgetWithText(SimpleDialogOption, label);
        expect(find.textContaining('Statut à confirmer'), findsOneWidget);
        await _tap(tester, edit);
        expect(find.text('Statut du règlement'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        await _tap(tester, option('Non payé'));
        if (!local) expect(cloud.status, isFalse);
        await _tap(tester, find.byTooltip('Actualiser'));
        expect(find.textContaining('Non payé · confirmé'), findsOneWidget);
        await _tap(tester, edit);
        await _tap(tester, option('Payé'));
        expect(edit, findsNothing);
        await _tap(tester, find.text('Payé'));
        expect(edit, findsOneWidget);
        if (!local) expect(cloud.status, isTrue);
        await _tap(tester, edit);
        await _tap(tester, option('Non payé'));
        expect(edit, findsNothing);
        if (!local) expect(cloud.status, isFalse);
        await _tap(tester, find.text('Non payé'));
        expect(find.textContaining('Non payé · confirmé'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        if (local) await db.close();
      },
    );
  }
}
