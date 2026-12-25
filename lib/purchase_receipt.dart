part of 'main.dart';

const _purchaseLineLimit = 10;

typedef ReceiptPhoto = ({Uint8List jpeg, Uint8List attachment});

ReceiptPhoto prepareReceiptPhoto(Uint8List bytes) {
  final decoded = image.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Photo illisible');
  var page = image.bakeOrientation(decoded)..exif = image.ExifData();
  for (final (edge, quality) in const [(2400, 91), (2000, 83), (1600, 75)]) {
    if (max(page.width, page.height) > edge) {
      page = page.width >= page.height
          ? image.copyResize(page, width: edge)
          : image.copyResize(page, height: edge);
    }
    final jpeg = image.encodeJpg(page, quality: quality);
    if (jpeg.length <= 2 * 1024 * 1024) {
      final attachment = compactImageForStorage(jpeg);
      if (attachment.length <= 120 * 1024) {
        return (jpeg: jpeg, attachment: attachment);
      }
    }
  }
  throw const FormatException('Photo trop grande');
}

class PurchaseReceiptScanner {
  const PurchaseReceiptScanner(this._cloud);
  final CloudSyncClient? _cloud;

  Future<ReceiptPhoto?> capture(BuildContext context) async {
    final bytes = Platform.isWindows
        ? await _captureFormPhoto(
            context,
            _cloud,
            _PhonePhotoPurpose.purchase,
            forReceipt: true,
          )
        : await _pickWorkshopPhoto(
            context,
            ImageSource.camera,
            forReceipt: true,
          );
    if (bytes == null) return null;
    return compute(prepareReceiptPhoto, bytes);
  }

  Future<Map<String, dynamic>> read(Uint8List jpeg) async {
    final cloud = _cloud;
    if (cloud is! SupabaseCloudSyncClient || cloud.accountId == null) {
      throw const _ReceiptError('Connectez-vous à Forage pour lire le bon.');
    }
    return cloud.scanPurchaseReceipt(jpeg);
  }
}

class _ReceiptError implements Exception {
  const _ReceiptError(this.message);
  final String message;
}

String? _readText(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  return raw.trim();
}

String _receiptKey(String value) =>
    _searchKey(value).replaceAll(RegExp(r'\s+'), ' ');

// Exact matches only. A reference or ICE must never be overridden by a name.
T? _receiptMatch<T>(
  List<T> options, {
  required String? code,
  required String? label,
  required String Function(T) codeOf,
  required List<String> Function(T) labelsOf,
}) {
  final key = label == null ? null : _receiptKey(label);
  final byLabel = key == null
      ? <T>[]
      : options
            .where(
              (item) => labelsOf(item).any((name) => _receiptKey(name) == key),
            )
            .toList();
  if (code == null) return byLabel.singleOrNull;
  final normalizedCode = _receiptKey(code);
  final byCode = options
      .where((item) => _receiptKey(codeOf(item)) == normalizedCode)
      .singleOrNull;
  if (byCode == null || (byLabel.isNotEmpty && !byLabel.contains(byCode))) {
    return null;
  }
  return byCode;
}

List<InventoryUnit> _purchaseUnits(Product? product) {
  if (product?.isOther == true) return [product!.stockUnit];
  if (product?.catalogType == CatalogProductType.drillBit) {
    return const [InventoryUnit.piece];
  }
  if (product?.isHose == true) {
    return [
      product!.hoseManagedByMeter ? InventoryUnit.meter : InventoryUnit.piece,
    ];
  }
  return const [
    InventoryUnit.piece,
    InventoryUnit.meter,
    InventoryUnit.centimeter,
    InventoryUnit.kilogram,
  ];
}

class _PurchaseLine {
  _PurchaseLine({this.product, this.unit, this.source = '', String text = ''})
    : quantity = TextEditingController(text: text);

  factory _PurchaseLine.fromReceipt(Map row, List<Product> products) {
    final reference = _readText(row['reference']);
    final name = _readText(row['name']);
    final product = _receiptMatch(
      products,
      code: reference,
      label: name,
      codeOf: (p) => p.reference,
      labelsOf: (p) => [p.name, p.reference],
    );
    final rawUnit = InventoryUnit.values
        .where((u) => u.name == row['unit'])
        .firstOrNull;
    final rawQty = row['quantity'];
    final qty = rawQty is num && rawQty.isFinite && rawQty > 0 && rawQty <= 1e9
        ? rawQty.toString().replaceFirst(RegExp(r'\.0$'), '')
        : '';
    return _PurchaseLine(
      product: product,
      unit: product == null || _purchaseUnits(product).contains(rawUnit)
          ? rawUnit
          : null,
      text: qty,
      source: [
        ...{?reference, ?name},
        if (qty.isNotEmpty || rawUnit != null)
          [qty, rawUnit?.shortLabel].whereType<String>().join(' ').trim(),
      ].join(' · '),
    );
  }

  Product? product;
  InventoryUnit? unit;
  final String source;
  final TextEditingController quantity;
  double get enteredQuantity => number(quantity.text);
  int get addedPieces {
    final qty = enteredQuantity;
    if (product == null ||
        unit == null ||
        !qty.isFinite ||
        qty <= 0 ||
        (product!.isHose && qty != qty.truncateToDouble()) ||
        !_purchaseUnits(product).contains(unit)) {
      return 0;
    }
    return piecesForQuantity(product!, qty, unit!);
  }

  void select(Product next, {bool manual = false}) {
    product = next;
    final units = _purchaseUnits(next);
    if (manual) {
      unit = units.first;
    } else if (!units.contains(unit)) {
      unit = null;
    }
  }
}

class _ScannedReceipt {
  _ScannedReceipt(Map<String, dynamic> raw, StockForm form) {
    number = _readText(raw['receiptNumber']);
    supplier = _readText(raw['supplier']);
    ice = _readText(raw['supplierIce']);
    supplierId = _receiptMatch(
      form.suppliers,
      code: ice,
      label: supplier,
      codeOf: (s) => s.ice.replaceAll(RegExp(r'\s'), ''),
      labelsOf: (s) => [s.name, s.company],
    )?.id;
    depot = _readText(raw['depot']);
    if (depot != null) {
      depotId = form.depots
          .where((d) => _receiptKey(d.name) == _receiptKey(depot!))
          .singleOrNull
          ?.id;
    }
    final iso = _readText(raw['operationDate']);
    final parsed = DateTime.tryParse(iso ?? '');
    if (parsed != null &&
        parsed.year >= 1900 &&
        parsed.year <= 2100 &&
        _operationDateValue(parsed) == iso) {
      date = parsed;
    }
    transport = TransportCharge.values
        .where((t) => t.name == raw['transport'])
        .firstOrNull;
    final products = raw['products'] is List
        ? raw['products'] as List
        : const [];
    overflow =
        raw['moreProducts'] == true || products.length > _purchaseLineLimit;
    lines = [
      for (final row in products.whereType<Map>().take(_purchaseLineLimit))
        _PurchaseLine.fromReceipt(row, form.products),
    ];
    if (number == null &&
        supplier == null &&
        ice == null &&
        date == null &&
        lines.isEmpty) {
      throw const _ReceiptError(
        'Aucun bon lisible. Recadrez la photo ou complétez les champs à la main.',
      );
    }
    if (lines.isEmpty) lines.add(_PurchaseLine());
  }

  String? number, supplier, supplierId, ice, depot, depotId;
  DateTime? date;
  TransportCharge? transport;
  late final bool overflow;
  late final List<_PurchaseLine> lines;
}

class _PurchaseQuantity extends StatelessWidget {
  const _PurchaseQuantity({
    required this.line,
    required this.onChanged,
    this.compact = false,
  });

  final _PurchaseLine line;
  final VoidCallback onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final product = line.product;
    final units = product == null && compact
        ? InventoryUnit.values
        : _purchaseUnits(product);
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: line.quantity,
            onChanged: (_) => onChanged(),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: product?.isHose == true
                ? [FilteringTextInputFormatter.digitsOnly]
                : null,
            decoration: InputDecoration(
              labelText: compact
                  ? 'Quantité *'
                  : product?.isHose == true
                  ? product!.hoseManagedByMeter
                        ? 'Longueur à ajouter (m) *'
                        : 'Nombre de pièces à ajouter *'
                  : 'Quantité achetée *',
            ),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: LiquidSelectFormField<InventoryUnit>(
            key: ValueKey((product?.id, line.unit)),
            initialValue: line.unit,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Unité *'),
            items: [
              for (final unit in units)
                DropdownMenuItem(
                  value: unit,
                  child: Text(compact ? unit.shortLabel : unit.label),
                ),
            ],
            onChanged: units.length == 1 && line.unit != null
                ? null
                : (value) {
                    line.unit = value;
                    onChanged();
                  },
          ),
        ),
      ],
    );
  }
}

class _ReceiptLineEditor extends StatelessWidget {
  const _ReceiptLineEditor({
    super.key,
    required this.index,
    required this.line,
    required this.options,
    required this.onSelect,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final _PurchaseLine line;
  final Map<String, String> options;
  final ValueChanged<String> onSelect;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final valid = line.addedPieces > 0;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Glass(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Produit $index${valid ? '' : ' · À compléter'}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                if (onRemove != null)
                  IconButton(
                    tooltip: 'Retirer le produit $index',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: onRemove,
                  ),
              ],
            ),
            if (line.source.isNotEmpty) ...[
              Text(
                'Lu sur le bon · ${line.source}',
                style: TextStyle(color: _atelierMuted(context)),
              ),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 8),
            SearchChoiceField(
              label: 'Produit *',
              options: options,
              selected: {?line.product?.id},
              onChanged: (values) => onSelect(values.first),
              allowClear: false,
            ),
            const SizedBox(height: 10),
            _PurchaseQuantity(line: line, onChanged: onChanged, compact: true),
            if (valid &&
                !line.product!.isOther &&
                !line.product!.isHose &&
                line.unit != InventoryUnit.piece)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Entrée en stock · ${line.addedPieces} pièce(s)'),
              ),
          ],
        ),
      ),
    );
  }
}

class _StockFormState extends State<StockForm> {
  String? depotId;
  String? supplierId;
  DateTime? operationDate;
  final receiptNumber = TextEditingController();
  final images = <Uint8List>[];
  TransportCharge? transportCharge = TransportCharge.none;
  final lines = <_PurchaseLine>[];
  _ScannedReceipt? receipt;
  ReceiptPhoto? lastScan;
  String? scanError;
  bool reading = false;
  bool saving = false;
  bool get creating =>
      widget.initialDraft == null && widget.onSavePurchases != null;
  bool manualBatch = false;
  bool get compact => receipt != null || manualBatch;

  late final productOptions = _choices(
    widget.products,
    (p) => p.id,
    (p) => p.reference.isEmpty || p.reference == p.name
        ? p.name
        : '${p.reference} · ${p.name}',
  );
  Product? get selectedProduct => lines.first.product;
  String? get selected => selectedProduct?.id;
  int get addedPieces => lines.first.addedPieces;
  InventoryUnit get unit => lines.first.unit!;
  double get enteredQuantity => lines.first.enteredQuantity;

  int get photoCount =>
      (widget.existingPhotos?.remaining ?? 0) +
      widget.capturedPhotoCount +
      images.length;
  bool get requiresPhoto => _requiresTransactionPhoto(
    widget.initialDraft?.draft,
    widget.existingPhotos,
  );

  @override
  void dispose() {
    for (final line in lines) {
      line.quantity.dispose();
    }
    receiptNumber.dispose();
    super.dispose();
  }

  Future<void> addSupplier() async {
    final scan = receipt;
    final create = widget.onNewReceiptSupplier;
    final added = scan != null && create != null && scan.supplierId == null
        ? await create(scan.supplier ?? '', scan.ice ?? '')
        : await widget.onAddSupplier?.call();
    if (added != null && mounted) setState(() => supplierId = added.id);
  }

  @override
  void initState() {
    super.initState();
    final draft = widget.initialDraft;
    final id = draft?.productId ?? widget.initialProductId;
    final product = widget.products.where((p) => p.id == id).firstOrNull;
    lines.add(
      _PurchaseLine(
        product: product,
        unit: product?.isOther == true
            ? product!.stockUnit
            : draft?.unit ?? _purchaseUnits(product).first,
        text: draft?.quantity.toString() ?? '',
      ),
    );
    if (draft == null) return;
    depotId = draft.depotId;
    supplierId = draft.supplierId;
    operationDate = draft.operationDate;
    receiptNumber.text = draft.receiptNumber;
    transportCharge = draft.transportCharge;
  }

  Future<bool> _confirmReplace() async {
    if (receipt == null &&
        lines.length == 1 &&
        lines.first.quantity.text.isEmpty &&
        selected == widget.initialProductId &&
        receiptNumber.text.isEmpty &&
        supplierId == null &&
        depotId == null &&
        operationDate == null &&
        transportCharge == TransportCharge.none) {
      return true;
    }
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Relire le bon ?'),
            content: const Text(
              'Une lecture réussie remplacera les champs et les produits saisis.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Annuler'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Continuer'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> scan({bool retry = false}) async {
    final scanner = widget.receiptScanner;
    if (scanner == null || reading || saving) return;
    if (lastScan == null && photoCount >= _transactionPhotoLimit) {
      return message(
        context,
        'Retirez une photo avant de photographier le bon.',
      );
    }
    if (!await _confirmReplace() || !mounted) return;
    FocusScope.of(context).unfocus();
    setState(() => reading = true);
    try {
      final photo = retry ? lastScan : await scanner.capture(context);
      if (photo == null || !mounted) return;
      if (!retry) {
        setState(() {
          _attach(photo);
          receipt = null;
          scanError = null;
          for (final line in lines) {
            line.quantity.dispose();
          }
          lines
            ..clear()
            ..add(_PurchaseLine());
          operationDate = null;
          receiptNumber.clear();
          supplierId = null;
          depotId = null;
          transportCharge = null;
        });
      }
      final result = await scanner.read(photo.jpeg);
      if (!mounted) return;
      final parsed = _ScannedReceipt(result, widget);
      setState(() {
        _attach(photo);
        receipt = parsed;
        scanError = null;
        for (final line in lines) {
          line.quantity.dispose();
        }
        lines
          ..clear()
          ..addAll(parsed.lines);
        operationDate = parsed.date;
        receiptNumber.text = parsed.number ?? '';
        supplierId = parsed.supplierId;
        depotId = parsed.depotId;
        transportCharge = parsed.transport;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        scanError = switch (error) {
          _ReceiptError e => e.message,
          FunctionException(status: 401 || 403) =>
            'Vérifiez votre connexion et vos droits d’achat.',
          FunctionException(status: 429) =>
            'Limite de lectures atteinte. Réessayez plus tard.',
          FunctionException(status: 404 || 503) =>
            'La lecture du bon doit être activée sur le serveur.',
          FormatException() || FunctionException(status: 400) =>
            'Photo illisible. Reprenez la photo du bon.',
          _ => 'Lecture indisponible. Réessayez ou saisissez le bon à la main.',
        };
      });
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  void _attach(ReceiptPhoto photo) {
    if (lastScan == photo) return;
    if (lastScan != null) images.remove(lastScan!.attachment);
    images.add(photo.attachment);
    lastScan = photo;
  }

  Future<void> save() async {
    if (saving || reading) return;
    if (operationDate == null) {
      return message(context, 'Choisissez la date de l’achat.');
    }
    if (supplierId == null ||
        depotId == null ||
        receiptNumber.text.trim().isEmpty ||
        transportCharge == null) {
      return message(
        context,
        'Complétez le fournisseur, le dépôt, le n° de bon et le transport.',
      );
    }
    final invalid = lines.indexWhere((line) => line.addedPieces <= 0);
    if (invalid >= 0) {
      return message(
        context,
        'Produit ${invalid + 1} · Vérifiez le produit, la quantité et l’unité.',
      );
    }
    if (requiresPhoto && photoCount == 0) {
      return message(context, _transactionPhotoRequired);
    }
    final now = widget.initialDraft?.addedAt ?? DateTime.now();
    final items = [
      for (final line in lines)
        StockAddition(
          id: widget.initialDraft?.id,
          productId: line.product!.id,
          depotId: depotId!,
          pieces: line.addedPieces,
          receiptNumber: receiptNumber.text.trim(),
          supplierId: supplierId,
          quantity: line.enteredQuantity,
          unit: line.unit!,
          images: List.of(images),
          addedAt: now,
          operationDate: operationDate,
          transportCharge: transportCharge!,
        ),
    ];
    if (!creating) {
      Navigator.pop(context, items.single);
      return;
    }
    setState(() => saving = true);
    try {
      await widget.onSavePurchases!(items);
      if (mounted) Navigator.pop(context, true);
    } on StateError catch (error) {
      if (!mounted) return;
      setState(() => saving = false);
      message(context, error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => saving = false);
      message(
        context,
        'Impossible d’enregistrer le bon. Vos saisies sont conservées.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: IgnorePointer(ignoring: reading || saving, child: _form(context)),
  );

  Widget _form(BuildContext context) => FormShell(
    title: widget.initialDraft == null
        ? 'Achat · Ajouter au stock'
        : 'Modifier l’achat',
    icon: _WorkspaceIcons.purchase,
    subtitle: requiresPhoto ? 'Au moins une photo est obligatoire.' : null,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.capturePreview case final preview?) ...[
          preview,
          const SizedBox(height: 12),
        ],
        if (creating && widget.receiptScanner != null) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: reading ? null : () => scan(),
              icon: reading
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.document_scanner_outlined),
              label: Text(
                reading
                    ? 'Lecture du bon…'
                    : lastScan == null
                    ? 'Photographier le bon'
                    : 'Reprendre le bon',
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Gemini reçoit la photo du bon pour lire jusqu’à 10 produits. Cadrez uniquement le bon.',
            style: TextStyle(fontSize: 12, color: _atelierMuted(context)),
          ),
          if (scanError != null && !reading) ...[
            const SizedBox(height: 8),
            Text(
              scanError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            if (lastScan != null && receipt == null)
              TextButton.icon(
                onPressed: () => scan(retry: true),
                icon: const Icon(Icons.refresh),
                label: const Text('Relire cette photo'),
              ),
          ],
          if (receipt case final scan?) ...[
            const SizedBox(height: 10),
            Text(
              scan.overflow
                  ? 'Le bon dépasse 10 produits. Vérifiez les 10 premières lignes et saisissez le reste séparément.'
                  : 'Vérifiez chaque ligne et complétez les champs vides avant de valider.',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: 16),
        ],
        _OperationDateField(
          label: 'Date de l’achat',
          date: operationDate,
          onChanged: (date) => setState(() => operationDate = date),
        ),
        const SizedBox(height: 12),
        if (!compact) ...[
          const Text(
            'Choisissez un produit',
            style: TextStyle(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 10),
          CatalogProductBrowser(
            products: widget.products,
            categories: widget.categories,
            catalogFamilies: widget.catalogFamilies,
            initialProductId:
                widget.initialDraft?.productId ?? widget.initialProductId,
            buildProducts: (products) => ProductPicker(
              products: products,
              selected: selected == null ? <String>{} : {selected!},
              onTap: (product) =>
                  setState(() => lines.first.select(product, manual: true)),
            ),
          ),
          if (selectedProduct case final product?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Produit sélectionné : ${product.displayReference}'),
            ),
          const SizedBox(height: 16),
        ],
        if (receipt case final scan?
            when scan.supplier != null || scan.ice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SelectableText(
              [
                'Fournisseur lu',
                ?scan.supplier,
                if (scan.ice != null) 'ICE ${scan.ice}',
              ].join(' · '),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: SearchChoiceField(
                label: 'Fournisseur *',
                options: _choices(
                  widget.suppliers,
                  (supplier) => supplier.id,
                  (supplier) => _partnerLabel(supplier.name, supplier.company),
                ),
                selected: {?supplierId},
                allowClear: false,
                onChanged: (ids) => setState(() => supplierId = ids.first),
              ),
            ),
            if (widget.onAddSupplier != null) ...[
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: addSupplier,
                tooltip: 'Ajouter un fournisseur',
                icon: const Icon(Icons.person_add_alt_1_rounded),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (receipt?.depot != null && depotId == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('Dépôt lu · ${receipt!.depot}'),
          ),
        LiquidSelectFormField<String>(
          key: ValueKey(('depot', depotId)),
          initialValue: depotId,
          decoration: const InputDecoration(
            labelText: 'Dépôt de destination *',
          ),
          items: widget.depots
              .map(
                (depot) =>
                    DropdownMenuItem(value: depot.id, child: Text(depot.name)),
              )
              .toList(),
          onChanged: (value) => setState(() => depotId = value),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: receiptNumber,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'N° de bon *'),
        ),
        const SizedBox(height: 12),
        if (compact) ...[
          for (final (index, line) in lines.indexed)
            _ReceiptLineEditor(
              key: ObjectKey(line),
              index: index + 1,
              line: line,
              options: productOptions,
              onSelect: (id) => setState(() {
                line.select(widget.products.firstWhere((p) => p.id == id));
              }),
              onChanged: () => setState(() {}),
              onRemove: lines.length <= 1
                  ? null
                  : () {
                      setState(() => lines.remove(line));
                      line.quantity.dispose();
                    },
            ),
        ] else
          _PurchaseQuantity(
            line: lines.first,
            onChanged: () => setState(() {}),
          ),
        if (creating) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: lines.length >= _purchaseLineLimit
                ? null
                : () => setState(() {
                    manualBatch = true;
                    lines.add(_PurchaseLine());
                  }),
            icon: const Icon(Icons.add_rounded),
            label: Text(
              'Ajouter un produit (${lines.length}/$_purchaseLineLimit)',
            ),
          ),
        ],
        const SizedBox(height: 12),
        LiquidSelectFormField<TransportCharge>(
          key: ValueKey(('transport', transportCharge)),
          isExpanded: true,
          initialValue: transportCharge,
          decoration: const InputDecoration(labelText: 'Transport *'),
          items: TransportCharge.values
              .map(
                (value) =>
                    DropdownMenuItem(value: value, child: Text(value.label)),
              )
              .toList(),
          onChanged: (value) => setState(() => transportCharge = value!),
        ),
        const SizedBox(height: 12),
        if (widget.existingPhotos case final photos?)
          _ExistingDraftPhotos(
            photos: photos,
            onRemove: (index) => setState(() => photos.removed.add(index)),
          ),
        _TransactionPhotoInput(
          images: images,
          count: photoCount,
          cloud: widget.photoSync,
          purpose: _PhonePhotoPurpose.purchase,
          showPreviews: widget.canPreviewAttachments,
          onAdd: (photo) => setState(() => images.add(photo)),
          onRemove: (index) => setState(() {
            final removed = images.removeAt(index);
            if (removed == lastScan?.attachment) lastScan = null;
          }),
        ),
        if (!compact && selectedProduct != null) ...[
          const SizedBox(height: 16),
          Glass(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Résumé de l’ajout',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                Text(
                  selectedProduct!.isOther
                      ? 'Entrée : +${formatQuantity(enteredQuantity, unit)}'
                      : selectedProduct!.hoseManagedByMeter
                      ? 'Entrée : +$addedPieces mètre(s)'
                      : selectedProduct!.isHose
                      ? 'Entrée : +$addedPieces pièce(s) = ${formatNumber(addedPieces * selectedProduct!.lengthMeters)} m'
                      : 'Entrée : +${formatQuantity(enteredQuantity, unit)} · équivaut à $addedPieces pièce(s)',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                if (!selectedProduct!.isHose && !selectedProduct!.isOther)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary
                          .withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Le stock est conservé en pièces : ${formatQuantity(enteredQuantity, unit)} est converti en $addedPieces pièce(s) pour ce produit.',
                      style: TextStyle(
                        fontSize: 12,
                        color: _atelierForeground(context),
                      ),
                    ),
                  ),
                if (!selectedProduct!.isHose && !selectedProduct!.isOther)
                  const SizedBox(height: 4),
                if (!selectedProduct!.isHose && !selectedProduct!.isOther)
                  Text(
                    'Stock après ajout : ${formatWeight((widget.stock(selectedProduct!.id) + addedPieces) * selectedProduct!.kilogramsPerPiece)}',
                  ),
                const SizedBox(height: 4),
                Text(
                  '${productQuantityLabel(selectedProduct!, widget.stock(selectedProduct!.id) + addedPieces)} au total',
                  style: TextStyle(fontSize: 12, color: _atelierMuted(context)),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: save,
            child: Text(
              saving
                  ? 'Enregistrement…'
                  : compact
                  ? 'Enregistrer le bon en brouillon'
                  : widget.initialDraft == null
                  ? 'Ajouter au stock'
                  : 'Enregistrer les modifications',
            ),
          ),
        ),
      ],
    ),
  );
}
