part of 'main.dart';

const _standardTubeMontages = [1500, 3000, 4500, 6000];

String _montageLabel(int millimetres) =>
    '${(millimetres / 1000).toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '')} m';

List<Product> _tubeMontages(Iterable<Product> products, String? tubeId) => [
  if (tubeId != null)
    for (final product in products)
      if (product.parentProductId == tubeId && product.isTubeMontage) product,
]..sort((a, b) => a.width.compareTo(b.width));

Product _tubeMontageProduct(
  Product tube,
  int millimetres,
  int stock,
  String depotId, {
  Product? existing,
}) => Product(
  id: '${tube.id}-montage-$millimetres',
  name: '${tube.name} · Montage ${_montageLabel(millimetres)}',
  // The product schema stores the entered "Longueur" in width, in metres.
  width: millimetres / 1000,
  lengthMeters: tube.lengthMeters,
  lengthUnit: tube.lengthUnit,
  thickness: tube.thickness,
  diameter: tube.diameter,
  diameterIsExternal: tube.diameterIsExternal,
  kind: ProductKind.manufactured,
  initialStock: stock,
  initialDepotId: depotId,
  material: tube.material,
  parentProductId: tube.id,
  reference: existing?.reference ?? '',
  image: existing?.image,
  productionInput: tube.canBeUsedInMachine,
  productionOutput: true,
  catalogType: tube.catalogType,
);

class _MontageDraft {
  String quantity = '0';
  String? depotId;
}

Future<int?> _askMontageLength(BuildContext context, Set<int> existing) {
  return showDialog<int>(
    context: context,
    builder: (_) => _MontageLengthDialog(existing: existing),
  );
}

class _MontageLengthDialog extends StatefulWidget {
  const _MontageLengthDialog({required this.existing});

  final Set<int> existing;

  @override
  State<_MontageLengthDialog> createState() => _MontageLengthDialogState();
}

class _MontageLengthDialogState extends State<_MontageLengthDialog> {
  final _form = GlobalKey<FormState>();
  var _millimetres = 0;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ajouter une longueur de montage'),
    content: Form(
      key: _form,
      child: TextFormField(
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: 'Longueur (m)'),
        validator: (input) {
          final text = (input ?? '').trim().replaceAll(',', '.');
          final metres = double.tryParse(text);
          if (!RegExp(r'^\d+(?:\.\d{1,3})?$').hasMatch(text) ||
              metres == null ||
              metres <= 0 ||
              metres > 9007199254740) {
            return 'Saisissez une longueur positive avec au plus trois décimales.';
          }
          _millimetres = (metres * 1000).round();
          if (widget.existing.contains(_millimetres)) {
            return 'Cette longueur est déjà proposée.';
          }
          return null;
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, _millimetres);
          }
        },
        child: const Text('Ajouter'),
      ),
    ],
  );
}
