part of 'main.dart';

bool _usesWorkspaceRail(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return Platform.isWindows && size.width >= 900 && size.height >= 530;
}

ThemeData atelierTheme({String? fontFamily}) {
  const scheme = ColorScheme.light(
    primary: AppPalette.primary,
    onPrimary: AppPalette.background,
    secondary: AppPalette.secondary,
    onSecondary: AppPalette.background,
    primaryContainer: AppPalette.desktopAccentSoft,
    onPrimaryContainer: AppPalette.primary,
    secondaryContainer: AppPalette.desktopAccentSoft,
    onSecondaryContainer: AppPalette.primary,
    surface: AppPalette.surface,
    surfaceContainerHigh: AppPalette.surfaceRaised,
    onSurface: AppPalette.text,
    onSurfaceVariant: AppPalette.muted,
    outline: AppPalette.line,
    error: AppPalette.coral,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: fontFamily ?? 'Manrope',
  );
  return base.copyWith(
    scaffoldBackgroundColor: AppPalette.background,
    dividerColor: AppPalette.line,
    textTheme: base.textTheme.apply(
      bodyColor: AppPalette.text,
      displayColor: AppPalette.text,
    ),
    inputDecorationTheme: _atelierInputTheme(scheme),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        foregroundColor: AppPalette.text,
        selectedForegroundColor: AppPalette.text,
        backgroundColor: AppPalette.surface.withValues(alpha: .72),
        selectedBackgroundColor: AppPalette.primary.withValues(alpha: .24),
        side: BorderSide(color: AppPalette.line.withValues(alpha: .92)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        textStyle: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(AppPalette.surface),
        elevation: const WidgetStatePropertyAll(8),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AppPalette.line),
          ),
        ),
      ),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: AppPalette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(20)),
        side: BorderSide(color: AppPalette.line),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: AppPalette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(26)),
        side: BorderSide(color: AppPalette.line),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppPalette.surface,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AppPalette.surfaceRaised,
      contentTextStyle: TextStyle(color: AppPalette.text),
      behavior: SnackBarBehavior.floating,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        disabledBackgroundColor: Colors.transparent,
        foregroundColor: AppPalette.primaryDark,
        minimumSize: const Size(0, 48),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w800,
        ),
      ).copyWith(backgroundBuilder: _primaryLiquidButton),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppPalette.primaryDark,
        minimumSize: const Size(0, 44),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ).copyWith(backgroundBuilder: _secondaryLiquidButton),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppPalette.primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ).copyWith(backgroundBuilder: _secondaryLiquidButton),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: AppPalette.primaryDark,
        backgroundColor: Colors.transparent,
      ).copyWith(backgroundBuilder: _iconLiquidButton),
    ),
  );
}

/// The night presentation is a real Material theme, not only a backdrop.
/// This keeps dialogs, exports, pickers and form controls in the same violet
/// material as the dashboard instead of falling back to the light theme.
ThemeData atelierDarkTheme({String? fontFamily}) {
  const canvas = Color(0xFF110019);
  const surface = Color(0xFF21052F);
  const raised = Color(0xFF351047);
  const text = Color(0xFFFFF3FF);
  const muted = Color(0xFFE3C5ED);
  const violet = Color(0xFFE36AFF);
  const line = Color(0xFFA650C5);
  const scheme = ColorScheme.dark(
    primary: violet,
    onPrimary: Color(0xFF260033),
    secondary: Color(0xFFFFB8ED),
    onSecondary: Color(0xFF260033),
    primaryContainer: Color(0xFF59216E),
    onPrimaryContainer: text,
    secondaryContainer: Color(0xFF4A175D),
    onSecondaryContainer: text,
    surface: surface,
    surfaceContainerHigh: raised,
    onSurface: text,
    onSurfaceVariant: muted,
    outline: line,
    error: Color(0xFFFF99A8),
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    fontFamily: fontFamily ?? 'Manrope',
  );
  return base.copyWith(
    scaffoldBackgroundColor: canvas,
    canvasColor: canvas,
    dividerColor: line.withValues(alpha: .55),
    textTheme: base.textTheme.apply(bodyColor: text, displayColor: text),
    iconTheme: const IconThemeData(color: muted),
    inputDecorationTheme: _atelierInputTheme(scheme),
    dialogTheme: DialogThemeData(
      backgroundColor: const Color(0xFF210022),
      surfaceTintColor: Colors.transparent,
      titleTextStyle: base.textTheme.headlineSmall?.copyWith(
        color: text,
        fontWeight: FontWeight.w800,
      ),
      contentTextStyle: base.textTheme.bodyMedium?.copyWith(color: muted),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(26)),
        side: BorderSide(color: line.withValues(alpha: .85)),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Color(0xFF210022),
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: const Color(0xFF210022),
      surfaceTintColor: Colors.transparent,
      textStyle: const TextStyle(color: text),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(20)),
        side: BorderSide(color: line),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: const MenuStyle(
        backgroundColor: WidgetStatePropertyAll(Color(0xFF210022)),
        elevation: WidgetStatePropertyAll(8),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? violet : Colors.transparent,
      ),
      checkColor: const WidgetStatePropertyAll(Color(0xFF260033)),
      side: const BorderSide(color: muted, width: 1.5),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        foregroundColor: muted,
        selectedForegroundColor: text,
        backgroundColor: surface,
        selectedBackgroundColor: const Color(0xFF652580),
        side: const BorderSide(color: line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: raised,
      contentTextStyle: TextStyle(color: text),
      behavior: SnackBarBehavior.floating,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        disabledBackgroundColor: Colors.transparent,
        foregroundColor: text,
        minimumSize: const Size(0, 48),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ).copyWith(backgroundBuilder: _primaryLiquidButton),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: text,
        minimumSize: const Size(0, 44),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ).copyWith(backgroundBuilder: _secondaryLiquidButton),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: violet,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ).copyWith(backgroundBuilder: _secondaryLiquidButton),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: text,
        backgroundColor: Colors.transparent,
      ).copyWith(backgroundBuilder: _iconLiquidButton),
    ),
  );
}

/// A shared select field used in every form.  The stock Material dropdown
/// differs by platform and was visually out of place in the liquid UI, so the
/// picker is rendered as a consistent blue-glass list instead.
class LiquidSelectFormField<T> extends FormField<T> {
  LiquidSelectFormField({
    super.key,
    super.initialValue,
    required this.items,
    required this.decoration,
    required this.onChanged,
    this.isExpanded = false,
    super.validator,
    super.autovalidateMode,
  }) : super(
         builder: (field) => _LiquidSelectField<T>(
           field: field,
           items: items,
           decoration: decoration,
           onChanged: onChanged,
           isExpanded: isExpanded,
         ),
       );

  final List<DropdownMenuItem<T>> items;
  final InputDecoration decoration;
  final ValueChanged<T?>? onChanged;
  final bool isExpanded;
}

class _LiquidSelectField<T> extends StatelessWidget {
  const _LiquidSelectField({
    required this.field,
    required this.items,
    required this.decoration,
    required this.onChanged,
    required this.isExpanded,
  });

  final FormFieldState<T> field;
  final List<DropdownMenuItem<T>> items;
  final InputDecoration decoration;
  final ValueChanged<T?>? onChanged;
  final bool isExpanded;

  @override
  Widget build(BuildContext context) {
    final selected = items
        .where((item) => item.value == field.value)
        .firstOrNull;
    final enabled = onChanged != null;
    final scheme = Theme.of(context).colorScheme;
    return Opacity(
      opacity: enabled ? 1 : .56,
      child: InkWell(
        borderRadius: BorderRadius.circular(17),
        onTap: !enabled
            ? null
            : () async {
                final selectedItem = await _showLiquidSelectMenu<T>(
                  context,
                  items: items,
                  selected: field.value,
                );
                // The item itself is returned (rather than only its value),
                // so a legitimate "Toutes les catégories" null value can be
                // selected without being confused with cancelling the dialog.
                if (selectedItem == null || !context.mounted) return;
                field.didChange(selectedItem.value);
                onChanged!(selectedItem.value);
              },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 145;
            return InputDecorator(
              isEmpty: false,
              decoration: decoration.copyWith(
                errorText: field.errorText,
                enabled: enabled,
                isDense: compact ? true : decoration.isDense,
                prefixIcon:
                    decoration.prefixIcon ??
                    (compact
                        ? null
                        : const Icon(
                            PhosphorIconsRegular.listBullets,
                            size: 19,
                          )),
                suffixIcon: Icon(
                  PhosphorIconsRegular.caretDown,
                  size: 16,
                  color: scheme.primary,
                ),
                suffixIconConstraints: compact
                    ? const BoxConstraints(minWidth: 30)
                    : null,
              ),
              child: selected == null
                  ? Text(
                      'Sélectionner…',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    )
                  : DefaultTextStyle.merge(
                      maxLines: isExpanded ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      child: selected.child,
                    ),
            );
          },
        ),
      ),
    );
  }
}

Future<DropdownMenuItem<T>?> _showLiquidSelectMenu<T>(
  BuildContext context, {
  required List<DropdownMenuItem<T>> items,
  required T? selected,
}) {
  final scheme = Theme.of(context).colorScheme;
  final fieldBox = context.findRenderObject() as RenderBox;
  final overlay = Navigator.of(context).overlay!;
  final overlayBox = overlay.context.findRenderObject() as RenderBox;
  final origin = fieldBox.localToGlobal(Offset.zero, ancestor: overlayBox);
  final fieldRect = origin & fieldBox.size;
  final screen = Offset.zero & overlayBox.size;

  return showMenu<DropdownMenuItem<T>>(
    context: context,
    color: scheme.surface,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    constraints: BoxConstraints(
      minWidth: fieldBox.size.width,
      maxWidth: max(fieldBox.size.width, 420.0),
      maxHeight: min(390.0, overlayBox.size.height * .60),
    ),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(color: scheme.outline.withValues(alpha: .90)),
    ),
    position: RelativeRect.fromRect(
      Rect.fromLTWH(fieldRect.left, fieldRect.bottom + 6, fieldRect.width, 1),
      screen,
    ),
    items: [
      for (final item in items)
        PopupMenuItem<DropdownMenuItem<T>>(
          value: item,
          enabled: item.enabled,
          height: 57,
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          child: Builder(
            builder: (context) {
              final isSelected = item.value == selected;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: isSelected
                      ? scheme.primary.withValues(alpha: .20)
                      : scheme.surfaceContainerHigh.withValues(alpha: .48),
                  border: Border.all(
                    color: isSelected
                        ? scheme.primary.withValues(alpha: .58)
                        : scheme.outline.withValues(alpha: .34),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: DefaultTextStyle.merge(
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                        child: item.child,
                      ),
                    ),
                    if (isSelected) ...[
                      const SizedBox(width: 10),
                      Icon(
                        PhosphorIconsRegular.check,
                        size: 19,
                        color: scheme.primary,
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
    ],
  );
}

class _AtelierBackdrop extends CustomPainter {
  const _AtelierBackdrop({this.dark = false, this.reflection = false});

  final bool dark;
  final bool reflection;

  List<Color> _colors(List<Color> colors) => reflection
      ? colors.map((color) => color.withValues(alpha: color.a * .55)).toList()
      : colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _colors(
            dark
                ? const [
                    Color(0xFF110C19),
                    Color(0xFF21152E),
                    Color(0xFF130D1C),
                  ]
                : const [
                    Color(0xFFF1F7FC),
                    Color(0xFFDCEBF7),
                    Color(0xFFC4DEF2),
                  ],
          ),
          stops: [0, .53, 1],
        ).createShader(bounds),
    );
    canvas.save();
    canvas.scale(size.width, size.height);
    _orb(
      canvas,
      const Offset(.99, -.005),
      const Size(1.06, .36),
      -.21,
      dark ? const Color(0xFF9265BD) : const Color(0xFF76AADE),
    );
    _orb(
      canvas,
      const Offset(1.15, .84),
      const Size(.73, .51),
      .46,
      dark ? const Color(0xFFAA5FAD) : const Color(0xFF77B7D7),
    );
    _orb(
      canvas,
      const Offset(.40, 1.10),
      const Size(1.50, .33),
      -.31,
      dark ? const Color(0xFF8161B2) : const Color(0xFF90ACDA),
    );
    canvas.restore();
  }

  void _orb(
    Canvas canvas,
    Offset center,
    Size size,
    double angle,
    Color light,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    final shape = Rect.fromCenter(
      center: Offset.zero,
      width: size.width,
      height: size.height,
    );
    if (!reflection) {
      canvas.drawOval(
        shape.inflate(.019),
        Paint()
          ..color = light.withValues(alpha: .08)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, .021),
      );
    }
    canvas.drawOval(
      shape,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _colors([
            light.withValues(alpha: .52),
            if (dark) ...[
              const Color(0xA9342146),
              const Color(0x884F3266),
              const Color(0x76190F25),
            ] else ...[
              const Color(0xAAACCFEA),
              const Color(0x96D9EBFA),
              const Color(0xC9F0F7FC),
            ],
          ]),
          stops: const [0, .20, .57, 1],
        ).createShader(shape),
    );
    canvas.drawOval(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .002
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _colors([
            light.withValues(alpha: .42),
            dark ? const Color(0x65D8BCEC) : const Color(0x75FFFFFF),
            light.withValues(alpha: .11),
            Colors.transparent,
          ]),
          stops: const [0, .23, .59, 1],
        ).createShader(shape),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AtelierBackdrop oldDelegate) =>
      oldDelegate.dark != dark || oldDelegate.reflection != reflection;
}

class _AtelierIcon extends StatelessWidget {
  const _AtelierIcon(
    this.icon, {
    this.color = AppPalette.primary,
    this.size = 42,
  });

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // The historic primary is blue.  In the night scene the same semantic
    // primary becomes violet, so icons never look as though they belong to
    // the light interface.
    final accent =
        dark && (color == AppPalette.primary || color == AppPalette.secondary)
        ? Theme.of(context).colorScheme.primary
        : color;
    final base = dark ? const Color(0xFF260633) : AppPalette.surfaceRaised;
    final lower = dark ? const Color(0xFF190022) : AppPalette.surface;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * .32),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(accent.withValues(alpha: .64), base),
            Color.alphaBlend(accent.withValues(alpha: .16), lower),
          ],
        ),
        border: Border.all(
          color: (dark ? Colors.white : accent).withValues(
            alpha: dark ? .34 : .42,
          ),
        ),
        boxShadow: [
          BoxShadow(color: accent.withValues(alpha: .25), blurRadius: 10),
        ],
      ),
      child: Icon(
        icon,
        size: size * .54,
        color: dark ? const Color(0xFFFFF2FF) : AppPalette.text,
      ),
    );
  }
}

class _AtelierBackButton extends StatelessWidget {
  const _AtelierBackButton({this.tooltip = 'Retour'});
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      onPressed: () => Navigator.maybePop(context),
      icon: const Icon(Icons.arrow_back_rounded),
      tooltip: tooltip,
      style: IconButton.styleFrom(
        foregroundColor: scheme.primary,
        backgroundColor: scheme.surfaceContainerHigh,
        side: BorderSide(color: scheme.outline),
      ),
    );
  }
}

class _DashboardHeaderButton extends StatelessWidget {
  const _DashboardHeaderButton({
    required this.label,
    required this.onTap,
    required this.child,
  });

  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Semantics(
      button: true,
      child: _LiquidTapTarget(
        radius: 24,
        accent: AppPalette.lilac,
        onTap: onTap,
        child: SizedBox.square(dimension: 44, child: Center(child: child)),
      ),
    ),
  );
}

class _GlassPasswordField extends StatefulWidget {
  const _GlassPasswordField({
    required this.controller,
    required this.decoration,
    this.validator,
    this.enabled = true,
    this.autofocus = false,
    this.autofillHints,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final InputDecoration decoration;
  final FormFieldValidator<String>? validator;
  final bool enabled;
  final bool autofocus;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_GlassPasswordField> createState() => _GlassPasswordFieldState();
}

class _GlassPasswordFieldState extends State<_GlassPasswordField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    final decoration = widget.decoration.copyWith(
      suffixIcon: Padding(
        padding: const EdgeInsetsDirectional.only(end: 4),
        child: IconButton(
          tooltip: _visible
              ? 'Masquer le mot de passe'
              : 'Afficher le mot de passe',
          onPressed: widget.enabled
              ? () => setState(() => _visible = !_visible)
              : null,
          icon: Icon(
            _visible ? PhosphorIconsRegular.eyeSlash : PhosphorIconsRegular.eye,
            size: 21,
          ),
        ),
      ),
    );
    if (widget.validator != null) {
      return TextFormField(
        controller: widget.controller,
        decoration: decoration,
        obscureText: !_visible,
        enableSuggestions: false,
        autocorrect: false,
        enabled: widget.enabled,
        autofocus: widget.autofocus,
        autofillHints: widget.autofillHints,
        validator: widget.validator,
        onFieldSubmitted: widget.onSubmitted,
      );
    }
    return TextField(
      controller: widget.controller,
      decoration: decoration,
      obscureText: !_visible,
      enableSuggestions: false,
      autocorrect: false,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      autofillHints: widget.autofillHints,
      onSubmitted: widget.onSubmitted,
    );
  }
}

ThemeData _mobileLoginTheme(ThemeData base, Color accent) {
  final dark = base.brightness == Brightness.dark;
  final ios = base.platform == TargetPlatform.iOS;
  final focus = dark ? const Color(0xFFCEB3ED) : accent;
  final muted = dark ? const Color(0xFFD4C7DF) : const Color(0xFF46637B);
  final outline = dark ? const Color(0xFF614C74) : const Color(0xFFB5CADC);
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(ios ? 17 : 13),
    borderSide: BorderSide(color: outline, width: 1),
  );
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(primary: focus, outline: outline),
    filledButtonTheme: const FilledButtonThemeData(),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: dark ? const Color(0xFF251C31) : const Color(0xFFFAFCFE),
      constraints: const BoxConstraints(minHeight: 54),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      labelStyle: TextStyle(color: muted),
      floatingLabelStyle: TextStyle(color: focus, fontWeight: FontWeight.w700),
      prefixIconColor: muted,
      border: border,
      enabledBorder: border,
      disabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: focus, width: 1.5),
      ),
    ),
  );
}

class _MobileLoginScene extends StatelessWidget {
  const _MobileLoginScene({required this.signIn});

  final Widget signIn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final header = dark ? const Color(0xFF241533) : const Color(0xFF183B55);
    final headerEdge = dark ? const Color(0xFF624477) : const Color(0xFF377A9F);
    final surface = dark ? const Color(0xFF17111F) : const Color(0xFFF1F6FA);
    final overlay = SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: surface,
      systemNavigationBarIconBrightness: dark
          ? Brightness.light
          : Brightness.dark,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: ColoredBox(
        color: surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: header,
              child: SizedBox(height: MediaQuery.paddingOf(context).top),
            ),
            Expanded(
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ClipPath(
                        clipper: const _MobileLoginHeaderClip(),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomRight,
                              colors: [header, headerEdge],
                            ),
                          ),
                          child: Align(
                            alignment: Alignment.center,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 480),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  28,
                                  29,
                                  28,
                                  66,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Image.asset(
                                          'assets/app_logo_dark.png',
                                          width: 27,
                                          height: 27,
                                          color: Colors.white,
                                          colorBlendMode: BlendMode.srcIn,
                                          excludeFromSemantics: true,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            'FORAGE ZOUHOUR',
                                            style: theme.textTheme.labelLarge
                                                ?.copyWith(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w800,
                                                  letterSpacing: 1.1,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 29),
                                    Semantics(
                                      header: true,
                                      child: Text(
                                        'Connexion sécurisée',
                                        style: theme.textTheme.headlineLarge
                                            ?.copyWith(
                                              color: Colors.white,
                                              fontSize: 34,
                                              letterSpacing: -1,
                                              height: 1.07,
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 480),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 17, 24, 24),
                            child: signIn,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileLoginHeaderClip extends CustomClipper<Path> {
  const _MobileLoginHeaderClip();

  @override
  Path getClip(Size size) {
    final width = size.width;
    final height = size.height;
    return Path()
      ..lineTo(width, 0)
      ..lineTo(width, height - 50)
      ..cubicTo(
        width * .75,
        height + 3,
        width * .34,
        height + 15,
        0,
        height - 24,
      )
      ..close();
  }

  @override
  bool shouldReclip(_MobileLoginHeaderClip oldClipper) => false;
}

class _LoginScene extends StatelessWidget {
  const _LoginScene({required this.wide, required this.signIn});

  final bool wide;
  final Widget signIn;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scene = SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final padding = EdgeInsets.symmetric(
            horizontal: wide ? 32 : 16,
            vertical: wide ? 26 : 16,
          );
          return SingleChildScrollView(
            padding: padding,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: max(0, constraints.maxHeight - padding.vertical),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide ? 1056 : 464),
                  child: wide
                      ? Row(
                          children: [
                            Expanded(
                              flex: 10,
                              child: SizedBox(
                                height: (constraints.maxHeight * .52).clamp(
                                  424.0,
                                  472.0,
                                ),
                                child: const _DesktopLoginIdentity(),
                              ),
                            ),
                            const SizedBox(width: 22),
                            Expanded(flex: 9, child: signIn),
                          ],
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const _LoginIdentity(wide: false),
                            const SizedBox(height: 14),
                            signIn,
                          ],
                        ),
                ),
              ),
            ),
          );
        },
      ),
    );
    return wide || dark
        ? Aura(child: scene)
        : _LoginDaylightGlass(child: scene);
  }
}

class _DesktopLoginIdentity extends StatelessWidget {
  const _DesktopLoginIdentity();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 424),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF182432)),
            Image.asset(
              dark
                  ? 'assets/forage-login-drill.jpg'
                  : 'assets/forage-login-daylight.jpg',
              fit: BoxFit.cover,
              alignment: dark
                  ? const Alignment(.45, .2)
                  : const Alignment(.10, .50),
              excludeFromSemantics: true,
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x1413222F),
                    Color(0x0020252E),
                    Color(0xEA121823),
                  ],
                  stops: [0, .35, 1],
                ),
              ),
            ),
            PositionedDirectional(
              start: 25,
              end: 25,
              bottom: 25,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0x26FFFFFF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0x45FFFFFF)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Image.asset(
                        'assets/app_logo_dark.png',
                        width: 25,
                        height: 25,
                        color: Colors.white,
                        colorBlendMode: BlendMode.srcIn,
                        excludeFromSemantics: true,
                      ),
                    ),
                  ),
                  const SizedBox(height: 13),
                  Text(
                    'FORAGE ZOUHOUR',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.45,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Gestion d’atelier',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: const Color(0xFFDCE6F0),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoginDaylightGlass extends StatefulWidget {
  const _LoginDaylightGlass({required this.child});

  final Widget child;

  @override
  State<_LoginDaylightGlass> createState() => _LoginDaylightGlassState();
}

// Keep the daylight background and the login lenses on the same texture.
class _LoginDaylightGlassState extends State<_LoginDaylightGlass> {
  final _anchor = GlobalKey();
  ImageStream? _stream;
  ImageInfo? _wallpaper;

  late final _listener = ImageStreamListener(
    (image, synchronous) {
      final previous = _wallpaper;
      if (synchronous) {
        _wallpaper = image;
      } else {
        setState(() => _wallpaper = image);
      }
      if (previous != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
      }
    },
    onError: (error, _) => debugPrint('Daylight wallpaper unavailable: $error'),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stream != null) return;
    final stream = const AssetImage('assets/atelier-login-daylight.png')
        .resolve(createLocalImageConfiguration(context));
    _stream = stream;
    stream.addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _wallpaper?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final program = _LiquidSceneData.maybeOf(context)?.program;
    final texture = _wallpaper?.image;
    return LayoutBuilder(
      builder: (_, constraints) => SizedBox.expand(
        key: _anchor,
        child: _LiquidSceneData(
          anchor: _anchor,
          program: program,
          wallpaper: texture,
          reflection: null,
          size: constraints.biggest,
          dark: false,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (texture == null)
                const ColoredBox(color: Color(0xFFE7F1F8))
              else
                const RepaintBoundary(child: _LiquidWallpaper()),
              widget.child,
            ],
          ),
        ),
      ),
    );
  }
}

class _LoginArtwork extends StatelessWidget {
  const _LoginArtwork();

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const ColoredBox(color: Color(0xFF171323)),
      Image.asset(
        'assets/forage-login-drill.jpg',
        fit: BoxFit.cover,
        alignment: const Alignment(0, .27),
        excludeFromSemantics: true,
      ),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.centerRight,
            colors: [Color(0xE410071D), Color(0x8E10071D), Colors.transparent],
            stops: [0, .54, 1],
          ),
        ),
      ),
    ],
  );
}

class _LoginGlassPanel extends StatelessWidget {
  const _LoginGlassPanel({
    required this.radius,
    required this.accent,
    required this.padding,
    required this.child,
  });

  final double radius;
  final Color accent;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final corners = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: dark ? .20 : .23),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Glass(
        radius: radius,
        accent: accent,
        frosted: true,
        depth: 1.92,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: corners,
            border: Border.all(
              color: Colors.white.withValues(alpha: dark ? .21 : .52),
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                accent.withValues(alpha: dark ? .24 : .08),
                Colors.transparent,
                accent.withValues(alpha: dark ? .13 : .14),
              ],
              stops: const [0, .37, 1],
            ),
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

class _LoginFeatureMark extends StatelessWidget {
  const _LoginFeatureMark(
    this.icon, {
    required this.accent,
    required this.size,
  });

  final IconData icon;
  final Color accent;
  final double size;

  @override
  Widget build(BuildContext context) => _LoginGlassPanel(
    radius: size * .30,
    accent: accent,
    padding: EdgeInsets.zero,
    child: SizedBox.square(
      dimension: size,
      child: Icon(icon, size: size * .55),
    ),
  );
}

Widget _loginButtonSurface(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final accent = dark ? const Color(0xFFE76AFF) : AppPalette.primary;
  final enabled = !states.contains(WidgetState.disabled);
  return _liquidButton(
    context,
    states,
    child,
    accent: accent,
    radius: 28,
    depth: 2.35,
    surfaceBuilder: enabled
        ? (pressure, child) => CustomPaint(
            painter: _LoginButtonReflection(
              dark: dark,
              accent: accent,
              pressure: pressure,
            ),
            child: child,
          )
        : null,
  );
}

class _LoginButtonReflection extends CustomPainter {
  const _LoginButtonReflection({
    required this.dark,
    required this.accent,
    required this.pressure,
  });

  final bool dark;
  final Color accent;
  final double pressure;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final capsule = RRect.fromRectAndRadius(bounds, const Radius.circular(28));
    final highlight = dark ? const Color(0xFFF5CBFF) : const Color(0xFFF4FCFF);
    final rim = dark ? const Color(0xFFE79AFF) : const Color(0xFF68CEFF);

    // Keep the middle clear so the backdrop remains visible through the lens.
    canvas.drawRRect(
      capsule,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            highlight.withValues(alpha: .30 + .12 * pressure),
            dark ? accent.withValues(alpha: .18) : const Color(0xED1768CC),
            dark ? Colors.transparent : const Color(0xF00B4EB1),
            dark ? rim.withValues(alpha: .36) : const Color(0xDD188BDD),
          ],
          stops: const [0, .23, .61, 1],
        ).createShader(bounds),
    );
    if (!dark) {
      final crest = Path()
        ..moveTo(0, size.height * .24)
        ..cubicTo(
          size.width * .17,
          size.height * .12,
          size.width * .30,
          size.height * .97,
          size.width * .51,
          size.height,
        )
        ..lineTo(0, size.height)
        ..close();
      canvas.save();
      canvas.clipRRect(capsule);
      canvas.drawPath(
        crest,
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0x7DD6FAFF), Color(0x0051AAFF)],
          ).createShader(bounds),
      );
      canvas.restore();
    }
    final glint = Alignment(.82 - .44 * pressure, .98);
    canvas.drawRRect(
      capsule,
      Paint()
        ..shader = RadialGradient(
          center: glint,
          radius: .23,
          colors: [
            highlight.withValues(alpha: .48 + .17 * pressure),
            accent.withValues(alpha: .16),
            Colors.transparent,
          ],
          stops: const [0, .42, 1],
        ).createShader(bounds),
    );
    canvas.drawRRect(
      capsule.deflate(.8),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            highlight.withValues(alpha: .92),
            rim.withValues(alpha: .44),
            rim.withValues(alpha: .32),
            highlight,
          ],
          stops: const [0, .31, .67, 1],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_LoginButtonReflection oldDelegate) =>
      oldDelegate.dark != dark ||
      oldDelegate.accent != accent ||
      oldDelegate.pressure != pressure;
}

class _LoginIdentity extends StatelessWidget {
  const _LoginIdentity({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (!dark) return _LoginDaylightIdentity(wide: wide);
    final accent = dark ? const Color(0xFFE46AFF) : AppPalette.primary;
    final logo = Image.asset(
      'assets/app_logo_dark.png',
      width: wide ? 54 : 36,
      height: wide ? 54 : 36,
      excludeFromSemantics: true,
    );
    final mark = _LoginGlassPanel(
      radius: wide ? 24 : 15,
      accent: accent,
      padding: EdgeInsets.all(wide ? 12 : 6),
      child: logo,
    );
    final name = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: wide
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Text(
          'FORAGE ZOUHOUR',
          textAlign: wide ? TextAlign.center : TextAlign.start,
          style: TextStyle(
            fontSize: wide ? 36 : 18,
            fontWeight: FontWeight.w900,
            height: 1.07,
            letterSpacing: wide ? -.85 : .15,
            color: wide && !dark ? AppPalette.text : const Color(0xFFFCF9FF),
          ),
        ),
        const SizedBox(height: 7),
        Text(
          'Gestion d’atelier',
          style: TextStyle(
            color: wide && !dark ? AppPalette.muted : const Color(0xFFF0DBFA),
            fontWeight: FontWeight.w700,
            letterSpacing: wide ? 1.1 : 0,
            fontSize: wide ? 15 : 13,
          ),
        ),
      ],
    );
    if (wide) {
      return _LoginGlassPanel(
        radius: 32,
        accent: accent,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 23),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [mark, const SizedBox(height: 18), name],
        ),
      );
    }
    return Glass(
      radius: 25,
      accent: accent,
      frosted: true,
      padding: const EdgeInsets.all(4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: Stack(
          children: [
            const Positioned.fill(child: _LoginArtwork()),
            Container(
              constraints: const BoxConstraints(minHeight: 128),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  mark,
                  const SizedBox(width: 11),
                  Expanded(child: name),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoginDaylightIdentity extends StatelessWidget {
  const _LoginDaylightIdentity({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final brand = Row(
      children: [
        Image.asset(
          'assets/app_logo.png',
          width: wide ? 70 : 34,
          height: wide ? 70 : 34,
          excludeFromSemantics: true,
        ),
        if (wide) ...[
          const SizedBox(width: 16),
          const SizedBox(
            height: 58,
            child: VerticalDivider(width: 1, color: Color(0x805680A8)),
          ),
          const SizedBox(width: 17),
        ] else
          const SizedBox(width: 9),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'FORAGE ZOUHOUR',
                style: TextStyle(
                  color: AppPalette.text,
                  fontSize: wide ? 32 : 16,
                  fontWeight: FontWeight.w800,
                  height: 1.13,
                  letterSpacing: wide ? -.6 : 0,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Gestion d’atelier',
                style: TextStyle(
                  color: AppPalette.muted,
                  fontSize: wide ? 19 : 13,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    if (wide) return brand;
    final photo = ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: Image.asset(
        'assets/forage-login-daylight.jpg',
        fit: BoxFit.cover,
        alignment: const Alignment(.25, .53),
        excludeFromSemantics: true,
      ),
    );
    return Glass(
      radius: 23,
      accent: const Color(0xFF6D9CBD),
      frosted: true,
      depth: 1.16,
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Expanded(child: brand),
          const SizedBox(width: 10),
          SizedBox(width: 90, height: 70, child: photo),
        ],
      ),
    );
  }
}

class _AtelierNavCapsule extends StatelessWidget {
  const _AtelierNavCapsule({required this.radius});

  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = dark ? const Color(0xFFC299E3) : const Color(0xFF428ABA);
    final corners = BorderRadius.circular(radius);
    return _LiquidLayer(
      radius: radius,
      depth: .95,
      press: .50,
      opacity: .80,
      accent: accent,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: corners,
          border: Border.all(color: accent.withValues(alpha: dark ? .34 : .30)),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: dark
                ? const [Color(0x80594A6B), Color(0xA0332446)]
                : const [Color(0xD5EBF7FF), Color(0xA6AFD6EF)],
          ),
        ),
      ),
    );
  }
}

class _AtelierNavItem extends StatelessWidget {
  const _AtelierNavItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.radius,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final double radius;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final active = dark ? const Color(0xFFF4DBFF) : const Color(0xFF103D62);
    final color = selected ? active : scheme.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(radius),
          splashFactory: NoSplash.splashFactory,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: color, size: 22),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 10,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
