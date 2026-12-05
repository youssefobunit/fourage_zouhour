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
    final dark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    const daylightBlue = Color(0xFF126593);
    final product = dark ? const Color(0xFFDDA5FF) : daylightBlue;
    final stock = dark ? const Color(0xFFD6B1EF) : daylightBlue;
    final machines = dark ? const Color(0xFFC3A2FF) : daylightBlue;
    final categories = dark ? const Color(0xFFFFB6DB) : daylightBlue;
    final team = dark ? const Color(0xFFF2A0F2) : daylightBlue;
    final attention = pendingReviews == 0
        ? (dark ? primary : daylightBlue)
        : dark
        ? const Color(0xFFFFC597)
        : const Color(0xFFA75023);
    final validation = dark ? const Color(0xFFE3C2FF) : daylightBlue;
    final firstName = user.fullName.trim().split(RegExp(r'\s+')).first;
    final shortcuts = [
      (
        icon: _WorkspaceIcons.products,
        accent: product,
        label: 'Produits',
        onTap: onProducts,
      ),
      (
        icon: _WorkspaceIcons.stock,
        accent: stock,
        label: 'Stock',
        onTap: onStock,
      ),
      (
        icon: _WorkspaceIcons.machines,
        accent: machines,
        label: 'Machines',
        onTap: onMachines,
      ),
      (
        icon: _WorkspaceIcons.categories,
        accent: categories,
        label: 'Catégories',
        onTap: onCategories,
      ),
      user.canValidate
          ? (
              icon: _WorkspaceIcons.validation,
              accent: validation,
              label: 'Validations',
              onTap: onValidation,
            )
          : (
              icon: _WorkspaceIcons.checks,
              accent: validation,
              label: 'Contrôles',
              onTap: onReviews,
            ),
      if (user.isAdmin)
        (
          icon: _WorkspaceIcons.team,
          accent: team,
          label: 'Équipe',
          onTap: onTeam,
        ),
    ];

    return Page(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = forceDesktopLayout || constraints.maxWidth >= 680;
          final columns = constraints.maxWidth >= 680
              ? 3
              : constraints.maxWidth >= 286
              ? 2
              : 1;
          final gap = wide ? 14.0 : 10.0;
          final tileWidth =
              (constraints.maxWidth - (columns - 1) * gap) / columns;
          final machineMetric = _DashboardMetric(
            icon: _WorkspaceIcons.machines,
            accent: machines,
            label: 'Machines de l’atelier',
            value: machineCount,
          );
          final otherMetrics = [
            _DashboardMetric(
              icon: _WorkspaceIcons.products,
              compact: !wide,
              accent: product,
              label: 'Produits',
              value: productCount,
            ),
            _DashboardMetric(
              icon: _WorkspaceIcons.pending,
              compact: !wide,
              accent: attention,
              label: 'Contrôles en attente',
              value: pendingReviews,
            ),
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DashboardWelcome(firstName: firstName, wide: wide),
              SizedBox(height: wide ? 20 : 12),
              if (!wide) ...[machineMetric, SizedBox(height: gap)],
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide) ...[
                      Expanded(child: machineMetric),
                      SizedBox(width: gap),
                    ],
                    Expanded(child: otherMetrics[0]),
                    SizedBox(width: gap),
                    Expanded(child: otherMetrics[1]),
                  ],
                ),
              ),
              SizedBox(height: wide ? 30 : 22),
              Text(
                'Accès rapide',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: wide ? 22 : 18,
                  letterSpacing: -.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              SizedBox(height: wide ? 14 : 10),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final item in shortcuts)
                    SizedBox(
                      width: tileWidth,
                      child: _DashboardAction(
                        icon: item.icon,
                        accent: item.accent,
                        label: item.label,
                        onTap: item.onTap,
                        wide: wide,
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DashboardWelcome extends StatelessWidget {
  const _DashboardWelcome({required this.firstName, required this.wide});

  final String firstName;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final title = firstName.isEmpty ? 'Bonjour' : 'Bonjour, $firstName';
    final radius = wide ? 32.0 : 26.0;
    return Glass(
      key: const ValueKey('atelier-overview'),
      radius: radius,
      accent: scheme.primary,
      frosted: true,
      depth: 1.32,
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            Positioned.fill(
              left: constraints.maxWidth * (wide ? .34 : .38),
              top: 2,
              right: 2,
              bottom: 2,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(radius - 2),
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => const LinearGradient(
                    colors: [Colors.transparent, Colors.black],
                    stops: [0, .66],
                  ).createShader(bounds),
                  child: Image.asset(
                    dark
                        ? 'assets/forage-login-drill.jpg'
                        : 'assets/forage-login-daylight.jpg',
                    fit: BoxFit.cover,
                    alignment: Alignment(wide ? .2 : .68, .30),
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: wide ? 238 : 166),
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                heightFactor: 1,
                child: SizedBox(
                  width: constraints.maxWidth * (wide ? .56 : .76),
                  child: Padding(
                    padding: EdgeInsets.all(wide ? 32 : 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'VUE D’ENSEMBLE',
                          style: TextStyle(
                            color: scheme.primary,
                            fontSize: wide ? 12 : 10,
                            letterSpacing: 1.8,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: wide ? 12 : 8),
                        Text(
                          title,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: wide ? 44 : 27,
                            height: 1.04,
                            letterSpacing: wide ? -1.65 : -.8,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: wide ? 12 : 8),
                        Text(
                          'Votre atelier en un coup d’œil.',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: wide ? 15 : 12,
                            height: 1.25,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // The artwork can be wide even when the heading has a short name.
            const SizedBox(width: double.infinity),
          ],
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

class _DashboardMetric extends StatelessWidget {
  const _DashboardMetric({
    required this.icon,
    required this.accent,
    required this.label,
    required this.value,
    this.compact = false,
  });

  final IconData icon;
  final Color accent;
  final String label;
  final int value;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Glass(
      radius: 22,
      accent: accent,
      depth: .90,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: compact ? 72 : 94),
        child: Padding(
          padding: EdgeInsets.all(compact ? 10 : 16),
          child: Row(
            children: [
              _DashboardGlassIcon(icon, accent, size: compact ? 33 : 47),
              SizedBox(width: compact ? 8 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '$value',
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: compact ? 23 : 32,
                        height: 1,
                        letterSpacing: -.8,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      label,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: compact ? 11 : 13,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashboardAction extends StatelessWidget {
  const _DashboardAction({
    required this.icon,
    required this.accent,
    required this.label,
    required this.onTap,
    required this.wide,
  });

  final IconData icon;
  final Color accent;
  final String label;
  final VoidCallback onTap;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _LiquidTapTarget(
      radius: 21,
      accent: accent,
      idleOpacity: .83,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: wide ? 82 : 59),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 15 : 10,
            vertical: 8,
          ),
          child: Row(
            children: [
              _DashboardGlassIcon(icon, accent, size: wide ? 43 : 33),
              SizedBox(width: wide ? 13 : 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: wide ? 15 : 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (wide)
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent.withValues(alpha: .10),
                    border: Border.all(color: accent.withValues(alpha: .25)),
                  ),
                  child: Icon(
                    PhosphorIconsRegular.arrowRight,
                    size: 15,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
