part of 'main.dart';

class WorkshopNotifications extends ChangeNotifier {
  WorkshopNotifications(this._database, this._user);

  final AppDatabase _database;
  final AppUser _user;
  String get _enabledKey => 'notifications_enabled_${_user.id}';
  String get _cursorKey => 'inventory_notification_cursor_${_user.id}';

  bool? _enabled;
  bool _saving = false;
  bool _polling = false;
  bool _disposed = false;
  int _settingsVersion = 0;

  bool get enabled => !_disposed && _enabled == true;
  bool get canChange => !_disposed && !_saving && _enabled != null;

  Future<String?> _setting(DatabaseExecutor storage, String key) async {
    final rows = await storage.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.firstOrNull?['value'] as String?;
  }

  Future<void> load() async {
    try {
      final value = await _setting(await _database._database, _enabledKey);
      _enabled = value != 'false';
    } catch (_) {
      _enabled = false;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    if (!canChange || value == _enabled) return;
    final previous = _enabled;
    _settingsVersion++;
    _enabled = value;
    _saving = true;
    notifyListeners();
    try {
      final storage = await _database._database;
      await storage.transaction((transaction) async {
        await _setWorkshopSyncSetting(
          transaction,
          _enabledKey,
          value.toString(),
        );
        // Start at the current feed position after a muted period.
        if (value) await _setWorkshopSyncSetting(transaction, _cursorKey, null);
      });
      if (!value) await AppNotifications.cancelAll();
    } catch (_) {
      _enabled = previous;
      rethrow;
    } finally {
      _saving = false;
      if (!_disposed) notifyListeners();
    }
    if (enabled) unawaited(poll());
  }

  Future<void> show({required String title, required String body}) async {
    if (enabled && !_saving) {
      await AppNotifications.show(title: title, body: body);
    }
  }

  Future<void> poll() async {
    final cloud = _database.cloudSync;
    if (!enabled ||
        _saving ||
        _polling ||
        cloud is! SupabaseCloudSyncClient ||
        cloud.accountId != _user.id ||
        !_user.canLogIn ||
        !(_user.canAccess(AppPage.stock) ||
            _user.canAccess(AppPage.products))) {
      return;
    }
    final version = _settingsVersion;
    bool canDeliver() =>
        enabled &&
        !_saving &&
        version == _settingsVersion &&
        cloud.accountId == _user.id;

    _polling = true;
    try {
      final storage = await _database._database;
      final cursor = int.tryParse(await _setting(storage, _cursorKey) ?? '');
      final batch = await cloud
          .readInventoryNotifications(_user.id, afterId: cursor)
          .timeout(const Duration(seconds: 10));
      if (!canDeliver()) return;
      if (batch.events.isEmpty && batch.cursor != cursor) {
        await _setWorkshopSyncSetting(storage, _cursorKey, '${batch.cursor}');
      }
      for (final event in batch.events) {
        if (!canDeliver()) return;
        final unit =
            InventoryUnit.values
                .where((unit) => unit.name == event.unit)
                .firstOrNull ??
            InventoryUnit.piece;
        final quantity = event.quantity;
        await show(
          title: event.productAdded ? 'Nouveau produit' : 'Stock augmenté',
          body: quantity == null
              ? event.product
              : '${event.product} · +${formatQuantity(quantity.toDouble(), unit)}',
        );
        if (!canDeliver()) return;
        await _setWorkshopSyncSetting(storage, _cursorKey, '${event.id}');
      }
    } catch (_) {
      // A disconnected device retries from its last position on the next poll.
    } finally {
      _polling = false;
      if (version != _settingsVersion && enabled) unawaited(poll());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
