part of 'main.dart';

enum _PhonePhotoPurpose {
  sale('Vente'),
  purchase('Achat'),
  operationCapture('Opération à compléter'),
  product('Ajouter un produit');

  const _PhonePhotoPurpose(this.label);
  final String label;
}

const _phonePhotoPrefix = 'forage-photo:v1:';
final _phonePhotoCode = RegExp(
  r'^forage-photo:v1:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$',
);

enum _PhonePhotoFallback { windowsCamera }

Future<Uint8List?> _captureFormPhoto(
  BuildContext context,
  CloudSyncClient? cloud,
  _PhonePhotoPurpose purpose, {
  bool forReceipt = false,
}) async => (await _captureFormPhotos(
  context,
  cloud,
  purpose,
  limit: 1,
  forReceipt: forReceipt,
)).firstOrNull;

Future<List<Uint8List>> _captureFormPhotos(
  BuildContext context,
  CloudSyncClient? cloud,
  _PhonePhotoPurpose purpose, {
  required int limit,
  bool forReceipt = false,
}) async {
  if (!Platform.isWindows) {
    final photo = await _pickWorkshopPhoto(context, ImageSource.camera);
    return [?photo];
  }
  if (cloud is! SupabaseCloudSyncClient || cloud.accountId == null) {
    message(context, 'Connectez-vous à Forage pour utiliser le QR photo.');
    return [];
  }
  final result = await showDialog<Object>(
    context: context,
    builder: (_) => _PhonePhotoReceiver(
      cloud: cloud,
      purpose: purpose,
      limit: limit,
      forReceipt: forReceipt,
    ),
  );
  if (result == _PhonePhotoFallback.windowsCamera && context.mounted) {
    final photo = await _pickWorkshopPhoto(context, ImageSource.camera);
    return [?photo];
  }
  return result is List<Uint8List> ? result : [];
}

class _PhonePhotoReceiver extends StatefulWidget {
  const _PhonePhotoReceiver({
    required this.cloud,
    required this.purpose,
    required this.limit,
    this.forReceipt = false,
  });

  final SupabaseCloudSyncClient cloud;
  final _PhonePhotoPurpose purpose;
  final int limit;
  final bool forReceipt;

  @override
  State<_PhonePhotoReceiver> createState() => _PhonePhotoReceiverState();
}

class _PhonePhotoReceiverState extends State<_PhonePhotoReceiver> {
  String? _request;
  QrImage? _qr;
  Timer? _poll;
  Timer? _expiry;
  bool _reading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final cloud = widget.cloud;
    try {
      final id = await cloud.startPhonePhoto(
        widget.purpose.name,
        limit: widget.limit,
        forReceipt: widget.forReceipt,
      );
      if (!mounted) {
        unawaited(cloud.closePhonePhoto(id));
        return;
      }
      _request = id;
      setState(() {
        _qr = QrImage(
          QrCode.fromData(
            data: '$_phonePhotoPrefix$id',
            errorCorrectLevel: QrErrorCorrectLevel.M,
          ),
        );
      });
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => _read(id));
      _expiry = Timer(Duration(minutes: widget.limit == 1 ? 3 : 10), _expire);
    } on PostgrestException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.code == 'PGRST202'
            ? 'La capture par QR doit être activée sur le serveur.'
            : 'Impossible de créer le QR photo. Réessayez.';
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Connexion indisponible. Réessayez.');
      }
    }
  }

  void _expire() {
    _poll?.cancel();
    _expiry?.cancel();
    _closeRequest();
    setState(() {
      _qr = null;
      _error = 'Ce QR a expiré. Fermez cette fenêtre pour en créer un nouveau.';
    });
  }

  void _closeRequest() {
    if (_request case final id?) {
      _request = null;
      unawaited(widget.cloud.closePhonePhoto(id));
    }
  }

  Future<void> _read(String id) async {
    if (_reading || _qr == null) return;
    _reading = true;
    try {
      final result = await widget.cloud.readPhonePhoto(id, limit: widget.limit);
      if (!mounted ||
          _qr == null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (result.unavailable) {
        _expire();
      } else if (result.photos.isNotEmpty) {
        _poll?.cancel();
        _expiry?.cancel();
        Navigator.pop(context, result.photos);
      } else if (_error != null) {
        setState(() => _error = null);
      }
    } catch (_) {
      if (mounted && _qr != null) {
        setState(() => _error = 'Connexion interrompue. Nouvelle tentative…');
      }
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _expiry?.cancel();
    _closeRequest();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Photo par téléphone · ${widget.purpose.label}'),
    content: SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_qr case final qr?) ...[
            CustomPaint(
              size: const Size.square(218),
              painter: _PhonePhotoQrPainter(qr),
            ),
            const SizedBox(height: 14),
            Text(
              widget.limit == 1
                  ? 'Scannez avec le même compte dans Forage. Le code est valable 3 minutes.'
                  : 'Scannez une fois dans Forage, prenez jusqu’à ${widget.limit} photos puis envoyez-les ensemble. Le code est valable 10 minutes.',
              textAlign: TextAlign.center,
            ),
          ] else if (_error == null)
            const CircularProgressIndicator(),
          if (_error case final error?)
            Text(error, textAlign: TextAlign.center),
        ],
      ),
    ),
    actions: [
      TextButton.icon(
        onPressed: () =>
            Navigator.pop(context, _PhonePhotoFallback.windowsCamera),
        icon: const Icon(PhosphorIconsRegular.camera),
        label: const Text('Caméra du PC'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Fermer'),
      ),
    ],
  );
}

class _PhonePhotoQrPainter extends CustomPainter {
  const _PhonePhotoQrPainter(this.qr);
  final QrImage qr;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final step = (size.shortestSide / (qr.moduleCount + 8)).floorToDouble();
    final margin = ((size.shortestSide - step * qr.moduleCount) / 2)
        .floorToDouble();
    final ink = Paint()..color = Colors.black;
    for (var row = 0; row < qr.moduleCount; row++) {
      for (var col = 0; col < qr.moduleCount; col++) {
        if (qr.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(margin + col * step, margin + row * step, step, step),
            ink,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_PhonePhotoQrPainter oldDelegate) => oldDelegate.qr != qr;
}

class _PhonePhotoScanner extends StatefulWidget {
  const _PhonePhotoScanner();

  @override
  State<_PhonePhotoScanner> createState() => _PhonePhotoScannerState();
}

class _PhonePhotoScannerState extends State<_PhonePhotoScanner> {
  final _scanner = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool _found = false;
  bool _wrongCode = false;

  Future<void> _detect(BarcodeCapture capture) async {
    if (_found || ModalRoute.of(context)?.isCurrent != true) return;
    final id = capture.barcodes
        .map(
          (barcode) =>
              _phonePhotoCode.firstMatch(barcode.rawValue ?? '')?.group(1),
        )
        .whereType<String>()
        .firstOrNull;
    if (id == null) {
      if (!_wrongCode) setState(() => _wrongCode = true);
      return;
    }
    _found = true;
    try {
      await _scanner.stop();
    } catch (_) {
      // Closing the scanner route also releases the camera.
    } finally {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, id);
      }
    }
  }

  @override
  void dispose() {
    unawaited(_scanner.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scanner un QR photo')),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _wrongCode
                  ? 'Ce code ne correspond pas à une demande de photo Forage.'
                  : 'Cadrez le QR affiché par Forage sur le PC.',
            ),
          ),
          Expanded(
            child: MobileScanner(
              controller: _scanner,
              onDetect: _detect,
              errorBuilder: (_, _) => const Center(
                child: Text('Vérifiez l’autorisation d’accès à la caméra.'),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _PhonePhotoSender extends StatefulWidget {
  const _PhonePhotoSender({
    required this.cloud,
    required this.id,
    required this.purpose,
    required this.limit,
    this.forReceipt = false,
  });

  final SupabaseCloudSyncClient cloud;
  final String id;
  final _PhonePhotoPurpose purpose;
  final int limit;
  final bool forReceipt;

  @override
  State<_PhonePhotoSender> createState() => _PhonePhotoSenderState();
}

class _PhonePhotoSenderState extends State<_PhonePhotoSender> {
  final _photos = <Uint8List>[];
  bool _busy = false;
  bool _expired = false;

  Future<void> _capture() async {
    if (_busy || (_photos.length >= widget.limit && widget.limit > 1)) return;
    setState(() => _busy = true);
    try {
      final photo = await _pickWorkshopPhoto(
        context,
        ImageSource.camera,
        forReceipt: widget.forReceipt,
      );
      if (photo == null || !mounted) return;
      final jpeg = widget.forReceipt
          ? (await compute(prepareReceiptPhoto, photo)).jpeg
          : await compute(_phonePhotoJpeg, photo);
      if (!mounted) return;
      if (jpeg == null ||
          jpeg.length > (widget.forReceipt ? 2 * 1024 * 1024 : 120 * 1024)) {
        return message(context, 'Impossible de lire cette photo. Reprenez-la.');
      }
      setState(() {
        if (widget.limit == 1) _photos.clear();
        _photos.add(jpeg);
      });
    } catch (_) {
      if (mounted) {
        message(context, 'Impossible de lire cette photo. Reprenez-la.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    if (_busy || _photos.isEmpty) return;
    setState(() => _busy = true);
    try {
      final sent = await widget.cloud.sendPhonePhotos(
        widget.id,
        _photos,
        limit: widget.limit,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!sent) {
        setState(() => _expired = true);
        return;
      }
      Navigator.pop(context, true);
    } catch (_) {
      if (mounted) message(context, 'Envoi impossible. Réessayez.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: 'Envoyer une photo au PC',
    subtitle: widget.purpose.label,
    icon: PhosphorIconsRegular.camera,
    maxWidth: 480,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_expired)
          const Text(
            'Ce QR est expiré ou déjà utilisé. Ouvrez un nouveau QR sur le PC.',
          )
        else ...[
          const SizedBox(height: 12),
          MultiImageInput(
            images: _photos,
            icon: PhosphorIconsRegular.camera,
            label: widget.limit == 1 && _photos.isNotEmpty
                ? 'Reprendre la photo'
                : 'Prendre une photo (${_photos.length}/${widget.limit})',
            onTap: _busy || (widget.limit > 1 && _photos.length >= widget.limit)
                ? null
                : _capture,
            onRemove: (index) {
              if (!_busy) setState(() => _photos.removeAt(index));
            },
          ),
          if (_photos.isNotEmpty)
            FilledButton.icon(
              onPressed: _busy ? null : _send,
              icon: const Icon(Icons.send_rounded),
              label: Text(
                widget.limit == 1
                    ? 'Envoyer au PC'
                    : 'Envoyer les photos au PC',
              ),
            ),
        ],
      ],
    ),
  );
}

Uint8List? _phonePhotoJpeg(Uint8List bytes) {
  if (bytes.length >= 4 &&
      bytes[0] == 255 &&
      bytes[1] == 216 &&
      bytes[2] == 255) {
    return bytes;
  }
  final decoded = image.decodeImage(bytes);
  return decoded == null
      ? null
      : compactImageForStorage(
          Uint8List.fromList(image.encodeJpg(decoded, quality: 82)),
        );
}
