import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forage/cloud_sync_client.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _account = 'account';
const _revision = 'current-revision';
const _missingUnit = {'code': '22023', 'message': 'Unknown field stock_unit'};
const _missingDepotNotesRpc = {
  'code': 'PGRST202',
  'message': 'No sync RPC accepts p_include_depot_notes',
};
const _missingCapturePhotoCountsRpc = {
  'code': 'PGRST202',
  'message': 'No sync RPC accepts p_include_capture_photo_counts',
};

void main() {
  late HttpServer server;
  late SupabaseCloudSyncClient client;
  late List<Map<String, dynamic>> writes;
  late Map<String, String>? firstError;
  late bool revisionChanged;

  setUp(() async {
    writes = [];
    firstError = _missingUnit;
    revisionChanged = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final supabase = SupabaseClient(
      'http://127.0.0.1:${server.port}',
      'test-key',
    );
    addTearDown(supabase.dispose);
    client = SupabaseCloudSyncClient(supabase);
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      writes.add(jsonDecode(body) as Map<String, dynamic>);
      final error = firstError == _missingDepotNotesRpc
          ? (writes.last.containsKey('p_include_depot_notes')
                ? firstError
                : null)
          : (writes.length == 1 ? firstError : null);
      request.response.headers.contentType = ContentType.json;
      if (error != null) {
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write(jsonEncode(error));
      } else {
        request.response.write(
          jsonEncode(
            revisionChanged
                ? null
                : {
                    'revision': 'new-revision',
                    'snapshot': writes.last['p_snapshot'],
                  },
          ),
        );
      }
      await request.response.close();
    });
  });

  SyncSnapshot snapshot(String unit) => {
    'products': [
      {'id': 'product', 'name': 'Updated product', 'stock_unit': unit},
    ],
    'stock_consumptions': [
      {'id': 'read-only-ledger-entry'},
    ],
  };

  test('legacy validator can save products counted in pieces', () async {
    final pending = snapshot('piece');
    final saved = await client.write(
      _account,
      pending,
      expectedRevision: _revision,
    );

    expect(writes, hasLength(2));
    expect(writes.map((write) => write['p_expected_revision']), [
      _revision,
      _revision,
    ]);
    expect(saved?.snapshot, {
      'products': [
        {'id': 'product', 'name': 'Updated product'},
      ],
    });
    expect(pending['products']!.single['stock_unit'], 'piece');
  });

  test('compatibility retry still reports an outdated revision', () async {
    revisionChanged = true;
    expect(
      await client.write(
        _account,
        snapshot('piece'),
        expectedRevision: _revision,
      ),
      isNull,
    );
    expect(writes, hasLength(2));
  });

  test('legacy validator cannot accept a different stock unit', () async {
    await expectLater(
      client.write(_account, snapshot('kilogram'), expectedRevision: _revision),
      throwsA(isA<CloudSyncStockUnitsUpgradeRequired>()),
    );
    expect(writes, hasLength(1));
  });

  test('updated servers receive and keep the chosen unit', () async {
    firstError = null;
    final saved = await client.write(
      _account,
      snapshot('kilogram'),
      expectedRevision: _revision,
    );
    expect(writes, hasLength(1));
    expect(saved?.snapshot?['products']?.single['stock_unit'], 'kilogram');
  });

  test('other validator errors do not change the payload or retry', () async {
    firstError = {'code': '22023', 'message': 'Invalid plain-text field'};
    await expectLater(
      client.write(_account, snapshot('piece'), expectedRevision: _revision),
      throwsA(isA<PostgrestException>()),
    );
    expect(writes, hasLength(1));
  });

  test('older servers still accept updates with no depot notes', () async {
    firstError = _missingDepotNotesRpc;
    await client.write(
      _account,
      snapshot('piece'),
      expectedRevision: _revision,
    );
    expect(writes, hasLength(6));
    expect(writes.first['p_include_depot_notes'], isTrue);
    expect(writes.last, isNot(contains('p_include_depot_notes')));
    expect(writes.last['p_expected_revision'], _revision);
  });

  test('notes and explicit clears wait for the updated server', () async {
    for (final note in ['À côté de la porte', '']) {
      writes.clear();
      firstError = _missingDepotNotesRpc;
      final pending = {
        ...snapshot('piece'),
        'depots': [
          {'id': 'depot', 'name': 'Magasin', 'note': note},
        ],
      };
      await expectLater(
        client.write(_account, pending, expectedRevision: _revision),
        throwsA(isA<CloudSyncDepotNotesUpgradeRequired>()),
      );
      expect(writes, hasLength(5));
    }
  });

  test('retries without capture photo counts on an older server', () async {
    firstError = _missingCapturePhotoCountsRpc;
    final saved = await client.write(
      _account,
      snapshot('piece'),
      expectedRevision: _revision,
    );

    expect(writes, hasLength(2));
    expect(writes.first['p_include_capture_photo_counts'], isTrue);
    expect(writes.last, isNot(contains('p_include_capture_photo_counts')));
    expect(writes.last['p_include_operation_dates'], isTrue);
    expect(saved?.revision, 'new-revision');
  });
}
