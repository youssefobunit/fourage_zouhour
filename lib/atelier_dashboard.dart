part of 'main.dart';

abstract final class _WorkspaceIcons {
  static const home = PhosphorIconsRegular.houseSimple;
  static const products = PhosphorIconsRegular.cube;
  static const stock = PhosphorIconsRegular.warehouse;
  static const machines = PhosphorIconsRegular.factory;
  static const categories = PhosphorIconsRegular.folders;
  static const validation = PhosphorIconsRegular.shieldCheck;
  static const checks = PhosphorIconsRegular.listChecks;
  static const team = PhosphorIconsRegular.usersThree;
  static const analytics = PhosphorIconsRegular.chartBar;
  static const activity = PhosphorIconsRegular.bellSimple;
  static const search = PhosphorIconsRegular.magnifyingGlass;
  static const excel = PhosphorIconsRegular.fileXls;
  static const light = PhosphorIconsRegular.sunDim;
  static const dark = PhosphorIconsRegular.moonStars;
  static const pending = PhosphorIconsRegular.clockCountdown;
  static const purchase = PhosphorIconsRegular.shoppingCartSimple;
  static const sale = PhosphorIconsRegular.cashRegister;
  static const registers = PhosphorIconsRegular.clipboardText;
  static const payments = PhosphorIconsRegular.wallet;
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({
    super.key,
    required this.user,
    required this.machineCount,
    required this.pendingReviews,
    required this.onProducts,
    required this.onStock,
    required this.onMachines,
    required this.onTeam,
    required this.onValidation,
    required this.onCategories,
    required this.onReviews,
    this.inventory = const DashboardInventory(),
    this.onDepots,
    this.onRecords,
    this.onPurchase,
    this.onSale,
  });

  final AppUser user;
  final int machineCount;
  final int pendingReviews;
  final DashboardInventory inventory;
  final VoidCallback onProducts;
  final VoidCallback onStock;
  final VoidCallback onMachines;
  final VoidCallback onTeam;
  final VoidCallback onValidation;
  final VoidCallback onCategories;
  final VoidCallback onReviews;
  final VoidCallback? onDepots;
  final VoidCallback? onRecords;
  final VoidCallback? onPurchase;
  final VoidCallback? onSale;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  _DashboardPeriod period = _DashboardPeriod.year;
  bool meters = false;

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final scheme = Theme.of(context).colorScheme;
    final canSeeStock = user.canAccess(AppPage.stock);
    final canWriteStock = canSeeStock && user.canWritePage(AppPage.stock);
    final products = widget.inventory.products;
    final hasMeters = products.any((product) => product.hoseManagedByMeter);
    final hasPieces = products.any((product) => !product.hoseManagedByMeter);
    final showMeters = hasMeters && (meters || !hasPieces);
    final unit = showMeters ? 'm' : 'pièces';
    final name = user.fullName.trim().split(RegExp(r'\s+')).first;
    final stats = canSeeStock
        ? _DashboardStats(
            widget.inventory,
            period: period,
            meters: showMeters,
            now: DateTime.now(),
          )
        : null;
    final shortcuts = [
      if (user.canAccess(AppPage.products)) ...[
        ('Produits', _WorkspaceIcons.products, widget.onProducts),
        ('Catégories', _WorkspaceIcons.categories, widget.onCategories),
      ],
      if (canSeeStock) ('Stock', _WorkspaceIcons.stock, widget.onStock),
      if (user.canAccess(AppPage.machines)) ...[
        (
          'Machines de l’atelier (${widget.machineCount})',
          _WorkspaceIcons.machines,
          widget.onMachines,
        ),
        (
          'Contrôles en attente (${widget.pendingReviews})',
          _WorkspaceIcons.pending,
          widget.onReviews,
        ),
      ],
      if (user.canValidate && user.canAccess(AppPage.validation))
        ('Validations', _WorkspaceIcons.validation, widget.onValidation),
    ];

    return Material(
      color: Colors.transparent,
      child: Page(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final wide = width >= 830;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                _DashboardPanel(
                  featured: true,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 14,
                    runSpacing: 14,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 5,
                        children: [
                          Text(
                            'VUE D’ENSEMBLE',
                            style: TextStyle(
                              color: _dashboardAccent(scheme),
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.1,
                            ),
                          ),
                          Text(
                            name.isEmpty ? 'Bonjour' : 'Bonjour, $name',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: wide ? 27 : 23,
                              color: scheme.onSurface,
                              letterSpacing: -.6,
                            ),
                          ),
                          Text(
                            canSeeStock
                                ? 'Suivez votre stock et vos opérations.'
                                : 'Bienvenue sur votre espace de gestion.',
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (user.canAccess(AppPage.team))
                            OutlinedButton.icon(
                              onPressed: widget.onTeam,
                              icon: const Icon(_WorkspaceIcons.team, size: 18),
                              label: const Text('Équipe'),
                            ),
                          if (canWriteStock &&
                              (widget.onPurchase != null ||
                                  widget.onSale != null))
                            PopupMenuButton<VoidCallback>(
                              tooltip: 'Nouveau mouvement',
                              onSelected: (action) => action(),
                              itemBuilder: (_) => [
                                if (widget.onPurchase case final purchase?)
                                  PopupMenuItem(
                                    value: purchase,
                                    child: const Text('Nouvel achat'),
                                  ),
                                if (widget.onSale case final sale?)
                                  PopupMenuItem(
                                    value: sale,
                                    child: const Text('Nouvelle vente'),
                                  ),
                              ],
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: _dashboardAccent(scheme),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 13,
                                    vertical: 13,
                                  ),
                                  child: Text(
                                    '+  Nouveau mouvement',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                      color:
                                          scheme.brightness == Brightness.dark
                                          ? scheme.surface
                                          : Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (stats != null) ...[
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 10,
                    runSpacing: 6,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final option in _DashboardPeriod.values)
                            ChoiceChip(
                              label: Text(option.label),
                              showCheckmark: false,
                              side: BorderSide(
                                color: scheme.outline.withValues(alpha: .55),
                              ),
                              selectedColor: scheme.primaryContainer,
                              backgroundColor: scheme.surface.withValues(
                                alpha: .72,
                              ),
                              labelStyle: TextStyle(
                                fontSize: width < 500 ? 11 : 13,
                              ),
                              labelPadding: EdgeInsets.symmetric(
                                horizontal: width < 500 ? 2 : 5,
                              ),
                              selected: option == period,
                              onSelected: (_) =>
                                  setState(() => period = option),
                            ),
                        ],
                      ),
                      if (hasPieces && hasMeters)
                        SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: false, label: Text('Pièces')),
                            ButtonSegment(value: true, label: Text('Mètres')),
                          ],
                          selected: {showMeters},
                          onSelectionChanged: (selection) =>
                              setState(() => meters = selection.single),
                        ),
                    ],
                  ),
                  _DashboardIndicators(stats: stats, unit: unit, width: width),
                  _DashboardPanels(
                    wide: wide,
                    firstFlex: 7,
                    first: _DashboardPanel(
                      title: 'Évolution du stock',
                      subtitle: 'Solde après chaque entrée ou sortie',
                      child: _DashboardHistory(
                        key: ValueKey((period, showMeters)),
                        history: stats.history,
                        unit: unit,
                      ),
                    ),
                    second: _DashboardPanel(
                      minHeight: 307,
                      title: 'Stock par dépôt',
                      subtitle: 'Quantités disponibles · $unit',
                      action: widget.onDepots,
                      actionLabel: 'Voir les dépôts',
                      child: _DashboardDepots(stats: stats),
                    ),
                  ),
                  _DashboardPanels(
                    wide: wide,
                    firstFlex: 5,
                    first: _DashboardPanel(
                      title: 'Santé du stock',
                      subtitle:
                          'Niveaux par produit, dans son unité de stockage',
                      child: _DashboardHealth(stats: stats),
                    ),
                    second: _DashboardPanel(
                      title: 'Mouvements récents',
                      subtitle: 'Entrées, sorties et transferts de la période',
                      action: widget.onRecords,
                      actionLabel: 'Tout voir',
                      child: _DashboardRecent(stats: stats, unit: unit),
                    ),
                  ),
                ],
                if (shortcuts.isNotEmpty)
                  _DashboardPanel(
                    title: 'Accès rapide',
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (label, icon, action) in shortcuts)
                          OutlinedButton.icon(
                            icon: Icon(icon, size: 18),
                            onPressed: action,
                            label: Text(label),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

String _dashboardNumber(int value) => value.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => '\u202f',
);

Color _dashboardAccent(ColorScheme scheme) =>
    scheme.brightness == Brightness.dark
    ? scheme.primary
    : AppPalette.primaryDark;

class _DashboardIndicators extends StatelessWidget {
  const _DashboardIndicators({
    required this.stats,
    required this.unit,
    required this.width,
  });

  final _DashboardStats stats;
  final String unit;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _dashboardAccent(scheme);
    final metrics = [
      (
        'Total produits',
        stats.products.length,
        'Références au catalogue',
        _WorkspaceIcons.products,
        accent,
      ),
      (
        'Stock total',
        stats.total,
        '${unit == 'm' ? 'Mètres' : 'Pièces'} en stock',
        _WorkspaceIcons.stock,
        accent,
      ),
      (
        'Entrées',
        stats.entries,
        '$unit sur la période',
        PhosphorIconsRegular.arrowDownLeft,
        _StockHealth.good.color(scheme),
      ),
      (
        'Stock faible',
        stats.health[_StockHealth.low]!,
        '1 à 5 par produit',
        Icons.warning_amber_rounded,
        _StockHealth.low.color(scheme),
      ),
      (
        'En rupture',
        stats.health[_StockHealth.empty]!,
        'Stock nul ou négatif',
        Icons.remove_circle_outline,
        _StockHealth.empty.color(scheme),
      ),
      (
        'Sorties',
        stats.exits,
        '$unit sur la période',
        PhosphorIconsRegular.arrowUpRight,
        accent,
      ),
    ];
    const gap = 10.0;
    final columns = width >= 1050
        ? 6
        : width >= 540
        ? 3
        : width >= 245
        ? 2
        : 1;
    return Wrap(
      key: const ValueKey('atelier-overview'),
      spacing: gap,
      runSpacing: gap,
      children: [
        for (final (label, value, detail, icon, color) in metrics)
          SizedBox(
            width: (width - (columns - 1) * gap) / columns,
            child: _DashboardPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Row(
                    children: [
                      Icon(icon, color: color, size: 17),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          label,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    _dashboardNumber(value),
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                      height: 1.15,
                    ),
                  ),
                  Text(
                    detail,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _DashboardPanels extends StatelessWidget {
  const _DashboardPanels({
    required this.wide,
    required this.firstFlex,
    required this.first,
    required this.second,
  });

  final bool wide;
  final int firstFlex;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [first, second],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        Expanded(flex: firstFlex, child: first),
        Expanded(flex: 12 - firstFlex, child: second),
      ],
    );
  }
}

class _DashboardPanel extends StatelessWidget {
  const _DashboardPanel({
    required this.child,
    this.title,
    this.subtitle,
    this.action,
    this.actionLabel,
    this.featured = false,
    this.minHeight = 0,
  });

  final Widget child;
  final String? title;
  final String? subtitle;
  final VoidCallback? action;
  final String? actionLabel;
  final bool featured;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      decoration: BoxDecoration(
        color: (dark ? scheme.surface : Colors.white).withValues(
          alpha: dark ? .91 : .9,
        ),
        gradient: featured
            ? LinearGradient(
                colors: [
                  dark ? scheme.surface : Colors.white,
                  Color.alphaBlend(
                    scheme.primary.withValues(alpha: .14),
                    scheme.surface,
                  ),
                ],
              )
            : null,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: scheme.outline.withValues(alpha: dark ? .36 : .58),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(featured ? 20 : 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (title case final heading?) ...[
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            heading,
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (subtitle case final description?)
                          Text(
                            description,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (action != null && actionLabel != null)
                    TextButton(
                      onPressed: action,
                      child: Text(
                        actionLabel!,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
              Divider(height: 20, color: scheme.outline.withValues(alpha: .4)),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

class _DashboardDepots extends StatelessWidget {
  const _DashboardDepots({required this.stats});
  final _DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ordered = stats.depots.entries.toList()
      ..sort(
        (a, b) => (stats.quantities[b.key] ?? 0).compareTo(
          stats.quantities[a.key] ?? 0,
        ),
      );
    final totalPositive = stats.quantities.values.fold(
      0,
      (sum, amount) => sum + max(0, amount),
    );
    if (ordered.isEmpty) return const Text('Aucun dépôt enregistré.');
    return Column(
      spacing: 13,
      children: [
        for (final depot in ordered.take(5)) ...[
          Row(
            children: [
              Expanded(
                child: Text(depot.value, style: const TextStyle(fontSize: 13)),
              ),
              Text(
                _dashboardNumber(stats.quantities[depot.key] ?? 0),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: totalPositive == 0
                  ? 0
                  : max(0, stats.quantities[depot.key] ?? 0) / totalPositive,
              color: _dashboardAccent(scheme),
              backgroundColor: scheme.outline.withValues(alpha: .25),
              minHeight: 5,
              semanticsLabel: depot.value,
            ),
          ),
        ],
      ],
    );
  }
}

class _DashboardHealth extends StatelessWidget {
  const _DashboardHealth({required this.stats});
  final _DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final count = stats.products.length;
    return Wrap(
      spacing: 14,
      runSpacing: 12,
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox.square(
          dimension: 116,
          child: CustomPaint(
            painter: _DashboardDonut(
              segments: [
                for (final status in _StockHealth.values)
                  (stats.health[status]!, status.color(scheme)),
              ],
              background: scheme.outline.withValues(alpha: .28),
              count: count,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _dashboardNumber(count),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Text('produits', style: TextStyle(fontSize: 11)),
                ],
              ),
            ),
          ),
        ),
        SizedBox(
          width: 175,
          child: Column(
            spacing: 9,
            children: [
              for (final status in _StockHealth.values)
                Row(
                  children: [
                    Icon(Icons.circle, size: 8, color: status.color(scheme)),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '${status.label} (${status.range})',
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Text(
                      _dashboardNumber(stats.health[status]!),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DashboardDonut extends CustomPainter {
  const _DashboardDonut({
    required this.segments,
    required this.background,
    required this.count,
  });
  final List<(int, Color)> segments;
  final Color background;
  final int count;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(8);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14;
    canvas.drawOval(rect, paint..color = background);
    if (count == 0) return;
    var angle = -pi / 2;
    for (final (value, color) in segments) {
      final sweep = 2 * pi * value / count;
      canvas.drawArc(rect, angle, sweep, false, paint..color = color);
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(_DashboardDonut old) =>
      old.background != background ||
      old.count != count ||
      !listEquals(old.segments, segments);
}

class _DashboardRecent extends StatelessWidget {
  const _DashboardRecent({required this.stats, required this.unit});
  final _DashboardStats stats;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (stats.recent.isEmpty) {
      return const Text('Aucun mouvement sur cette période.');
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final detailed = constraints.maxWidth >= 510;
        Widget cell(
          String text, {
          Color? color,
          bool bold = false,
          TextAlign? align,
          int maxLines = 2,
        }) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11,
              color: color,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
            ),
            textAlign: align,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
          ),
        );
        return Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          columnWidths: detailed
              ? const {
                  0: FlexColumnWidth(1.1),
                  1: FlexColumnWidth(1.7),
                  2: FlexColumnWidth(1.4),
                  3: FlexColumnWidth(1.3),
                  4: FlexColumnWidth(.8),
                }
              : const {
                  0: FlexColumnWidth(2),
                  1: FlexColumnWidth(1),
                  2: FlexColumnWidth(.9),
                },
          border: TableBorder(
            horizontalInside: BorderSide(
              color: scheme.outline.withValues(alpha: .24),
            ),
          ),
          children: [
            TableRow(
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: .06),
              ),
              children: [
                for (final label in [
                  if (detailed) 'Référence',
                  'Produit',
                  if (detailed) 'Dépôt',
                  'Type',
                  'Quantité',
                ])
                  cell(
                    label,
                    color: scheme.onSurfaceVariant,
                    bold: true,
                    align: label == 'Quantité' ? TextAlign.right : null,
                  ),
              ],
            ),
            for (final movement in stats.recent.reversed)
              TableRow(
                children: [
                  if (detailed)
                    cell(
                      movement.reference.isEmpty ? '—' : movement.reference,
                      color: _dashboardAccent(scheme),
                      maxLines: 1,
                    ),
                  cell(
                    detailed
                        ? stats.products[movement.productId]!.name
                        : '${stats.products[movement.productId]!.name}\n${stats.depotLabel(movement)}',
                    bold: true,
                  ),
                  if (detailed) cell(stats.depotLabel(movement)),
                  cell(
                    movement.label,
                    color: movement.fromDepot != null
                        ? _dashboardAccent(scheme)
                        : (movement.quantity > 0
                                  ? _StockHealth.good
                                  : _StockHealth.empty)
                              .color(scheme),
                  ),
                  cell(
                    '${movement.fromDepot == null && movement.quantity > 0 ? '+' : ''}${_dashboardNumber(movement.quantity)} $unit',
                    align: TextAlign.right,
                    bold: true,
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _DashboardHistory extends StatefulWidget {
  const _DashboardHistory({
    super.key,
    required this.history,
    required this.unit,
  });
  final List<({DateTime date, int quantity})> history;
  final String unit;

  @override
  State<_DashboardHistory> createState() => _DashboardHistoryState();
}

class _DashboardHistoryState extends State<_DashboardHistory> {
  int? selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _dashboardAccent(scheme);
    final points = widget.history;
    final high = points.map((point) => point.quantity).reduce(max);
    final low = points.map((point) => point.quantity).reduce(min);
    final index = selected == null
        ? points.length - 1
        : min(selected!, points.length - 1);
    final point = points[index];
    final delta = index == 0 ? 0 : point.quantity - points[index - 1].quantity;
    String dateLabel(DateTime date) =>
        '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 9,
      children: [
        Text(
          'Min. ${_dashboardNumber(low)}   ·   Max. ${_dashboardNumber(high)} ${widget.unit}',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11),
        ),
        SizedBox(
          height: 144,
          child: LayoutBuilder(
            builder: (context, constraints) {
              void highlight(Offset local) {
                final fraction =
                    ((local.dx - _DashboardLine.axisWidth) /
                            max(
                              1,
                              constraints.maxWidth -
                                  _DashboardLine.axisWidth -
                                  5,
                            ))
                        .clamp(0.0, 1.0);
                final next = (fraction * (points.length - 1)).round();
                if (next != selected) setState(() => selected = next);
              }

              return MouseRegion(
                onHover: (event) => highlight(event.localPosition),
                onExit: (_) => setState(() => selected = null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) => highlight(details.localPosition),
                  child: Semantics(
                    image: true,
                    label: 'Évolution du stock · ${points.length} relevés',
                    child: CustomPaint(
                      painter: _DashboardLine(
                        values: [for (final point in points) point.quantity],
                        accent: accent,
                        rise: _StockHealth.good.color(scheme),
                        fall: _StockHealth.empty.color(scheme),
                        axisStyle: Theme.of(context).textTheme.labelSmall!
                            .copyWith(
                              fontSize: 9,
                              color: scheme.onSurfaceVariant,
                            ),
                        grid: scheme.outline.withValues(alpha: .42),
                        selected: index,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final count = min(
              points.length,
              constraints.maxWidth >= 510
                  ? 8
                  : constraints.maxWidth >= 315
                  ? 4
                  : 3,
            );
            return Padding(
              padding: const EdgeInsets.only(
                left: _DashboardLine.axisWidth - 14,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var i = 0; i < count; i++)
                    Text(
                      dateLabel(
                        points[(i * (points.length - 1) / (count - 1)).round()]
                            .date,
                      ),
                      style: TextStyle(
                        fontSize: 10,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        Text(
          '${dateLabel(point.date)}/${point.date.year} · ${_dashboardNumber(point.quantity)} ${widget.unit}'
          '${delta == 0 ? '' : ' (${delta > 0 ? '+' : ''}${_dashboardNumber(delta)})'}',
          textAlign: TextAlign.end,
          style: TextStyle(
            color: accent,
            fontWeight: FontWeight.w800,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}

class _DashboardLine extends CustomPainter {
  const _DashboardLine({
    required this.values,
    required this.accent,
    required this.rise,
    required this.fall,
    required this.axisStyle,
    required this.grid,
    required this.selected,
  });
  final List<int> values;
  final Color accent;
  final Color rise;
  final Color fall;
  final Color grid;
  final TextStyle axisStyle;
  static const axisWidth = 58.0;
  final int selected;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTRB(axisWidth, 6, size.width - 5, size.height - 6);
    if (rect.isEmpty) return;
    final low = values.reduce(min);
    final high = values.reduce(max);
    final interval = max(1, ((high - low) / 3).ceil());
    final magnitude = pow(10, (log(interval) / ln10).floor()).toInt();
    final step =
        [1, 2, 5, 10].firstWhere((factor) => factor * magnitude >= interval) *
        magnitude;
    var lower = (low / step).floor() * step;
    var upper = (high / step).ceil() * step;
    if (upper == lower) {
      upper += step;
      if (lower != 0) lower -= step;
    }
    final ticks = (upper - lower) ~/ step;
    final gridPaint = Paint()..color = grid;
    for (var i = 0; i <= ticks; i++) {
      final y = rect.top + rect.height * i / ticks;
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), gridPaint);
      final axisLabel = TextPainter(
        text: TextSpan(
          text: _dashboardNumber(upper - i * step),
          style: axisStyle,
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: axisWidth - 5);
      axisLabel.paint(
        canvas,
        Offset(axisWidth - axisLabel.width - 5, y - axisLabel.height / 2),
      );
      axisLabel.dispose();
    }
    final points = [
      for (final (index, value) in values.indexed)
        Offset(
          rect.left + rect.width * index / (values.length - 1),
          rect.bottom - rect.height * (value - lower) / (upper - lower),
        ),
    ];
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      line
        ..lineTo(points[i].dx, points[i - 1].dy)
        ..lineTo(points[i].dx, points[i].dy);
    }
    final area = Path.from(line)
      ..lineTo(rect.right, rect.bottom)
      ..lineTo(rect.left, rect.bottom)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            accent.withValues(alpha: .22),
            accent.withValues(alpha: .025),
          ],
        ).createShader(rect),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );
    final direction = Paint()..strokeWidth = 2.2;
    for (var i = 1; i < points.length; i++) {
      final from = points[i - 1];
      final to = points[i];
      if (to.dy == from.dy) continue;
      direction.color = values[i] > values[i - 1] ? rise : fall;
      canvas.drawLine(Offset(to.dx, from.dy), to, direction);
    }
    final highlight = points[selected];
    canvas.drawLine(
      Offset(highlight.dx, rect.top),
      Offset(highlight.dx, rect.bottom),
      Paint()..color = accent.withValues(alpha: .35),
    );
    for (final (index, point) in points.indexed) {
      if (points.length > 24 && index != selected) continue;
      canvas.drawCircle(
        point,
        selected == index ? 4.2 : 2.5,
        Paint()..color = accent,
      );
    }
  }

  @override
  bool shouldRepaint(_DashboardLine old) =>
      old.accent != accent ||
      old.rise != rise ||
      old.fall != fall ||
      old.grid != grid ||
      old.axisStyle != axisStyle ||
      old.selected != selected ||
      !listEquals(old.values, values);
}

class _DashboardReflections extends CustomPainter {
  const _DashboardReflections(this.tint, {required this.radius});

  final Color tint;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(bounds, Radius.circular(radius)));
    for (final (left, top, opacity) in [(.54, .28, .16), (.63, .61, .22)]) {
      final arc = Rect.fromLTWH(
        size.width * left,
        size.height * top,
        size.width,
        size.height * 1.25,
      );
      canvas.drawOval(
        arc,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              tint.withValues(alpha: opacity),
              tint.withValues(alpha: .01),
            ],
          ).createShader(arc),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DashboardReflections old) =>
      old.tint != tint || old.radius != radius;
}

class _DashboardGlassIcon extends StatelessWidget {
  const _DashboardGlassIcon(this.icon, this.accent, {required this.size});

  final IconData icon;
  final Color accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final rim = Color.lerp(accent, Colors.white, dark ? .25 : .54)!;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * .30),
        border: Border.all(color: rim.withValues(alpha: .63)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              accent.withValues(alpha: dark ? .42 : .24),
              scheme.surface,
            ),
            Color.alphaBlend(
              accent.withValues(alpha: dark ? .12 : .05),
              scheme.surface,
            ),
            Color.alphaBlend(
              accent.withValues(alpha: dark ? .26 : .20),
              scheme.surface,
            ),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: dark ? .16 : .21),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Icon(
        icon,
        size: size * .57,
        color: dark ? Color.lerp(accent, Colors.white, .30) : accent,
      ),
    );
  }
}
