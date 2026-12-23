part of 'main.dart';

class AccountingPaymentsPage extends StatefulWidget {
  const AccountingPaymentsPage({
    super.key,
    required this.database,
    this.onLogout,
  });

  final AppDatabase database;
  final VoidCallback? onLogout;

  @override
  State<AccountingPaymentsPage> createState() => _AccountingPaymentsPageState();
}

class _AccountingPaymentsPageState extends State<AccountingPaymentsPage> {
  static const _pageSize = 60;
  bool _paid = false;
  bool _saving = false;
  int _offset = 0;
  late Future<Map<String, dynamic>> _work = _load();

  Future<Map<String, dynamic>> _load() async {
    final cloud = widget.database.cloudSync;
    if (cloud is SupabaseCloudSyncClient) {
      return cloud.readAccountingPayments(paid: _paid, offset: _offset);
    }
    final data = await widget.database.loadWorkshop();
    final competitorNames = {for (final c in data.competitors) c.id: c.name};
    final products = {for (final p in data.products) p.id: p.displayReference};
    final clients = {
      for (final c in data.clients)
        c.id: c.company.isEmpty ? c.name : c.company,
    };
    final suppliers = {
      for (final s in data.suppliers)
        s.id: s.company.isEmpty ? s.name : s.company,
    };
    final byOperation = <(String, String), List<Map<String, Object?>>>{};
    for (final payment in data.transactionPayments) {
      final key = payment.saleId != null
          ? ('sale', payment.saleId!)
          : ('purchase', payment.stockAdditionId.toString());
      (byOperation[key] ??= []).add({
        'source': payment.source.name,
        'mode': payment.mode,
        'amount': payment.amount,
        'competitor': competitorNames[payment.competitorId],
      });
    }
    final unpaid = {
      for (final row in await (await widget.database._database).query(
        'unpaid_operations',
      ))
        (row['kind'], row['operation_id'], row['created_at']),
    };
    final rows =
        <Map<String, Object?>>[
          for (final sale in data.sales)
            {
              'kind': 'sale',
              'id': sale.id,
              'created_at': sale.createdAt.millisecondsSinceEpoch,
              'operation_date': _operationDateValue(sale.operationDate),
              'draft': sale.draft,
              'quantity': sale.quantity,
              'unit': sale.unit.name,
              'product': products[sale.productId],
              'partner': clients[sale.clientId],
              'allocations': byOperation[('sale', sale.id)],
            },
          for (final purchase in data.stockAdditions)
            if (purchase.id != null &&
                purchase.returnOfPurchaseId == null &&
                purchase.pieces > 0 &&
                purchase.receiptNumber != 'Correction développeur')
              {
                'kind': 'purchase',
                'id': purchase.id.toString(),
                'created_at': purchase.addedAt.millisecondsSinceEpoch,
                'operation_date': _operationDateValue(purchase.operationDate),
                'draft': purchase.draft,
                'quantity': purchase.quantity,
                'unit': purchase.unit.name,
                'product': products[purchase.productId],
                'partner': suppliers[purchase.supplierId],
                'receipt': purchase.receiptNumber,
                'allocations':
                    byOperation[('purchase', purchase.id.toString())],
              },
        ]..sort(
          (a, b) => (b['created_at'] as int).compareTo(a['created_at'] as int),
        );
    return {
      'operations': rows
          .where((r) => (r['allocations'] != null) == _paid)
          .map(
            (row) => {
              ...row,
              'confirmed_unpaid':
                  !_paid &&
                  unpaid.contains((row['kind'], row['id'], row['created_at'])),
            },
          )
          .skip(_offset)
          .take(_pageSize + 1)
          .toList(),
      'competitors': competitorNames.values.toList(),
    };
  }

  void _reload({int? offset, bool? paid}) {
    setState(() {
      _paid = paid ?? _paid;
      _offset = offset ?? _offset;
      _work = _load();
    });
  }

  Future<void> _complete(
    Map<String, dynamic> row,
    List<Competitor> choices,
  ) async {
    if (_saving) return;
    setState(() => _saving = true);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    bool markingUnpaid = false;
    try {
      final result = await Navigator.of(context).push<PaymentEntryResult>(
        MaterialPageRoute(
          builder: (_) => PaymentForm(
            competitors: choices,
            confirmedUnpaid: row['confirmed_unpaid'] == true,
          ),
        ),
      );
      if (!mounted || result == null) return;
      markingUnpaid = !result.paid;
      final names = {
        for (final c in [...choices, ...result.newCompetitors]) c.id: c.name,
      };
      final cloud = widget.database.cloudSync;
      final kind = row['kind'] as String;
      final id = row['id'] as String;
      if (cloud is SupabaseCloudSyncClient) {
        await cloud.saveAccountingPayment(
          kind: kind,
          id: id,
          createdAt: row['created_at'] as int,
          allocations: [
            for (final line in result.allocations)
              {
                'source': line.source.name,
                'mode': line.mode,
                'amount': line.amount,
                if (line.competitorId != null)
                  'competitor': names[line.competitorId],
              },
          ],
        );
      } else {
        await _saveLocal(row, kind, id, result, names);
      }
      if (!mounted) return;
      _reload(offset: 0);
      message(
        context,
        result.paid
            ? 'Paiement enregistré.'
            : 'Statut « Non payé » enregistré.',
      );
    } on PostgrestException catch (error) {
      if (!mounted) return;
      _reload(offset: 0);
      message(context, switch (error.code) {
        '23505' => 'Ce paiement a déjà été enregistré.',
        '22023'
            when markingUnpaid && error.message == 'Invalid payment lines' =>
          'Mettez à jour le serveur pour enregistrer le statut « Non payé ».',
        'P0002' => 'Cette opération n’est plus disponible.',
        _ => 'Impossible d’enregistrer le paiement.',
      });
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    } catch (_) {
      if (mounted) message(context, 'Impossible d’enregistrer le paiement.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveLocal(
    Map<String, dynamic> row,
    String kind,
    String id,
    PaymentEntryResult result,
    Map<String, String> names,
  ) async {
    final db = await widget.database._database;
    final sale = kind == 'sale';
    await db.transaction((txn) async {
      final entries = await txn.query(
        sale ? 'sales' : 'stock_additions',
        columns: ['id'],
        where: 'id = ? AND created_at = ?',
        whereArgs: [id, row['created_at']],
      );
      if (entries.isEmpty) {
        throw StateError('Cette opération n’est plus disponible.');
      }
      final existing = await txn.query(
        'transaction_payments',
        columns: ['id'],
        where: sale ? 'sale_id = ?' : 'stock_addition_id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        throw StateError('Ce paiement a déjà été enregistré.');
      }
      if (!result.paid) {
        await txn.insert('unpaid_operations', {
          'kind': kind,
          'operation_id': id,
          'created_at': row['created_at'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        return;
      }
      await txn.delete(
        'unpaid_operations',
        where: 'kind = ? AND operation_id = ? AND created_at = ?',
        whereArgs: [kind, id, row['created_at']],
      );
      final competitors = await txn.query('competitors');
      final ids = {
        for (final c in competitors) c['name'] as String: c['id'] as String,
      };
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final (index, line) in result.allocations.indexed) {
        String? competitor;
        if (line.competitorId != null) {
          final name = names[line.competitorId]!;
          competitor = ids[name];
          if (competitor == null) {
            competitor = 'competitor-$now-${Random.secure().nextInt(1 << 32)}';
            await txn.insert('competitors', {'id': competitor, 'name': name});
            ids[name] = competitor;
          }
        }
        await txn.insert('transaction_payments', {
          'id': '$now-$index-${Random.secure().nextInt(1 << 32)}',
          'sale_id': sale ? id : null,
          'stock_addition_id': sale ? null : int.parse(id),
          'source': line.source.name,
          'competitor_id': competitor,
          'payment_mode': line.mode,
          'amount': line.amount,
          'created_at': now,
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Paiements'),
      actions: [
        IconButton(
          tooltip: 'Actualiser',
          onPressed: _saving ? null : () => _reload(offset: 0),
          icon: const Icon(Icons.refresh_rounded),
        ),
        if (widget.onLogout case final logout?)
          IconButton(
            tooltip: 'Déconnexion',
            onPressed: _saving ? null : logout,
            icon: const Icon(Icons.logout_rounded),
          ),
      ],
    ),
    body: Aura(
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: Glass(
                    child: ListTile(
                      leading: const Icon(Icons.groups_outlined),
                      title: const Text('Paie des équipes'),
                      subtitle: const Text('Payer les équipes de production'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _saving
                          ? null
                          : () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => AccountingTeamPayrollPage(
                                  database: widget.database,
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Non payé')),
                      ButtonSegment(value: true, label: Text('Payé')),
                    ],
                    selected: {_paid},
                    onSelectionChanged: _saving
                        ? null
                        : (value) => _reload(paid: value.first, offset: 0),
                  ),
                ),
                Expanded(
                  child: FutureBuilder<Map<String, dynamic>>(
                    future: _work,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return Center(
                          child: TextButton(
                            onPressed: () => _reload(offset: 0),
                            child: const Text(
                              'Paiements indisponibles. Réessayer',
                            ),
                          ),
                        );
                      }
                      final data = snapshot.requireData;
                      final rows = (data['operations'] as List)
                          .cast<Map<String, dynamic>>();
                      final choices = [
                        for (final (index, name)
                            in (data['competitors'] as List)
                                .whereType<String>()
                                .indexed)
                          Competitor(id: 'choice-$index', name: name),
                      ];
                      return ListView(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        children: [
                          if (rows.isEmpty)
                            Empty(
                              icon: _WorkspaceIcons.payments,
                              title: _paid
                                  ? 'Aucun paiement enregistré'
                                  : 'Aucune opération non payée',
                              detail: 'Les ventes et achats synchronisés apparaissent ici.',
                            ),
                          for (final row in rows.take(_pageSize))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _tile(row, choices),
                            ),
                          if (_offset > 0 || rows.length > _pageSize)
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              children: [
                                if (_offset > 0)
                                  TextButton(
                                    onPressed: () =>
                                        _reload(offset: _offset - _pageSize),
                                    child: const Text('Précédent'),
                                  ),
                                if (rows.length > _pageSize)
                                  TextButton(
                                    onPressed: () =>
                                        _reload(offset: _offset + _pageSize),
                                    child: const Text('Suivant'),
                                  ),
                              ],
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _tile(Map<String, dynamic> row, List<Competitor> choices) {
    final sale = row['kind'] == 'sale';
    final title =
        '${sale ? 'Vente' : 'Achat'} · ${row['product'] ?? 'Produit'}';
    final unit =
        InventoryUnit.values.where((u) => u.name == row['unit']).firstOrNull ??
        InventoryUnit.piece;
    final date =
        DateTime.tryParse(row['operation_date'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int);
    final detail = [
      '${row['partner'] ?? '—'} · ${formatQuantity((row['quantity'] as num).toDouble(), unit)}',
      '${_operationDayText(date)} · ${row['draft'] == true ? 'Validation en attente' : 'Validé'}',
      if (!_paid)
        row['confirmed_unpaid'] == true
            ? 'Non payé · confirmé'
            : 'Statut à confirmer',
      if ((row['receipt'] as String?)?.isNotEmpty == true)
        'Bon n° ${row['receipt']}',
    ].join('\n');
    return Glass(
      child: _paid
          ? ExpansionTile(
              title: Text(title),
              subtitle: Text(detail),
              children: [
                for (final line
                    in (row['allocations'] as List? ?? const [])
                        .whereType<Map>())
                  ListTile(
                    title: Text(
                      '${line['competitor'] ?? PaymentSource.values.where((s) => s.name == line['source']).firstOrNull?.label ?? 'Paiement'} · ${line['amount']} DH',
                    ),
                    subtitle: Text(line['mode'] as String? ?? '—'),
                  ),
              ],
            )
          : ListTile(
              title: Text(title),
              subtitle: Text(detail),
              trailing: IconButton(
                tooltip: 'Choisir le statut du paiement',
                onPressed: _saving ? null : () => _complete(row, choices),
                icon: const Icon(Icons.edit_outlined),
              ),
              onTap: _saving ? null : () => _complete(row, choices),
            ),
    );
  }
}

/// The accountant can pay teams without access to production management.
class AccountingTeamPayrollPage extends StatefulWidget {
  const AccountingTeamPayrollPage({super.key, required this.database});

  final AppDatabase database;

  @override
  State<AccountingTeamPayrollPage> createState() => _AccountingTeamPayrollPageState();
}

class _AccountingTeamPayrollPageState extends State<AccountingTeamPayrollPage> {
  final _data = ValueNotifier(const _ProductionData.empty());
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _data.dispose();
    super.dispose();
  }

  Future<bool> _refresh() async {
    try {
      final cloud = widget.database.cloudSync;
      if (cloud is! SupabaseCloudSyncClient) throw StateError('Cloud required');
      final response = await cloud.readTeamPayroll().timeout(const Duration(seconds: 18));
      if (!mounted) return false;
      _data.value = _ProductionData.fromRow(response);
      setState(() { _loading = false; _failed = false; });
      return true;
    } catch (_) {
      if (mounted) setState(() { _loading = false; _failed = true; });
      return false;
    }
  }

  Future<void> _pay(_ProductionTeam team) async {
    final data = _data.value;
    final produced = data.orders.where((o) =>
        o.teamId == team.id && o.stage == _ProductionStage.completed)
        .fold<double>(0, (total, order) => total + order.meters);
    final paid = data.payments.where((p) => p['team_id'] == team.id)
        .fold<double>(0, (total, p) => total + ((p['meters_paid'] as num?)?.toDouble() ?? 0));
    final id = _productionId();
    await Navigator.push<void>(context, MaterialPageRoute(
      builder: (_) => _ProductionPaymentForm(
        team: team,
        remainingMeters: produced - paid,
        save: (amount, rate) async {
          try {
            final cloud = widget.database.cloudSync;
            if (cloud is! SupabaseCloudSyncClient) throw StateError('Cloud required');
            await cloud.payProductionTeam(id, team.id, amount, rate)
                .timeout(const Duration(seconds: 40));
            final refreshed = await _refresh();
            if (!refreshed && mounted) {
              message(context, 'Paiement enregistré. Actualisez la liste.');
            }
            return true;
          } on PostgrestException catch (error) {
            if (mounted) {
              message(context, error.code == '42501'
                ? 'Vous n’avez pas accès à la paie des équipes.'
                : error.code == 'PGRST202'
                    ? 'La mise à jour du serveur est nécessaire.'
                    : 'Impossible d’enregistrer le paiement.');
            }
            return false;
          } catch (_) {
            if (mounted) {
              message(context, 'Paiement non confirmé. Vérifiez la connexion puis réessayez.');
            }
            return false;
          }
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Paie des équipes'), actions: [
      IconButton(onPressed: _refresh, tooltip: 'Actualiser', icon: const Icon(Icons.refresh)),
    ]),
    body: Aura(child: SafeArea(child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 960),
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _failed
              ? Center(child: TextButton(onPressed: _refresh,
                  child: const Text('Paie indisponible. Vérifiez la connexion ou la mise à jour du serveur. Réessayer')))
              : ListView(padding: const EdgeInsets.all(16), children: [
                  _ProductionPayroll(data: _data, pay: _pay),
                  if (_data.value.teams.isEmpty)
                    const Empty(icon: Icons.groups_outlined, title: 'Aucune équipe', detail: 'Les équipes créées par l’administrateur apparaissent ici.'),
                ]),
    )))),
  );
}
