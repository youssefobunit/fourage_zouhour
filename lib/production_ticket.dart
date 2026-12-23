part of 'main.dart';

List<(String, String)> _productionTicketRows(_ProductionOrder order) => [
  ('Référence', order.reference),
  ('Machine', '${order.machineName} · ${order.process.label}'),
  if (order.legacyAssigneeName case final name?) ('Responsable initial', name),
  ('Équipe', order.teamName),
  if (!order.direct) ('Envoyé', dateText(order.created)),
  if (order.accepted case final date?)
    ('Accepté', _productionStepLabel(date, order.acceptedBy)),
  if (order.pickedUp case final date? when !order.direct)
    ('Prélèvement confirmé', _productionStepLabel(date, order.pickedUpBy)),
  if (order.finished case final date?)
    ('Terminé', _productionStepLabel(date, order.finishedBy)),
  (
    'Matière prélevée',
    '${order.inputName} · ${_productionQuantity(order.inputQuantity, order.inputUnit)}',
  ),
  ('Dépôt de départ', order.sourceName),
  ('Dépôt de production', order.productionDepotName),
  (
    'Produit fabriqué',
    '${order.outputName} · ${_productionQuantity(order.outputQuantity, order.outputUnit)}',
  ),
  if (order.sheetsPerTube case final count?) ...[
    ('Montage', _montageLabel((order.outputLength * 1000).round())),
    ('Tôles par tube', '$count'),
  ],
  ('Longueur produite', '${_productionMeters(order.meters)} m'),
  if (!order.direct)
    (
      'Reste retourné',
      '${_productionQuantity(order.remainderQuantity, order.inputUnit)} · ${order.sourceName}',
    ),
  (
    'Déchets',
    [
      if (order.direct)
        '${order.scrapQuantity} tôle(s)'
      else
        _productionQuantity(order.scrapQuantity, order.inputUnit),
      ?order.scrapDepotName,
    ].join(' · '),
  ),
];

Future<Uint8List> _renderProductionTicket(_ProductionOrder order) async {
  const width = 760.0;
  const margin = 42.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  var y = 50.0;

  void text(String value, double size, Color color, FontWeight weight) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(fontSize: size, color: color, fontWeight: weight),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width - margin * 2);
    painter.paint(canvas, Offset(margin, y));
    y += painter.height;
    painter.dispose();
  }

  const ink = Color(0xFF122344);
  const muted = Color(0xFF4C5C76);
  const accent = Color(0xFF225BB6);
  canvas.drawColor(Colors.white, BlendMode.src);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, width, 14),
    Paint()..color = accent,
  );
  text('FORAGE ZOUHOUR', 20, accent, FontWeight.w800);
  y += 8;
  text('Ticket de production', 37, ink, FontWeight.w900);
  y += 24;
  for (final (label, value) in _productionTicketRows(order)) {
    canvas.drawLine(
      Offset(margin, y),
      Offset(width - margin, y),
      Paint()..color = const Color(0xFFDFE7F2),
    );
    y += 11;
    text(label, 18, muted, FontWeight.w600);
    y += 3;
    text(value, 23, ink, FontWeight.w700);
    y += 13;
  }
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width.toInt(), (y + 32).ceil());
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('Image du ticket indisponible.');
      return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

class _ProductionTicketPage extends StatefulWidget {
  const _ProductionTicketPage({required this.order, required this.photos});

  final _ProductionOrder order;
  final Future<List<Uint8List>> Function() photos;

  @override
  State<_ProductionTicketPage> createState() => _ProductionTicketPageState();
}

class _ProductionTicketPageState extends State<_ProductionTicketPage> {
  late final Future<Uint8List> _ticket = _renderProductionTicket(widget.order);
  bool _busy = false;

  Future<void> _export(Uint8List bytes, {required bool share}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (share) {
        await const MethodChannel('forage/production_ticket')
            .invokeMethod<void>('sharePng', {
              'name': widget.order.id,
              'bytes': bytes,
            });
      } else {
        await FileSaver.instance.saveAs(
          name: widget.order.reference,
          bytes: bytes,
          fileExtension: 'png',
          mimeType: MimeType.png,
        );
      }
    } catch (_) {
      if (mounted) message(context, 'Impossible d’exporter le ticket.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FormShell(
    title: 'Ticket ${widget.order.reference}',
    icon: Icons.receipt_long_outlined,
    child: FutureBuilder<Uint8List>(
      future: _ticket,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Text('Impossible de générer le ticket.');
        }
        final bytes = snapshot.data;
        if (bytes == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return Column(
          spacing: 12,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : () => _export(bytes, share: false),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Télécharger PNG'),
                ),
                if (Platform.isAndroid || Platform.isIOS)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _export(bytes, share: true),
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('Partager'),
                  ),
                if (!widget.order.direct &&
                    (widget.order.outputQuantity > 0 ||
                        widget.order.scrapQuantity > 0))
                  OutlinedButton.icon(
                    onPressed: () =>
                        _showTransactionPhotos(context, widget.photos()),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Voir les photos'),
                  ),
              ],
            ),
            Image.memory(
              bytes,
              width: 620,
              semanticLabel: 'Ticket ${widget.order.reference}',
            ),
          ],
        );
      },
    ),
  );
}
