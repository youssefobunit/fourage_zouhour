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
    final buttonStyle = theme.filledButtonTheme.style ?? const ButtonStyle();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Aura(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 950;
              final heading = _FormHeading(
                title: title,
                subtitle: subtitle,
                icon: icon,
                wide: wide,
              );
              final body = SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.only(bottom: wide ? 30 : 22),
                child: Glass(
                  radius: wide ? 32 : 24,
                  depth: 1.03,
                  opacity: .95,
                  frosted: true,
                  accent: scheme.primary,
                  padding: EdgeInsets.all(wide ? 26 : 15),
                  child: SizedBox(
                    width: double.infinity,
                    child: Theme(
                      data: theme.copyWith(
                        filledButtonTheme: FilledButtonThemeData(
                          style: buttonStyle.copyWith(
                            minimumSize: const WidgetStatePropertyAll(
                              Size(0, 51),
                            ),
                            foregroundColor: WidgetStateProperty.resolveWith(
                              (states) => states.contains(WidgetState.disabled)
                                  ? scheme.onSurfaceVariant
                                  : const Color(0xFFFDF8FF),
                            ),
                            backgroundBuilder: _formActionButton,
                          ),
                        ),
                      ),
                      child: child,
                    ),
                  ),
                ),
              );

              return Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    wide ? 28 : 14,
                    wide ? 30 : 9,
                    wide ? 28 : 14,
                    0,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 1060 : 660),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 284,
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.only(bottom: 20),
                                  child: heading,
                                ),
                              ),
                              const SizedBox(width: 20),
                              Expanded(child: body),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              heading,
                              const SizedBox(height: 12),
                              Expanded(child: body),
                            ],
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
    final radius = wide ? 30.0 : 22.0;
    final emblem = _DashboardGlassIcon(
      icon,
      scheme.primary,
      size: wide ? 72 : 41,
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
              fontSize: wide ? 29 : 19,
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
    return Glass(
      radius: radius,
      frosted: true,
      accent: scheme.primary,
      depth: 1.36,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: RadialGradient(
            center: const Alignment(.88, -.9),
            radius: .88,
            colors: [scheme.primary.withValues(alpha: .19), Colors.transparent],
          ),
        ),
        child: Padding(
          padding: wide
              ? const EdgeInsets.fromLTRB(21, 17, 21, 25)
              : const EdgeInsets.fromLTRB(8, 9, 11, 9),
          child: wide
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _AtelierBackButton(),
                    const SizedBox(height: 29),
                    emblem,
                    const SizedBox(height: 20),
                    labels,
                  ],
                )
              : Row(
                  children: [
                    const _AtelierBackButton(),
                    const SizedBox(width: 10),
                    Expanded(child: labels),
                    const SizedBox(width: 9),
                    emblem,
                  ],
                ),
        ),
      ),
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
                        Color(0xF2176AA4),
                        Color(0xF313518B),
                        Color(0xED1A689E),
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
                    Color(0x00FFFFFF),
                    Color(0x15FFFFFF),
                  ],
                  stops: [0, .40, 1],
                ),
              ),
              child: child,
            ),
          ),
  );
}
