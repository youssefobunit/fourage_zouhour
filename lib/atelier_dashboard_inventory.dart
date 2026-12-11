part of 'main.dart';

class DashboardInventory {
  const DashboardInventory({
    this.products = const [],
    this.depots = const [],
    this.additions = const [],
    this.sales = const [],
    this.returns = const [],
    this.transfers = const [],
    this.consumptions = const [],
    this.productionMovements = const [],
    this.operations = const [],
    this.machines = const [],
  });

  final List<Product> products;
  final List<Depot> depots;
  final List<StockAddition> additions;
  final List<Sale> sales;
  final List<SaleReturn> returns;
  final List<StockTransfer> transfers;
  final List<StockConsumption> consumptions;
  final List<DashboardMovement> productionMovements;
  final List<Operation> operations;
  final List<FactoryMachine> machines;

  Iterable<DashboardMovement> get _movements sync* {
    yield* productionMovements;
    for (final entry in additions.where((entry) => !entry.draft)) {
      yield (
        date: entry.addedAt,
        reference: entry.receiptNumber,
        productId: entry.productId,
        depotId: entry.depotId,
        fromDepot: null,
        quantity: entry.pieces,
        label: entry.pieces < 0 ? 'Retour fournisseur' : 'Entrée',
      );
    }
    for (final sale in sales.where((sale) => !sale.draft)) {
      yield (
        date: sale.createdAt,
        reference: sale.id,
        productId: sale.productId,
        depotId: sale.depotId,
        fromDepot: null,
        quantity: -sale.pieces,
        label: 'Sortie',
      );
    }
    for (final entry in returns.where(
      (entry) => entry.status == ReturnValidationStatus.approved,
    )) {
      yield (
        date: entry.createdAt,
        reference: entry.id,
        productId: entry.productId,
        depotId: entry.depotId,
        fromDepot: null,
        quantity: entry.pieces,
        label: 'Retour client',
      );
    }
    for (final entry in consumptions) {
      yield (
        date: entry.createdAt,
        reference: entry.reference,
        productId: entry.productId,
        depotId: entry.depotId,
        fromDepot: null,
        quantity: -entry.pieces,
        label: 'Consommation interne',
      );
    }
    for (final transfer in transfers.where((transfer) => !transfer.draft)) {
      yield (
        date: transfer.createdAt,
        reference: transfer.id,
        productId: transfer.productId,
        depotId: transfer.destinationDepotId,
        fromDepot: transfer.sourceDepotId,
        quantity: transfer.pieces,
        label: 'Transfert',
      );
    }
    final outputs = {
      for (final machine in machines) machine.id: machine.outputId,
    };
    for (final operation in operations) {
      final end = operation.validatedAt ?? operation.finishedAt;
      if (!operation.externalProduction || !operation.completionDraft) {
        yield (
          date: operation.externalProduction
              ? end ?? operation.startedAt
              : operation.startedAt,
          reference: operation.id,
          productId: operation.productId,
          depotId: operation.sourceDepotId,
          fromDepot: null,
          quantity: -operation.pieces,
          label: 'Production · sortie',
        );
      }
      if (operation.active || operation.completionDraft || end == null) {
        continue;
      }
      for (final (productId, depotId, quantity, label) in [
        (
          operation.outputProductId ?? outputs[operation.machineId],
          operation.outputDepotId ?? 'general-depot',
          operation.outputPieces ?? 0,
          'Production · entrée',
        ),
        (
          operation.productId,
          operation.remainderDepotId,
          operation.remainderPieces,
          'Reste',
        ),
        (
          operation.scrapProductId,
          operation.scrapDepotId,
          operation.scrapPieces,
          'Chute',
        ),
      ]) {
        if (productId == null || depotId == null || quantity == 0) continue;
        yield (
          date: end,
          reference: operation.id,
          productId: productId,
          depotId: depotId,
          fromDepot: null,
          quantity: quantity,
          label: label,
        );
      }
    }
  }
}

typedef DashboardMovement = ({
  DateTime date,
  String reference,
  String productId,
  String depotId,
  String? fromDepot,
  int quantity,
  String label,
});

enum _DashboardPeriod {
  today('Aujourd’hui'),
  week('7 jours'),
  month('30 jours'),
  year('Cette année');

  const _DashboardPeriod(this.label);
  final String label;

  DateTime start(DateTime day) => switch (this) {
    today => day,
    week => DateTime(day.year, day.month, day.day - 6),
    month => DateTime(day.year, day.month, day.day - 29),
    year => DateTime(day.year),
  };

  List<DateTime> endDates(DateTime day) {
    final first = start(day);
    final tomorrow = DateTime(day.year, day.month, day.day + 1);
    if (this == today) return [first, tomorrow];
    if (this == year) {
      return [
        first,
        for (var month = 2; month <= day.month; month++)
          DateTime(day.year, month),
        tomorrow,
      ];
    }
    final step = this == week ? 1 : 3;
    return [
      first,
      for (
        var dayOffset = step;
        DateTime(
          first.year,
          first.month,
          first.day + dayOffset,
        ).isBefore(tomorrow);
        dayOffset += step
      )
        DateTime(first.year, first.month, first.day + dayOffset),
      tomorrow,
    ];
  }
}

enum _StockHealth {
  good('Stock satisfaisant', '> 15'),
  medium('Stock moyen', '6 à 15'),
  low('Stock faible', '1 à 5'),
  empty('En rupture', '≤ 0');

  const _StockHealth(this.label, this.range);
  final String label;
  final String range;

  static _StockHealth of(int quantity) => switch (quantity) {
    <= 0 => empty,
    <= 5 => low,
    <= 15 => medium,
    _ => good,
  };

  Color color(ColorScheme scheme) => switch (this) {
    good =>
      scheme.brightness == Brightness.dark
          ? const Color(0xFF62D9AC)
          : const Color(0xFF13845E),
    medium => scheme.primary,
    low =>
      scheme.brightness == Brightness.dark
          ? const Color(0xFFFFC47F)
          : const Color(0xFF9B5417),
    empty =>
      scheme.brightness == Brightness.dark
          ? const Color(0xFFFF9EA9)
          : const Color(0xFFB6374D),
  };
}

class _DashboardStats {
  _DashboardStats(
    DashboardInventory inventory, {
    required _DashboardPeriod period,
    required bool meters,
    required DateTime now,
  }) : products = {
         for (final product in inventory.products) product.id: product,
       },
       depots = {for (final depot in inventory.depots) depot.id: depot.name} {
    final day = DateUtils.dateOnly(now);
    final firstDay = period.start(day);
    final endDates = period.endDates(day);
    final balances = <String, int>{};
    bool selectedUnit(String id) => products[id]?.hoseManagedByMeter == meters;
    for (final product in products.values) {
      if (!depots.containsKey(product.initialDepotId)) continue;
      balances[product.id] = product.initialStock;
      if (selectedUnit(product.id)) {
        quantities[product.initialDepotId] =
            (quantities[product.initialDepotId] ?? 0) + product.initialStock;
      }
    }

    final movements =
        inventory._movements
            .where(
              (movement) =>
                  movement.quantity != 0 &&
                  products.containsKey(movement.productId),
            )
            .toList()
          ..sort((a, b) => a.date.compareTo(b.date));
    final selectedDeltas = <(DateTime, int)>[];
    for (final movement in movements) {
      final inDepot = depots.containsKey(movement.depotId);
      final fromDepot = movement.fromDepot;
      final outDepot = fromDepot != null && depots.containsKey(fromDepot);
      if (!inDepot && !outDepot) continue;
      final delta =
          (inDepot ? movement.quantity : 0) -
          (outDepot ? movement.quantity : 0);
      balances.update(
        movement.productId,
        (value) => value + delta,
        ifAbsent: () => delta,
      );
      if (!selectedUnit(movement.productId)) continue;
      if (inDepot) {
        quantities.update(
          movement.depotId,
          (value) => value + movement.quantity,
          ifAbsent: () => movement.quantity,
        );
      }
      if (outDepot) {
        quantities.update(
          fromDepot,
          (value) => value - movement.quantity,
          ifAbsent: () => -movement.quantity,
        );
      }
      final date = movement.date.toLocal();
      if (delta != 0) selectedDeltas.add((date, delta));
      if (!date.isBefore(firstDay) && date.isBefore(endDates.last)) {
        if (recent.length == 8) recent.removeAt(0);
        recent.add(movement);
        if (delta > 0) {
          entries += delta;
        } else {
          exits -= delta;
        }
      }
    }

    for (final id in products.keys) {
      final status = _StockHealth.of(balances[id] ?? 0);
      health[status] = health[status]! + 1;
    }
    total = quantities.values.fold(0, (sum, value) => sum + value);
    // Initial stock has no recorded date, so it is the opening balance.
    var balance =
        total - selectedDeltas.fold<int>(0, (sum, entry) => sum + entry.$2);
    var index = 0;
    for (final end in endDates) {
      while (index < selectedDeltas.length &&
          selectedDeltas[index].$1.isBefore(end)) {
        balance += selectedDeltas[index++].$2;
      }
      history.add((
        date: end.subtract(const Duration(milliseconds: 1)),
        quantity: balance,
      ));
    }
  }

  final Map<String, Product> products;
  final Map<String, String> depots;
  final quantities = <String, int>{};
  final health = {for (final status in _StockHealth.values) status: 0};
  final history = <({DateTime date, int quantity})>[];
  final recent = <DashboardMovement>[];
  int total = 0;
  int entries = 0;
  int exits = 0;

  String depotLabel(DashboardMovement movement) {
    final destination = depots[movement.depotId] ?? 'Dépôt inconnu';
    final origin = movement.fromDepot;
    return origin == null
        ? destination
        : '${depots[origin] ?? 'Dépôt inconnu'} → $destination';
  }
}
