part of 'main.dart';

InputDecorationTheme _atelierInputTheme(ColorScheme scheme) {
  final dark = scheme.brightness == Brightness.dark;
  final outline = _AtelierInputOutline(
    borderSide: BorderSide(color: scheme.outline.withValues(alpha: .58)),
    highlight: Colors.white.withValues(alpha: dark ? .14 : .58),
    reflection: scheme.primary.withValues(alpha: dark ? .12 : .09),
  );
  final focused = outline.copyWith(
    borderSide: BorderSide(color: scheme.primary, width: 1.6),
  );
  final error = outline.copyWith(borderSide: BorderSide(color: scheme.error));
  return InputDecorationTheme(
    filled: true,
    fillColor: dark ? const Color(0xBD260D36) : const Color(0xCAF3FAFF),
    border: outline,
    enabledBorder: outline,
    disabledBorder: outline.copyWith(
      borderSide: BorderSide(color: scheme.outline.withValues(alpha: .30)),
    ),
    focusedBorder: focused,
    errorBorder: error,
    focusedErrorBorder: error.copyWith(
      borderSide: BorderSide(color: scheme.error, width: 1.6),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    labelStyle: TextStyle(
      color: scheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    ),
    floatingLabelStyle: WidgetStateTextStyle.resolveWith(
      (states) => TextStyle(
        color: states.contains(WidgetState.error)
            ? scheme.error
            : states.contains(WidgetState.focused)
            ? scheme.primary
            : scheme.onSurfaceVariant,
        fontWeight: FontWeight.w700,
      ),
    ),
    hintStyle: TextStyle(
      color: scheme.onSurfaceVariant.withValues(alpha: .84),
      fontWeight: FontWeight.w500,
    ),
    prefixIconColor: scheme.onSurfaceVariant,
    suffixIconColor: scheme.primary,
    errorMaxLines: 3,
  );
}

/// Draws the inner highlights with the field's outline so it retains the
/// native floating label, focus animation, and validation layout.
class _AtelierInputOutline extends OutlineInputBorder {
  const _AtelierInputOutline({
    required super.borderSide,
    required this.highlight,
    required this.reflection,
    super.gapPadding = 5,
    super.borderRadius = const BorderRadius.all(Radius.circular(17)),
  });

  final Color highlight;
  final Color reflection;

  @override
  _AtelierInputOutline copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) => _AtelierInputOutline(
    borderSide: borderSide ?? this.borderSide,
    borderRadius: borderRadius ?? this.borderRadius,
    gapPadding: gapPadding ?? this.gapPadding,
    highlight: highlight,
    reflection: reflection,
  );

  @override
  _AtelierInputOutline scale(double t) => copyWith(
    borderSide: borderSide.scale(t),
    borderRadius: borderRadius * t,
    gapPadding: gapPadding * t,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is _AtelierInputOutline ? _blend(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is _AtelierInputOutline ? _blend(this, b, t) : super.lerpTo(b, t);

  static _AtelierInputOutline _blend(
    _AtelierInputOutline a,
    _AtelierInputOutline b,
    double t,
  ) => _AtelierInputOutline(
    borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
    borderRadius: BorderRadius.lerp(a.borderRadius, b.borderRadius, t)!,
    gapPadding: ui.lerpDouble(a.gapPadding, b.gapPadding, t)!,
    highlight: Color.lerp(a.highlight, b.highlight, t)!,
    reflection: Color.lerp(a.reflection, b.reflection, t)!,
  );

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) {
    final inner = rect.deflate(1);
    if (!inner.isEmpty) {
      canvas.drawRRect(
        borderRadius.toRRect(rect).deflate(1),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              highlight,
              highlight.withValues(alpha: 0),
              reflection.withValues(alpha: 0),
              reflection,
            ],
            stops: const [0, .32, .66, 1],
          ).createShader(inner),
      );
    }
    super.paint(
      canvas,
      rect,
      gapStart: gapStart,
      gapExtent: gapExtent,
      gapPercentage: gapPercentage,
      textDirection: textDirection,
    );
  }
}

class _OperationDateField extends StatelessWidget {
  const _OperationDateField({
    required this.label,
    required this.date,
    required this.onChanged,
  });

  final String label;
  final DateTime? date;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    icon: const Icon(Icons.calendar_today_outlined),
    label: Text(
      '$label * · ${date == null ? 'Choisir' : _operationDayText(date)}',
    ),
    onPressed: () async {
      final selected = await showDatePicker(
        context: context,
        helpText: label,
        initialDate: date ?? DateTime.now(),
        firstDate: DateTime(1900),
        lastDate: DateTime(2100, 12, 31),
      );
      if (context.mounted && selected != null) onChanged(selected);
    },
  );
}

String? _operationDateValue(DateTime? date) => date == null
    ? null
    : DateUtils.dateOnly(date).toIso8601String().split('T').first;

DateTime? _operationDateFromRow(Map<String, Object?> row) =>
    DateTime.tryParse(row['operation_date'] as String? ?? '');

String _operationDayText(DateTime? date) => date == null
    ? 'Non renseignée'
    : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

String _transactionDatesText(
  String label,
  DateTime? date,
  DateTime createdAt,
) =>
    '$label : ${_operationDayText(date)}\n'
    'Créé le : ${createdAt.millisecondsSinceEpoch == 0 ? 'Non renseigné' : dateText(createdAt)}';

class FormShell extends StatelessWidget {
  const FormShell({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.icon = PhosphorIconsRegular.notePencil,
    this.maxWidth = 720,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final buttonStyle = theme.filledButtonTheme.style ?? const ButtonStyle();
    final inputTheme = theme.inputDecorationTheme;
    const daylightOutline = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(13)),
      borderSide: BorderSide(color: Color(0xAA9CC1DC)),
    );
    final formTheme = theme.copyWith(
      inputDecorationTheme: inputTheme.copyWith(
        fillColor: dark ? const Color(0xBF1A0929) : const Color(0xBCFCFEFF),
        enabledBorder: dark ? null : daylightOutline,
        disabledBorder: dark
            ? null
            : daylightOutline.copyWith(
                borderSide: const BorderSide(color: Color(0x5CA1BFD5)),
              ),
        focusedBorder: dark
            ? null
            : daylightOutline.copyWith(
                borderSide: const BorderSide(
                  color: Color(0xFF177DC1),
                  width: 1.6,
                ),
              ),
        errorBorder: dark
            ? null
            : daylightOutline.copyWith(
                borderSide: BorderSide(color: scheme.error),
              ),
        focusedErrorBorder: dark
            ? null
            : daylightOutline.copyWith(
                borderSide: BorderSide(color: scheme.error, width: 1.6),
              ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      segmentedButtonTheme: dark
          ? null
          : SegmentedButtonThemeData(
              style: (theme.segmentedButtonTheme.style ?? const ButtonStyle())
                  .copyWith(
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? const Color(0xFFCBE7FC)
                          : const Color(0xAAFCFEFF),
                    ),
                    side: const WidgetStatePropertyAll(
                      BorderSide(color: Color(0x9D91BBDD)),
                    ),
                  ),
            ),
      filledButtonTheme: FilledButtonThemeData(
        style: buttonStyle.copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(0, 50)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          ),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return scheme.onSurfaceVariant;
            }
            return const Color(0xFFFFFFFF);
          }),
          overlayColor: dark
              ? null
              : WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.pressed)) {
                    return const Color(0x2845CFFF);
                  }
                  if (states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.focused)) {
                    return const Color(0x1745CFFF);
                  }
                  return Colors.transparent;
                }),
          shape: dark ? null : const WidgetStatePropertyAll(StadiumBorder()),
          backgroundBuilder: _formActionButton,
        ),
      ),
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Aura(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 720;
              final radius = wide ? 34.0 : 25.0;
              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? 32 : 12,
                  vertical: wide ? 42 : 14,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: Glass(
                      radius: radius,
                      depth: dark ? 1.02 : 1.58,
                      accent: dark ? scheme.primary : const Color(0xFF419FE0),
                      frosted: !dark,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          border: dark
                              ? null
                              : Border.all(color: const Color(0xC7F7FCFF)),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: dark
                                ? const [Color(0xD3251434), Color(0xBB220A31)]
                                : const [
                                    Color(0xD5F8FCFF),
                                    Color(0xA6E9F6FF),
                                    Color(0x91D2ECFC),
                                  ],
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(wide ? 30 : 15),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _FormHeading(
                                title: title,
                                subtitle: subtitle,
                                icon: icon,
                                wide: wide,
                              ),
                              Padding(
                                padding: EdgeInsets.only(
                                  top: wide ? 22 : 16,
                                  bottom: wide ? 20 : 15,
                                ),
                                child: Divider(
                                  height: 1,
                                  color: scheme.outline.withValues(alpha: .52),
                                ),
                              ),
                              Theme(data: formTheme, child: child),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FormHeading extends StatelessWidget {
  const _FormHeading({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.wide,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final iconSize = wide ? 56.0 : 40.0;
    final emblem = scheme.brightness == Brightness.dark
        ? _DashboardGlassIcon(icon, scheme.primary, size: iconSize)
        : _LiquidLayer(
            radius: wide ? 19 : 14,
            depth: 1.78,
            accent: const Color(0xFF319ED8),
            child: SizedBox.square(
              dimension: iconSize,
              child: Icon(
                icon,
                size: iconSize * .50,
                color: const Color(0xFF125888),
              ),
            ),
          );
    final labels = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: scheme.onSurface,
              fontSize: wide ? 32 : 20,
              fontWeight: FontWeight.w800,
              letterSpacing: wide ? -.88 : -.45,
              height: 1.14,
            ),
          ),
        ),
        if (subtitle case final description?) ...[
          SizedBox(height: wide ? 9 : 4),
          Text(
            description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontSize: wide ? 14 : 12,
              height: 1.38,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
    return Row(
      children: [
        const _AtelierBackButton(),
        const SizedBox(width: 12),
        Expanded(child: labels),
        const SizedBox(width: 12),
        emblem,
      ],
    );
  }
}

class _FormSubmit extends StatelessWidget {
  const _FormSubmit({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final button = FilledButton.icon(
      onPressed: onPressed,
      icon: const Icon(PhosphorIconsRegular.check, size: 19),
      label: Text(label, textAlign: TextAlign.center),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < 470
          ? SizedBox(width: double.infinity, child: button)
          : Align(alignment: AlignmentDirectional.centerEnd, child: button),
    );
  }
}

class _FormSection extends StatelessWidget {
  const _FormSection({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0x32290F39) : const Color(0x66FCFEFF),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: dark ? const Color(0x438C63A8) : const Color(0xC5F8FCFF),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 9),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 15),
            Material(color: Colors.transparent, child: child),
          ],
        ),
      ),
    );
  }
}

class _FormPair extends StatelessWidget {
  const _FormPair({
    required this.first,
    required this.second,
    this.minWidth = 510,
    this.secondFlex = 1,
  });

  final Widget first;
  final Widget second;
  final double minWidth;
  final int secondFlex;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth >= minWidth
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              const SizedBox(width: 12),
              Expanded(flex: secondFlex, child: second),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, const SizedBox(height: 12), second],
          ),
  );
}

Widget _formActionButton(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) {
  final scheme = Theme.of(context).colorScheme;
  final enabled = !states.contains(WidgetState.disabled);
  if (scheme.brightness == Brightness.light) {
    return _liquidButton(
      context,
      states,
      child,
      accent: const Color(0xFF238DCD),
      radius: 30,
      depth: 1.9,
      surfaceBuilder: enabled
          ? (pressure, child) => CustomPaint(
              painter: _DaylightActionGlass(pressure),
              child: child,
            )
          : null,
    );
  }
  return _liquidButton(
    context,
    states,
    child,
    accent: scheme.primary,
    radius: 16,
    depth: 1.48,
    surfaceBuilder: enabled
        ? (pressure, child) => DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: Colors.white.withValues(alpha: .30 + pressure * .25),
              ),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xD7752997),
                  Color(0xED47135C),
                  Color(0xD36A2A8B),
                ],
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x42FFFFFF),
                    Colors.transparent,
                    Color(0x15FFFFFF),
                  ],
                  stops: [0, .46, 1],
                ),
              ),
              child: child,
            ),
          )
        : null,
  );
}

class _DaylightActionGlass extends CustomPainter {
  const _DaylightActionGlass(this.pressure);

  final double pressure;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final capsule = RRect.fromRectAndRadius(
      bounds,
      Radius.circular(size.shortestSide / 2),
    );
    canvas.drawRRect(
      capsule,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xD62981B7),
            Color(0xED11588E),
            Color(0xF20B487D),
            Color(0xD51B79AC),
          ],
          stops: [0, .28, .74, 1],
        ).createShader(bounds),
    );
    canvas.drawRRect(
      capsule,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(-.93 + .24 * pressure, -.95),
          radius: .38,
          colors: const [Color(0xB2DDFAFF), Color(0x0049D9FF)],
        ).createShader(bounds),
    );
    canvas.drawRRect(
      capsule.deflate(.7),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFF7FFFF),
            Color(0xB84BBEF5),
            Color(0xB843BFF2),
            Color(0xFFF1FEFF),
          ],
          stops: [0, .32, .68, 1],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_DaylightActionGlass oldDelegate) =>
      pressure != oldDelegate.pressure;
}
