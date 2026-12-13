part of 'main.dart';

typedef _AskAssistant = Stream<WorkspaceAssistantEvent> Function(
  List<Map<String, String>> messages, {
  required Future<void> abortSignal,
});
typedef _AssistantMessage = ({
  bool user,
  String text,
  List<WorkspaceSearchItem> matches,
});

const _assistantIcon = Icons.chat_bubble_outline_rounded;

bool _dockAssistantToSide(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width >= 720 && size.height >= 480;
}

/// Holds the chat above the workspace Navigator so pushing a page does not
/// replace the conversation or put a barrier over the workspace.
class WorkspaceAssistantHost extends StatefulWidget {
  const WorkspaceAssistantHost({
    super.key,
    required this.child,
    this.enabled = true,
  });

  final Widget child;
  final bool enabled;

  @override
  State<WorkspaceAssistantHost> createState() => _WorkspaceAssistantHostState();
}

class _WorkspaceAssistantHostState extends State<WorkspaceAssistantHost> {
  final _chatOpen = ValueNotifier(false);
  Widget? _panel;
  bool _minimized = false;

  @override
  void didUpdateWidget(WorkspaceAssistantHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _panel = null;
      _minimized = false;
      _chatOpen.value = false;
    }
  }

  void _close() {
    setState(() {
      _panel = null;
      _minimized = false;
    });
    _chatOpen.value = false;
  }

  @override
  void dispose() {
    _chatOpen.dispose();
    super.dispose();
  }

  void open(Widget Function(VoidCallback, VoidCallback) buildPanel) {
    if (!widget.enabled) return;
    setState(() {
      _minimized = false;
      _panel ??= Overlay(
        key: UniqueKey(),
        initialEntries: [
          OverlayEntry(
            builder: (_) =>
                buildPanel(_close, () => setState(() => _minimized = true)),
          ),
        ],
      );
    });
    _chatOpen.value = true;
  }

  @override
  Widget build(BuildContext context) {
    final panel = _panel;
    if (panel == null) return widget.child;
    final media = MediaQuery.of(context);
    final desktop = _dockAssistantToSide(context);
    final side = desktop ? 28.0 : 10.0;
    final bottom = media.viewInsets.bottom > 0
        ? media.viewInsets.bottom + 8
        : (desktop ? 26.0 : 76.0) + media.viewPadding.bottom;
    return LayoutBuilder(
      builder: (context, size) {
        final width = min(430.0, max(0.0, size.maxWidth - 2 * side));
        final height = min(
          desktop ? 560.0 : size.maxHeight * .59,
          max(0.0, size.maxHeight - bottom - media.viewPadding.top - 8),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            PositionedDirectional(
              end: side,
              bottom: bottom,
              width: width,
              height: height,
              child: Offstage(
                offstage: _minimized,
                child: TickerMode(enabled: !_minimized, child: panel),
              ),
            ),
            if (_minimized)
              PositionedDirectional(
                end: side,
                bottom: bottom,
                child: Semantics(
                  label: 'Rouvrir l’assistant',
                  button: true,
                  child: FilledButton.icon(
                    onPressed: () => setState(() => _minimized = false),
                    icon: const Icon(_assistantIcon),
                    label: const Text('Reprendre le chat'),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _WorkspaceAssistantLauncher extends StatelessWidget {
  const _WorkspaceAssistantLauncher({
    required this.showLabel,
    required this.onPressed,
  });

  final bool showLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final host = context
        .findAncestorStateOfType<_WorkspaceAssistantHostState>();
    final launcher = _buildButton(context);
    if (host == null) return launcher;
    return ValueListenableBuilder<bool>(
      valueListenable: host._chatOpen,
      child: launcher,
      builder: (_, chatOpen, child) =>
          chatOpen ? const SizedBox.shrink() : child!,
    );
  }

  Widget _buildButton(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Assistant FORAGE',
      child: FloatingActionButton.extended(
        heroTag: 'workspace-assistant',
        onPressed: onPressed,
        shape: const StadiumBorder(),
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 4,
        extendedPadding: EdgeInsets.symmetric(horizontal: showLabel ? 16 : 15),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(_assistantIcon, size: 22),
            if (showLabel) ...[
              const SizedBox(width: 9),
              const Text(
                'Assistant',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _assistantKey(String value) =>
    _searchKey(value)
        .replaceAll(RegExp(r'[؟?!،؛«»"“”]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

List<WorkspaceSearchItem> _assistantMatches(
  List<WorkspaceSearchItem> items,
  String query, {
  bool exactOnly = false,
}) {
  final key = _assistantKey(query);
  if (key.isEmpty) return [];
  final exact = items
      .where(
        (item) => [
          item.title,
          ...item.keywords.split('|'),
        ].any((alias) => _assistantKey(alias) == key),
      )
      .toList();
  if (exact.isNotEmpty || exactOnly) return exact;
  return items
      .where((item) {
        final haystack = _assistantKey(
          '${item.title} ${item.detail} ${item.keywords}',
        );
        return key.split(' ').every(haystack.contains);
      })
      .take(8)
      .toList();
}

class _WorkspaceAssistantPanel extends StatefulWidget {
  const _WorkspaceAssistantPanel({
    required this.items,
    required this.ask,
    required this.readStock,
    required this.readRecentProducts,
    required this.canOpenProducts,
    required this.canOpenDepots,
    required this.onOpen,
    required this.onClose,
    required this.onMinimize,
  });

  final List<WorkspaceSearchItem> Function() items;
  final _AskAssistant? ask;
  final String Function(String product, String? depot) readStock;
  final ({String text, List<WorkspaceSearchItem> matches}) Function(bool arabic)
  readRecentProducts;
  final bool canOpenProducts;
  final bool canOpenDepots;
  final Future<bool> Function(WorkspaceSearchItem) onOpen;
  final VoidCallback onClose;
  final VoidCallback onMinimize;

  @override
  State<_WorkspaceAssistantPanel> createState() =>
      _WorkspaceAssistantPanelState();
}

class _WorkspaceAssistantPanelState extends State<_WorkspaceAssistantPanel> {
  static final _openPrefix = RegExp(
    r'^(?:ouvre(?:-moi)?|va (?:a|au|aux)|open|go to|[اأإ]فتح|فتح ليا|وريني|ديني|خذني إلى)\s+(.+)$',
  );
  static final _searchPrefix = RegExp(
    r'^(?:cherche|recherche|trouve|find|search for|قلب على|ابحث عن|بحث على)\s+(.+)$',
  );
  static final _stockCommand = RegExp(
    r'^(?:stock (?:de|du|des)|كم باقي من|شحال باقي من)\s+(.+?)(?:\s+(?:dans|في|ف)\s+(.+))?$',
  );
  static final _recentProductsArabic = RegExp(
    r'^(?:(?:هل (?:هناك|يوجد|توجد)|واش كاين(?:ين)?|شنو هما|شنو|وريني) )?'
    r'(?:(?:[اأإ]ي|شي|شيء من) )?(?:ال)?(?:منتجات|منتوجات|منتج|منتوج) '
    r'(?:ال)?جديد(?:ة|ين)?$',
  );
  static final _recentProductsFrench = RegExp(
    r"^(?:(?:y a-t-il|il y a|quels sont|montre(?:-moi)?|affiche) )?"
    r'(?:(?:des|les) )?(?:derniers produits|nouveaux produits|produits recents)$',
  );
  static final _article = RegExp(r"^(?:le |la |les |l[’'])");
  static final _pagePrefix = RegExp(r'^(?:page|صفحة)\s+');
  static final _toolTextStart = RegExp(
    r'^`*(?:json\s+)?\s*(?:find_workspace|get_stock)\s*[{(\[<]',
  );
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  final _abort = Completer<void>();
  final _messages = <_AssistantMessage>[];
  final _modelHistory = <Map<String, String>>[];
  var _busy = false;

  @override
  void dispose() {
    _abort.complete();
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  bool _mayBeToolText(String text) {
    final start = text.trimLeft().replaceFirst(RegExp(r'^`+\s*'), '');
    return _toolTextStart.hasMatch(text.trimLeft()) ||
        'find_workspace'.startsWith(start.trimRight()) ||
        'get_stock'.startsWith(start.trimRight());
  }

  void _reply(
    int index,
    String text, [
    List<WorkspaceSearchItem> matches = const [],
  ]) {
    setState(
      () => _messages[index] = (user: false, text: text, matches: matches),
    );
    _scrollToEnd();
  }

  void _showMatches(
    int index,
    List<WorkspaceSearchItem> matches, {
    required bool open,
  }) {
    if (open && matches.length == 1) {
      unawaited(_openResult(matches.single, index: index));
      return;
    }
    _reply(
      index,
      matches.isEmpty ? 'Aucun résultat dans votre espace de travail.' : '',
      matches,
    );
  }

  Future<void> _openResult(WorkspaceSearchItem item, {int? index}) async {
    _inputFocus.unfocus();
    final opened = await widget.onOpen(item);
    if (!mounted || index == null) return;
    _reply(
      index,
      opened
          ? 'Page ouverte : ${item.title}.'
          : 'Impossible d’ouvrir cette page pour le moment.',
    );
  }

  Future<void> _send() async {
    final question = _input.text.trim();
    if (_busy || question.isEmpty || question.length > 600) return;
    _input.clear();
    setState(() {
      _messages.add((user: true, text: question, matches: const []));
      _messages.add((user: false, text: '', matches: const []));
    });
    final index = _messages.length - 1;
    final normalized = _assistantKey(question);
    final recentArabic = _recentProductsArabic.hasMatch(normalized);
    if (recentArabic || _recentProductsFrench.hasMatch(normalized)) {
      final results = widget.readRecentProducts(recentArabic);
      _reply(index, results.text, results.matches);
      return;
    }
    if (_stockCommand.firstMatch(normalized) case final stock?) {
      _reply(index, widget.readStock(stock.group(1)!, stock.group(2)));
      return;
    }
    final open = _openPrefix.firstMatch(normalized);
    final search = _searchPrefix.firstMatch(normalized);
    final phrase = open?.group(1) ?? search?.group(1);
    final localQuery =
        phrase?.replaceFirst(_article, '').replaceFirst(_pagePrefix, '') ??
        question;
    final local = _assistantMatches(
      widget.items(),
      localQuery,
      exactOnly: open == null && search == null,
    );
    if (local.isNotEmpty) {
      _showMatches(index, local, open: open != null);
      return;
    }

    final ask = widget.ask;
    if (ask == null) {
      _reply(
        index,
        'Pour une réponse IA, connectez-vous à FORAGE. La recherche locale reste disponible.',
      );
      return;
    }

    setState(() => _busy = true);
    _scrollToEnd();
    final request = [
      ..._modelHistory.skip(max(0, _modelHistory.length - 8)),
      {'role': 'user', 'content': question},
    ];
    final answer = StringBuffer();
    try {
      await for (final event in ask(request, abortSignal: _abort.future)) {
        if (!mounted) return;
        switch (event) {
          case WorkspaceAssistantText(:final text):
            answer.write(text);
            final current = answer.toString();
            if (!_mayBeToolText(current)) _reply(index, current);
          case WorkspaceAssistantTool():
            _runTool(index, event);
            return;
        }
      }
      if (!mounted) return;
      final text = answer.toString().trim();
      if (text.isEmpty) {
        _reply(index, 'Le modèle a renvoyé une réponse vide.');
      } else if (_mayBeToolText(text)) {
        _reply(
          index,
          'Reformulez votre demande avec le nom de la page ou du produit.',
        );
      } else {
        _modelHistory.addAll([
          {'role': 'user', 'content': question},
          {
            'role': 'assistant',
            'content': text.length > 1400 ? text.substring(0, 1400) : text,
          },
        ]);
        if (_modelHistory.length > 8) {
          _modelHistory.removeRange(0, _modelHistory.length - 8);
        }
      }
    } on FunctionException catch (error) {
      if (!mounted) return;
      _reply(index, switch (error.status) {
        401 || 403 =>
          'La session ou cet appareil ne permet pas d’accéder à l’assistant.',
        404 || 503 => 'Le service IA attend sa configuration sur Supabase.',
        429 => 'L’assistant est occupé. Réessayez dans un instant.',
        _ => 'Le modèle est indisponible. Réessayez dans un instant.',
      });
    } catch (_) {
      if (mounted) _reply(index, 'La réponse a été interrompue. Réessayez.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _runTool(int index, WorkspaceAssistantTool tool) {
    final args = tool.arguments;
    switch (tool.name) {
      case 'find_workspace':
        if (args['query'] case final String query) {
          _showMatches(
            index,
            _assistantMatches(widget.items(), query),
            open: args['open'] == true,
          );
          return;
        }
      case 'get_stock':
        if (args['product'] case final String product) {
          final depot = args['depot'];
          _reply(
            index,
            widget.readStock(product, depot is String ? depot : null),
          );
          return;
        }
    }
    _reply(index, 'Reformulez en indiquant un nom ou une référence.');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final conversationColor = Color.alphaBlend(
      scheme.primary.withValues(alpha: .035),
      scheme.surface,
    );
    return Material(
      key: const ValueKey('workspace-assistant-panel'),
      color: scheme.surface,
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: scheme.outline.withValues(alpha: .6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxHeight < 64) return const SizedBox.shrink();
          final compact = constraints.maxHeight < 320;
          return Column(
            children: [
              if (constraints.maxHeight >= 132)
                _header(scheme, compact: compact),
              Expanded(
                child: ColoredBox(
                  color: conversationColor,
                  child: ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(16),
                    itemCount: _messages.length + 1,
                    itemBuilder: (_, index) => index == 0
                        ? _welcome(scheme, showActions: _messages.isEmpty)
                        : _bubble(_messages[index - 1], scheme),
                  ),
                ),
              ),
              _composer(scheme, compact: compact),
            ],
          );
        },
      ),
    );
  }

  Widget _header(ColorScheme scheme, {required bool compact}) {
    return Container(
      padding: EdgeInsets.fromLTRB(16, compact ? 4 : 12, 8, compact ? 4 : 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            scheme.primaryContainer,
            Color.alphaBlend(
              scheme.primary.withValues(alpha: .08),
              scheme.surface,
            ),
          ],
        ),
        border: Border(
          bottom: BorderSide(color: scheme.outline.withValues(alpha: .5)),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 39,
            height: 39,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(_assistantIcon, size: 21, color: scheme.onPrimary),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Assistant FORAGE',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (!compact && widget.ask == null)
                  Text(
                    'Recherche locale',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Réduire l’assistant',
            onPressed: () {
              _inputFocus.unfocus();
              widget.onMinimize();
            },
            icon: const Icon(Icons.remove_rounded, size: 20),
          ),
          IconButton(
            tooltip: 'Fermer l’assistant',
            onPressed: widget.onClose,
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _welcome(ColorScheme scheme, {required bool showActions}) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: scheme.surface,
            border: Border.all(color: scheme.outline.withValues(alpha: .46)),
            borderRadius: const BorderRadiusDirectional.only(
              topStart: Radius.circular(5),
              topEnd: Radius.circular(17),
              bottomStart: Radius.circular(17),
              bottomEnd: Radius.circular(17),
            ),
          ),
          child: Text(
            'Bonjour ! Je peux chercher un produit, vérifier son stock ou ouvrir une page.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        if (showActions) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.canOpenProducts)
                _suggestion('Ouvre les produits', _WorkspaceIcons.products),
              if (widget.canOpenDepots)
                _suggestion('Ouvre les dépôts', _WorkspaceIcons.stock),
              if (widget.canOpenProducts)
                _suggestion(
                  'Chercher un produit',
                  _WorkspaceIcons.search,
                  draft: 'Cherche ',
                ),
            ],
          ),
        ],
      ],
    ),
  );

  Widget _suggestion(String label, IconData icon, {String? draft}) {
    final scheme = Theme.of(context).colorScheme;
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.primary,
        side: BorderSide(color: scheme.outline.withValues(alpha: .65)),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      onPressed: () {
        final text = draft ?? label;
        _input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        if (draft != null) {
          _inputFocus.requestFocus();
        } else {
          unawaited(_send());
        }
      },
      icon: Icon(icon, size: 17),
      label: Text(label),
    );
  }

  Widget _composer(ColorScheme scheme, {required bool compact}) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: BorderSide(color: scheme.outline.withValues(alpha: .65)),
    );
    final sendColor = scheme.brightness == Brightness.light
        ? AppPalette.primaryDark
        : scheme.primary;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: compact ? 5 : 12),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          top: BorderSide(color: scheme.outline.withValues(alpha: .5)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              focusNode: _inputFocus,
              controller: _input,
              minLines: 1,
              maxLines: compact ? 1 : 3,
              keyboardType: TextInputType.multiline,
              inputFormatters: [LengthLimitingTextInputFormatter(600)],
              textInputAction: TextInputAction.send,
              textAlignVertical: TextAlignVertical.center,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                hintText: 'Votre message…',
                isDense: true,
                constraints: const BoxConstraints(minHeight: 48),
                filled: true,
                fillColor: scheme.surfaceContainerHigh,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: border,
                enabledBorder: border,
                focusedBorder: border.copyWith(
                  borderSide: BorderSide(color: scheme.primary, width: 1.5),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButtonTheme(
            data: const IconButtonThemeData(),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _input,
              builder: (_, value, _) => IconButton.filled(
                tooltip: _busy ? 'Réponse en cours…' : 'Envoyer',
                onPressed: _busy || value.text.trim().isEmpty ? null : _send,
                style: IconButton.styleFrom(
                  backgroundColor: sendColor,
                  foregroundColor: scheme.onPrimary,
                  disabledBackgroundColor: scheme.surfaceContainerHigh,
                  disabledForegroundColor: scheme.onSurfaceVariant,
                  minimumSize: const Size.square(48),
                ),
                icon: _busy
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    : const Icon(Icons.arrow_upward_rounded, size: 22),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bubble(_AssistantMessage item, ColorScheme scheme) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Align(
      alignment: item.user
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: item.matches.isEmpty ? .88 : 1,
        child: Align(
          alignment: item.user
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: Material(
            color: item.user ? scheme.primary : scheme.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadiusDirectional.only(
                topStart: Radius.circular(item.user ? 17 : 5),
                topEnd: Radius.circular(item.user ? 5 : 17),
                bottomStart: const Radius.circular(17),
                bottomEnd: const Radius.circular(17),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: item.matches.isNotEmpty
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (item.text.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                          child: Text(
                            item.text,
                            textDirection:
                                RegExp(r'[\u0600-\u06ff]').hasMatch(item.text)
                                ? TextDirection.rtl
                                : TextDirection.ltr,
                          ),
                        ),
                      for (final match in item.matches)
                        ListTile(
                          leading: Icon(match.icon, color: scheme.primary),
                          title: Text(match.title),
                          subtitle: Text(match.detail),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => unawaited(_openResult(match)),
                        ),
                    ],
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 10,
                    ),
                    child: item.text.isEmpty
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox.square(
                                dimension: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Réponse en cours…',
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : SelectableText(
                            item.text,
                            textDirection:
                                RegExp(r'[\u0600-\u06ff]').hasMatch(item.text)
                                ? TextDirection.rtl
                                : TextDirection.ltr,
                            style: TextStyle(
                              color: item.user
                                  ? scheme.onPrimary
                                  : scheme.onSurface,
                              height: 1.45,
                            ),
                          ),
                  ),
          ),
        ),
      ),
    ),
  );
}
