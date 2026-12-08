part of 'main.dart';

typedef WorkspaceSearchItem = ({
  String title,
  String detail,
  String keywords,
  IconData icon,
  VoidCallback open,
});

class _WorkspaceSearchDialog extends StatefulWidget {
  const _WorkspaceSearchDialog({required this.items});

  final List<WorkspaceSearchItem> items;

  @override
  State<_WorkspaceSearchDialog> createState() => _WorkspaceSearchDialogState();
}

class _WorkspaceSearchDialogState extends State<_WorkspaceSearchDialog> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final words = _searchKey(query)
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty);
    final matches = words.isEmpty
        ? const <WorkspaceSearchItem>[]
        : widget.items
              .where((item) {
                final text = _searchKey(
                  '${item.title} ${item.detail} ${item.keywords}',
                );
                return words.every(text.contains);
              })
              .take(30)
              .toList();
    void choose(WorkspaceSearchItem item) => Navigator.pop(context, item);

    return AlertDialog(
      title: const Text('Rechercher dans l’atelier'),
      content: SizedBox(
        width: 480,
        height: min(340, MediaQuery.sizeOf(context).height * .52),
        child: Column(
          children: [
            TextField(
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                labelText: 'Nom ou référence',
                prefixIcon: Icon(_WorkspaceIcons.search),
              ),
              onChanged: (value) => setState(() => query = value),
              onSubmitted: (_) {
                if (matches.isNotEmpty) choose(matches.first);
              },
            ),
            const SizedBox(height: 9),
            Expanded(
              child: matches.isEmpty
                  ? Center(
                      child: Text(
                        words.isEmpty
                            ? 'Recherchez un produit ou une machine.'
                            : 'Aucun résultat.',
                      ),
                    )
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (_, index) {
                        final item = matches[index];
                        return ListTile(
                          leading: Icon(item.icon),
                          title: Text(item.title),
                          subtitle: Text(item.detail),
                          trailing: const Icon(PhosphorIconsRegular.caretRight),
                          onTap: () => choose(item),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}
