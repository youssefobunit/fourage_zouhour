part of 'main.dart';

Future<ImageSource?> _chooseWorkshopPhotoSource(BuildContext context) =>
    showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(PhosphorIconsRegular.camera),
              title: const Text('Prendre une photo'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(PhosphorIconsRegular.images),
              title: const Text('Choisir dans la galerie'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );

Future<Uint8List?> _pickWorkshopPhoto(
  BuildContext context,
  ImageSource source,
) async {
  try {
    final file = Platform.isWindows && source == ImageSource.camera
        ? await showDialog<XFile>(
            context: context,
            builder: (_) => const _WindowsPhotoDialog(),
          )
        : await ImagePicker().pickImage(
            source: source,
            imageQuality: 85,
            maxWidth: 1500,
            maxHeight: 1500,
          );
    if (file == null || !context.mounted) return null;
    final length = await file.length();
    const maxInput = 12 * 1024 * 1024;
    const maxSaved = 120 * 1024;
    final bytes = length > 0 && length <= maxInput
        ? await compute(compactImageForStorage, await file.readAsBytes())
        : null;
    if (!context.mounted) return null;
    if (bytes == null || bytes.length > maxSaved) {
      message(context, 'Cette photo est invalide ou trop grande.');
      return null;
    }
    return bytes;
  } catch (_) {
    if (context.mounted) {
      message(
        context,
        source == ImageSource.camera
            ? 'Impossible de prendre une photo. Vérifiez l’accès à la caméra.'
            : 'Impossible de lire l’image sélectionnée.',
      );
    }
    return null;
  }
}

class _WindowsPhotoDialog extends StatefulWidget {
  const _WindowsPhotoDialog();

  @override
  State<_WindowsPhotoDialog> createState() => _WindowsPhotoDialogState();
}

class _WindowsPhotoDialogState extends State<_WindowsPhotoDialog> {
  final _camera = camera.CameraPlatform.instance;
  List<camera.CameraDescription> _devices = const [];
  int? _id;
  double _aspect = 4 / 3;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _release(int id) async {
    try {
      await _camera.dispose(id);
    } catch (_) {
      // The device may already have been disconnected.
    }
  }

  Future<void> _open([camera.CameraDescription? device]) async {
    int? opening;
    StreamSubscription<camera.CameraInitializedEvent>? subscription;
    try {
      final previous = _id;
      _id = null;
      if (previous != null) await _release(previous);
      if (device == null) _devices = await _camera.availableCameras();
      if (!mounted) return;
      device ??= _devices.firstOrNull;
      if (device == null) {
        setState(() => _error = 'Aucune caméra détectée sur cet ordinateur.');
        return;
      }
      final id = opening = await _camera.createCameraWithSettings(
        device,
        const camera.MediaSettings(
          resolutionPreset: camera.ResolutionPreset.medium,
          enableAudio: false,
        ),
      );
      if (!mounted) return;
      final ready = Completer<camera.CameraInitializedEvent>();
      subscription = _camera.onCameraInitialized(id).listen((event) {
        if (!ready.isCompleted) ready.complete(event);
      });
      await _camera.initializeCamera(id).timeout(const Duration(seconds: 12));
      final preview = await ready.future.timeout(const Duration(seconds: 10));
      if (!mounted) return;
      setState(() {
        _id = id;
        _aspect = preview.previewHeight > 0
            ? preview.previewWidth / preview.previewHeight
            : 4 / 3;
      });
      opening = null;
    } catch (_) {
      if (mounted) {
        setState(() {
          _error =
              'Caméra indisponible. Vérifiez les autorisations de Windows.';
        });
      }
    } finally {
      await subscription?.cancel();
      if (opening != null) await _release(opening);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _capture() async {
    final id = _id;
    if (id == null || _busy) return;
    setState(() => _busy = true);
    try {
      final file = await _camera.takePicture(id);
      if (mounted) Navigator.pop(context, file);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        message(context, 'La prise de photo a échoué. Réessayez.');
      }
    }
  }

  @override
  void dispose() {
    if (_id case final id?) unawaited(_release(id));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Prendre une photo'),
    content: SizedBox(
      width: 450,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_id case final id?)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: min(330, MediaQuery.sizeOf(context).height * .45),
              ),
              child: AspectRatio(
                aspectRatio: _aspect,
                child: _camera.buildPreview(id),
              ),
            )
          else if (_error case final error?)
            Text(error)
          else
            const Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          if (_devices.length > 1)
            DropdownButton<camera.CameraDescription>(
              hint: const Text('Changer de caméra'),
              isExpanded: true,
              onChanged: _busy
                  ? null
                  : (device) {
                      setState(() {
                        _error = null;
                        _busy = true;
                      });
                      unawaited(_open(device));
                    },
              items: [
                for (final device in _devices)
                  DropdownMenuItem(value: device, child: Text(device.name)),
              ],
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Fermer'),
      ),
      FilledButton.icon(
        onPressed: _id == null || _busy ? null : _capture,
        icon: const Icon(PhosphorIconsRegular.camera),
        label: const Text('Capturer'),
      ),
    ],
  );
}
