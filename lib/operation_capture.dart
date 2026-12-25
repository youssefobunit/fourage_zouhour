part of 'main.dart';

enum _OperationCaptureKind {
  sale('Vente', _WorkspaceIcons.sale),
  purchase('Achat', _WorkspaceIcons.purchase),
  consumption('Consommable', _consumptionIcon);

  const _OperationCaptureKind(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _OperationCapture {
  _OperationCapture(Map<String, dynamic> row)
    : id = row['id'] as String,
      kind = _OperationCaptureKind.values.byName(row['kind'] as String),
      title = row['title'] as String?,
      author = row['author'] as String,
      photoCount = row['photo_count'] as int;

  final String id, author;
  final String? title;
  final _OperationCaptureKind kind;
  final int photoCount;

  String get label =>
      title ?? '${kind.label} · ${id.substring(0, 8).toUpperCase()}';
}

typedef _CapturedOperation = ({
  _OperationCapture entry,
  List<Uint8List> photos,
  String attempt,
});

String _newOperationCaptureId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

extension _OperationCaptureActions on _ForageHomeState {
  SupabaseCloudSyncClient? get _operationCaptureCloud {
    final cloud = widget.database.cloudSync;
    return cloud is SupabaseCloudSyncClient && cloud.accountId == widget.user.id
        ? cloud
        : null;
  }

  bool get _canCompleteOperationCaptures {
    final user = widget.user;
    return _operationCaptureCloud != null &&
        user.canLogIn &&
        !user.isMachineManager &&
        !user.isVisitor &&
        user.canAccess(AppPage.stock) &&
        user.canWritePage(AppPage.stock);
  }

  Future<void> _openOperationCaptureForm() async {
    final cloud = _operationCaptureCloud;
    if (cloud == null || !widget.user.canManageProductionOrders) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _OperationCaptureForm(cloud: cloud)),
    );
    if (mounted && saved == true) {
      message(context, 'Photos envoyées dans les opérations à compléter.');
    }
  }

  Future<void> _openOperationCaptures() async {
    final cloud = _operationCaptureCloud;
    if (cloud == null || !_canCompleteOperationCaptures) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _OperationCaptureQueue(
          cloud: cloud,
          onComplete: (capture) async {
            if (!mounted || !_canCompleteOperationCaptures) return;
            switch (capture.entry.kind) {
              case _OperationCaptureKind.sale:
                await addSale(capture: capture);
              case _OperationCaptureKind.purchase:
                await addStock(capture: capture);
              case _OperationCaptureKind.consumption:
                await _openStockConsumption(capture: capture);
            }
          },
        ),
      ),
    );
  }

  Future<void> _completeOperationCapture(
    _CapturedOperation capture,
    List<Map<String, Object?>> lines,
  ) async {
    final cloud = _operationCaptureCloud;
    if (cloud == null || !_canCompleteOperationCaptures) {
      throw StateError(
        'Vous n’avez pas le droit de compléter cette opération.',
      );
    }
    try {
      // The forms can create a supplier or client on this device.
      if (capture.entry.kind != _OperationCaptureKind.consumption) {
        await widget.database.synchronizeWithCloud().timeout(
          const Duration(seconds: 45),
        );
      }
      await cloud.completeOperationCapture(
        capture.entry.id,
        capture.attempt,
        lines,
      );
    } on PostgrestException catch (error) {
      throw StateError(switch (error.code) {
        'P0002' => 'Cette opération a déjà été traitée. Actualisez la liste.',
        '23514' =>
          'Le stock disponible a changé. Actualisez le stock et réessayez.',
        '42501' => 'Vous n’avez pas le droit de compléter cette opération.',
        _ =>
          'Impossible d’enregistrer l’opération. Vos saisies sont conservées.',
      });
    }
  }
}

class _OperationCaptureForm extends StatefulWidget {
  const _OperationCaptureForm({required this.cloud});

  final SupabaseCloudSyncClient cloud;

  @override
  State<_OperationCaptureForm> createState() => _OperationCaptureFormState();
}

class _OperationCaptureFormState extends State<_OperationCaptureForm> {
  final _title = TextEditingController();
  final _photos = <Uint8List>[];
  final _id = _newOperationCaptureId();
  _OperationCaptureKind? _kind;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final kind = _kind;
    if (_saving || kind == null || _photos.isEmpty) return;
    setState(() => _saving = true);
    try {
      await widget.cloud.submitOperationCapture(
        id: _id,
        kind: kind.name,
        title: _title.text.trim(),
        photos: _photos,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        message(
          context,
          'Envoi impossible. Vérifiez la connexion et réessayez.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: IgnorePointer(
      ignoring: _saving,
      child: FormShell(
        title: 'Photographier une opération',
        icon: PhosphorIconsRegular.camera,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            LiquidSelectFormField<_OperationCaptureKind>(
              decoration: const InputDecoration(
                labelText: 'Type d’opération *',
              ),
              items: [
                for (final kind in _OperationCaptureKind.values)
                  DropdownMenuItem(value: kind, child: Text(kind.label)),
              ],
              onChanged: (kind) => setState(() => _kind = kind),
            ),
            if (_kind != null) ...[
              TextField(
                controller: _title,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Titre (facultatif)',
                ),
              ),
              const Text('Prenez entre 1 et 10 photos avec la caméra.'),
              _TransactionPhotoInput(
                images: _photos,
                count: _photos.length,
                cloud: widget.cloud,
                purpose: _PhonePhotoPurpose.operationCapture,
                showPreviews: true,
                onAdd: (photo) => setState(() => _photos.add(photo)),
                onRemove: (index) => setState(() => _photos.removeAt(index)),
              ),
              FilledButton(
                onPressed: _saving || _photos.isEmpty ? null : _submit,
                child: Text(_saving ? 'Envoi…' : 'Envoyer à compléter'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _OperationCaptureQueue extends StatefulWidget {
  const _OperationCaptureQueue({required this.cloud, required this.onComplete});

  final SupabaseCloudSyncClient cloud;
  final Future<void> Function(_CapturedOperation) onComplete;

  @override
  State<_OperationCaptureQueue> createState() => _OperationCaptureQueueState();
}

class _OperationCaptureQueueState extends State<_OperationCaptureQueue> {
  late Future<List<Map<String, dynamic>>> _entries = widget.cloud
      .pendingOperationCaptures();
  String? _opening;

  void _refresh() =>
      setState(() => _entries = widget.cloud.pendingOperationCaptures());

  Future<void> _open(_OperationCapture entry, {bool photosOnly = false}) async {
    if (_opening != null) return;
    setState(() => _opening = entry.id);
    try {
      final photos = await widget.cloud.operationCapturePhotos(entry.id);
      if (!mounted) return;
      if (photos.isEmpty) {
        message(context, 'Cette opération a déjà été traitée.');
        return;
      }
      if (photosOnly) {
        _showTransactionPhotos(context, Future.value(photos));
        return;
      }
      await widget.onComplete((
        entry: entry,
        photos: photos,
        attempt: _newOperationCaptureId(),
      ));
    } catch (_) {
      if (mounted) message(context, 'Impossible d’ouvrir cette opération.');
    } finally {
      if (mounted) {
        _opening = null;
        _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: 'Opérations à compléter',
    icon: PhosphorIconsRegular.camera,
    child: FutureBuilder(
      future: _entries,
      builder: (context, snapshot) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: OutlinedButton.icon(
              onPressed: _opening == null ? _refresh : null,
              icon: const Icon(Icons.refresh),
              label: const Text('Actualiser'),
            ),
          ),
          if (snapshot.connectionState == ConnectionState.waiting)
            const Center(child: CircularProgressIndicator())
          else if (snapshot.hasError)
            const Text(
              'Impossible de charger les opérations. Actualisez la liste.',
            )
          else if (snapshot.data?.isEmpty != false)
            const Text('Aucune opération à compléter.')
          else
            for (final row in snapshot.data!)
              _operationTile(_OperationCapture(row)),
        ],
      ),
    ),
  );

  Widget _operationTile(_OperationCapture entry) => ListTile(
    leading: Icon(entry.kind.icon),
    title: Text(entry.label),
    subtitle: Text(
      '${entry.kind.label} · ${entry.author} · ${entry.photoCount} photo(s)',
    ),
    trailing: _opening == entry.id
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : IconButton(
            tooltip: 'Voir les photos',
            onPressed: _opening == null
                ? () => _open(entry, photosOnly: true)
                : null,
            icon: const Icon(PhosphorIconsRegular.images),
          ),
    enabled: _opening == null,
    onTap: () => _open(entry),
  );
}

class _OperationCapturePreview extends StatelessWidget {
  const _OperationCapturePreview(this.capture);

  final _CapturedOperation capture;

  @override
  Widget build(BuildContext context) => Glass(
    padding: const EdgeInsets.all(12),
    child: ListTile(
      leading: Icon(capture.entry.kind.icon),
      title: Text(capture.entry.label),
      subtitle: Text('Voir les ${capture.photos.length} photo(s) transmises'),
      trailing: const Icon(PhosphorIconsRegular.images),
      onTap: () =>
          _showTransactionPhotos(context, Future.value(capture.photos)),
    ),
  );
}
