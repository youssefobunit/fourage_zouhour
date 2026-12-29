part of 'main.dart';

class CatalogFamiliesPage extends StatefulWidget {
  const CatalogFamiliesPage({
    super.key,
    required this.loadCategories,
    required this.admin,
    required this.onAddCategory,
    required this.onEditCategory,
    this.loadProducts,
    this.onSaveModel,
    this.onAddProduct,
  });

  final List<ProductCategory> Function() loadCategories;
  final bool admin;
  final Future<void> Function() onAddCategory;
  final Future<void> Function(ProductCategory) onEditCategory;
  final List<Product> Function()? loadProducts;
  final Future<void> Function(String, ProductModel)? onSaveModel;
  final Future<Product?> Function(ProductCategory, ProductModel?)? onAddProduct;

  @override
  State<CatalogFamiliesPage> createState() => _CatalogFamiliesPageState();
}

class _CatalogFamiliesPageState extends State<CatalogFamiliesPage> {
  Future<void> refreshAfter(Future<void> action) async {
    await action;
    if (mounted) setState(() {});
  }

  Future<void> editModel(
    ProductCategory category, [
    ProductModel? model,
  ]) async {
    final save = widget.onSaveModel;
    if (save == null) return;
    final products = widget.loadProducts?.call() ?? const <Product>[];
    final result = await Navigator.push<ProductModel>(
      context,
      MaterialPageRoute(
        builder: (_) => _CatalogModelEditor(
          category: category,
          initial: model,
          products: products,
          onAddProduct: !widget.admin || widget.onAddProduct == null
              ? null
              : () => widget.onAddProduct!(category, model),
        ),
      ),
    );
    if (result != null && mounted) {
      await refreshAfter(save(category.id, result));
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = widget.loadCategories();
    final products = {
      for (final product in widget.loadProducts?.call() ?? const <Product>[])
        product.id: product,
    };
    return Page(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHero(
            icon: _WorkspaceIcons.categories,
            title: 'Catégories',
            subtitle: 'Gérez les modèles et les produits par catégorie.',
            trailing: widget.admin
                ? IconButton.filled(
                    onPressed: () => refreshAfter(widget.onAddCategory()),
                    icon: const Icon(Icons.add),
                    tooltip: 'Ajouter une catégorie',
                  )
                : null,
          ),
          const SizedBox(height: 12),
          for (final category in categories)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Glass(
                child: ExpansionTile(
                  key: PageStorageKey(category.id),
                  leading: CategoryImage(category: category, size: 38),
                  title: Text(category.name),
                  subtitle: Text(
                    '${category.models.length} modèle(s) · ${category.productIds.length} produit(s)',
                  ),
                  children: [
                    if (widget.admin)
                      Wrap(
                        spacing: 8,
                        children: [
                          if (widget.onSaveModel != null)
                            TextButton.icon(
                              icon: const Icon(Icons.add),
                              label: const Text('Ajouter un modèle'),
                              onPressed: () => editModel(category),
                            ),
                          TextButton.icon(
                            icon: const Icon(PhosphorIconsRegular.pencilSimple),
                            label: const Text('Modifier la catégorie'),
                            onPressed: () =>
                                refreshAfter(widget.onEditCategory(category)),
                          ),
                        ],
                      ),
                    for (final model in category.models)
                      ExpansionTile(
                        key: PageStorageKey((category.id, model.id)),
                        leading: SizedBox.square(
                          dimension: 38,
                          child: _CatalogThumbnail(
                            bytes: model.image,
                            placeholder: const _AtelierIcon(
                              _WorkspaceIcons.products,
                              size: 38,
                            ),
                          ),
                        ),
                        title: Text(model.name),
                        subtitle: Text('${model.productIds.length} produit(s)'),
                        children: [
                          if (widget.admin && widget.onSaveModel != null)
                            Wrap(
                              spacing: 8,
                              children: [
                                TextButton.icon(
                                  icon: const Icon(Icons.add),
                                  label: const Text('Ajouter un produit'),
                                  onPressed: widget.onAddProduct == null
                                      ? null
                                      : () async {
                                          await widget.onAddProduct!(
                                            category,
                                            model,
                                          );
                                          if (mounted) setState(() {});
                                        },
                                ),
                                TextButton.icon(
                                  icon: const Icon(
                                    PhosphorIconsRegular.pencilSimple,
                                  ),
                                  label: const Text('Modifier le modèle'),
                                  onPressed: () => editModel(category, model),
                                ),
                              ],
                            ),
                          for (final id in model.productIds)
                            if (products[id] case final product?)
                              ListTile(
                                leading: const Icon(_WorkspaceIcons.products),
                                title: Text(product.displayReference),
                              ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CatalogModelEditor extends StatefulWidget {
  const _CatalogModelEditor({
    required this.category,
    required this.initial,
    required this.products,
    this.onAddProduct,
  });

  final ProductCategory category;
  final ProductModel? initial;
  final List<Product> products;
  final Future<Product?> Function()? onAddProduct;

  @override
  State<_CatalogModelEditor> createState() => _CatalogModelEditorState();
}

class _CatalogModelEditorState extends State<_CatalogModelEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initial?.name);
  late Set<String> _members = {...?widget.initial?.productIds};
  final _addedProducts = <String, String>{};
  late Uint8List? _image = widget.initial?.image;

  Future<void> _pickImage() async {
    final photo = await _pickWorkshopPhoto(context, ImageSource.gallery);
    if (photo != null && mounted) setState(() => _image = photo);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      ProductModel(
        id:
            widget.initial?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: _name.text.trim(),
        productIds: _members.toList(),
        image: _image,
      ),
    );
  }

  Future<MapEntry<String, String>?> _addProduct() async {
    final product = await widget.onAddProduct!();
    if (product == null || !mounted) return null;
    final entry = MapEntry(product.id, product.displayReference);
    setState(() {
      _addedProducts[entry.key] = entry.value;
      _members.add(entry.key);
    });
    return entry;
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final members = category.productIds.toSet();
    final options = {
      for (final product in widget.products)
        if (members.contains(product.id)) product.id: product.displayReference,
      ..._addedProducts,
    };
    return FormShell(
      icon: PhosphorIconsRegular.stack,
      title: widget.initial == null
          ? 'Ajouter un modèle'
          : 'Modifier le modèle',
      subtitle: category.name,
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _name,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Nom du modèle *',
                prefixIcon: Icon(PhosphorIconsRegular.stack, size: 19),
              ),
              validator: (text) {
                final name = text?.trim() ?? '';
                if (name.isEmpty ||
                    name.contains(RegExp(r'[<>\x00-\x1F\x7F]'))) {
                  return 'Indiquez un nom de modèle valide.';
                }
                if (category.models.any(
                  (item) =>
                      item.id != widget.initial?.id &&
                      _searchKey(item.name) == _searchKey(name),
                )) {
                  return 'Ce nom de modèle existe déjà dans la catégorie.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            ImageInput(
              bytes: _image,
              label: 'Photo du modèle (facultative)',
              onTap: _pickImage,
            ),
            if (_image != null)
              TextButton.icon(
                onPressed: () => setState(() => _image = null),
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Retirer la photo'),
              ),
            if (options.isNotEmpty || widget.onAddProduct != null) ...[
              const SizedBox(height: 8),
              SearchChoiceField(
                label: 'Produits du modèle',
                options: options,
                selected: _members,
                multiple: true,
                onAddOption: widget.onAddProduct == null ? null : _addProduct,
                onChanged: (ids) => setState(() {
                  _members = {
                    ..._members.difference({
                      ...options.keys,
                      ..._addedProducts.keys,
                    }),
                    ...ids,
                  };
                }),
              ),
              const SizedBox(height: 8),
              const Text(
                'Les produits sélectionnés sont déplacés vers ce modèle.',
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _save,
              child: const Text('Enregistrer le modèle'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CatalogThumbnail extends StatelessWidget {
  const _CatalogThumbnail({required this.bytes, required this.placeholder});

  final Uint8List? bytes;
  final Widget placeholder;

  @override
  Widget build(BuildContext context) {
    final data = bytes;
    final fallback = Center(child: placeholder);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: data == null || data.isEmpty
          ? fallback
          : Image.memory(
              data,
              width: double.infinity,
              height: double.infinity,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

class _CatalogFamilyEditor extends StatefulWidget {
  const _CatalogFamilyEditor({
    required this.initial,
    required this.categories,
    required this.otherNames,
  });
  final CatalogFamily? initial;
  final List<ProductCategory> categories;
  final Set<String> otherNames;

  @override
  State<_CatalogFamilyEditor> createState() => _CatalogFamilyEditorState();
}

class _CatalogFamilyEditorState extends State<_CatalogFamilyEditor> {
  late final name = TextEditingController(text: widget.initial?.name);
  late Set<String> categoryIds = {...?widget.initial?.categoryIds};

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void save() {
    final value = name.text.trim();
    if (value.isEmpty || value.contains(RegExp(r'[<>\x00-\x1F\x7F]'))) {
      return message(context, 'Indiquez un nom de famille valide.');
    }
    if (widget.otherNames.any(
      (item) => _searchKey(item) == _searchKey(value),
    )) {
      return message(context, 'Ce nom de famille existe déjà.');
    }
    Navigator.pop(
      context,
      CatalogFamily(
        id:
            widget.initial?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: value,
        categoryIds: categoryIds.toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormShell(
    icon: _WorkspaceIcons.categories,
    title: widget.initial == null
        ? 'Ajouter une famille'
        : 'Modifier la famille',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: name,
          maxLength: 120,
          decoration: const InputDecoration(labelText: 'Nom de la famille *'),
        ),
        if (widget.categories.isNotEmpty) ...[
          SearchChoiceField(
            label: 'Rattacher des catégories existantes',
            options: _choices(
              widget.categories,
              (item) => item.id,
              (item) => item.name,
            ),
            selected: categoryIds,
            multiple: true,
            onChanged: (ids) => setState(() => categoryIds = ids),
          ),
          const SizedBox(height: 8),
          const Text(
            'Les catégories sélectionnées sont déplacées vers cette famille.',
          ),
        ],
        const SizedBox(height: 12),
        FilledButton(
          onPressed: save,
          child: const Text('Enregistrer la famille'),
        ),
      ],
    ),
  );
}

class CatalogFamily {
  const CatalogFamily({
    required this.id,
    required this.name,
    this.categoryIds = const [],
  });

  final String id;
  final String name;
  final List<String> categoryIds;

  factory CatalogFamily.fromRow(Map<String, Object?> row) => CatalogFamily(
    id: row['id'] as String,
    name: row['name'] as String,
    categoryIds: List<String>.from(
      jsonDecode(row['category_ids'] as String) as List,
    ),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'name': name,
    'category_ids': jsonEncode(categoryIds),
  };
}

class _CatalogSection {
  const _CatalogSection(this.category, this.productIds);
  final ProductCategory category;
  final Set<String> productIds;

  List<ProductModel> get models {
    final remaining = {...productIds};
    return [
      for (final model in category.models)
        model.withProducts(model.productIds.where(remaining.remove)),
      if (remaining.isNotEmpty)
        ProductModel(
          id: '',
          name: 'Sans modèle',
          productIds: remaining.toList(),
        ),
    ];
  }
}

class _CatalogGroup {
  const _CatalogGroup(this.id, this.name, this.sections);
  final String id;
  final String name;
  final List<_CatalogSection> sections;
}

List<_CatalogGroup> _catalogGroups(
  List<ProductCategory> categories,
  List<CatalogFamily> legacyFamilies, {
  List<Product> products = const [],
}) {
  // Families are legacy-only. The visible hierarchy is Category → Model → Product.
  final explicitlyClassified = {
    for (final category in categories)
      if (category.id != _legacyCategoryId) ...category.productIds,
  };
  final groups = <_CatalogGroup>[];
  for (final category in categories) {
    final members = category.productIds.toSet();
    if (category.id == _legacyCategoryId) {
      members.removeAll(explicitlyClassified);
      if (category.name == 'Produits existants' &&
          category.image.isEmpty &&
          category.models.isEmpty) {
        continue;
      }
    }
    groups.add(
      _CatalogGroup(category.id, category.name, [
        _CatalogSection(category, members),
      ]),
    );
  }
  if (products.isNotEmpty) {
    final categorized = groups
        .expand((group) => group.sections)
        .expand((section) => section.productIds)
        .toSet();
    final loose = products
        .map(_catalogMembershipId)
        .where((id) => !categorized.contains(id))
        .toSet();
    if (loose.isNotEmpty) {
      groups.add(
        _CatalogGroup('', 'Sans catégorie', [
          _CatalogSection(
            ProductCategory(
              id: '',
              name: 'Sans catégorie',
              productIds: const [],
              image: Uint8List(0),
            ),
            loose,
          ),
        ]),
      );
    }
  }
  return groups;
}

ProductCategory? _lookupMachineCategory(
  String id,
  List<ProductCategory> categories,
  List<Product> products,
) {
  final saved = categories.where((category) => category.id == id).firstOrNull;
  if (saved != null || id != _legacyCategoryId) return saved;
  // Preserve the inputs available to older machines without recreating a row.
  final classified = categories
      .expand((category) => category.productIds)
      .toSet();
  return ProductCategory(
    id: id,
    name: 'Sans catégorie',
    productIds: [
      for (final product in products)
        if (!classified.contains(product.id)) product.id,
    ],
    image: Uint8List(0),
  );
}

String _catalogMembershipId(Product product) =>
    product.parentProductId != null && product.isManufacturedVariant
    ? product.parentProductId!
    : product.id;

class _CatalogInventory {
  _CatalogInventory(List<Product> products, this.depots, this.depotStock) {
    final recipeIds = <String>{};
    final montageIds = <String>{};
    for (final product in products) {
      if (!product.isManufacturedVariant) continue;
      recipeIds.add(product.parentProductId!);
      if (product.isTubeMontage) montageIds.add(product.parentProductId!);
    }
    for (final product in products) {
      // Recipes carry the stock of their variants. Tube bases can also be stocked.
      if (recipeIds.contains(product.id) && !montageIds.contains(product.id)) {
        continue;
      }
      (_byMembership[_catalogMembershipId(product)] ??= []).add(product.id);
      _weights[product.id] = product.kilogramsPerPiece;
    }
  }

  final List<Depot> depots;
  final int Function(String, String) depotStock;
  final _byMembership = <String, List<String>>{};
  final _weights = <String, double>{};

  int quantity(String productId, int Function(String) stock) =>
      (_byMembership[productId] ?? [productId]).fold(
        0,
        (total, id) => total + stock(id),
      );

  double weight(String productId, int Function(String) stock) =>
      (_byMembership[productId] ?? [productId]).fold(
        0.0,
        (total, id) => total + stock(id) * (_weights[id] ?? 0),
      );

  String depotLabel(Iterable<String> ids) {
    final productIds = ids.expand(
      (id) => _byMembership[id] ?? const <String>[],
    );
    final names = [
      for (final depot in depots)
        if (productIds.any((id) => depotStock(id, depot.id) > 0)) depot.name,
    ];
    return names.isEmpty ? 'Aucun dépôt avec du stock' : names.join(' · ');
  }
}

class _CatalogStockTotals {
  _CatalogStockTotals(List<Product> products, int Function(String) stock) {
    final templateIds = {
      for (final product in products)
        if (product.isManufacturedVariant) product.parentProductId!,
    };
    for (final product in products) {
      if (templateIds.contains(product.id)) continue;
      final unit = product.isOther
          ? product.stockUnit
          : product.hoseManagedByMeter
          ? InventoryUnit.meter
          : InventoryUnit.piece;
      final totals = _byMembership.putIfAbsent(
        _catalogMembershipId(product),
        () => {},
      );
      totals[unit] = (totals[unit] ?? 0) + stock(product.id);
    }
  }

  final _byMembership = <String, Map<InventoryUnit, int>>{};

  String label(Iterable<String> ids) {
    final totals = <InventoryUnit, int>{};
    for (final id in ids) {
      _byMembership[id]?.forEach((unit, quantity) {
        totals[unit] = (totals[unit] ?? 0) + quantity;
      });
    }
    final parts = [
      for (final unit in InventoryUnit.values)
        if (totals[unit] case final quantity?) '$quantity ${unit.shortLabel}',
    ];
    return 'Stock total : ${parts.isEmpty ? '0' : parts.join(' · ')}';
  }
}

Map<String, String> _choices<T>(
  Iterable<T> values,
  String Function(T) id,
  String Function(T) label,
) => {for (final value in values) id(value): label(value)};

String _partnerLabel(String name, String company) =>
    [name.trim(), company.trim()].where((text) => text.isNotEmpty).join(' · ');

String _searchKey(String text) {
  var value = text.trim().toLowerCase();
  const replacements = {
    'àâäáã': 'a',
    'ç': 'c',
    'éèêë': 'e',
    'îïí': 'i',
    'ôöó': 'o',
    'ùûüú': 'u',
    'ÿ': 'y',
    'œ': 'oe',
  };
  for (final entry in replacements.entries) {
    value = value.replaceAll(RegExp('[${entry.key}]'), entry.value);
  }
  return value;
}

class SearchChoiceField extends StatelessWidget {
  const SearchChoiceField({
    super.key,
    required this.label,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.multiple = false,
    this.allowClear = true,
    this.onAddOption,
  });

  final String label;
  final Map<String, String> options;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;
  final bool multiple;
  final bool allowClear;
  final Future<MapEntry<String, String>?> Function()? onAddOption;

  @override
  Widget build(BuildContext context) {
    final summary = selected
        .map((value) => options[value])
        .whereType<String>()
        .join(', ');
    return InkWell(
      onTap: () async {
        final result = await showDialog<Set<String>>(
          context: context,
          builder: (_) => _SearchChoiceDialog(
            label: label,
            options: options,
            selected: selected,
            multiple: multiple,
            allowClear: allowClear,
            onAddOption: onAddOption,
          ),
        );
        if (result != null && context.mounted) onChanged(result);
      },
      child: InputDecorator(
        isEmpty: summary.isEmpty,
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(_WorkspaceIcons.search),
          suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded),
        ),
        child: Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

class _SearchChoiceDialog extends StatefulWidget {
  const _SearchChoiceDialog({
    required this.label,
    required this.options,
    required this.selected,
    required this.multiple,
    required this.allowClear,
    this.onAddOption,
  });

  final String label;
  final Map<String, String> options;
  final Set<String> selected;
  final bool multiple;
  final bool allowClear;
  final Future<MapEntry<String, String>?> Function()? onAddOption;

  @override
  State<_SearchChoiceDialog> createState() => _SearchChoiceDialogState();
}

class _SearchChoiceDialogState extends State<_SearchChoiceDialog> {
  late final selected = {...widget.selected};
  late final options = {...widget.options};
  final search = TextEditingController();
  final scroll = ScrollController();
  String? newestOption;
  bool adding = false;
  String query = '';

  @override
  void dispose() {
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> addOption() async {
    setState(() => adding = true);
    FocusScope.of(context).unfocus();
    try {
      final option = await widget.onAddOption!();
      if (option == null || !mounted) return;
      search.clear();
      setState(() {
        query = '';
        options[option.key] = option.value;
        selected.add(option.key);
        newestOption = option.key;
      });
      if (scroll.hasClients) scroll.jumpTo(0);
    } finally {
      if (mounted) setState(() => adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final matches = [
      if (options[newestOption] case final newest?
          when _searchKey(newest).contains(query))
        MapEntry(newestOption!, newest),
      ...options.entries.where(
        (entry) =>
            entry.key != newestOption &&
            _searchKey(entry.value).contains(query),
      ),
    ];
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(widget.label),
      content: SizedBox(
        width: 420,
        height: min(
          340.0,
          66.0 +
              56 * max(1, options.length) +
              (widget.onAddOption == null ? 0 : 48),
        ),
        child: Column(
          children: [
            TextField(
              controller: search,
              autofocus: widget.onAddOption == null,
              decoration: const InputDecoration(
                labelText: 'Rechercher par nom',
                prefixIcon: Icon(_WorkspaceIcons.search),
              ),
              onChanged: (value) => setState(() => query = _searchKey(value)),
            ),
            const SizedBox(height: 8),
            if (widget.onAddOption != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: adding ? null : addOption,
                  icon: const Icon(Icons.add),
                  label: const Text('Ajouter un produit'),
                ),
              ),
            Expanded(
              child: matches.isEmpty
                  ? const Center(child: Text('Aucun résultat'))
                  : ListView.builder(
                      controller: scroll,
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final entry = matches[index];
                        if (!widget.multiple) {
                          final selectedItem = selected.contains(entry.key);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => Navigator.pop(context, {entry.key}),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 11,
                                ),
                                decoration: BoxDecoration(
                                  color: selectedItem
                                      ? scheme.primary.withValues(alpha: .18)
                                      : scheme.surfaceContainerHigh.withValues(
                                          alpha: .56,
                                        ),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: selectedItem
                                        ? scheme.primary.withValues(alpha: .56)
                                        : scheme.outline.withValues(alpha: .50),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      _WorkspaceIcons.products,
                                      color: selectedItem
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant,
                                      size: 19,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(child: Text(entry.value)),
                                    if (selectedItem)
                                      Icon(
                                        Icons.check_rounded,
                                        color: scheme.primary,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }
                        final selectedItem = selected.contains(entry.key);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Material(
                            color: selectedItem
                                ? scheme.primary.withValues(alpha: .18)
                                : scheme.surfaceContainerHigh.withValues(
                                    alpha: .56,
                                  ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: selectedItem
                                    ? scheme.primary.withValues(alpha: .56)
                                    : scheme.outline.withValues(alpha: .50),
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: CheckboxListTile(
                              value: selectedItem,
                              title: Text(entry.value),
                              controlAffinity: ListTileControlAffinity.leading,
                              dense: true,
                              onChanged: (checked) => setState(() {
                                if (checked == true) {
                                  selected.add(entry.key);
                                } else {
                                  selected.remove(entry.key);
                                }
                              }),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        if (widget.allowClear)
          TextButton(
            onPressed: () => Navigator.pop(context, <String>{}),
            child: const Text('Tout afficher'),
          ),
        if (widget.multiple)
          FilledButton(
            onPressed: () => Navigator.pop(context, selected),
            child: const Text('Appliquer'),
          ),
      ],
    );
  }
}

bool transferMatchesDepots(StockTransfer item, String? first, String? second) {
  bool includes(String depot) =>
      item.sourceDepotId == depot || item.destinationDepotId == depot;
  if (first != null && !includes(first)) return false;
  return second == null || includes(second);
}

class _TransferDepotFields extends StatelessWidget {
  const _TransferDepotFields({
    required this.depots,
    required this.first,
    required this.second,
    required this.onChanged,
  });
  final List<Depot> depots;
  final String? first;
  final String? second;
  final void Function(String?, String?) onChanged;

  @override
  Widget build(BuildContext context) {
    final options = _choices(depots, (item) => item.id, (item) => item.name);
    return Column(
      children: [
        SearchChoiceField(
          label: 'Dépôt concerné',
          options: options,
          selected: {?first},
          onChanged: (ids) {
            final value = ids.firstOrNull;
            onChanged(value, value == null || value == second ? null : second);
          },
        ),
        if (first != null) ...[
          const SizedBox(height: 8),
          SearchChoiceField(
            label: 'Autre dépôt (facultatif)',
            options: {...options}..remove(first),
            selected: {?second},
            onChanged: (ids) => onChanged(first, ids.firstOrNull),
          ),
        ],
      ],
    );
  }
}
