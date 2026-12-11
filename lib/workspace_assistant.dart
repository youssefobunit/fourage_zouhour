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

class _WorkspaceAssistantDialog extends StatefulWidget {
  const _WorkspaceAssistantDialog({
    required this.items,
    required this.ask,
    required this.readStock,
  });

  final List<WorkspaceSearchItem> items;
  final _AskAssistant? ask;
  final String Function(String product, String? depot) readStock;

  @override
  State<_WorkspaceAssistantDialog> createState() =>
      _WorkspaceAssistantDialogState();
}

class _WorkspaceAssistantDialogState extends State<_WorkspaceAssistantDialog> {
  static final _openPrefix = RegExp(
    r'^(?:ouvre(?:-moi)?|va (?:a|au|aux)|open|go to|افتح|فتح ليا|وريني|ديني|خذني إلى)\s+(.+)$',
  );
  static final _searchPrefix = RegExp(
    r'^(?:cherche|recherche|trouve|find|search for|قلب على|ابحث عن|بحث على)\s+(.+)$',
  );
  static final _stockCommand = RegExp(
    r'^(?:stock (?:de|du|des)|كم باقي من|شحال باقي من)\s+(.+?)(?:\s+(?:dans|في|ف)\s+(.+))?$',
  );
  static final _article = RegExp(r"^(?:le |la |les |l[’'])");
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _abort = Completer<void>();
  final _messages = <_AssistantMessage>[];
  final _modelHistory = <Map<String, String>>[];
  var _busy = false;

  @override
  void dispose() {
    _abort.complete();
    _input.dispose();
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
      Navigator.of(context).pop(matches.single);
      return;
    }
    _reply(
      index,
      matches.isEmpty ? 'Aucun résultat dans votre espace de travail.' : '',
      matches,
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
    if (_stockCommand.firstMatch(normalized) case final stock?) {
      _reply(index, widget.readStock(stock.group(1)!, stock.group(2)));
      return;
    }
    final open = _openPrefix.firstMatch(normalized);
    final search = _searchPrefix.firstMatch(normalized);
    final phrase = open?.group(1) ?? search?.group(1);
    final localQuery = phrase?.replaceFirst(_article, '') ?? question;
    final local = _assistantMatches(
      widget.items,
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
            _reply(index, answer.toString());
          case WorkspaceAssistantTool():
            _runTool(index, event);
            return;
        }
      }
      if (!mounted) return;
      if (answer.toString().trim().isEmpty) {
        _reply(index, 'Le modèle a renvoyé une réponse vide.');
      } else {
        final text = answer.toString().trim();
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
            _assistantMatches(widget.items, query),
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
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 540,
        height: 510,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome, color: scheme.primary),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      'Assistant FORAGE',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fermer l’assistant',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const Divider(),
              Expanded(
                child: _messages.isEmpty
                    ? Align(
                        alignment: Alignment.topLeft,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final example in [
                              'Ouvre les dépôts',
                              'Cherche Bentonite API',
                            ])
                              ActionChip(
                                label: Text(example),
                                onPressed: () {
                                  _input.text = example;
                                  unawaited(_send());
                                },
                              ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        itemCount: _messages.length,
                        itemBuilder: (_, index) =>
                            _bubble(_messages[index], scheme),
                      ),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      enabled: !_busy,
                      inputFormatters: [LengthLimitingTextInputFormatter(600)],
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: 'Question, produit ou page',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Envoyer',
                    onPressed: _busy ? null : _send,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble(_AssistantMessage item, ColorScheme scheme) => Align(
    alignment: item.user ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: item.user
            ? scheme.primaryContainer
            : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: item.matches.isNotEmpty
          ? Column(
              children: [
                for (final match in item.matches)
                  ListTile(
                    dense: true,
                    leading: Icon(match.icon),
                    title: Text(match.title),
                    subtitle: Text(match.detail),
                    onTap: () => Navigator.of(context).pop(match),
                  ),
              ],
            )
          : item.text.isEmpty
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : SelectableText(
              item.text,
              textDirection: RegExp(r'[\u0600-\u06ff]').hasMatch(item.text)
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              style: TextStyle(
                color: item.user ? scheme.onPrimaryContainer : scheme.onSurface,
              ),
            ),
    ),
  );
}
