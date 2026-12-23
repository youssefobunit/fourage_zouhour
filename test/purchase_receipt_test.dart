import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart';
import 'package:image/image.dart' as image;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'receipt scan preparation keeps a clear JPEG and a small attachment',
    () {
      final photo = image.Image(width: 2400, height: 1600);
      for (var y = 0; y < photo.height; y++) {
        for (var x = 0; x < photo.width; x++) {
          final value = (x * 31 ^ y * 17 ^ (x * y) ~/ 7) & 255;
          photo.setPixelRgb(
            x,
            y,
            value,
            (value + x ~/ 16) & 255,
            (value + y ~/ 16) & 255,
          );
        }
      }
      final source = Uint8List.fromList(image.encodePng(photo));
      final result = prepareReceiptPhoto(source);
      expect(result.jpeg.length, greaterThan(120 * 1024));
      expect(result.jpeg.length, lessThanOrEqualTo(2 * 1024 * 1024));
      expect(result.attachment.length, lessThanOrEqualTo(120 * 1024));
      expect(image.decodeJpg(result.jpeg), isNotNull);
      expect(image.decodeJpg(result.attachment), isNotNull);
    },
  );

  test('saves all products on one purchase bon atomically', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final database = AppDatabase(databasePath: inMemoryDatabasePath);
    addTearDown(database.close);
    final date = DateTime(2026, 12, 22);
    StockAddition line(String product, {String supplier = 'supplier'}) =>
        StockAddition(
          productId: product,
          depotId: 'depot',
          pieces: 2,
          receiptNumber: 'BON-0007',
          supplierId: supplier,
          quantity: 2,
          unit: InventoryUnit.piece,
          images: const [],
          addedAt: date,
          operationDate: date,
          draft: true,
          transportCharge: TransportCharge.company,
        );

    final inserted = await database.addPurchaseDrafts([
      line('product-a'),
      line('product-b'),
    ]);
    expect(inserted, hasLength(2));
    expect(inserted.every((row) => row.draft), isTrue);
    expect(inserted.every((row) => row.receiptNumber == 'BON-0007'), isTrue);
    expect(
      (await database.loadWorkshop()).stockAdditions.map(
        (row) => row.productId,
      ),
      containsAll(['product-a', 'product-b']),
    );

    await expectLater(
      database.addPurchaseDrafts([
        line('product-c'),
        line('product-d', supplier: 'supplier-two'),
      ]),
      throwsArgumentError,
    );
    expect((await database.loadWorkshop()).stockAdditions, hasLength(2));
  });
}
