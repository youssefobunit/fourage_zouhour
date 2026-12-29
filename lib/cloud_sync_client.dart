import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

/// A complete, transport-neutral representation of the workshop's local data.
typedef SyncSnapshot = Map<String, List<Map<String, Object?>>>;

typedef CloudWorkshop = ({
  String? revision,
  SyncSnapshot? snapshot,
  bool unchanged,
});

typedef InventoryNotification = ({
  int id,
  bool productAdded,
  String product,
  int? quantity,
  String unit,
});

class CloudSyncAccessDenied implements Exception {
  const CloudSyncAccessDenied();
}

class CloudSyncStockUnitsUpgradeRequired implements Exception {
  const CloudSyncStockUnitsUpgradeRequired();
}

class CloudSyncDepotNotesUpgradeRequired implements Exception {
  const CloudSyncDepotNotesUpgradeRequired();
}

class CloudSyncDepotTypesUpgradeRequired implements Exception {
  const CloudSyncDepotTypesUpgradeRequired();
}

class CloudSyncOperationDatesUpgradeRequired implements Exception {
  const CloudSyncOperationDatesUpgradeRequired();
}

abstract interface class CloudSyncClient {
  String? get accountId;
  Future<CloudWorkshop> read(String account, {String? knownRevision});
  Future<CloudWorkshop?> write(
    String account,
    SyncSnapshot snapshot, {
    required String? expectedRevision,
  });
}

/// Stores the workshop snapshot in Supabase. Authentication and row-level
/// security are enforced by the database; this client never uses a service
/// role key in the mobile application.
class SupabaseCloudSyncClient implements CloudSyncClient {
  SupabaseCloudSyncClient(this._client);

  final SupabaseClient _client;

  @override
  String? get accountId => _client.auth.currentUser?.id;

  Future<void> submitOperationCapture({
    required String id,
    required String kind,
    required String title,
    required List<Uint8List> photos,
  }) async {
    await _client
        .rpc(
          'submit_forage_operation_capture',
          params: {
            'p_id': id,
            'p_kind': kind,
            'p_title': title,
            'p_photos': photos.map(base64Encode).toList(),
          },
        )
        .timeout(const Duration(seconds: 30));
  }

  Future<List<Map<String, dynamic>>> pendingOperationCaptures() async => [
    for (final row
        in await _client
                .rpc('list_forage_operation_captures')
                .timeout(const Duration(seconds: 15))
            as List)
      Map<String, dynamic>.from(row as Map),
  ];

  Future<List<Uint8List>> operationCapturePhotos(String id) async =>
      (await _client
                  .rpc(
                    'read_forage_operation_capture_photos',
                    params: {'p_id': id},
                  )
                  .timeout(const Duration(seconds: 15))
              as List)
          .cast<String>()
          .map(base64Decode)
          .toList();

  Future<void> completeOperationCapture(
    String id,
    String attempt,
    List<Map<String, Object?>> lines,
  ) async {
    await _client
        .rpc(
          'complete_forage_operation_capture',
          params: {'p_id': id, 'p_attempt': attempt, 'p_lines': lines},
        )
        .timeout(const Duration(seconds: 35));
  }

  Future<Map<String, dynamic>> scanPurchaseReceipt(Uint8List jpeg) async {
    final result = await _client.functions
        .invoke('scan-purchase-receipt', body: {'image': base64Encode(jpeg)})
        .timeout(const Duration(seconds: 55));
    return Map<String, dynamic>.from(result.data as Map);
  }

  Future<Map<String, dynamic>> readAccountingPayments({
    required bool paid,
    required int offset,
  }) async => Map<String, dynamic>.from(
    await _client.rpc(
      'get_forage_accounting_payments',
      params: {'p_paid': paid, 'p_offset': offset},
    ) as Map,
  );

  Future<void> saveAccountingPaymentStatus({
    required String kind,
    required String id,
    required int createdAt,
    required bool paid,
  }) async {
    await _client.rpc(
      'save_forage_accounting_payment_status',
      params: {
        'p_kind': kind,
        'p_id': id,
        'p_created_at': createdAt,
        'p_paid': paid,
      },
    );
  }

  Future<String> startPhonePhoto(
    String purpose, {
    required int limit,
    bool forReceipt = false,
  }) async =>
      await _client
              .rpc(
                forReceipt
                    ? 'start_forage_receipt_photo'
                    : limit == 1
                    ? 'start_forage_phone_photo'
                    : 'start_forage_phone_photo_batch',
                params: {
                  if (!forReceipt) 'p_purpose': purpose,
                  if (limit > 1) 'p_limit': limit,
                },
              )
              .timeout(const Duration(seconds: 12))
          as String;

  Future<String?> sendPhonePhoto(String id, [Uint8List? photo]) async =>
      await _client
              .rpc(
                'send_forage_phone_photo',
                params: {
                  'p_id': id,
                  'p_photo': photo == null ? null : base64Encode(photo),
                },
              )
              .timeout(const Duration(seconds: 12))
          as String?;

  Future<({String purpose, int limit, bool receiptScan})?> inspectPhonePhoto(
    String id,
  ) async {
    try {
      final result =
          await _client
                  .rpc(
                    'send_forage_phone_photo_batch',
                    params: {'p_id': id, 'p_photos': null},
                  )
                  .timeout(const Duration(seconds: 12))
              as Map?;
      return result == null
          ? null
          : (
              purpose: result['purpose'] as String,
              limit: result['limit'] as int,
              receiptScan: result['receipt_scan'] == true,
            );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
      final purpose = await sendPhonePhoto(id);
      return purpose == null
          ? null
          : (purpose: purpose, limit: 1, receiptScan: false);
    }
  }

  Future<bool> sendPhonePhotos(
    String id,
    List<Uint8List> photos, {
    required int limit,
  }) async {
    if (limit == 1) return await sendPhonePhoto(id, photos.single) != null;
    return await _client
            .rpc(
              'send_forage_phone_photo_batch',
              params: {
                'p_id': id,
                'p_photos': photos.map(base64Encode).toList(),
              },
            )
            .timeout(const Duration(seconds: 30)) !=
        null;
  }

  Future<({bool unavailable, List<Uint8List> photos})> readPhonePhoto(
    String id, {
    required int limit,
  }) async {
    final result =
        await _client
                .rpc(
                  limit == 1
                      ? 'read_forage_phone_photo'
                      : 'read_forage_phone_photo_batch',
                  params: {'p_id': id, if (limit == 1) 'p_close': false},
                )
                .timeout(const Duration(seconds: 15))
            as Map;
    final encoded =
        result['photos'] as List? ??
        [if (result['photo'] case final String photo) photo];
    return (
      unavailable: result['status'] == 'unavailable',
      photos: encoded.whereType<String>().map(base64Decode).toList(),
    );
  }

  Future<void> closePhonePhoto(String id) async {
    try {
      await _client
          .rpc('read_forage_phone_photo', params: {'p_id': id, 'p_close': true})
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      // The server also expires requests when the receiver disconnects.
    }
  }

  Future<Map<String, dynamic>> readProduction(
    String account,
    String? revision,
  ) async => Map<String, dynamic>.from(
    await _client.rpc(
      'read_forage_production',
      params: {'p_account': account, 'p_known_revision': revision},
    ) as Map,
  );

  Future<void> saveTubeLink({
    required String process,
    required String tubeId,
    required String? sheetId,
    required String? sourceId,
    required Map<String, int> sheetCounts,
  }) async {
    await _client.rpc(
      'save_forage_tube_link',
      params: {
        'p_process': process,
        'p_tube': tubeId,
        'p_sheet': sheetId,
        'p_source': sourceId,
        'p_counts': sheetCounts,
      },
    );
  }

  Future<void> saveRoulageTubeLinks({
    required String sheetId,
    required String sourceId,
    required Map<String, Map<String, int>> tubeCounts,
    required Map<String, String> expectedRevisions,
  }) async {
    await _client.rpc(
      'save_forage_roulage_tube_links',
      params: {
        'p_sheet': sheetId,
        'p_source': sourceId,
        'p_tubes': tubeCounts,
        'p_expected': expectedRevisions,
      },
    );
  }

  Future<void> saveRoulageWasteDepot(String depotId) async {
    await _client.rpc(
      'save_forage_roulage_waste_depot',
      params: {'p_depot': depotId},
    );
  }

  Future<void> recordTubeProduction({
    required String id,
    required String machineId,
    required String linkRevision,
    required String montageId,
    required int tubes,
    required int scrap,
  }) async {
    await _client.rpc(
      'record_forage_tube_production',
      params: {
        'p_id': id,
        'p_machine': machineId,
        'p_link_revision': linkRevision,
        'p_montage': montageId,
        'p_tubes': tubes,
        'p_scrap': scrap,
      },
    );
  }

  Future<void> changeProductionOrder(
    String id,
    String action,
    Map<String, Object?> values,
  ) async {
    await _client.rpc(
      'change_forage_production_order',
      params: {'p_id': id, 'p_action': action, 'p_values': values},
    );
  }

  Future<void> saveProductionMachine(Map<String, Object?> values) async {
    await _client.rpc(
      'save_forage_order_machine',
      // Keep the RPC signature understood by installed versions of the app.
      params: {...values, 'p_responsible': null},
    );
  }

  Future<void> saveProductionCategories(
    String process,
    Set<String> inputCategoryIds,
    Set<String> outputCategoryIds,
  ) async {
    await _client.rpc(
      'save_forage_production_categories',
      params: {
        'p_process': process,
        'p_input_category_ids': inputCategoryIds.toList(),
        'p_output_category_ids': outputCategoryIds.toList(),
      },
    );
  }

  Future<void> saveProductionTeam(String id, String name, double rate) async {
    await _client.rpc(
      'save_forage_production_team',
      params: {'p_id': id, 'p_name': name, 'p_rate': rate},
    );
  }

  Future<void> archiveProductionTeam(String id) async {
    await _client.rpc('archive_forage_production_team', params: {'p_id': id});
  }

  Future<void> archiveProductionMachine(String id) async {
    await _client.rpc('archive_forage_order_machine', params: {'p_id': id});
  }

  Future<void> payProductionTeam(
    String id,
    String team,
    double amount,
    double rate,
  ) async {
    await _client.rpc(
      'record_forage_team_payment_at_rate',
      params: {'p_id': id, 'p_team': team, 'p_amount': amount, 'p_rate': rate},
    );
  }

  Future<Map<String, dynamic>> readTeamPayroll() async =>
      Map<String, dynamic>.from(
        await _client.rpc('read_forage_team_payroll') as Map,
      );

  Future<List<Uint8List>> readProductionPhotos(String id) async {
    final photos = await _client.rpc(
      'read_forage_production_photos',
      params: {'p_id': id},
    ) as Map;
    return [
      for (final photo in photos.values.whereType<String>())
        base64Decode(photo),
    ];
  }

  Future<({int cursor, List<InventoryNotification> events})>
  readInventoryNotifications(String account, {required int? afterId}) async {
    final result = await _client.rpc(
      'read_forage_inventory_notifications',
      params: {'p_account': account, 'p_after_id': afterId},
    ) as Map;
    return (
      cursor: result['cursor'] as int,
      events: [
        for (final event in result['events'] as List)
          (
            id: event['id'] as int,
            productAdded: event['kind'] == 'product_added',
            product: event['product_name'] as String,
            quantity: event['quantity'] as int?,
            unit: event['unit'] as String,
          ),
      ],
    );
  }

  Future<Map<String, Object?>> recordStockConsumption({
    required String id,
    required String productId,
    required String depotId,
    String? machineId,
    String? beneficiary,
    String? operationDate,
    required int pieces,
    required List<String> photos,
  }) async {
    final response = await _client
        .rpc(
          'record_forage_stock_consumption',
          params: {
            'p_id': id,
            'p_product': productId,
            'p_depot': depotId,
            'p_machine': machineId,
            if (operationDate != null) ...{
              'p_beneficiary': beneficiary,
              'p_operation_date': operationDate,
            } else
              'p_beneficiary': ?beneficiary,
            'p_pieces': pieces,
            'p_photos': photos,
          },
        )
        .timeout(const Duration(seconds: 30));
    return Map<String, Object?>.from(response as Map);
  }

  Future<List<Uint8List>> loadStockConsumptionPhotos(String id) async {
    final photos = await _client.rpc(
      'get_forage_stock_consumption_photos',
      params: {'p_id': id},
    );
    return (photos as List).cast<String>().map(base64Decode).toList();
  }

  Future<Map<String, dynamic>?> validationDraft(String table, String id) async {
    final params = {'p_table': table, 'p_id': id};
    if (table == 'sales' || table == 'stock_additions') {
      try {
        final result = await _client.rpc(
          'get_forage_validation_draft_with_dates',
          params: params,
        );
        return result == null ? null : Map<String, dynamic>.from(result as Map);
      } on PostgrestException catch (error) {
        if (error.code != 'PGRST202') rethrow;
      }
    }
    final result = await _client.rpc(
      'get_forage_validation_draft',
      params: params,
    );
    return result == null ? null : Map<String, dynamic>.from(result as Map);
  }

  Future<Map<String, dynamic>> saveValidationDraft({
    required String table,
    required String id,
    required String revision,
    required Map<String, Object?> changes,
    required List<int> removedPhotos,
    required List<String> addedPhotos,
  }) async {
    final params = {
      'p_table': table,
      'p_id': id,
      'p_revision': revision,
      'p_changes': changes,
      'p_removed_photos': removedPhotos,
      'p_added_photos': addedPhotos,
    };
    if (table == 'sales' || table == 'stock_additions') {
      try {
        final result = await _client.rpc(
          'edit_forage_validation_draft_with_dates',
          params: params,
        );
        return Map<String, dynamic>.from(result as Map);
      } on PostgrestException catch (error) {
        if (error.code != 'PGRST202' || changes.containsKey('operation_date')) {
          rethrow;
        }
      }
    }
    final result = await _client.rpc(
      'edit_forage_validation_draft',
      params: params,
    );
    return Map<String, dynamic>.from(result as Map);
  }

  Future<List<Uint8List>> loadTransactionPhotos({
    required bool sale,
    required String id,
  }) async {
    final photos = await _client.rpc(
      'get_forage_transaction_photos',
      params: {'p_sale': sale, 'p_id': id},
    );
    return (photos as List).cast<String>().map(base64Decode).toList();
  }

  @override
  Future<CloudWorkshop> read(String account, {String? knownRevision}) async {
    try {
      return _parseWorkshop(
        await _syncRpc('read_forage_sync', {
          'p_account': account,
          'p_known_revision': knownRevision,
        }),
      );
    } on PostgrestException catch (error) {
      if (error.code == '42501') throw const CloudSyncAccessDenied();
      rethrow;
    }
  }

  @override
  Future<CloudWorkshop?> write(
    String account,
    SyncSnapshot snapshot, {
    required String? expectedRevision,
  }) async {
    final SyncSnapshot payload = {...snapshot}..remove('stock_consumptions');
    try {
      return await _writeSnapshot(account, expectedRevision, payload);
    } on PostgrestException catch (error) {
      if (error.code != '22023' ||
          error.message != 'Unknown field stock_unit') {
        rethrow;
      }
      final products = payload['products'];
      if (products == null ||
          !products.any((product) => product.containsKey('stock_unit'))) {
        rethrow;
      }
      // Older servers already interpret an omitted unit as pieces. Keep all
      // pending edits when omitting the field would change a product's unit.
      if (products.any(
        (product) =>
            product.containsKey('stock_unit') &&
            product['stock_unit'] != 'piece',
      )) {
        throw const CloudSyncStockUnitsUpgradeRequired();
      }
      payload['products'] = [
        for (final product in products)
          Map<String, Object?>.of(product)..remove('stock_unit'),
      ];
      // The same revision check still protects this retry from concurrent writes.
      return _writeSnapshot(account, expectedRevision, payload);
    }
  }

  Future<CloudWorkshop?> _writeSnapshot(
    String account,
    String? expectedRevision,
    SyncSnapshot payload,
  ) async {
    final response = await _syncRpc(
      'write_forage_sync',
      {
        'p_account': account,
        'p_expected_revision': expectedRevision,
        'p_snapshot': payload,
      },
      needsDepotNotes:
          payload['depots']?.any((depot) => depot['note'] is String) ?? false,
      needsDepotTypes:
          payload['depots']?.any((depot) => depot['depot_type'] is String) ??
          false,
      needsOperationDates: const ['sales', 'stock_additions'].any(
        (table) =>
            payload[table]?.any((row) => row['operation_date'] is String) ??
            false,
      ),
    );
    return response == null ? null : _parseWorkshop(response);
  }

  Future<dynamic> _syncRpc(
    String name,
    Map<String, dynamic> params, {
    bool needsDepotNotes = false,
    bool needsDepotTypes = false,
    bool needsOperationDates = false,
  }) async {
    try {
      return await _client.rpc(
        name,
        params: {
          ...params,
          'p_include_depot_notes': true,
          'p_include_consumption_beneficiaries': true,
          'p_include_depot_types': true,
          'p_include_operation_dates': true,
          'p_include_capture_photo_counts': true,
        },
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
    }
    try {
      return await _client.rpc(
        name,
        params: {
          ...params,
          'p_include_depot_notes': true,
          'p_include_consumption_beneficiaries': true,
          'p_include_depot_types': true,
          'p_include_operation_dates': true,
        },
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
      if (needsOperationDates) {
        throw const CloudSyncOperationDatesUpgradeRequired();
      }
    }
    try {
      return await _client.rpc(
        name,
        params: {
          ...params,
          'p_include_depot_notes': true,
          'p_include_consumption_beneficiaries': true,
          'p_include_depot_types': true,
        },
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
      if (needsDepotTypes) throw const CloudSyncDepotTypesUpgradeRequired();
    }
    try {
      return await _client.rpc(
        name,
        params: {
          ...params,
          'p_include_depot_notes': true,
          'p_include_consumption_beneficiaries': true,
        },
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
    }
    try {
      return await _client.rpc(
        name,
        params: {...params, 'p_include_depot_notes': true},
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
      if (needsDepotNotes) throw const CloudSyncDepotNotesUpgradeRequired();
      return await _client.rpc(name, params: params);
    }
  }

  CloudWorkshop _parseWorkshop(Object? response) {
    if (response is! Map) {
      throw const FormatException('Réponse serveur invalide.');
    }
    final revision = response['revision'] as String?;
    if (response['unchanged'] == true) {
      return (revision: revision, snapshot: null, unchanged: true);
    }
    final snapshot = response['snapshot'];
    if (snapshot is! Map) {
      throw const FormatException('Réponse serveur invalide.');
    }

    final result = <String, List<Map<String, Object?>>>{};
    for (final entry in snapshot.entries) {
      if (entry.value is! List) {
        throw const FormatException(
          'La synchronisation distante est invalide.',
        );
      }
      result[entry.key.toString()] = (entry.value as List).map((rawRow) {
        if (rawRow is! Map) {
          throw const FormatException(
            'La synchronisation distante est invalide.',
          );
        }
        return Map<String, Object?>.fromEntries(
          rawRow.entries.map(
            (field) => MapEntry(field.key.toString(), field.value),
          ),
        );
      }).toList();
    }
    return (revision: revision, snapshot: result, unchanged: false);
  }
}
