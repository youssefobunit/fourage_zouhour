part of 'main.dart';

Future<void> _openWorkspaceSettings(
  BuildContext context, {
  required AppUser user,
  required VoidCallback onOpenTeam,
  required VoidCallback onOpenBackups,
  required VoidCallback onLogout,
  VoidCallback? onOpenExport,
  VoidCallback? onOpenDeveloper,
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
    this.onRenameProfile,
    this.notifications,
  });

  final AppUser user;
  final VoidCallback onOpenTeam;
  final VoidCallback onOpenBackups;
  final VoidCallback onLogout;
  final VoidCallback? onOpenExport;
  final VoidCallback? onOpenDeveloper;
  final Future<void> Function(String)? onRenameProfile;
  final WorkshopNotifications? notifications;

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
