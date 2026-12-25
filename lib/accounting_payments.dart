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
    final paid = _paid;
    final offset = _offset;
    final cloud = widget.database.cloudSync;
    if (cloud is SupabaseCloudSyncClient) {
      return cloud.readAccountingPayments(paid: paid, offset: offset);
    }
    final db = await widget.database._database;
    final data = await widget.database.loadWorkshop();
    final products = {for (final p in data.products) p.id: p.displayReference};
    final clients = {
      for (final c in data.clients)
        c.id: c.company.isEmpty ? c.name : c.company,
    };
    final suppliers = {
      for (final s in data.suppliers)
        s.id: s.company.isEmpty ? s.name : s.company,
    };
    final previousPayments = {
      for (final row in await db.query(
        'transaction_payments',
        columns: ['sale_id', 'stock_addition_id'],
      ))
        if (row['sale_id'] case final String id)
          ('sale', id)
        else if (row['stock_addition_id'] case final int id)
          ('purchase', id.toString()),
    };
    final statuses = {
      for (final row in await db.query('operation_payment_statuses'))
        (row['kind'], row['operation_id'], row['created_at']): row['paid'] == 1,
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
              },
        ]..sort(
          (a, b) => (b['created_at'] as int).compareTo(a['created_at'] as int),
        );
    return {
      'operations': rows
          .map((row) {
            final saved = statuses[(row['kind'], row['id'], row['created_at'])];
            final isPaid =
                saved ?? previousPayments.contains((row['kind'], row['id']));
            return {...row, 'paid': isPaid, 'confirmed_unpaid': saved == false};
          })
          .where((row) => row['paid'] == paid)
          .skip(offset)
          .take(_pageSize + 1)
          .toList(),
    };
  }

  void _reload({int? offset, bool? paid}) {
    setState(() {
      _paid = paid ?? _paid;
      _offset = offset ?? _offset;
      _work = _load();
    });
  }

  Future<void> _chooseStatus(Map<String, dynamic> row) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final paid = await showDialog<bool>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Statut du règlement'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Payé'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Non payé'),
            ),
          ],
        ),
      );
      if (!mounted || paid == null) return;
      final kind = row['kind'] as String;
      final id = row['id'] as String;
      final createdAt = row['created_at'] as int;
      final cloud = widget.database.cloudSync;
      if (cloud is SupabaseCloudSyncClient) {
        await cloud.saveAccountingPaymentStatus(
          kind: kind,
          id: id,
          createdAt: createdAt,
          paid: paid,
        );
      } else {
        await _saveLocal(kind, id, createdAt, paid);
      }
      if (mounted) {
        _reload(offset: 0);
        message(
          context,
          paid
              ? 'Statut « Payé » enregistré.'
              : 'Statut « Non payé » enregistré.',
        );
      }
    } on PostgrestException catch (error) {
      if (!mounted) return;
      if (error.code == 'P0002') _reload(offset: 0);
      message(context, switch (error.code) {
        'P0002' => 'Cette opération n’est plus disponible.',
        '42501' => 'Vous n’avez pas le droit de modifier ce statut.',
        _ => 'Impossible d’enregistrer le statut.',
      });
    } on StateError catch (error) {
      if (mounted) message(context, error.message);
    } catch (_) {
      if (mounted) message(context, 'Impossible d’enregistrer le statut.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveLocal(
    String kind,
    String id,
    int createdAt,
    bool paid,
  ) async {
    final db = await widget.database._database;
    final sale = kind == 'sale';
    await db.transaction((txn) async {
      final entries = await txn.query(
        sale ? 'sales' : 'stock_additions',
        columns: ['id'],
        where: sale
            ? 'id = ? AND created_at = ?'
            : "id = ? AND created_at = ? AND pieces > 0 AND return_purchase_id IS NULL "
                  "AND receipt_number IS NOT 'Correction développeur'",
        whereArgs: [id, createdAt],
      );
      if (entries.isEmpty) {
        throw StateError('Cette opération n’est plus disponible.');
      }
      await txn.insert('operation_payment_statuses', {
        'kind': kind,
        'operation_id': id,
        'created_at': createdAt,
        'paid': paid ? 1 : 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Suivi des règlements'),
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
                              'Statuts indisponibles. Réessayer',
                            ),
                          ),
                        );
                      }
                      final data = snapshot.requireData;
                      final rows = (data['operations'] as List)
                          .cast<Map<String, dynamic>>();
                      return ListView(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        children: [
                          if (rows.isEmpty)
                            Empty(
                              icon: _WorkspaceIcons.payments,
                              title: _paid
                                  ? 'Aucune opération payée'
                                  : 'Aucune opération non payée',
                              detail: 'Les ventes et achats synchronisés apparaissent ici.',
                            ),
                          for (final row in rows.take(_pageSize))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _tile(row),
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

  Widget _tile(Map<String, dynamic> row) {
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
      child: ListTile(
        title: Text(title),
        subtitle: Text(detail),
        trailing: IconButton(
          tooltip: 'Modifier le statut du règlement',
          onPressed: _saving ? null : () => _chooseStatus(row),
          icon: const Icon(Icons.edit_outlined),
        ),
        onTap: _saving ? null : () => _chooseStatus(row),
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
