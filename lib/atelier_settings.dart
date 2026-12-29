part of 'main.dart';

Future<void> _openWorkspaceSettings(
  BuildContext context, {
  required AppUser user,
  required VoidCallback onOpenTeam,
  required VoidCallback onOpenBackups,
  required VoidCallback onLogout,
  VoidCallback? onOpenExport,
  VoidCallback? onOpenDeveloper,
  VoidCallback? onOpenProductionSettings,
  Future<void> Function(String)? onRenameProfile,
  WorkshopNotifications? notifications,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (settingsContext) => SettingsPage(
      user: user,
      onOpenTeam: () {
        Navigator.pop(settingsContext);
        onOpenTeam();
      },
      onOpenBackups: onOpenBackups,
      onLogout: () {
        Navigator.pop(settingsContext);
        onLogout();
      },
      onOpenExport: onOpenExport,
      onOpenDeveloper: onOpenDeveloper,
      onOpenProductionSettings: onOpenProductionSettings,
      onRenameProfile: onRenameProfile,
      notifications: notifications,
    ),
  ),
);

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.user,
    required this.onOpenTeam,
    required this.onOpenBackups,
    required this.onLogout,
    this.onOpenExport,
    this.onOpenDeveloper,
    this.onOpenProductionSettings,
    this.onRenameProfile,
    this.notifications,
    this.biometricLogin,
    this.verifyBiometricCredential = SupabaseAccounts.verifyBiometricCredential,
  });

  final AppUser user;
  final VoidCallback onOpenTeam;
  final VoidCallback onOpenBackups;
  final VoidCallback onLogout;
  final VoidCallback? onOpenExport;
  final VoidCallback? onOpenDeveloper;
  final VoidCallback? onOpenProductionSettings;
  final Future<void> Function(String)? onRenameProfile;
  final WorkshopNotifications? notifications;
  final BiometricLogin? biometricLogin;
  final Future<bool> Function(AppUser, String) verifyBiometricCredential;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late String _name = widget.user.fullName;

  Future<void> _editProfile() async {
    final rename = widget.onRenameProfile;
    if (rename == null) return;
    final updated = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _SettingsProfileForm(initial: _name, onSave: rename),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _name = updated);
    }
  }

  Future<void> _setNotifications(
    WorkshopNotifications notifications,
    bool enabled,
  ) async {
    try {
      await notifications.setEnabled(enabled);
    } catch (_) {
      if (mounted) {
        message(context, 'Impossible d’enregistrer cette préférence.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final appearance = ForageAppearanceScope.of(context);
    final accent = appearance.isDark
        ? const Color(0xFFE5A6F9)
        : AppPalette.primaryDark;
    final themeIcon = appearance.isDark
        ? _WorkspaceIcons.dark
        : _WorkspaceIcons.light;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Aura(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: Glass(
                      radius: 23,
                      accent: accent,
                      depth: .92,
                      padding: const EdgeInsets.fromLTRB(6, 5, 12, 5),
                      child: Row(
                        children: [
                          const _AtelierBackButton(tooltip: 'Retour'),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Paramètres',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Icon(
                            PhosphorIconsRegular.gearSix,
                            size: 22,
                            color: accent,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(14, 19, 14, 28),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 860),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 13,
                        children: [
                          _SettingsIdentity(
                            user: widget.user,
                            name: _name,
                            accent: accent,
                            onEdit: widget.onRenameProfile == null
                                ? null
                                : _editProfile,
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                            child: Semantics(
                              header: true,
                              child: Text(
                                'Apparence',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                          _SettingsRow(
                            icon: themeIcon,
                            accent: accent,
                            title: 'Mode d’affichage',
                            detail: appearance.isDark
                                ? 'Mode sombre violet'
                                : 'Mode clair bleu',
                            onTap: appearance.toggle,
                            trailing: Switch.adaptive(
                              value: appearance.isDark,
                              onChanged: appearance.setDark,
                            ),
                          ),
                          if (widget.notifications case final notifications?)
                            ListenableBuilder(
                              listenable: notifications,
                              builder: (context, _) => _SettingsRow(
                                icon: Icons.notifications_outlined,
                                accent: accent,
                                title: 'Notifications sur cet appareil',
                                onTap: notifications.canChange
                                    ? () => _setNotifications(
                                        notifications,
                                        !notifications.enabled,
                                      )
                                    : null,
                                trailing: Switch.adaptive(
                                  value: notifications.enabled,
                                  onChanged: notifications.canChange
                                      ? (enabled) => _setNotifications(
                                          notifications,
                                          enabled,
                                        )
                                      : null,
                                ),
                              ),
                            ),
                          _BiometricSettingsRow(
                            key: ValueKey((widget.user.id, widget.user.email)),
                            user: widget.user,
                            accent: accent,
                            login: widget.biometricLogin,
                            verify: widget.verifyBiometricCredential,
                          ),
                          if (widget.user.isAdmin) ...[
                            _SettingsRow(
                              icon: _WorkspaceIcons.team,
                              accent: accent,
                              title: 'Équipe',
                              detail: 'Gérer les membres de l’atelier',
                              onTap: widget.onOpenTeam,
                            ),
                            _SettingsRow(
                              icon: PhosphorIconsRegular.cloudArrowUp,
                              accent: accent,
                              title: 'Sauvegardes',
                              detail: 'Télécharger ou restaurer les données',
                              onTap: widget.onOpenBackups,
                            ),
                            if (widget.onOpenProductionSettings
                                case final openProduction?)
                              _SettingsRow(
                                icon: _WorkspaceIcons.machines,
                                accent: accent,
                                title: 'Paramètres de production',
                                onTap: openProduction,
                              ),
                          ],
                          if (widget.onOpenExport case final export?)
                            _SettingsRow(
                              icon: _WorkspaceIcons.excel,
                              accent: accent,
                              title: 'Exporter vers Excel',
                              onTap: export,
                            ),
                          if (widget.user.isDeveloper)
                            if (widget.onOpenDeveloper case final developer?)
                              _SettingsRow(
                                icon: PhosphorIconsRegular.shieldCheck,
                                accent: accent,
                                title: 'Mode développeur',
                                onTap: developer,
                              ),
                          _SettingsRow(
                            icon: PhosphorIconsRegular.signOut,
                            accent: scheme.error,
                            title: 'Se déconnecter',
                            onTap: widget.onLogout,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BiometricSettingsRow extends StatefulWidget {
  const _BiometricSettingsRow({
    super.key,
    required this.user,
    required this.accent,
    required this.login,
    required this.verify,
  });

  final AppUser user;
  final Color accent;
  final BiometricLogin? login;
  final Future<bool> Function(AppUser, String) verify;

  @override
  State<_BiometricSettingsRow> createState() => _BiometricSettingsRowState();
}

class _BiometricSettingsRowState extends State<_BiometricSettingsRow> {
  late final _login = widget.login ?? DeviceBiometricLogin();
  late final _identifier = widget.user.email.trim().toLowerCase();
  late final AppLifecycleListener _lifecycle;
  bool _busy = false;
  bool _enabled = false;
  bool _available = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_busy || _identifier.isEmpty || !_supported) return;
    setState(() => _busy = true);
    try {
      // Allow removal even if the device no longer has a fingerprint.
      final enabled = await _login.isEnabled(_identifier);
      final available = enabled || await _login.isAvailable();
      if (!mounted) return;
      setState(() {
        _available = available;
        _enabled = enabled;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change() async {
    if (_busy || !_available) return;
    setState(() => _busy = true);
    final remove = _enabled;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => remove
            ? AlertDialog(
                title: const Text('Retirer l’empreinte ?'),
                content: const Text(
                  'La connexion biométrique sera désactivée pour ce compte sur cet appareil. Les empreintes du téléphone seront conservées.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Annuler'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Retirer'),
                  ),
                ],
              )
            : _BiometricEnrollmentDialog(
                user: widget.user,
                identifier: _identifier,
                login: _login,
                verify: widget.verify,
              ),
      );
      if (!mounted || confirmed != true) return;
      if (remove) {
        await _login.forget(_identifier);
        // Respect an explicit removal on subsequent password logins.
        await _login.decline(_identifier);
      }
      if (mounted) {
        message(
          context,
          remove
              ? 'Connexion biométrique désactivée.'
              : 'Connexion biométrique activée.',
        );
      }
    } catch (_) {
      if (mounted) {
        message(context, 'Impossible de modifier la connexion biométrique.');
      }
    } finally {
      if (mounted) {
        _busy = false;
        await _refresh();
      }
    }
  }

  bool get _supported =>
      widget.login != null || Platform.isAndroid || Platform.isIOS;

  String get _detail {
    if (_busy) return 'Vérification en cours…';
    if (_failed) return 'Lecture impossible. Touchez pour réessayer.';
    if (_enabled) return 'Retirer l’empreinte';
    if (_available) return 'Ajouter une empreinte';
    if (!_supported) return 'Disponible sur Android et iOS';
    if (_identifier.isEmpty) {
      return 'Disponible pour les comptes connectés par e-mail';
    }
    return 'Biométrie indisponible. Vérifiez les réglages du téléphone.';
  }

  @override
  Widget build(BuildContext context) {
    final canChange = !_busy && !_failed && _available;
    return _SettingsRow(
      icon: Icons.fingerprint_rounded,
      accent: widget.accent,
      title: 'Connexion biométrique',
      detail: _detail,
      onTap: canChange
          ? _change
          : _failed && !_busy
          ? _refresh
          : null,
      trailing: Switch.adaptive(
        value: _enabled,
        onChanged: canChange ? (_) => _change() : null,
      ),
    );
  }
}

class _BiometricEnrollmentDialog extends StatefulWidget {
  const _BiometricEnrollmentDialog({
    required this.user,
    required this.identifier,
    required this.login,
    required this.verify,
  });

  final AppUser user;
  final String identifier;
  final BiometricLogin login;
  final Future<bool> Function(AppUser, String) verify;

  @override
  State<_BiometricEnrollmentDialog> createState() =>
      _BiometricEnrollmentDialogState();
}

class _BiometricEnrollmentDialogState
    extends State<_BiometricEnrollmentDialog> {
  final _password = TextEditingController();
  List<int> _pattern = const [];
  bool _usePattern = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _activate() async {
    if (_saving) return;
    if (_usePattern ? _pattern.length < 4 : _password.text.isEmpty) {
      setState(
        () => _error = _usePattern
            ? 'Reliez au moins 4 points.'
            : 'Saisissez votre mot de passe.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    FocusScope.of(context).unfocus();
    var verified = false;
    try {
      final credential = _usePattern
          ? await passwordFromPattern(widget.identifier, _pattern)
          : _password.text;
      verified = await widget.verify(widget.user, credential);
      if (!mounted) return;
      if (!verified) {
        setState(
          () => _error = _usePattern
              ? 'Schéma incorrect.'
              : 'Mot de passe incorrect.',
        );
        return;
      }
      await widget.login.enroll(widget.identifier, credential);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = verified
              ? 'Activation annulée ou biométrie indisponible.'
              : 'Vérification impossible. Vérifiez votre connexion et réessayez.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 410),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            spacing: 14,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Ajouter une empreinte',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const Text(
                'Confirmez votre identité. Toute personne dont la biométrie est enregistrée sur cet appareil pourra ouvrir ce compte.',
              ),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('Mot de passe')),
                  ButtonSegment(value: true, label: Text('Schéma')),
                ],
                selected: {_usePattern},
                onSelectionChanged: _saving
                    ? null
                    : (values) => setState(() {
                        _usePattern = values.single;
                        _password.clear();
                        _pattern = const [];
                        _error = null;
                      }),
              ),
              if (_usePattern)
                PatternPad(
                  pattern: _pattern,
                  size: 200,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _pattern = value),
                )
              else
                _GlassPasswordField(
                  controller: _password,
                  enabled: !_saving,
                  onSubmitted: (_) => _activate(),
                  decoration: const InputDecoration(
                    labelText: 'Mot de passe actuel',
                  ),
                ),
              if (_error case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                children: [
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.pop(context, false),
                    child: const Text('Annuler'),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : _activate,
                    child: Text(_saving ? 'Vérification…' : 'Activer'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SettingsIdentity extends StatelessWidget {
  const _SettingsIdentity({
    required this.user,
    required this.name,
    required this.accent,
    required this.onEdit,
  });

  final AppUser user;
  final String name;
  final Color accent;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final displayName = name.isEmpty ? user.username : name;
    final edit = onEdit == null
        ? null
        : OutlinedButton.icon(
            onPressed: onEdit,
            icon: const Icon(PhosphorIconsRegular.pencilSimple, size: 18),
            label: const Text('Modifier le profil'),
          );
    return Glass(
      radius: 24,
      accent: accent,
      depth: 1.30,
      opacity: .93,
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _DashboardReflections(accent, radius: 24),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(17),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final inline = constraints.maxWidth >= 465;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 27,
                          foregroundColor: accent,
                          backgroundColor: Color.alphaBlend(
                            accent.withValues(alpha: .20),
                            scheme.surface,
                          ),
                          child: Text(
                            displayName.characters.firstOrNull?.toUpperCase() ??
                                '?',
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayName,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                '@${user.username}',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 7),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: .13),
                                  borderRadius: BorderRadius.circular(24),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    user.effectiveRole.label,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: accent,
                                          fontWeight: FontWeight.w800,
                                        ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (inline && edit != null) ...[
                          const SizedBox(width: 12),
                          edit,
                        ],
                      ],
                    ),
                    if (!inline && edit != null) ...[
                      const SizedBox(height: 12),
                      edit,
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.accent,
    required this.title,
    required this.onTap,
    this.detail,
    this.trailing,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final VoidCallback? onTap;
  final String? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Glass(
      radius: 18,
      accent: accent,
      depth: .95,
      opacity: .89,
      child: Material(
        color: Colors.transparent,
        child: ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 3,
          ),
          onTap: onTap,
          leading: _DashboardGlassIcon(icon, accent, size: 40),
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          subtitle: detail == null
              ? null
              : Text(
                  detail!,
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
          trailing:
              trailing ?? const Icon(PhosphorIconsRegular.caretRight, size: 19),
        ),
      ),
    );
  }
}

class _SettingsProfileForm extends StatefulWidget {
  const _SettingsProfileForm({required this.initial, required this.onSave});

  final String initial;
  final Future<void> Function(String) onSave;

  @override
  State<_SettingsProfileForm> createState() => _SettingsProfileFormState();
}

class _SettingsProfileFormState extends State<_SettingsProfileForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initial);
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final value = _name.text.trim();
    setState(() => _saving = true);
    try {
      if (value != widget.initial) await widget.onSave(value);
      if (mounted) Navigator.pop(context, value);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      message(context, 'Impossible d’enregistrer le nom. Réessayez.');
    }
  }

  @override
  Widget build(BuildContext context) => FormShell(
    icon: PhosphorIconsRegular.userCircle,
    title: 'Modifier le profil',
    child: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _name,
            enabled: !_saving,
            maxLength: 120,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Nom affiché'),
            validator: (value) => _validProfileName(value ?? '')
                ? null
                : 'Indiquez un nom valide.',
            onFieldSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Enregistrement…' : 'Enregistrer'),
          ),
        ],
      ),
    ),
  );
}

bool _validProfileName(String value) =>
    value.trim().isNotEmpty &&
    value.trim().characters.length <= 120 &&
    !RegExp(r'[\x00-\x1F\x7F]').hasMatch(value);
