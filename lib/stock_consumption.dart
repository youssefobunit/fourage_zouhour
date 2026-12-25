part of 'main.dart';

class StockConsumption {
  StockConsumption.fromRow(Map<String, Object?> row)
    : id = row['id'] as String,
      productId = row['product_id'] as String,
      productName = row['product_name'] as String,
      depotId = row['depot_id'] as String,
      depotName = row['depot_name'] as String,
      machineId = (row['machine_id'] as String?)?.trim().isNotEmpty == true
          ? (row['machine_id'] as String).trim()
          : null,
      machineName = (row['machine_name'] as String?)?.trim().isNotEmpty == true
          ? (row['machine_name'] as String).trim()
          : null,
      beneficiary = row['beneficiary'] as String?,
      actorId = row['actor_id'] as String,
      actorName = row['actor_name'] as String,
      pieces = row['pieces'] as int,
      unit = InventoryUnit.values.byName(row['unit'] as String),
      createdAt = DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      operationDate = _operationDateFromRow(row),
      photoCount = row['photo_count'] as int,
      images = AppDatabase._imagesFromJson(row['images'] as String);

  final String id, productId, productName, depotId, depotName;
  final String? machineId, machineName;
  final String? beneficiary;
  final String actorId, actorName;
  final int pieces, photoCount;
  final InventoryUnit unit;
  final DateTime createdAt;
  final DateTime? operationDate;
  final List<Uint8List> images;

  String get quantityLabel => '$pieces ${unit.shortLabel}';
  String get reference => 'CON-${id.substring(0, 8).toUpperCase()}';
  String get destinationLabel => beneficiary != null
      ? 'Bénéficiaire : $beneficiary'
      : machineName ?? 'Sans machine';

  Map<String, dynamic> get _localAudit => {
    'occurred_at': createdAt.toUtc().toIso8601String(),
    'actor_id': actorId,
    'event': 'stock_consumption',
    'target': reference,
    'details': {
      'actor_name': actorName,
      'local': true,
      if (beneficiary != null) 'beneficiary': beneficiary,
      if (operationDate != null)
        'operation_date': _operationDateValue(operationDate),
      'record':
          '$productName · $quantityLabel · $depotName → $destinationLabel · $photoCount photo(s)',
    },
  };
}

const _consumptionTable = 'stock_consumptions';
const _consumptionPhotoLimit = 4;
const _beneficiaryNameLimit = 80;
const _consumptionIcon = PhosphorIconsRegular.wrench;

bool _validBeneficiary(String value) =>
    value.isNotEmpty &&
    value.runes.length <= _beneficiaryNameLimit &&
    !RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]').hasMatch(value);

Future<void> _makeStockConsumptionMachineOptional(
  DatabaseExecutor database,
) async {
  await database.execute(
    'ALTER TABLE stock_consumptions RENAME TO stock_consumptions_v40',
  );
  await _createStockConsumptions(database);
  await database.execute('''
    INSERT INTO stock_consumptions
      (id, product_id, product_name, depot_id, depot_name, machine_id, machine_name,
       actor_id, actor_name, pieces, unit, created_at, photo_count, images)
    SELECT id, product_id, product_name, depot_id, depot_name, machine_id, machine_name,
       actor_id, actor_name, pieces, unit, created_at, photo_count, images
    FROM stock_consumptions_v40
  ''');
  await database.execute('DROP TABLE stock_consumptions_v40');
}

Future<void> _createStockConsumptions(DatabaseExecutor database) =>
    database.execute('''
  CREATE TABLE IF NOT EXISTS stock_consumptions (
    id TEXT PRIMARY KEY, product_id TEXT NOT NULL, product_name TEXT NOT NULL,
    depot_id TEXT NOT NULL, depot_name TEXT NOT NULL,
    machine_id TEXT, machine_name TEXT,
    beneficiary TEXT,
    actor_id TEXT NOT NULL, actor_name TEXT NOT NULL,
    pieces INTEGER NOT NULL CHECK (pieces > 0), unit TEXT NOT NULL,
    created_at INTEGER NOT NULL, operation_date TEXT,
    photo_count INTEGER NOT NULL CHECK (photo_count BETWEEN 1 AND 10),
    images TEXT NOT NULL
  )
''');

Future<void> _expandStockConsumptionPhotoLimit(
  DatabaseExecutor database,
) async {
  const columns =
      'id, product_id, product_name, depot_id, depot_name, machine_id, '
      'machine_name, beneficiary, actor_id, actor_name, pieces, unit, '
      'created_at, operation_date, photo_count, images';
  await database.execute(
    'ALTER TABLE stock_consumptions RENAME TO stock_consumptions_v48',
  );
  await _createStockConsumptions(database);
  await database.execute(
    'INSERT INTO stock_consumptions ($columns) '
    'SELECT $columns FROM stock_consumptions_v48',
  );
  await database.execute('DROP TABLE stock_consumptions_v48');
}

extension StockConsumptionDatabase on AppDatabase {
  Future<StockConsumption> recordStockConsumption({
    required String id,
    required AppUser actor,
    required String productId,
    required String depotId,
    String? machineId,
    String? beneficiary,
    DateTime? operationDate,
    required int pieces,
    required List<Uint8List> photos,
  }) async {
    if (!actor.canLogIn ||
        actor.effectiveRole == UserRole.visitor ||
        !actor.canAccess(AppPage.stock) ||
        !actor.canWritePage(AppPage.stock)) {
      throw StateError('Vous n’avez pas le droit de sortir du stock.');
    }
    final recipient = beneficiary?.trim();
    if (recipient != null &&
        (machineId != null || !_validBeneficiary(recipient))) {
      throw StateError(
        'Choisissez une machine ou saisissez un bénéficiaire valide.',
      );
    }
    if (pieces <= 0 ||
        pieces > 2147483647 ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
        photos.isEmpty ||
        photos.length > _consumptionPhotoLimit ||
        photos.any((photo) => photo.isEmpty || photo.length > 120 * 1024)) {
      throw StateError(
        'Une quantité valide et 1 à 4 photos sont obligatoires.',
      );
    }
    final encoded = photos.map(base64Encode).toList();
    final operationDay = _operationDateValue(operationDate);
    final sync = cloudSync;
    if (sync is SupabaseCloudSyncClient) {
      if (sync.accountId != actor.id) {
        throw StateError(
          'Reconnectez-vous avant d’enregistrer la consommation.',
        );
      }
      return StockConsumption.fromRow(
        await sync.recordStockConsumption(
          id: id,
          productId: productId,
          depotId: depotId,
          machineId: machineId,
          beneficiary: recipient,
          operationDate: operationDay,
          pieces: pieces,
          photos: encoded,
        ),
      );
    }
    if (sync != null) {
      throw StateError('Synchronisation des consommations indisponible.');
    }

    return (await _database).transaction((transaction) async {
      final existing = await transaction.query(
        _consumptionTable,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (existing.isNotEmpty) {
        final item = StockConsumption.fromRow(existing.single);
        if (item.actorId == actor.id &&
            item.productId == productId &&
            item.depotId == depotId &&
            item.machineId == machineId &&
            item.beneficiary == recipient &&
            existing.single['operation_date'] == operationDay &&
            item.pieces == pieces &&
            existing.single['images'] == jsonEncode(encoded)) {
          return item;
        }
        throw StateError('Cette référence de consommation est déjà utilisée.');
      }
      final data = await _loadWorkshop(transaction);
      final product = data.products
          .where((item) => item.id == productId)
          .firstOrNull;
      final machine = machineId == null
          ? null
          : data.machines
                .where((item) => item.id == machineId && !item.temporary)
                .firstOrNull;
      final depot = data.depots.where((item) => item.id == depotId).firstOrNull;
      if (product == null ||
          depot == null ||
          (machineId != null && machine == null)) {
        throw StateError('Le produit ou le dépôt est indisponible.');
      }
      final inventory = DashboardInventory(
        products: data.products,
        depots: data.depots,
        machines: data.machines,
        operations: data.operations,
        additions: data.stockAdditions,
        sales: data.sales,
        returns: data.saleReturns,
        transfers: data.stockTransfers,
        consumptions: data.stockConsumptions,
      );
      var available = product.initialDepotId == depot.id
          ? product.initialStock
          : 0;
      for (final movement in inventory._movements) {
        if (movement.productId != product.id) continue;
        if (movement.depotId == depot.id) available += movement.quantity;
        if (movement.fromDepot == depot.id) available -= movement.quantity;
      }
      if (pieces > available) {
        throw StateError(
          'La quantité dépasse le stock disponible dans ce dépôt.',
        );
      }
      final row = <String, Object?>{
        'id': id,
        'product_id': product.id,
        'product_name': product.name,
        'depot_id': depot.id,
        'depot_name': depot.name,
        'machine_id': machine?.id,
        'machine_name': machine?.name,
        'beneficiary': recipient,
        'actor_id': actor.id,
        'actor_name': actor.fullName,
        'pieces': pieces,
        'unit':
            (product.hoseManagedByMeter
                    ? InventoryUnit.meter
                    : product.isOther
                    ? product.stockUnit
                    : InventoryUnit.piece)
                .name,
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'operation_date': operationDay,
        'photo_count': photos.length,
        'images': jsonEncode(encoded),
      };
      await transaction.insert(_consumptionTable, row);
      return StockConsumption.fromRow(row);
    });
  }
}

typedef _ConsumptionInput = ({
  String id,
  String productId,
  String depotId,
  String? machineId,
  String? beneficiary,
  DateTime operationDate,
  int pieces,
  List<Uint8List> photos,
});

class _StockConsumptionForm extends StatefulWidget {
  const _StockConsumptionForm({
    required this.products,
    required this.depots,
    required this.machines,
    required this.beneficiaryNames,
    required this.actor,
    required this.available,
    required this.onSave,
    this.capture,
  });

  final List<Product> products;
  final List<Depot> depots;
  final List<FactoryMachine> machines;
  final List<String> beneficiaryNames;
  final AppUser actor;
  final int Function(String, String) available;
  final Future<void> Function(_ConsumptionInput) onSave;
  final _CapturedOperation? capture;

  @override
  State<_StockConsumptionForm> createState() => _StockConsumptionFormState();
}

class _StockConsumptionFormState extends State<_StockConsumptionForm> {
  final quantity = TextEditingController();
  final beneficiary = TextEditingController();
  final beneficiaryFocus = FocusNode();
  final photos = <Uint8List>[];
  final random = Random.secure();
  late final String id = List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  String? productId;
  String? depotId;
  String? machineId;
  DateTime? operationDate;
  late bool forMachine = widget.machines.isNotEmpty;
  bool saving = false;
  bool pickingPhoto = false;

  @override
  void dispose() {
    quantity.dispose();
    beneficiary.dispose();
    beneficiaryFocus.dispose();
    super.dispose();
  }

  Future<void> addPhoto() async {
    if (pickingPhoto || saving || photos.length >= _consumptionPhotoLimit) {
      return;
    }
    setState(() => pickingPhoto = true);
    try {
      final source = await _chooseWorkshopPhotoSource(context);
      if (!mounted || source == null) return;
      final photo = await _pickWorkshopPhoto(context, source);
      if (mounted && photo != null) setState(() => photos.add(photo));
    } finally {
      if (mounted) setState(() => pickingPhoto = false);
    }
  }

  Future<void> save() async {
    if (saving || pickingPhoto) return;
    final date = operationDate;
    if (date == null) {
      return message(context, 'Choisissez la date de la consommation.');
    }
    final pieces = int.tryParse(quantity.text.trim());
    if (productId == null || depotId == null || pieces == null || pieces <= 0) {
      return message(
        context,
        'Choisissez le produit, le dépôt et la quantité.',
      );
    }
    final recipient = forMachine ? null : beneficiary.text.trim();
    if (forMachine ? machineId == null : !_validBeneficiary(recipient!)) {
      return message(
        context,
        forMachine
            ? 'Choisissez la machine destinataire.'
            : 'Saisissez le nom du bénéficiaire (80 caractères maximum).',
      );
    }
    if (photos.isEmpty && widget.capture == null) {
      return message(context, 'Ajoutez au moins une photo.');
    }
    if (pieces > widget.available(productId!, depotId!)) {
      return message(
        context,
        'La quantité dépasse le stock disponible dans ce dépôt.',
      );
    }
    setState(() => saving = true);
    try {
      await widget.onSave((
        id: id,
        productId: productId!,
        depotId: depotId!,
        machineId: forMachine ? machineId : null,
        beneficiary: recipient,
        operationDate: date,
        pieces: pieces,
        photos: List.unmodifiable(photos),
      ));
      if (mounted) Navigator.pop(context, true);
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    } on PostgrestException catch (error) {
      if (!mounted) return;
      message(context, switch (error.code) {
        'PGRST202' ||
        '42883' => 'La synchronisation des consommations doit être activée.',
        '23514' =>
          'Le stock disponible a changé. Synchronisez le stock et réessayez.',
        '42501' => 'Vous n’avez pas le droit de sortir du stock.',
        '22023' =>
          'Vérifiez le produit, le dépôt, le destinataire et les photos.',
        _ => 'Consommation indisponible. Vérifiez la connexion et réessayez.',
      });
    } catch (_) {
      if (mounted) message(context, 'Enregistrement impossible. Réessayez.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.products
        .where((item) => item.id == productId)
        .firstOrNull;
    final depotChoices = <String, String>{};
    if (product != null) {
      for (final depot in widget.depots) {
        final stock = widget.available(product.id, depot.id);
        if (stock > 0) {
          depotChoices[depot.id] =
              '${depot.name} · ${productQuantityLabel(product, stock)}';
        }
      }
    }
    return PopScope(
      canPop: !saving,
      child: FormShell(
        title: 'Consommation interne',
        icon: _consumptionIcon,
        subtitle: 'Sortie de stock pour une machine ou un bénéficiaire.',
        child: IgnorePointer(
          ignoring: saving,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 13,
            children: [
              if (widget.capture case final capture?)
                _OperationCapturePreview(capture),
              Text('Enregistré par ${widget.actor.fullName}'),
              _OperationDateField(
                label: 'Date de la consommation',
                date: operationDate,
                onChanged: (date) => setState(() => operationDate = date),
              ),
              SearchChoiceField(
                label: 'Produit *',
                options: _choices(
                  widget.products,
                  (item) => item.id,
                  (item) => item.name,
                ),
                selected: {?productId},
                onChanged: (selected) => setState(() {
                  productId = selected.firstOrNull;
                  depotId = null;
                }),
              ),
              if (product != null)
                SearchChoiceField(
                  label: 'Dépôt de sortie *',
                  options: depotChoices,
                  selected: {?depotId},
                  onChanged: (selected) =>
                      setState(() => depotId = selected.firstOrNull),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: true,
                      label: const Text('Machine'),
                      enabled: widget.machines.isNotEmpty,
                    ),
                    const ButtonSegment(
                      value: false,
                      label: Text('Bénéficiaire'),
                    ),
                  ],
                  selected: {forMachine},
                  onSelectionChanged: (choice) =>
                      setState(() => forMachine = choice.single),
                ),
              ),
              if (forMachine)
                SearchChoiceField(
                  label: 'Machine *',
                  options: _choices(
                    widget.machines,
                    (item) => item.id,
                    (item) => item.name,
                  ),
                  selected: {?machineId},
                  onChanged: (selected) =>
                      setState(() => machineId = selected.firstOrNull),
                )
              else
                Autocomplete<String>(
                  textEditingController: beneficiary,
                  focusNode: beneficiaryFocus,
                  optionsBuilder: (value) {
                    final query = _searchKey(value.text);
                    if (query.isEmpty) return const [];
                    return widget.beneficiaryNames
                        .where((name) => _searchKey(name).contains(query))
                        .take(8);
                  },
                  fieldViewBuilder: (_, controller, focusNode, onSubmitted) =>
                      TextField(
                        controller: controller,
                        focusNode: focusNode,
                        maxLength: _beneficiaryNameLimit,
                        textCapitalization: TextCapitalization.words,
                        onSubmitted: (_) => onSubmitted(),
                        decoration: const InputDecoration(
                          labelText: 'Nom du bénéficiaire *',
                        ),
                      ),
                ),
              TextField(
                controller: quantity,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                decoration: InputDecoration(
                  labelText: product?.isOther == true
                      ? 'Quantité (${product!.stockUnit.shortLabel}) *'
                      : product?.hoseManagedByMeter == true
                      ? 'Quantité (m) *'
                      : 'Quantité (pièces) *',
                ),
              ),
              if (widget.capture == null)
                MultiImageInput(
                  images: photos,
                  label:
                      'Photos obligatoires (${photos.length}/$_consumptionPhotoLimit)',
                  onTap: pickingPhoto || photos.length >= _consumptionPhotoLimit
                      ? null
                      : addPhoto,
                  onRemove: (index) => setState(() => photos.removeAt(index)),
                ),
              FilledButton.icon(
                onPressed: saving || pickingPhoto ? null : save,
                icon: const Icon(_consumptionIcon),
                label: Text(
                  saving ? 'Enregistrement…' : 'Enregistrer la consommation',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StockConsumptionHistory extends StatelessWidget {
  const _StockConsumptionHistory({
    required this.items,
    required this.loadPhotos,
  });
  final List<StockConsumption> items;
  final Future<List<Uint8List>> Function(StockConsumption)? loadPhotos;

  @override
  Widget build(BuildContext context) => FormShell(
    title: 'Consommations internes',
    icon: _consumptionIcon,
    child: items.isEmpty
        ? const Empty(
            icon: _consumptionIcon,
            title: 'Aucune consommation',
            detail: 'Les sorties internes enregistrées apparaîtront ici.',
          )
        : Column(
            children: [
              for (final item in items)
                ListTile(
                  leading: const Icon(_consumptionIcon),
                  title: Text('${item.productName} · −${item.quantityLabel}'),
                  subtitle: Text(
                    '${item.depotName} → ${item.destinationLabel}\n'
                    '${item.actorName}\n'
                    '${_transactionDatesText('Date de consommation', item.operationDate, item.createdAt)}\n'
                    '${item.reference} · ${item.photoCount} photo(s)',
                  ),
                  trailing: loadPhotos != null
                      ? IconButton(
                          tooltip: 'Voir les photos jointes',
                          icon: const Icon(PhosphorIconsRegular.images),
                          onPressed: () => _showTransactionPhotos(
                            context,
                            loadPhotos!(item),
                          ),
                        )
                      : null,
                ),
            ],
          ),
  );
}
