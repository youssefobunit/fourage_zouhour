part of 'main.dart';

class _SyncConflict implements Exception {
  const _SyncConflict();
}

class _LegacySyncRequired implements Exception {
  const _LegacySyncRequired();
}

class _SyncAccountChanged implements Exception {
  const _SyncAccountChanged();
}

typedef _SyncRow = Map<String, Object?>;

typedef _WorkshopSyncState = ({
  String? account,
  String? revision,
  int generation,
  bool dirty,
  bool hasBaseline,
});

Future<_WorkshopSyncState> _workshopSyncState(DatabaseExecutor database) async {
  final rows = await database.rawQuery('''
    SELECT key, CASE WHEN key = 'cloud_sync_baseline' THEN '' ELSE value END AS value
    FROM app_settings WHERE key IN (
      'cloud_sync_account','cloud_sync_revision','cloud_sync_generation',
      'cloud_sync_dirty','cloud_sync_baseline'
    )
  ''');
  final settings = {
    for (final row in rows) row['key'] as String: row['value'] as String,
  };
  return (
    account: settings['cloud_sync_account'],
    revision: settings['cloud_sync_revision'],
    generation: int.tryParse(settings['cloud_sync_generation'] ?? '') ?? 0,
    dirty: settings['cloud_sync_dirty'] == 'true',
    hasBaseline: settings.containsKey('cloud_sync_baseline'),
  );
}

Future<void> _setWorkshopSyncSetting(
  DatabaseExecutor database,
  String key,
  String? value,
) async {
  if (value == null) {
    await database.delete('app_settings', where: 'key = ?', whereArgs: [key]);
  } else {
    await database.insert('app_settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

Future<SyncSnapshot> _readWorkshopRows(DatabaseExecutor database) async => {
  for (final table in AppDatabase._syncTables)
    table: await database.query(table),
};

SyncSnapshot _encodeWorkshopSnapshot(SyncSnapshot rows) => {
  for (final table in rows.entries)
    table.key: [
      for (final row in table.value) _encodeWorkshopRow(table.key, row),
    ],
};

_SyncRow _encodeWorkshopRow(String table, _SyncRow row) => {
  for (final field in row.entries)
    if (!(field.value == null &&
        ((field.key == 'operation_date' &&
                const {
                  'sales',
                  'stock_additions',
                  _consumptionTable,
                }.contains(table)) ||
            (table == 'depots' &&
                const {'note', 'depot_type'}.contains(field.key)) ||
            (table == 'products' &&
                const {
                  'production_input',
                  'production_output',
                  'catalog_type',
                  'note',
                }.contains(field.key)))))
      field.key: switch (field.value) {
        Uint8List bytes => base64Encode(compactImageForStorage(bytes)),
        String text when field.key == 'images' => compactImageListJson(text),
        final value => value,
      },
};

SyncSnapshot _decodeWorkshopSnapshot(SyncSnapshot snapshot) {
  if (AppDatabase._syncTables.any(
    (table) =>
        table != 'catalog_families' &&
        table != _consumptionTable &&
        !snapshot.containsKey(table),
  )) {
    throw const FormatException('La sauvegarde distante est incomplète.');
  }
  return {
    for (final table in AppDatabase._syncTables)
      table: [
        for (final row in snapshot[table] ?? const [])
          AppDatabase._cloudRowForDatabase(table, row),
      ],
  };
}

Future<void> _replaceWorkshopRows(
  Transaction transaction,
  SyncSnapshot rows,
) async {
  final batch = transaction.batch();
  for (final table in AppDatabase._syncTables.reversed) {
    batch.delete(table);
  }
  for (final table in rows.entries) {
    for (final row in table.value) {
      batch.insert(table.key, row);
    }
  }
  batch.insert('depots', const {
    'id': AppDatabase._generalDepotId,
    'name': 'Stock général',
    'image': null,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  await batch.commit(noResult: true);
}

SyncSnapshot _parseWorkshopBaseline(String encoded) => {
  for (final entry in (jsonDecode(encoded) as Map<String, dynamic>).entries)
    entry.key: [
      for (final row in entry.value as List)
        Map<String, Object?>.from(row as Map),
    ],
};

String _encodeWorkshopBaseline(SyncSnapshot snapshot) => jsonEncode(snapshot);

extension _AppDatabaseWorkshopSync on AppDatabase {
  Future<bool> _syncWorkshop({required bool importLegacy}) async {
    final client = cloudSync!;
    final account = client.accountId;
    if (account == null) return false;
    final storage = await _database;
    for (var attempt = 0; attempt < 3; attempt++) {
      final state = await _workshopSyncState(storage);
      final sameAccount = state.account == account;
      if (state.dirty && state.account != null && !sameAccount) {
        throw const _SyncAccountChanged();
      }
      final remote = await client.read(
        account,
        knownRevision: sameAccount && !state.dirty ? state.revision : null,
      );
      if (remote.unchanged && remote.revision != null) return false;
      if (remote.unchanged &&
          sameAccount &&
          !state.dirty &&
          state.hasBaseline &&
          state.revision == null) {
        return false;
      }
      if (!state.dirty) return _adoptSyncedWorkshop(account, state, remote);

      final captured = await storage.transaction((transaction) async {
        if (state != await _workshopSyncState(transaction)) return null;
        final baseline = state.hasBaseline
            ? (await transaction.query(
                    'app_settings',
                    columns: ['value'],
                    where: 'key = ?',
                    whereArgs: ['cloud_sync_baseline'],
                  )).single['value']
                  as String
            : null;
        return (rows: await _readWorkshopRows(transaction), baseline: baseline);
      });
      if (captured == null) continue;
      final local = await compute(_encodeWorkshopSnapshot, captured.rows);
      final published = remote.snapshot ?? _emptyWorkshopSnapshot();
      final tracked = captured.baseline;
      if (tracked == null &&
          (_workshopsEqual(local, published) ||
              !_hasLegacyWorkshopRecords(local))) {
        return _adoptSyncedWorkshop(account, state, remote);
      }
      if (tracked == null && !importLegacy) throw const _LegacySyncRequired();
      final merged = await compute(_mergeWorkshopInBackground, (
        baseline: tracked,
        local: local,
        remote: published,
      ));
      final encodedLocal = await compute(_encodeWorkshopBaseline, local);
      if (tracked == null) {
        // Keep a recoverable local copy before the first one-way import.
        await storage.insert('app_settings', {
          'key': 'cloud_sync_legacy_archive',
          'value': encodedLocal,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      if (_workshopsEqual(merged, published)) {
        return _adoptSyncedWorkshop(account, state, remote);
      }
      final saved = await client.write(
        account,
        merged,
        expectedRevision: remote.revision,
      );
      if (saved != null) {
        return _adoptSyncedWorkshop(
          account,
          state,
          saved,
          acknowledgedLocal: encodedLocal,
        );
      }
    }
    throw const _SyncConflict();
  }

  Future<bool> _adoptSyncedWorkshop(
    String account,
    _WorkshopSyncState expected,
    CloudWorkshop remote, {
    String? acknowledgedLocal,
  }) async {
    final rows = await compute(
      _decodeWorkshopSnapshot,
      remote.snapshot ?? _emptyWorkshopSnapshot(),
    );
    return (await _database).transaction((transaction) async {
      if (cloudSync?.accountId != account) return false;
      final current = await _workshopSyncState(transaction);
      if (current != expected) {
        if (acknowledgedLocal != null &&
            current.account == expected.account &&
            current.generation > expected.generation) {
          // An edit arrived while the upload was in flight. Use exactly the
          // acknowledged local rows as the base for the next reconciliation.
          await _setWorkshopSyncSetting(
            transaction,
            'cloud_sync_baseline',
            acknowledgedLocal,
          );
          await _setWorkshopSyncSetting(
            transaction,
            'cloud_sync_account',
            account,
          );
          await _setWorkshopSyncSetting(
            transaction,
            'cloud_sync_revision',
            null,
          );
        }
        return false;
      }
      await _replaceWorkshopRows(transaction, rows);
      final readBack = await _readWorkshopRows(transaction);
      final baseline = await compute(_serializeWorkshopRows, readBack);
      await _setWorkshopSyncSetting(
        transaction,
        'cloud_sync_baseline',
        baseline,
      );
      await _setWorkshopSyncSetting(transaction, 'cloud_sync_account', account);
      await _setWorkshopSyncSetting(
        transaction,
        'cloud_sync_revision',
        remote.revision,
      );
      await _setWorkshopSyncSetting(transaction, 'cloud_sync_dirty', 'false');
      return true;
    });
  }
}

String _serializeWorkshopRows(SyncSnapshot snapshot) =>
    _encodeWorkshopBaseline(_encodeWorkshopSnapshot(snapshot));

SyncSnapshot _emptyWorkshopSnapshot() => {
  for (final table in AppDatabase._syncTables) table: [],
};

bool _hasLegacyWorkshopRecords(SyncSnapshot local) => local.entries.any(
  (entry) => entry.value.any(
    (row) => entry.key != 'depots' || row['id'] != AppDatabase._generalDepotId,
  ),
);

SyncSnapshot _mergeWorkshopInBackground(
  ({String? baseline, SyncSnapshot local, SyncSnapshot remote}) input,
) {
  final baseline = input.baseline;
  return baseline == null
      ? _mergeLegacyAdditions(input.local, input.remote)
      : _mergeWorkshopChanges(
          _parseWorkshopBaseline(baseline),
          input.local,
          input.remote,
        );
}

bool _syncEqual(Object? left, Object? right) {
  if (left == right) return true;
  if (left is Map && right is Map) {
    final keys = {...left.keys, ...right.keys};
    return keys.every((key) => _syncEqual(left[key], right[key]));
  }
  if (left is List && right is List && left.length == right.length) {
    return left.indexed.every((item) => _syncEqual(item.$2, right[item.$1]));
  }
  return false;
}

Map<String, _SyncRow> _syncRows(List<_SyncRow>? rows) => {
  for (final row in rows ?? const <_SyncRow>[]) row['id'].toString(): row,
};

List<dynamic> _syncList(Object? value) => switch (value) {
  String text => jsonDecode(text) as List<dynamic>,
  List<dynamic> list => list,
  _ => const [],
};

Set<String> _syncIds(Object? value) => _syncList(value).cast<String>().toSet();

List<_SyncRow> _syncModels(Object? value) =>
    _syncList(value)
        .map((row) => Map<String, Object?>.from(row as Map))
        .toList();

/// Merge the edits since the last verified download into the current cloud
/// copy. When both sides changed the same field, the local device wins. This
/// keeps important edits (for example from the device used by Rkia) from
/// being blocked by a conflict notification.
SyncSnapshot _mergeWorkshopChanges(
  SyncSnapshot base,
  SyncSnapshot local,
  SyncSnapshot remote,
) => {
  for (final table in {...remote.keys, ...local.keys, ...base.keys})
    table: _mergeSyncRows(base[table], local[table], remote[table]),
};

bool _workshopsEqual(SyncSnapshot left, SyncSnapshot right) {
  return {...left.keys, ...right.keys}.every(
    (table) => _syncEqual(_syncRows(left[table]), _syncRows(right[table])),
  );
}

List<_SyncRow> _mergeSyncRows(
  List<_SyncRow>? base,
  List<_SyncRow>? local,
  List<_SyncRow>? remote,
) {
  final original = _syncRows(base);
  final pending = _syncRows(local);
  final published = _syncRows(remote);
  return [
    for (final id in {...published.keys, ...pending.keys, ...original.keys})
      ?_mergeSyncRow(original[id], pending[id], published[id]),
  ];
}

_SyncRow? _mergeSyncRow(_SyncRow? base, _SyncRow? local, _SyncRow? remote) {
  if (_syncEqual(local, base) || _syncEqual(local, remote)) return remote;
  if (_syncEqual(remote, base)) return local;
  // Deletions are also local changes: keep the local row when the remote side
  // changed or deleted the same row concurrently.
  if (local == null) return null;
  if (remote == null || base == null) return local;
  return {
    ...remote,
    for (final field in {...base.keys, ...local.keys})
      if (!_syncEqual(base[field], local[field]))
        field: _mergeSyncField(
          field,
          base[field],
          local[field],
          remote.containsKey(field) ? remote[field] : base[field],
        ),
  };
}

Object? _mergeSyncField(
  String field,
  Object? base,
  Object? local,
  Object? remote,
) {
  if (_syncEqual(local, base) || _syncEqual(local, remote)) return remote;
  if (_syncEqual(remote, base)) return local;
  if (field == 'product_ids' || field == 'category_ids') {
    final original = _syncIds(base);
    final pending = _syncIds(local);
    final published = _syncIds(remote);
    final merged = [
      ...published.difference(original.difference(pending)),
      ...pending.difference(original).difference(published),
    ];
    return local is String ? jsonEncode(merged) : merged;
  }
  if (field == 'families') {
    return jsonEncode(
      _mergeSyncRows(
        _syncModels(base),
        _syncModels(local),
        _syncModels(remote),
      ),
    );
  }
  // For scalar fields, prefer the local device when both sides changed it.
  return local;
}

/// Old Windows releases did not remember the common ancestor. Import only
/// explicitly approved, missing IDs. Existing server rows win on overlap.
SyncSnapshot _mergeLegacyAdditions(SyncSnapshot local, SyncSnapshot remote) {
  final merged = <String, List<_SyncRow>>{};
  final addedIds = <String, Set<String>>{};
  for (final table in {...remote.keys, ...local.keys}) {
    final published = _syncRows(remote[table]);
    final missing = _syncRows(local[table])
      ..removeWhere((id, _) => published.containsKey(id));
    merged[table] = [...published.values, ...missing.values];
    addedIds[table] = missing.keys.toSet();
  }
  final newProducts = addedIds['products'] ?? const <String>{};
  final localCategories = _syncRows(local['categories']);
  final oldCategories = _syncRows(remote['categories']);
  if (newProducts.isNotEmpty) {
    merged['categories'] = [
      for (final row in merged['categories'] ?? const <_SyncRow>[])
        _recoverCategory(row, localCategories, oldCategories, newProducts),
    ];
  }
  return merged;
}

_SyncRow _recoverCategory(
  _SyncRow serverRow,
  Map<String, _SyncRow> localCategories,
  Map<String, _SyncRow> oldCategories,
  Set<String> newProducts,
) {
  final id = serverRow['id'].toString();
  final local = localCategories[id];
  if (local == null || !oldCategories.containsKey(id)) return serverRow;
  final added = _syncIds(local['product_ids']).intersection(newProducts);
  if (added.isEmpty) return serverRow;
  final models = _syncRows(_syncModels(serverRow['families']));
  for (final model in _syncModels(local['families'])) {
    final members = _syncIds(model['product_ids']).intersection(added);
    if (members.isEmpty) continue;
    final modelId = model['id'].toString();
    final current = models[modelId];
    models[modelId] = {
      ...(current ?? model),
      'product_ids': {
        ..._syncIds(current?['product_ids']),
        ...members,
      }.toList(),
    };
  }
  return {
    ...serverRow,
    'product_ids': jsonEncode(
      {..._syncIds(serverRow['product_ids']), ...added}.toList(),
    ),
    'families': jsonEncode(models.values.toList()),
  };
}
