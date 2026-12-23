part of 'main.dart';

class _TubeLink {
  _TubeLink.fromRow(Map row)
    : process = _ProductionProcess.values.byName(row['process'] as String),
      tubeId = row['tube_id'] as String,
      sheetId = row['sheet_id'] as String,
      sourceId = row['source_id'] as String,
      revision = row['revision'] as String,
      counts = Map<String, int>.from(row['sheet_counts'] as Map);

  final _ProductionProcess process;
  final String tubeId;
  final String sheetId;
  final String sourceId;
  final String revision;
  final Map<String, int> counts;
}

String _montageTitle(Product montage) =>
    _montageLabel((montage.width * 1000).round());

class _TubeLinkForm extends StatefulWidget {
  const _TubeLinkForm({
    required this.process,
    required this.products,
    required this.categories,
    required this.depots,
    required this.rules,
    required this.links,
    required this.configure,
    required this.save,
  });

  final _ProductionProcess process;
  final List<Product> products;
  final List<ProductCategory> categories;
  final List<Depot> depots;
  final _ProductionCategoryRules? rules;
  final List<_TubeLink> links;
  final VoidCallback configure;
  final Future<bool> Function(String, String?, String?, Map<String, int>) save;

  @override
  State<_TubeLinkForm> createState() => _TubeLinkFormState();
}

class _TubeLinkFormState extends State<_TubeLinkForm> {
  String? _tube;
  String? _sheet;
  String? _source;
  final _counts = <String, String>{};
  bool _saving = false;

  _TubeLink? get _link => widget.links
      .where((link) => link.process == widget.process && link.tubeId == _tube)
      .firstOrNull;

  Set<String> _members(Set<String> ids) => {
    for (final c in widget.categories)
      if (ids.contains(c.id)) ...c.productIds,
  };

  void _chooseTube(String id) {
    if (_tube == id) return;
    setState(() {
      _tube = id;
      final existing = _link;
      _sheet = existing?.sheetId;
      _source = existing?.sourceId;
      _counts.clear();
      for (final montage in _tubeMontages(widget.products, id)) {
        final sheets = existing?.counts[montage.id];
        // Suggest the workshop's usual 1.5 m per sheet for standard sizes.
        // Custom sizes require the administrator's actual whole-sheet count.
        final length = (montage.width * 1000).round();
        final standard = (Operation.hopperSheetLengthMeters * 1000).round();
        _counts[montage.id] =
            sheets?.toString() ??
            (length % standard == 0 ? (length ~/ standard).toString() : '');
      }
    });
  }

  Future<void> _submit({bool remove = false}) async {
    if (_saving || _tube == null) return;
    final counts = <String, int>{};
    if (remove) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Dissocier cette tôle ?'),
          content: const Text(
            'Ce tube ne sera plus proposé pour ce type de machine.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Dissocier'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    } else {
      for (final entry in _counts.entries) {
        final count = int.tryParse(entry.value);
        if (count == null || count <= 0 || count > 2147483647) {
          return message(
            context,
            'Indiquez un nombre entier de tôles par tube pour chaque montage.',
          );
        }
        counts[entry.key] = count;
      }
    }
    setState(() => _saving = true);
    final saved = await widget.save(
      _tube!,
      remove ? null : _sheet,
      remove ? null : _source,
      counts,
    );
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
      message(context, remove ? 'Tôle dissociée.' : 'Liaison enregistrée.');
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inputs = _members(widget.rules?.inputs ?? {});
    final outputs = _members(widget.rules?.outputs ?? {});
    final parents = {
      for (final p in widget.products)
        if (p.isTubeMontage) p.parentProductId!,
    };
    final tubes = {
      for (final p in widget.products)
        if (parents.contains(p.id) &&
            outputs.contains(p.id) &&
            p.catalogType?.supportsMontages == true)
          p.id: p.displayReference,
    };
    final sheets = {
      for (final p in widget.products)
        if (inputs.contains(_catalogMembershipId(p)) &&
            (p.catalogType == CatalogProductType.sheet ||
                p.catalogType == CatalogProductType.perforatedSheet ||
                (p.catalogType == null && p.kind == ProductKind.standard)))
          p.id: p.displayReference,
    };
    final sources = {
      for (final d in widget.depots)
        if (d.type != DepotType.production) d.id: d.name,
    };
    final linked = widget.links.where((l) => l.process == widget.process);
    return FormShell(
      title: 'Lier une tôle',
      subtitle: 'Toutes les machines de type ${widget.process.label}',
      icon: Icons.link_rounded,
      child: IgnorePointer(
        ignoring: _saving,
        child: Column(
          spacing: 12,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (inputs.isEmpty || outputs.isEmpty)
              const Text(
                'Choisissez les catégories des tôles et des tubes dans les paramètres.',
              )
            else if (tubes.isEmpty || sheets.isEmpty)
              const Text(
                'Ajoutez une tôle et un tube avec montage dans les catégories configurées.',
              )
            else if (sources.isEmpty)
              const Text('Ajoutez un dépôt de stock pour les tôles.')
            else ...[
              SearchChoiceField(
                label: 'Tube *',
                options: tubes,
                selected: {?_tube},
                allowClear: false,
                onChanged: (ids) => _chooseTube(ids.single),
              ),
              if (_tube != null && tubes.containsKey(_tube)) ...[
                SearchChoiceField(
                  label: 'Tôle *',
                  options: sheets,
                  selected: {if (sheets.containsKey(_sheet)) _sheet!},
                  allowClear: false,
                  onChanged: (ids) => setState(() => _sheet = ids.single),
                ),
                SearchChoiceField(
                  label: 'Dépôt des tôles *',
                  options: sources,
                  selected: {if (sources.containsKey(_source)) _source!},
                  allowClear: false,
                  onChanged: (ids) => setState(() => _source = ids.single),
                ),
                const Text(
                  'Vérifiez le nombre de tôles par tube pour chaque montage. Chaque déchet consomme une tôle supplémentaire.',
                ),
                for (final montage in _tubeMontages(widget.products, _tube))
                  TextFormField(
                    key: ValueKey(montage.id),
                    initialValue: _counts[montage.id],
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: 'Tôles par tube · ${_montageTitle(montage)} *',
                    ),
                    onChanged: (value) => _counts[montage.id] = value,
                  ),
                FilledButton(
                  onPressed:
                      sheets.containsKey(_sheet) &&
                          sources.containsKey(_source) &&
                          !_saving
                      ? _submit
                      : null,
                  child: const Text('Enregistrer la liaison'),
                ),
                if (_link != null)
                  TextButton(
                    onPressed: () => _submit(remove: true),
                    child: const Text('Dissocier la tôle'),
                  ),
              ],
              if (linked.isNotEmpty) ...[
                const Text(
                  'Liaisons existantes',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                for (final link in linked.where(
                  (l) => tubes.containsKey(l.tubeId),
                ))
                  ListTile(
                    title: Text(tubes[link.tubeId]!),
                    subtitle: Text(
                      '${sheets[link.sheetId] ?? "Tôle à remplacer"} · ${sources[link.sourceId] ?? "Dépôt à remplacer"}',
                    ),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () => _chooseTube(link.tubeId),
                  ),
              ],
            ],
            OutlinedButton.icon(
              onPressed: widget.configure,
              icon: const Icon(PhosphorIconsRegular.gearSix),
              label: const Text('Configurer les catégories'),
            ),
          ],
        ),
      ),
    );
  }
}

class _TubeProductionForm extends StatefulWidget {
  const _TubeProductionForm({
    required this.machine,
    required this.products,
    required this.depots,
    required this.links,
    required this.available,
    required this.save,
  });

  final _ProductionMachine machine;
  final List<Product> products;
  final List<Depot> depots;
  final List<_TubeLink> links;
  final int Function(String, String) available;
  final Future<bool> Function(_TubeLink, String, int, int) save;

  @override
  State<_TubeProductionForm> createState() => _TubeProductionFormState();
}

class _TubeProductionFormState extends State<_TubeProductionForm> {
  final _quantity = TextEditingController();
  final _scrap = TextEditingController(text: '0');
  String? _tube;
  String? _montage;
  bool _saving = false;

  @override
  void dispose() {
    _quantity.dispose();
    _scrap.dispose();
    super.dispose();
  }

  Future<void> _submit(
    _TubeLink link,
    String montage,
    int tubes,
    int scrap,
  ) async {
    if (_saving) return;
    setState(() => _saving = true);
    final saved = await widget.save(link, montage, tubes, scrap);
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context, true);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = {for (final p in widget.products) p.id: p};
    final sources = {
      for (final d in widget.depots)
        if (d.type != DepotType.production) d.id: d,
    };
    final links = {
      for (final link in widget.links)
        if (link.process == widget.machine.process &&
            products.containsKey(link.tubeId) &&
            products.containsKey(link.sheetId) &&
            sources.containsKey(link.sourceId) &&
            link.counts.keys.any(
              (id) => products[id]?.parentProductId == link.tubeId,
            ))
          link.tubeId: link,
    };
    final link = links[_tube];
    final montages = _tubeMontages(
      widget.products,
      _tube,
    ).where((m) => link?.counts.containsKey(m.id) == true);
    final factor = link?.counts[_montage];
    final tubes = int.tryParse(_quantity.text);
    final scrap = int.tryParse(_scrap.text);
    final available = link == null
        ? 0
        : widget.available(link.sheetId, link.sourceId);
    final needed =
        factor != null &&
            tubes != null &&
            tubes > 0 &&
            tubes <= 2147483647 &&
            scrap != null &&
            scrap >= 0 &&
            scrap <= 2147483647
        ? tubes * factor + scrap
        : null;
    return FormShell(
      title: 'Saisir la production',
      subtitle: widget.machine.name,
      icon: _WorkspaceIcons.machines,
      child: links.isEmpty
          ? const Text(
              'Aucun tube lié pour cette machine. Demandez à l’administrateur de lier une tôle à un tube avec montage.',
            )
          : IgnorePointer(
              ignoring: _saving,
              child: Column(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SearchChoiceField(
                    label: 'Tube *',
                    options: {
                      for (final id in links.keys)
                        id: products[id]!.displayReference,
                    },
                    selected: {?_tube},
                    allowClear: false,
                    onChanged: (ids) => setState(() {
                      if (_tube != ids.single) _montage = null;
                      _tube = ids.single;
                    }),
                  ),
                  LiquidSelectFormField<String>(
                    key: ValueKey(_tube),
                    initialValue: _montage,
                    decoration: const InputDecoration(labelText: 'Montage *'),
                    items: [
                      for (final m in montages)
                        DropdownMenuItem(
                          value: m.id,
                          child: Text(_montageTitle(m)),
                        ),
                    ],
                    onChanged: link == null
                        ? null
                        : (id) => setState(() => _montage = id),
                  ),
                  _ProductionNumberInput(
                    controller: _quantity,
                    label: 'Nombre de tubes *',
                    onChanged: (_) => setState(() {}),
                  ),
                  _ProductionNumberInput(
                    controller: _scrap,
                    label: 'Quantité de déchets *',
                    helper: '1 déchet = 1 tôle',
                    onChanged: (_) => setState(() {}),
                  ),
                  if (link != null)
                    Glass(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 6,
                        children: [
                          Text(
                            products[link.sheetId]!.displayReference,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            '${sources[link.sourceId]!.name} · $available tôle(s) disponible(s)',
                          ),
                          if (factor != null) Text('$factor tôle(s) par tube'),
                          if (needed != null) ...[
                            Text(
                              '$tubes × $factor + $scrap = $needed tôle(s) à déduire',
                            ),
                            if (needed > available)
                              Text(
                                'Stock insuffisant',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  FilledButton(
                    onPressed:
                        _saving ||
                            link == null ||
                            needed == null ||
                            needed > available ||
                            needed > 2147483647
                        ? null
                        : () => _submit(link, _montage!, tubes!, scrap!),
                    child: const Text('Enregistrer la production'),
                  ),
                ],
              ),
            ),
    );
  }
}
