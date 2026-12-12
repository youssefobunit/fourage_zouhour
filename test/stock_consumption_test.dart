import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'an existing workshop records each consumption once and guards its stock',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp(
        'forage-consumption-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final databasePath = path.join(directory.path, 'workshop.db');
      final old = AppDatabase(databasePath: databasePath);
      await old.insertProduct(
        const Product(
          id: 'tricone',
          name: 'Tricône',
          width: 0,
          lengthMeters: 0,
          lengthUnit: LengthUnit.meter,
          thickness: 0,
          kind: ProductKind.standard,
          initialStock: 5,
          initialDepotId: 'general-depot',
          material: MaterialType.steel,
        ),
      );
      await old.insertMachine(
        const FactoryMachine(
          id: 'machine',
          name: 'Foreuse A',
          type: MachineType.standard,
          categoryId: '',
          outputId: '',
          units: [MachineUnit(number: 1)],
          operatorIds: [],
        ),
      );
      await old.close();

      final previousSchema = await databaseFactory.openDatabase(databasePath);
      await previousSchema.execute('DROP TABLE stock_consumptions');
      await previousSchema.setVersion(39);
      await previousSchema.close();

      final database = AppDatabase(databasePath: databasePath);
      addTearDown(database.close);
      final admin = AppUser(
        id: 'owner',
        username: 'owner',
        password: '',
        fullName: 'Responsable',
        admin: true,
      );
      final photo = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aXioAAAAASUVORK5CYII=',
      );
      Future<StockConsumption> record(
        String id,
        int pieces,
        int count, {
        AppUser? actor,
        String? machine = 'machine',
        String? beneficiary,
        DateTime? operationDate,
      }) => database.recordStockConsumption(
        id: id.padLeft(32, '0'),
        actor: actor ?? admin,
        productId: 'tricone',
        depotId: 'general-depot',
        machineId: machine,
        beneficiary: beneficiary,
        operationDate: operationDate,
        pieces: pieces,
        photos: List.filled(count, photo),
      );

      expect((await database.loadWorkshop()).products.single.name, 'Tricône');
      await expectLater(record('1', 1, 0), throwsStateError);
      await expectLater(record('1', 1, 5), throwsStateError);
      final visitor = AppUser(
        id: 'reader',
        username: 'reader',
        password: '',
        fullName: 'Visiteur',
        role: UserRole.visitor,
      );
      await expectLater(record('1', 1, 1, actor: visitor), throwsStateError);
      final operationDate = DateTime(2026, 11, 28);
      final item = await record('1', 2, 1, operationDate: operationDate);
      expect(item.actorId, 'owner');
      expect(item.actorName, 'Responsable');
      expect(item.machineName, 'Foreuse A');
      expect(item.images.single, photo);
      expect(item.operationDate, operationDate);
      expect(
        (await database.loadWorkshop()).stockConsumptions.single.operationDate,
        operationDate,
      );
      final retry = await record('1', 2, 1, operationDate: operationDate);
      expect(retry.id, item.id);
      expect(retry.createdAt, item.createdAt);
      await expectLater(
        record('1', 2, 1, operationDate: DateTime(2026, 11, 29)),
        throwsStateError,
      );
      await expectLater(record('1', 1, 1), throwsStateError);
      await expectLater(record('2', 4, 1), throwsStateError);
      await expectLater(
        record('2', 1, 1, beneficiary: 'Atelier'),
        throwsStateError,
      );
      await expectLater(
        record('2', 1, 1, machine: null, beneficiary: '  '),
        throwsStateError,
      );

      final concurrent = await Future.wait([
        for (final id in ['2', '3'])
          () async {
            try {
              await record(
                id,
                3,
                4,
                machine: null,
                beneficiary: ' Atelier nord ',
              );
              return true;
            } on StateError {
              return false;
            }
          }(),
      ]);
      expect(concurrent.where((success) => success), hasLength(1));
      final receipts = (await database.loadWorkshop()).stockConsumptions;
      expect(receipts, hasLength(2));
      final recipient = receipts.singleWhere(
        (receipt) => receipt.beneficiary != null,
      );
      expect(recipient.photoCount, 4);
      expect(recipient.machineId, isNull);
      expect(recipient.destinationLabel, 'Bénéficiaire : Atelier nord');
      expect(receipts.fold(0, (sum, receipt) => sum + receipt.pieces), 5);
      expect(
        (await database.exportSyncSnapshot())['stock_consumptions']!
            .singleWhere((row) => row['id'] == recipient.id)['beneficiary'],
        'Atelier nord',
      );
    },
  );
}
