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
      (
        page: AppPage.products,
        icon: _WorkspaceIcons.products,
        label: 'Produits',
        subtitle: 'Gérer les produits',
        onTap: onProducts,
      ),
      (
        page: AppPage.stock,
        icon: _WorkspaceIcons.stock,
        label: 'Stock',
        subtitle: 'Suivre les stocks',
        onTap: onStock,
      ),
      (
        page: AppPage.machines,
        icon: _WorkspaceIcons.machines,
        label: 'Machines',
        subtitle: 'Gérer les machines',
        onTap: onMachines,
      ),
      (
        page: AppPage.products,
        icon: _WorkspaceIcons.categories,
        label: 'Catégories',
        subtitle: 'Organiser les produits',
        onTap: onCategories,
      ),
      user.canValidate
          ? (
              page: AppPage.validation,
              icon: _WorkspaceIcons.validation,
              label: 'Validations',
              subtitle: 'Valider les opérations',
              onTap: onValidation,
            )
          : (
              page: AppPage.machines,
              icon: _WorkspaceIcons.checks,
              label: 'Contrôles',
              subtitle: 'Suivre les contrôles',
              onTap: onReviews,
            ),
      if (user.isAdmin)
        (
          page: AppPage.team,
          icon: _WorkspaceIcons.team,
          label: 'Équipe',
          subtitle: 'Gérer les membres',
          onTap: onTeam,
        ),
    ];
    final divider = BorderSide(color: scheme.onSurface.withValues(alpha: .12));

    return Page(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (forceDesktopLayout || _usesWorkspaceRail(context)) {
            final dark = scheme.brightness == Brightness.dark;
            final metrics = [
              _DashboardMetric(
                icon: _WorkspaceIcons.machines,
                label: 'Machines de l’atelier',
                value: machineCount,
                accent: dark
                    ? const Color(0xFFD5AFFA)
                    : const Color(0xFF24558E),
                standalone: true,
              ),
              _DashboardMetric(
                icon: _WorkspaceIcons.products,
                label: 'Produits',
                value: productCount,
                accent: dark
                    ? const Color(0xFFE9A3D9)
                    : const Color(0xFF097384),
                standalone: true,
              ),
              _DashboardMetric(
                icon: _WorkspaceIcons.pending,
                label: 'Contrôles en attente',
                value: pendingReviews,
                onTap: pendingReviews > 0 && user.canAccess(AppPage.machines)
                    ? onReviews
                    : null,
                accent: dark
                    ? const Color(0xFFFFC695)
                    : const Color(0xFF984416),
                standalone: true,
              ),
            ];
            final actions = [
              for (final shortcut in shortcuts)
                if (user.canAccess(shortcut.page))
                  _DashboardAction(
                    icon: shortcut.icon,
                    label: shortcut.label,
                    subtitle: shortcut.subtitle,
                    onTap: shortcut.onTap,
                  ),
            ];
            return _DesktopDashboard(
              firstName: firstName,
              metrics: metrics,
              actions: actions,
              width: constraints.maxWidth,
            );
          }

          final wide = constraints.maxWidth >= 680;
          final columns = constraints.maxWidth >= 268 ? 2 : 1;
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
            ),
            _DashboardMetric(
              icon: _WorkspaceIcons.products,
              label: 'Produits',
              value: productCount,
            ),
            _DashboardMetric(
              icon: _WorkspaceIcons.pending,
              label: 'Contrôles en attente',
              value: pendingReviews,
              onTap: pendingReviews > 0 ? onReviews : null,
            ),
          ];
          final overview = _DashboardSection(
            title: 'Vue d’ensemble',
            child: Glass(
              key: const ValueKey('atelier-overview'),
              radius: 22,
              accent: scheme.primary,
              depth: .9,
              padding: const EdgeInsets.all(6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, metric) in metrics.indexed) ...[
                    if (index > 0) Divider(height: 1, color: divider.color),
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
              if (wide)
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

class _DesktopDashboard extends StatelessWidget {
  const _DesktopDashboard({
    required this.firstName,
    required this.metrics,
    required this.actions,
    required this.width,
  });

  final String firstName;
  final List<Widget> metrics;
  final List<Widget> actions;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wide = width >= 750;
    final nameInk = scheme.brightness == Brightness.dark
        ? const Color(0xFFF0B9FA)
        : AppPalette.primaryDark;
    const gap = 16.0;
    final columns = wide
        ? 3
        : width >= 470
        ? 2
        : 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 19),
        Semantics(
          header: true,
          child: Text.rich(
            TextSpan(
              text: firstName.isEmpty ? 'Bonjour' : 'Bonjour, ',
              children: [
                if (firstName.isNotEmpty)
                  TextSpan(
                    text: firstName,
                    style: TextStyle(color: nameInk),
                  ),
              ],
            ),
            style: theme.textTheme.headlineLarge?.copyWith(
              fontSize: wide ? 39 : 32,
              fontWeight: FontWeight.w800,
              height: 1.12,
              letterSpacing: -1.15,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Bienvenue sur votre espace de gestion.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        SizedBox(height: wide ? 33 : 24),
        SizedBox(
          key: const ValueKey('atelier-overview'),
          width: double.infinity,
          child: width >= 475
              ? IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (index, metric) in metrics.indexed) ...[
                        if (index > 0) const SizedBox(width: gap),
                        Expanded(child: metric),
                      ],
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: metrics,
                ),
        ),
        if (actions.isNotEmpty) ...[
          SizedBox(height: wide ? 34 : 26),
          Semantics(
            header: true,
            child: Text(
              'Accès rapide',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -.5,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: gap,
            runSpacing: 13,
            children: [
              for (final action in actions)
                SizedBox(
                  width: (width - (columns - 1) * gap) / columns,
                  child: action,
                ),
            ],
          ),
        ],
      ],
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
    this.accent,
    this.standalone = false,
  });

  final IconData icon;
  final String label;
  final int value;
  final VoidCallback? onTap;
  final Color? accent;
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final actionable = onTap != null;
    final tint =
        accent ??
        (actionable
            ? (dark ? const Color(0xFFFFCF9D) : const Color(0xFF894218))
            : scheme.primary);
    final ink = actionable && !standalone ? tint : scheme.onSurface;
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
      constraints: BoxConstraints(minHeight: standalone ? 154 : 61),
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
                      _DashboardGlassIcon(icon, tint, size: 48),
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
            radius: 23,
            accent: tint,
            depth: .82,
            opacity: .86,
            child: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _DashboardReflections(tint, radius: 23),
                    ),
                  ),
                ),
                tile,
              ],
            ),
          )
        : tile;
  }
}

class _DashboardAction extends StatelessWidget {
  const _DashboardAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final details = subtitle;
    final desktop = details != null;
    final color = scheme.brightness == Brightness.dark
        ? const Color(0xFFE2B9F8)
        : AppPalette.primaryDark;
    final content = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(desktop ? 19 : 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: desktop ? 84 : 61),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: desktop ? 16 : 12,
              vertical: 10,
            ),
            child: Row(
              children: [
                if (desktop)
                  _DashboardGlassIcon(icon, color, size: 45)
                else
                  Icon(icon, size: 21, color: scheme.primary),
                SizedBox(width: desktop ? 13 : 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurface,
                          fontSize: desktop ? 15 : null,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (details != null)
                        Text(
                          details,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                Icon(
                  PhosphorIconsRegular.caretRight,
                  size: 15,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return desktop
        ? Glass(
            radius: 19,
            accent: color,
            depth: .70,
            opacity: .83,
            child: content,
          )
        : content;
  }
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
