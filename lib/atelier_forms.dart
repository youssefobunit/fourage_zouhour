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

class FormShell extends StatelessWidget {
  const FormShell({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.icon = PhosphorIconsRegular.notePencil,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final buttonStyle = theme.filledButtonTheme.style ?? const ButtonStyle();
    final formTheme = theme.copyWith(
      inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        fillColor: dark ? const Color(0xBF1A0929) : const Color(0xECFFFFFF),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 16,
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
            return dark ? const Color(0xFFFFF6FF) : const Color(0xFF103D61);
          }),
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
              final radius = wide ? 30.0 : 23.0;
              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? 32 : 12,
                  vertical: wide ? 36 : 12,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Glass(
                      radius: radius,
                      depth: 1.02,
                      accent: scheme.primary,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: dark
                                ? const [Color(0xD3251434), Color(0xBB220A31)]
                                : const [Color(0xF4FFFFFF), Color(0xD8ECF8FF)],
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(wide ? 27 : 15),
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
                                  bottom: wide ? 24 : 17,
                                ),
                                child: Divider(
                                  height: 1,
                                  color: scheme.outline.withValues(alpha: .40),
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
    final emblem = _DashboardGlassIcon(
      icon,
      scheme.brightness == Brightness.dark
          ? scheme.primary
          : const Color(0xFF126593),
      size: wide ? 50 : 38,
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
              fontSize: wide ? 29 : 20,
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

Widget _formActionButton(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) {
  final scheme = Theme.of(context).colorScheme;
  final dark = scheme.brightness == Brightness.dark;
  return _liquidButton(
    context,
    states,
    child,
    accent: scheme.primary,
    radius: 16,
    depth: 1.48,
    surfaceBuilder: states.contains(WidgetState.disabled)
        ? null
        : (pressure, child) => DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: Colors.white.withValues(alpha: .30 + pressure * .25),
              ),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: dark
                    ? const [
                        Color(0xD7752997),
                        Color(0xED47135C),
                        Color(0xD36A2A8B),
                      ]
                    : const [
                        Color(0xF4ECFAFF),
                        Color(0xF4B5DFF7),
                        Color(0xF4D2F1FF),
                      ],
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: dark
                      ? const [
                          Color(0x42FFFFFF),
                          Colors.transparent,
                          Color(0x15FFFFFF),
                        ]
                      : const [
                          Color(0x99FFFFFF),
                          Colors.transparent,
                          Color(0x3DFFFFFF),
                        ],
                  stops: const [0, .46, 1],
                ),
              ),
              child: child,
            ),
          ),
  );
}
