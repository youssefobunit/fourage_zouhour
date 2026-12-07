part of 'main.dart';

abstract final class _WorkspaceIcons {
  static const home = PhosphorIconsRegular.houseSimple;
  static const dashboard = PhosphorIconsRegular.gridFour;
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

class DashboardPage extends StatelessWidget {
  const DashboardPage({
    super.key,
    required this.user,
    required this.productCount,
    required this.machineCount,
    required this.pendingReviews,
    required this.onProducts,
    required this.onStock,
    required this.onMachines,
    required this.onTeam,
    required this.onValidation,
    required this.onCategories,
    required this.onReviews,
    this.forceDesktopLayout = false,
  });

  final AppUser user;
  final int productCount;
  final int machineCount;
  final int pendingReviews;
  final VoidCallback onProducts;
  final VoidCallback onStock;
  final VoidCallback onMachines;
  final VoidCallback onTeam;
  final VoidCallback onValidation;
  final VoidCallback onCategories;
  final VoidCallback onReviews;
  final bool forceDesktopLayout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final firstName = user.fullName.trim().split(RegExp(r'\s+')).first;
    final shortcuts = [
      (icon: _WorkspaceIcons.products, label: 'Produits', onTap: onProducts),
      (icon: _WorkspaceIcons.stock, label: 'Stock', onTap: onStock),
      (icon: _WorkspaceIcons.machines, label: 'Machines', onTap: onMachines),
      (
        icon: _WorkspaceIcons.categories,
        label: 'Catégories',
        onTap: onCategories,
      ),
      user.canValidate
          ? (
              icon: _WorkspaceIcons.validation,
              label: 'Validations',
              onTap: onValidation,
            )
          : (
              icon: _WorkspaceIcons.checks,
              label: 'Contrôles',
              onTap: onReviews,
            ),
      if (user.isAdmin)
        (icon: _WorkspaceIcons.team, label: 'Équipe', onTap: onTeam),
    ];
    final divider = BorderSide(color: scheme.onSurface.withValues(alpha: .12));

    return Page(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              constraints.maxWidth >= 680 ||
              (forceDesktopLayout && constraints.maxWidth >= 560);
          final desktop =
              wide && (forceDesktopLayout || _usesWorkspaceRail(context));
          final columns = desktop && constraints.maxWidth >= 760
              ? 3
              : constraints.maxWidth >= 268
              ? 2
              : 1;
          final access = _DashboardSection(
            title: 'Accès rapide',
            child: Glass(
              radius: 22,
              accent: scheme.primary,
              depth: 1.14,
              padding: const EdgeInsets.all(6),
              child: Table(
                border: TableBorder.symmetric(inside: divider),
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  for (
                    var start = 0;
                    start < shortcuts.length;
                    start += columns
                  )
                    TableRow(
                      children: [
                        for (var column = 0; column < columns; column++)
                          if (start + column < shortcuts.length)
                            _DashboardAction(
                              icon: shortcuts[start + column].icon,
                              label: shortcuts[start + column].label,
                              onTap: shortcuts[start + column].onTap,
                            )
                          else
                            const SizedBox.shrink(),
                      ],
                    ),
                ],
              ),
            ),
          );
          final metrics = [
            _DashboardMetric(
              icon: _WorkspaceIcons.machines,
              label: 'Machines de l’atelier',
              value: machineCount,
              standalone: desktop,
            ),
            _DashboardMetric(
              icon: _WorkspaceIcons.products,
              label: 'Produits',
              value: productCount,
              standalone: desktop,
            ),
            _DashboardMetric(
              icon: _WorkspaceIcons.pending,
              label: 'Contrôles en attente',
              value: pendingReviews,
              onTap: pendingReviews > 0 ? onReviews : null,
              standalone: desktop,
            ),
          ];
          final overview = _DashboardSection(
            title: 'Vue d’ensemble',
            child: desktop
                ? IntrinsicHeight(
                    child: Row(
                      key: const ValueKey('atelier-overview'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, metric) in metrics.indexed) ...[
                          if (index > 0) const SizedBox(width: 14),
                          Expanded(child: metric),
                        ],
                      ],
                    ),
                  )
                : Glass(
                    key: const ValueKey('atelier-overview'),
                    radius: 22,
                    accent: scheme.primary,
                    depth: .9,
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final (index, metric) in metrics.indexed) ...[
                          if (index > 0)
                            Divider(height: 1, color: divider.color),
                          metric,
                        ],
                      ],
                    ),
                  ),
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.only(
                  top: wide ? 23 : 6,
                  bottom: wide ? 28 : 21,
                ),
                child: Text(
                  firstName.isEmpty ? 'Bonjour' : 'Bonjour, $firstName',
                  style: theme.textTheme.headlineLarge?.copyWith(
                    color: scheme.onSurface,
                    fontSize: wide ? 38 : 29,
                    height: 1.12,
                    letterSpacing: wide ? -1.2 : -.65,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (desktop) ...[
                overview,
                const SizedBox(height: 25),
                access,
              ] else if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 7, child: access),
                    const SizedBox(width: 24),
                    Expanded(flex: 4, child: overview),
                  ],
                )
              else ...[
                overview,
                const SizedBox(height: 24),
                access,
              ],
            ],
          );
        },
      ),
    );
  }
}

class _DashboardSection extends StatelessWidget {
  const _DashboardSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(height: 10),
        child,
      ],
    );
  }
}

class _DashboardMetric extends StatelessWidget {
  const _DashboardMetric({
    required this.icon,
    required this.label,
    required this.value,
    this.onTap,
    this.standalone = false,
  });

  final IconData icon;
  final String label;
  final int value;
  final VoidCallback? onTap;
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final actionable = onTap != null;
    final accent = actionable
        ? (dark ? const Color(0xFFFFCF9D) : const Color(0xFF894218))
        : scheme.primary;
    final ink = actionable ? accent : scheme.onSurface;
    final description = Text(
      label,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: standalone ? scheme.onSurfaceVariant : scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
    );
    final amount = Text(
      '$value',
      style:
          (standalone
                  ? theme.textTheme.headlineMedium
                  : theme.textTheme.titleLarge)
              ?.copyWith(
                color: ink,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
    );
    final chevron = Icon(PhosphorIconsRegular.caretRight, size: 15, color: ink);
    final corners = BorderRadius.circular(standalone ? 18 : 12);
    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: standalone ? 132 : 61),
      child: Padding(
        padding: standalone
            ? const EdgeInsets.all(16)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: standalone
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: accent.withValues(alpha: .14),
                        foregroundColor: actionable ? ink : scheme.onSurface,
                        child: Icon(icon, size: 18),
                      ),
                      const Spacer(),
                      if (actionable) chevron,
                    ],
                  ),
                  const SizedBox(height: 10),
                  amount,
                  const SizedBox(height: 2),
                  description,
                ],
              )
            : Row(
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: actionable ? ink : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: description),
                  const SizedBox(width: 8),
                  amount,
                  SizedBox(
                    width: 23,
                    child: actionable
                        ? Align(
                            alignment: Alignment.centerRight,
                            child: chevron,
                          )
                        : null,
                  ),
                ],
              ),
      ),
    );
    final tile = actionable
        ? Material(
            color: Colors.transparent,
            child: InkWell(onTap: onTap, borderRadius: corners, child: content),
          )
        : content;
    return standalone
        ? Glass(
            radius: 18,
            accent: accent,
            depth: 1.04,
            opacity: .90,
            child: tile,
          )
        : tile;
  }
}

class _DashboardAction extends StatelessWidget {
  const _DashboardAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 61),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(icon, size: 21, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Icon(
                  PhosphorIconsRegular.caretRight,
                  size: 14,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
