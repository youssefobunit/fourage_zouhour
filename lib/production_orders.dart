part of 'main.dart';

String _productionId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
}

enum _ProductionProcess {
  crepinage('Crépinage'),
  roulage('Roulage'),
  filetage('Filetage');

  const _ProductionProcess(this.label);
  final String label;
}

enum _ProductionStage { pending, accepted, pickedUp, completed, cancelled }

InventoryUnit _productionUnit(String value) =>
    InventoryUnit.values.where((unit) => unit.name == value).firstOrNull ??
    InventoryUnit.piece;

String _productionQuantity(int value, String unit) =>
    formatQuantity(value.toDouble(), _productionUnit(unit));

String _productionMeters(num value) => value.toStringAsFixed(6)
    .replaceFirst(RegExp(r'0+$'), '')
    .replaceFirst(RegExp(r'\.$'), '');

String _productionMeterBalance(double remaining) {
  if (remaining.abs() < .0000005) remaining = 0;
  return remaining < 0
      ? 'Avance équivalente à ${_productionMeters(-remaining)} m'
      : '${_productionMeters(remaining)} m restants';
}

class _ProductionTeam {
  const _ProductionTeam(this.id, this.name, this.rate);

  factory _ProductionTeam.fromRow(Map row) => _ProductionTeam(
    row['id'] as String,
    row['name'] as String,
    (row['meter_rate'] as num).toDouble(),
  );

  final String id;
  final String name;
  final double rate;
}

class _ProductionMachine {
  _ProductionMachine.fromRow(Map row)
    : id = row['id'] as String,
      legacyId = row['legacy_machine_id'] as String?,
      name = row['name'] as String,
      process = _ProductionProcess.values.byName(row['process'] as String),
      depotId = row['depot_id'] as String,
      teamId = row['team_id'] as String,
      teamName = row['team_name'] as String,
      photo = base64Decode(row['photo'] as String);

  final String id;
  final String? legacyId;
  final String name;
  final _ProductionProcess process;
  final String depotId;
  final String teamId;
  final String teamName;
  final Uint8List photo;
}

class _ProductionOrder {
  _ProductionOrder.fromRow(this._row);

  final Map _row;

  String get id => _row['id'] as String;
  bool get direct => _row['tube_id'] != null;
  int? get sheetsPerTube => _row['sheets_per_tube'] as int?;
  String get reference => 'OP-${id.substring(0, 12).toUpperCase()}';
  String get machineName => _row['machine_name'] as String;
  _ProductionProcess get process =>
      _ProductionProcess.values.byName(_row['process'] as String);
  String get legacyAssigneeId => _row['responsible_id'] as String? ?? '';
  String? get legacyAssigneeName =>
      legacyAssigneeId.isEmpty ? null : _row['responsible_name'] as String?;
  String? get acceptedBy => _row['accepted_by_name'] as String?;
  String? get pickedUpBy => _row['picked_up_by_name'] as String?;
  String? get finishedBy => _row['finished_by_name'] as String?;
  String get teamId => _row['team_id'] as String;
  String get teamName => _row['team_name'] as String;
  double get rate => (_row['meter_rate'] as num?)?.toDouble() ?? 0;
  String get inputName => _row['input_name'] as String;
  String get inputUnit => _row['input_unit'] as String;
  int get inputQuantity => _row['input_quantity'] as int;
  String get sourceId => _row['source_id'] as String;
  String get sourceName => _row['source_name'] as String;
  String get productionDepotId => _row['production_depot_id'] as String;
  String get productionDepotName => _row['production_depot_name'] as String;
  String get outputName => _row['output_name'] as String;
  String get outputUnit => _row['output_unit'] as String;
  double get outputLength => (_row['output_length'] as num).toDouble();
  int get outputQuantity => _row['output_quantity'] as int? ?? 0;
  int get remainderQuantity => _row['remainder_quantity'] as int? ?? 0;
  int get scrapQuantity => _row['scrap_quantity'] as int? ?? 0;
  String? get scrapDepotName => _row['scrap_depot_name'] as String?;
  double get meters => (_row['produced_meters'] as num?)?.toDouble() ?? 0;
  _ProductionStage get stage => _row['state'] == 'picked_up'
      ? _ProductionStage.pickedUp
      : _ProductionStage.values.byName(_row['state'] as String);
  DateTime get created => _productionDate(_row['created_at']);
  DateTime? get accepted => _optionalDate('accepted_at');
  DateTime? get pickedUp => _optionalDate('picked_up_at');
  DateTime? get finished => _optionalDate('finished_at');

  DateTime? _optionalDate(String field) =>
      _row[field] == null ? null : _productionDate(_row[field]);

  bool get needsManualMeters =>
      outputUnit != 'meter' &&
      outputUnit != 'centimeter' &&
      (outputUnit != 'piece' || outputLength <= 0);
}

DateTime _productionDate(Object? value) =>
    DateTime.parse(value as String).toLocal();

String _productionStepLabel(DateTime date, String? actor) =>
    [dateText(date), ?actor].join(' · ');

class _ProductionCategoryRules {
  const _ProductionCategoryRules({
    this.inputs = const {},
    this.outputs = const {},
  });

  factory _ProductionCategoryRules.fromRow(Map row) => _ProductionCategoryRules(
    inputs: Set<String>.from(row['input_category_ids'] as List),
    outputs: Set<String>.from(row['output_category_ids'] as List),
  );

  final Set<String> inputs;
  final Set<String> outputs;
}

class _ProductionData {
  const _ProductionData.empty()
    : revision = null,
      machines = const [],
      archivedLegacyMachineIds = const {},
      orders = const [],
      movements = const [],
      teams = const [],
      payments = const [],
      stockDeltas = const {},
      tubeLinks = const [],
      categoryRules = const {},
      roulageWasteDepotId = null;

  factory _ProductionData.fromRow(Map<String, dynamic> row) {
    List<Map> rows(String key) => (row[key] as List).cast<Map>();
    final stockDeltas = <(String, String), int>{};
    final movements = <DashboardMovement>[];
    for (final entry in rows('movements')) {
      final product = entry['product_id'] as String;
      final depot = entry['depot_id'] as String;
      final quantity = entry['pieces'] as int;
      final key = (product, depot);
      stockDeltas[key] = (stockDeltas[key] ?? 0) + quantity;
      movements.add((
        date: _productionDate(entry['occurred_at']),
        reference:
            'OP-${(entry['order_id'] as String).substring(0, 12).toUpperCase()}',
        productId: product,
        depotId: depot,
        fromDepot: null,
        quantity: quantity,
        label: entry['label'] as String,
      ));
    }
    return _ProductionData(
      revision: row['revision'] as String,
      machines: rows('machines')
          .where((machine) => machine['archived'] != true)
          .map(_ProductionMachine.fromRow).toList(),
      archivedLegacyMachineIds: {
        for (final machine in rows('machines'))
          if (machine['archived'] == true && machine['legacy_machine_id'] is String)
            machine['legacy_machine_id'] as String,
      },
      orders: rows('orders').map(_ProductionOrder.fromRow).toList(),
      movements: movements,
      teams: rows('teams').map(_ProductionTeam.fromRow).toList(),
      payments: rows('payments'),
      stockDeltas: stockDeltas,
      tubeLinks: [
        for (final link in (row['tube_links'] as List? ?? const []).cast<Map>())
          _TubeLink.fromRow(link),
      ],
      categoryRules: {
        for (final row
            in (row['category_rules'] as List? ?? const []).cast<Map>())
          _ProductionProcess.values.byName(row['process'] as String):
              _ProductionCategoryRules.fromRow(row),
      },
      roulageWasteDepotId: row['roulage_waste_depot_id'] as String?,
    );
  }

  const _ProductionData({
    required this.revision,
    required this.machines,
    required this.archivedLegacyMachineIds,
    required this.orders,
    required this.movements,
    required this.teams,
    required this.payments,
    required this.stockDeltas,
    required this.tubeLinks,
    required this.categoryRules,
    required this.roulageWasteDepotId,
  });

  final String? revision;
  final List<_ProductionMachine> machines;
  final Set<String> archivedLegacyMachineIds;
  final List<_ProductionOrder> orders;
  final List<DashboardMovement> movements;
  final List<_ProductionTeam> teams;
  final List<Map> payments;
  final Map<(String, String), int> stockDeltas;
  final List<_TubeLink> tubeLinks;
  final Map<_ProductionProcess, _ProductionCategoryRules> categoryRules;
  final String? roulageWasteDepotId;
}

class _ProductionSettingsForm extends StatefulWidget {
  const _ProductionSettingsForm({
    required this.categories,
    required this.rules,
    required this.initialProcess,
    required this.save,
    required this.openRoulageLinks,
    required this.wasteDepots,
    required this.wasteDepotId,
    required this.saveWasteDepot,
  });

  final List<ProductCategory> categories;
  final Map<_ProductionProcess, _ProductionCategoryRules> rules;
  final _ProductionProcess initialProcess;
  final Future<bool> Function(_ProductionProcess, _ProductionCategoryRules)
  save;
  final VoidCallback openRoulageLinks;
  final Map<String, String> wasteDepots;
  final String? wasteDepotId;
  final Future<bool> Function(String) saveWasteDepot;

  @override
  State<_ProductionSettingsForm> createState() =>
      _ProductionSettingsFormState();
}

class _ProductionSettingsFormState extends State<_ProductionSettingsForm> {
  late final _drafts = {...widget.rules};
  late var _process = widget.initialProcess;
  bool _saving = false;
  late String? _wasteDepot = widget.wasteDepotId;

  Future<void> _saveWasteDepot() async {
    if (_saving || _wasteDepot == null) return;
    setState(() => _saving = true);
    final saved = await widget.saveWasteDepot(_wasteDepot!);
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) message(context, 'Dépôt des déchets enregistré.');
  }

  Future<void> _save(_ProductionCategoryRules rules) async {
    if (_saving) return;
    setState(() => _saving = true);
    final saved = await widget.save(_process, rules);
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) {
      message(context, 'Paramètres enregistrés pour ${_process.label}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = _choices(
      widget.categories,
      (item) => item.id,
      (item) => item.name,
    );
    final rules = _drafts[_process] ?? const _ProductionCategoryRules();
    final selected = _ProductionCategoryRules(
      inputs: rules.inputs.where(categories.containsKey).toSet(),
      outputs: rules.outputs.where(categories.containsKey).toSet(),
    );
    return FormShell(
      title: 'Paramètres de production',
      icon: PhosphorIconsRegular.gearSix,
      child: Column(
        spacing: 12,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LiquidSelectFormField<_ProductionProcess>(
            initialValue: _process,
            decoration: const InputDecoration(labelText: 'Type de machine'),
            items: [
              for (final process in _ProductionProcess.values)
                DropdownMenuItem(value: process, child: Text(process.label)),
            ],
            onChanged: _saving
                ? null
                : (process) {
                    if (process != null) setState(() => _process = process);
                  },
          ),
          if (categories.isEmpty)
            const Text(
              'Créez des catégories dans le catalogue pour configurer la production.',
            )
          else ...[
            IgnorePointer(
              ignoring: _saving,
              child: Column(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SearchChoiceField(
                    label: 'Catégories de matières premières',
                    options: categories,
                    selected: selected.inputs,
                    multiple: true,
                    allowClear: false,
                    onChanged: (ids) => setState(
                      () => _drafts[_process] = _ProductionCategoryRules(
                        inputs: ids,
                        outputs: selected.outputs,
                      ),
                    ),
                  ),
                  SearchChoiceField(
                    label: 'Catégories de produits finis',
                    options: categories,
                    selected: selected.outputs,
                    multiple: true,
                    allowClear: false,
                    onChanged: (ids) => setState(
                      () => _drafts[_process] = _ProductionCategoryRules(
                        inputs: selected.inputs,
                        outputs: ids,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            FilledButton(
              onPressed:
                  _saving || selected.inputs.isEmpty || selected.outputs.isEmpty
                  ? null
                  : () => _save(selected),
              child: const Text('Enregistrer les paramètres'),
            ),
          ],
          if (_process == _ProductionProcess.roulage) ...[
            const Divider(),
            OutlinedButton.icon(
              onPressed: _saving ? null : widget.openRoulageLinks,
              icon: const Icon(Icons.link_rounded),
              label: const Text('Lier une tôle à des tubes'),
            ),
            SearchChoiceField(
              label: 'Dépôt des déchets de roulage',
              options: widget.wasteDepots,
              selected: {if (widget.wasteDepots.containsKey(_wasteDepot)) _wasteDepot!},
              allowClear: false,
              onChanged: (ids) {
                if (!_saving) setState(() => _wasteDepot = ids.single);
              },
            ),
            FilledButton(
              onPressed: _saving || !widget.wasteDepots.containsKey(_wasteDepot)
                  ? null
                  : _saveWasteDepot,
              child: const Text('Enregistrer le dépôt des déchets'),
            ),
          ],
        ],
      ),
    );
  }
}

class _OrderMachineForm extends StatefulWidget {
  const _OrderMachineForm({
    required this.depots,
    required this.teams,
    required this.addTeam,
    required this.save,
    this.machine,
    this.legacy,
  });

  final List<Depot> depots;
  final List<_ProductionTeam> teams;
  final Future<_ProductionTeam?> Function() addTeam;
  final Future<bool> Function(Map<String, Object?>) save;
  final _ProductionMachine? machine;
  final FactoryMachine? legacy;

  @override
  State<_OrderMachineForm> createState() => _OrderMachineFormState();
}

class _OrderMachineFormState extends State<_OrderMachineForm> {
  final _form = GlobalKey<FormState>();
  late final String _id = widget.machine?.id ?? _productionId();
  late final _name = TextEditingController(
    text: widget.machine?.name ?? widget.legacy?.name,
  );
  late final _teams = [...widget.teams];
  late String? _depot = widget.machine?.depotId;
  late String? _team = widget.machine?.teamId;
  late _ProductionProcess? _process =
      widget.machine?.process ??
      (widget.legacy?.type == MachineType.roulage
          ? _ProductionProcess.roulage
          : null);
  late Uint8List? _photo =
      widget.machine?.photo ??
      widget.legacy?.units.firstOrNull?.image ??
      widget.legacy?.image;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final source = await _chooseWorkshopPhotoSource(context);
    if (!mounted || source == null) return;
    final photo = await _pickWorkshopPhoto(context, source);
    if (mounted && photo != null) setState(() => _photo = photo);
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final photo = _photo;
    if (photo == null || photo.isEmpty) {
      return message(context, 'Ajoutez une photo de la machine.');
    }
    setState(() => _saving = true);
    final saved = await widget.save({
      'p_id': _id,
      'p_name': _name.text.trim(),
      'p_process': _process!.name,
      'p_depot': _depot,
      'p_team': _team,
      'p_photo': base64Encode(photo),
      'p_legacy_id': widget.machine?.legacyId ?? widget.legacy?.id,
    });
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final depots = widget.depots
        .where((depot) => depot.type == DepotType.production)
        .toList();
    return FormShell(
      title: widget.machine == null && widget.legacy == null
          ? 'Ajouter une machine'
          : 'Configurer la machine',
      icon: _WorkspaceIcons.machines,
      child: Form(
        key: _form,
        child: Column(
          spacing: 12,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _name,
              maxLength: 100,
              validator: required,
              decoration: const InputDecoration(
                labelText: 'Nom de la machine *',
              ),
            ),
            ImageInput(
              bytes: _photo,
              label: 'Photo de la machine *',
              onTap: _pickPhoto,
            ),
            LiquidSelectFormField<_ProductionProcess>(
              initialValue: _process,
              decoration: const InputDecoration(
                labelText: 'Type de production *',
              ),
              items: [
                for (final type in _ProductionProcess.values)
                  DropdownMenuItem(value: type, child: Text(type.label)),
              ],
              onChanged: (value) => _process = value,
              validator: (value) =>
                  value == null ? 'Choisissez le type de production.' : null,
            ),
            LiquidSelectFormField<String>(
              initialValue: depots.any((depot) => depot.id == _depot)
                  ? _depot
                  : null,
              decoration: const InputDecoration(
                labelText: 'Dépôt de production *',
              ),
              items: [
                for (final depot in depots)
                  DropdownMenuItem(value: depot.id, child: Text(depot.name)),
              ],
              onChanged: depots.isEmpty ? null : (value) => _depot = value,
              validator: (value) =>
                  value == null ? 'Choisissez un dépôt de production.' : null,
            ),
            if (depots.isEmpty)
              const Text('Créez un dépôt de type Production dans Dépôts.'),
            Row(
              children: [
                Expanded(
                  child: LiquidSelectFormField<String>(
                    key: ValueKey(_team),
                    initialValue: _team,
                    decoration: const InputDecoration(
                      labelText: 'Équipe de production *',
                    ),
                    items: [
                      for (final team in _teams)
                        DropdownMenuItem(
                          value: team.id,
                          child: Text(team.name),
                        ),
                    ],
                    onChanged: (value) => setState(() => _team = value),
                    validator: (value) =>
                        value == null ? 'Choisissez l’équipe à payer.' : null,
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'Ajouter une équipe',
                  icon: const Icon(Icons.add),
                  onPressed: () async {
                    final team = await widget.addTeam();
                    if (team != null && mounted) {
                      setState(() {
                        _teams.add(team);
                        _team = team.id;
                      });
                    }
                  },
                ),
              ],
            ),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Enregistrer la machine'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProductionTeamForm extends StatefulWidget {
  const _ProductionTeamForm({required this.save, this.initial});

  final _ProductionTeam? initial;
  final Future<bool> Function(_ProductionTeam) save;

  @override
  State<_ProductionTeamForm> createState() => _ProductionTeamFormState();
}

class _ProductionTeamFormState extends State<_ProductionTeamForm> {
  final _form = GlobalKey<FormState>();
  late final _id = widget.initial?.id ?? _productionId();
  late final _name = TextEditingController(text: widget.initial?.name);
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final team = _ProductionTeam(_id, _name.text.trim(), widget.initial?.rate ?? 7);
    setState(() => _saving = true);
    final saved = await widget.save(team);
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context, team);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: widget.initial == null ? 'Ajouter une équipe' : 'Modifier l’équipe',
    icon: _WorkspaceIcons.team,
    child: Form(
      key: _form,
      child: Column(
        spacing: 12,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _name,
            maxLength: 100,
            validator: required,
            decoration: const InputDecoration(
              labelText: 'Nom de l’équipe ou du bénéficiaire *',
            ),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    ),
  );
}

class _ProductionNumberInput extends StatelessWidget {
  const _ProductionNumberInput({
    required this.controller,
    required this.label,
    this.helper,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? helper;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    onChanged: onChanged,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(labelText: label, helperText: helper),
  );
}

class _FinishProductionOrderForm extends StatefulWidget {
  const _FinishProductionOrderForm({
    required this.order,
    required this.depots,
    required this.save,
  });

  final _ProductionOrder order;
  final List<Depot> depots;
  final Future<bool> Function(Map<String, Object?>) save;

  @override
  State<_FinishProductionOrderForm> createState() =>
      _FinishProductionOrderFormState();
}

class _FinishProductionOrderFormState
    extends State<_FinishProductionOrderForm> {
  final _output = TextEditingController();
  final _meters = TextEditingController();
  final _remainder = TextEditingController(text: '0');
  final _scrap = TextEditingController(text: '0');
  Uint8List? _outputPhoto;
  Uint8List? _scrapPhoto;
  String? _scrapDepot;
  bool _saving = false;

  @override
  void dispose() {
    _output.dispose();
    _meters.dispose();
    _remainder.dispose();
    _scrap.dispose();
    super.dispose();
  }

  Future<void> _photo(bool output) async {
    final bytes = await _pickWorkshopPhoto(context, ImageSource.camera);
    if (!mounted || bytes == null) return;
    setState(() {
      if (output) {
        _outputPhoto = bytes;
      } else {
        _scrapPhoto = bytes;
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final order = widget.order;
    final output = int.tryParse(_output.text);
    final remainder = int.tryParse(_remainder.text);
    final scrap = int.tryParse(_scrap.text);
    if (output == null ||
        remainder == null ||
        scrap == null ||
        remainder + scrap > order.inputQuantity ||
        ((output > 0) != (remainder + scrap < order.inputQuantity))) {
      return message(
        context,
        'Vérifiez les quantités produites, retournées et mises au rebut.',
      );
    }
    final meters = number(_meters.text);
    if ((output > 0 && _outputPhoto == null) ||
        (scrap > 0 && (_scrapPhoto == null || _scrapDepot == null))) {
      return message(
        context,
        'Prenez les photos requises et choisissez le dépôt des déchets.',
      );
    }
    if (output > 0 && order.needsManualMeters && meters <= 0) {
      return message(
        context,
        'Indiquez la longueur réellement produite en mètres.',
      );
    }
    setState(() => _saving = true);
    final saved = await widget.save({
      'output_quantity': output,
      'remainder_quantity': remainder,
      'scrap_quantity': scrap,
      'scrap_depot_id': _scrapDepot,
      if (_outputPhoto case final photo?) 'output_photo': base64Encode(photo),
      if (_scrapPhoto case final photo?) 'scrap_photo': base64Encode(photo),
      if (order.needsManualMeters && output > 0) 'produced_meters': meters,
    });
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final hasOutput = (int.tryParse(_output.text) ?? 0) > 0;
    final hasScrap = (int.tryParse(_scrap.text) ?? 0) > 0;
    final scrapDepots = widget.depots.where(
      (depot) =>
          depot.id != order.sourceId &&
          (depot.type ?? DepotType.stock) == DepotType.stock,
    );
    return FormShell(
      title: 'Terminer la production',
      icon: _WorkspaceIcons.machines,
      subtitle: '${order.reference} · ${order.outputName}',
      child: Column(
        spacing: 12,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Matière prélevée : ${order.inputName} · ${_productionQuantity(order.inputQuantity, order.inputUnit)}',
          ),
          _ProductionNumberInput(
            controller: _output,
            label:
                'Quantité produite (${_productionUnit(order.outputUnit).shortLabel}) *',
            onChanged: (_) => setState(() {}),
          ),
          if (hasOutput) ...[
            ImageInput(
              bytes: _outputPhoto,
              label: 'Photo de la production *',
              onTap: () => _photo(true),
            ),
            if (order.needsManualMeters)
              TextField(
                controller: _meters,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Longueur réellement produite (m) *',
                ),
              ),
          ],
          _ProductionNumberInput(
            controller: _remainder,
            label:
                'Reste retourné (${_productionUnit(order.inputUnit).shortLabel}) *',
            helper: 'Retour à ${order.sourceName}',
          ),
          _ProductionNumberInput(
            controller: _scrap,
            label: 'Déchets (${_productionUnit(order.inputUnit).shortLabel}) *',
            onChanged: (_) => setState(() {}),
          ),
          if (hasScrap) ...[
            LiquidSelectFormField<String>(
              initialValue: _scrapDepot,
              decoration: const InputDecoration(
                labelText: 'Dépôt des déchets *',
              ),
              items: [
                for (final depot in scrapDepots)
                  DropdownMenuItem(value: depot.id, child: Text(depot.name)),
              ],
              onChanged: (value) => _scrapDepot = value,
            ),
            ImageInput(
              bytes: _scrapPhoto,
              label: 'Photo des déchets *',
              onTap: () => _photo(false),
            ),
          ],
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('Terminer et créer le ticket'),
          ),
        ],
      ),
    );
  }
}

class _ProductionSection extends StatelessWidget {
  const _ProductionSection({
    required this.data,
    required this.user,
    required this.depotName,
    required this.edit,
    required this.linkTube,
    required this.record,
    required this.act,
    required this.ticket,
  });

  final _ProductionData data;
  final AppUser user;
  final String Function(String) depotName;
  final ValueChanged<_ProductionMachine> edit;
  final ValueChanged<_ProductionMachine> linkTube;
  final ValueChanged<_ProductionMachine> record;
  final void Function(_ProductionOrder, String) act;
  final ValueChanged<_ProductionOrder> ticket;

  @override
  Widget build(BuildContext context) {
    final orders = user.isAdmin || user.isMachineManager
        ? data.orders
        : data.orders.where((order) => order.legacyAssigneeId == user.id);
    final history = orders.where(
      (order) => order.stage == _ProductionStage.completed,
    );
    // Keep a way to close work that already existed before direct entry.
    final legacy = orders.where(
      (order) =>
          order.stage == _ProductionStage.pickedUp ||
          (user.isAdmin &&
              (order.stage == _ProductionStage.pending ||
                  order.stage == _ProductionStage.accepted)),
    );
    return Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (data.machines.isNotEmpty)
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final machine in data.machines)
                SizedBox(
                  width: 320,
                  child: Glass(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      spacing: 7,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.memory(
                            machine.photo,
                            height: 118,
                            width: 300,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.precision_manufacturing_outlined,
                              size: 42,
                            ),
                          ),
                        ),
                        Text(
                          machine.name,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          '${machine.process.label} · ${depotName(machine.depotId)}',
                        ),
                        Text('Équipe : ${machine.teamName}'),
                        if (user.canManageProductionOrders)
                          FilledButton.icon(
                            onPressed: () => record(machine),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Saisir la production'),
                          ),
                        if (user.isAdmin)
                          Wrap(
                            spacing: 7,
                            children: [
                              if (machine.process == _ProductionProcess.crepinage)
                                OutlinedButton.icon(
                                  onPressed: () => linkTube(machine),
                                  icon: const Icon(Icons.link_rounded),
                                  label: const Text('Lier une tôle'),
                                ),
                              IconButton(
                                onPressed: () => edit(machine),
                                tooltip: 'Modifier la machine',
                                icon: const Icon(Icons.edit_outlined),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        if (data.machines.isEmpty && user.isMachineManager)
          const Text('Aucune machine configurée.'),
        if (legacy.isNotEmpty)
          Glass(
            child: ExpansionTile(
              title: const Text('Anciennes productions à clôturer'),
              children: [
                for (final order in legacy)
                  ListTile(
                    title: Text(order.machineName),
                    subtitle: Text(
                      '${order.outputName} · ${order.inputName} · ${order.inputQuantity}',
                    ),
                    trailing: order.stage == _ProductionStage.pickedUp
                        ? user.canManageProductionOrders ||
                                  (order.legacyAssigneeId == user.id &&
                                      user.canWritePage(AppPage.machines))
                              ? TextButton(
                                  onPressed: () => act(order, 'finish'),
                                  child: const Text('Terminer'),
                                )
                              : null
                        : TextButton(
                            onPressed: () => act(order, 'cancel'),
                            child: const Text('Annuler'),
                          ),
                  ),
              ],
            ),
          ),
        if (history.isNotEmpty)
          Glass(
            child: ExpansionTile(
              title: const Text('Historique de production'),
              children: [
                for (final order in history)
                  ListTile(
                    title: Text('${order.reference} · ${order.machineName}'),
                    subtitle: Text(
                      order.direct
                          ? '${order.outputName} · ${order.outputQuantity} tube(s) · ${order.scrapQuantity} déchet(s)\n${dateText(order.finished ?? order.created)}'
                          : '${order.outputName} · ${dateText(order.finished ?? order.created)}',
                    ),
                    trailing: IconButton(
                      onPressed: () => ticket(order),
                      tooltip: 'Ticket de production',
                      icon: const Icon(Icons.receipt_long_outlined),
                    ),
                    onTap: () => ticket(order),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ProductionAtDepot extends StatelessWidget {
  const _ProductionAtDepot({required this.depot, required this.orders});

  final Depot depot;
  final Iterable<_ProductionOrder> orders;

  @override
  Widget build(BuildContext context) {
    final active = orders.where(
      (order) =>
          order.productionDepotId == depot.id &&
          order.stage == _ProductionStage.pickedUp,
    );
    if (active.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Glass(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Matière en cours de production',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
            for (final order in active)
              ListTile(
                title: Text(
                  '${order.inputName} · ${_productionQuantity(order.inputQuantity, order.inputUnit)}',
                ),
                subtitle: Text(
                  '${order.reference} · ${order.machineName} · ${order.outputName}',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProductionPayroll extends StatelessWidget {
  const _ProductionPayroll({
    required this.data,
    this.edit,
    required this.pay,
  });

  final ValueListenable<_ProductionData> data;
  final Future<_ProductionTeam?> Function([_ProductionTeam?])? edit;
  final ValueChanged<_ProductionTeam> pay;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: data,
    builder: (context, data, _) => Column(
      spacing: 9,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHero(
          icon: _WorkspaceIcons.team,
          title: 'Paie des équipes de production',
          subtitle: 'Les paiements déduisent les mètres produits au tarif saisi lors du paiement.',
          trailing: edit == null ? null : IconButton.filledTonal(
            onPressed: () => edit!(),
            tooltip: 'Ajouter une équipe',
            icon: const Icon(Icons.add),
          ),
        ),
        for (final team in data.teams)
          Builder(
            builder: (context) {
              final completed = data.orders.where(
                (order) =>
                    order.teamId == team.id &&
                    order.stage == _ProductionStage.completed,
              );
              final meters = completed.fold<double>(
                0,
                (total, order) => total + order.meters,
              );
              final entries = data.payments.where(
                (payment) => payment['team_id'] == team.id,
              );
              final hasLegacyPayments = entries.any((payment) => payment['meters_paid'] == null);
              final paidMeters = entries.fold<double>(
                0,
                (total, payment) =>
                    total + ((payment['meters_paid'] as num?)?.toDouble() ?? 0),
              );
              final remaining = meters - paidMeters;
              return Glass(
                child: ExpansionTile(
                  title: Text(team.name),
                  subtitle: Text(
                    hasLegacyPayments
                        ? 'Anciens paiements à vérifier avant le calcul des mètres.'
                        : '${_productionMeters(meters)} m produits · ${_productionMeterBalance(remaining)}',
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          if (edit != null) TextButton(
                            onPressed: () => edit!(team),
                            child: const Text('Modifier l’équipe'),
                          ),
                          FilledButton(
                            onPressed: hasLegacyPayments ? null : () => pay(team),
                            child: const Text('Enregistrer un paiement'),
                          ),
                        ],
                      ),
                    ),
                    for (final payment in entries)
                      ListTile(
                        title: Text(
                          '${formatNumber((payment['amount'] as num).toDouble())} DH',
                        ),
                        subtitle: Text(
                          payment['meters_paid'] == null
                              ? '${dateText(_productionDate(payment['paid_at']))} · Ancien paiement à vérifier'
                              : '${dateText(_productionDate(payment['paid_at']))} · ${formatNumber(payment['meter_rate'] as num)} DH/m · ${_productionMeters(payment['meters_paid'] as num)} m',
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
      ],
    ),
  );
}

class _ProductionPaymentForm extends StatefulWidget {
  const _ProductionPaymentForm({required this.team, required this.remainingMeters, required this.save});

  final _ProductionTeam team;
  final double remainingMeters;
  final Future<bool> Function(double amount, double rate) save;

  @override
  State<_ProductionPaymentForm> createState() => _ProductionPaymentFormState();
}

class _ProductionPaymentFormState extends State<_ProductionPaymentForm> {
  double _amount = 0;
  double _rate = 0;
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    if (!_amount.isFinite || _amount < .01 || _amount > 100000000) {
      return message(context, 'Indiquez un montant valide.');
    }
    if (!_rate.isFinite || _rate < .01 || _rate > 100000) {
      return message(context, 'Indiquez un tarif par mètre valide.');
    }
    if ((_amount * 100 - (_amount * 100).round()).abs() > .000001 ||
        (_rate * 100 - (_rate * 100).round()).abs() > .000001) {
      return message(context, 'Utilisez au maximum deux décimales pour les montants.');
    }
    setState(() => _saving = true);
    final saved = await widget.save(_amount, _rate);
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: 'Paiement · ${widget.team.name}',
    icon: _WorkspaceIcons.team,
    child: Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_productionMeterBalance(widget.remainingMeters)),
        TextField(
          autofocus: true,
          enabled: !_saving,
          onChanged: (value) => setState(() => _rate = number(value)),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Tarif par mètre (DH) *'),
        ),
        TextField(
          enabled: !_saving,
          onChanged: (value) => setState(() => _amount = number(value)),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Montant payé (DH) *'),
        ),
        if (_amount > 0 && _rate > 0 && _amount.isFinite && _rate.isFinite)
          Text('Mètres payés : ${_productionMeters(_amount / _rate)} m · ${_productionMeterBalance(widget.remainingMeters - _amount / _rate)}'),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Enregistrer le paiement'),
        ),
      ],
    ),
  );
}
