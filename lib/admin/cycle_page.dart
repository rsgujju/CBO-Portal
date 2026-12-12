import 'package:material_ui/material_ui.dart';

import '../common/common.dart';
import '../common/mail.dart';
import 'admin_shell.dart';

/// Current cycle: open a new one, or run the active one through its stages.
class CyclePage extends StatelessWidget {
  const CyclePage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
        load: () => db.from('cycle').select().not('status', 'in', '(closed,cancelled)').order('number', ascending: false).limit(1),
        builder: (context, rows, reload) {
          if (rows.isNotEmpty) return CycleDetail(cycleId: rows.first['id'], onChanged: reload);
          return AdminPage(
            title: 'Current cycle',
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('No cycle is running. Opening a cycle lets households start ordering until the cut-off.'),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Open a new cycle'),
                    onPressed: () async {
                      final dt = await pickDateTime(context);
                      if (dt == null || !context.mounted) return;
                      if (await confirm(context, 'Open cycle?', 'Households can order until ${when(dt.toUtc().toIso8601String())}.')) {
                        if (context.mounted &&
                            await run(context, () => db.rpc('admin_open_cycle', params: {'p_cutoff': dt.toUtc().toIso8601String()}), done: 'Cycle opened')) {
                          reload();
                        }
                      }
                    },
                  ),
                ]),
              ),
            ),
          );
        },
      );
}

const _stages = ['open', 'cut_off', 'po_issued', 'receiving', 'billed', 'closed'];
const _stageNames = ['Ordering', 'Cut-off', 'POs issued', 'Receiving', 'Billed', 'Closed'];

class CycleDetail extends StatelessWidget {
  const CycleDetail({super.key, required this.cycleId, this.onChanged});
  final String cycleId;
  final VoidCallback? onChanged;

  Future<Map<String, dynamic>> _load() async {
    final c = await db.from('cycle').select().eq('id', cycleId).single();
    final products = await db.rpc('admin_cycle_products', params: {'p_cycle': cycleId}) as List;
    final orders = await db.from('household_order').select('id, status, submitted_at, household(code, flat_number, person_in_charge), order_line(qty, qty_accepted, unit_price, product(name, pack)), distribution(handed_over_at, received_by)').eq('cycle_id', cycleId);
    final pos = await db.from('purchase_order').select('*, vendor(code, name, email, payout_details), po_line(*, product(name, pack)), vendor_payout(amount, method, reference, paid_at)').eq('cycle_id', cycleId).order('po_number');
    final bills = await db.from('household_bill').select('*, household(code, flat_number, person_in_charge)').eq('cycle_id', cycleId);
    final money = await db.rpc('admin_cycle_money', params: {'p_cycle': cycleId}) as List;
    final shortfalls = await db.from('shortfall_notice').select('*, product(name, pack), vendor(code)').eq('cycle_id', cycleId);
    return {'c': c, 'products': products, 'orders': orders, 'pos': pos, 'bills': bills, 'money': money.isEmpty ? null : money.first, 'shortfalls': shortfalls};
  }

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: _load,
        builder: (context, d, reload) {
          void changed() {
            reload();
            onChanged?.call();
          }

          final c = d['c'] as Map<String, dynamic>;
          final status = c['status'] as String;
          final stageIx = _stages.indexOf(status);
          final orders = (d['orders'] as List).cast<Map<String, dynamic>>();
          final submitted = orders.where((o) => o['status'] == 'submitted').toList();
          return DefaultTabController(
            length: 5,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text('Cycle ${c['number']}', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                    ),
                    IconButton(onPressed: reload, icon: const Icon(Icons.refresh)),
                  ]),
                  Text('Cut-off ${when(c['cutoff_at'])} · ${submitted.length} households have placed orders'),
                  const SizedBox(height: 12),
                  if (status == 'cancelled')
                    const Pill('cancelled')
                  else
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (var i = 0; i < _stages.length; i++)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: i < stageIx ? const Color(0xFFDDF3E8) : i == stageIx ? const Color(0xFF5BAE9A) : const Color(0xFFF1F3F2),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(_stageNames[i], style: TextStyle(color: i == stageIx ? Colors.white : Colors.black87, fontSize: 12)),
                        ),
                    ]),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: _actions(context, c, d, changed)),
                  const SizedBox(height: 8),
                  const TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
                    Tab(text: 'Products'), Tab(text: 'Purchase orders'), Tab(text: 'Bills'), Tab(text: 'Distribution'), Tab(text: 'Money'),
                  ]),
                ]),
              ),
              Expanded(
                child: TabBarView(children: [
                  _ProductsTab(d: d, changed: changed),
                  _PosTab(d: d, changed: changed),
                  _BillsTab(d: d, changed: changed),
                  _DistributionTab(orders: submitted, changed: changed, editable: ['billed', 'receiving', 'po_issued'].contains(status)),
                  _MoneyTab(money: d['money']),
                ]),
              ),
            ]),
          );
        },
      );

  List<Widget> _actions(BuildContext context, Map<String, dynamic> c, Map<String, dynamic> d, VoidCallback changed) {
    final id = c['id'];
    Widget act(String label, IconData icon, Future<void> Function() f, {bool primary = true, String? ask}) {
      onTap() async {
        if (ask != null && !await confirm(context, label, ask)) return;
        if (context.mounted && await run(context, f, done: 'Done')) changed();
      }

      return primary
          ? FilledButton.icon(onPressed: onTap, icon: Icon(icon, size: 18), label: Text(label))
          : OutlinedButton.icon(onPressed: onTap, icon: Icon(icon, size: 18), label: Text(label));
    }

    switch (c['status']) {
      case 'open':
        return [
          act('Cut-off and consolidate', Icons.lock_clock, () => db.rpc('admin_cutoff_and_consolidate', params: {'p_cycle': id}),
              ask: 'Ordering stops now. Carts that were not placed are dropped, and draft purchase orders are created at the slab each product reached.'),
          OutlinedButton.icon(
            icon: const Icon(Icons.schedule, size: 18),
            label: const Text('Change cut-off'),
            onPressed: () async {
              final dt = await pickDateTime(context, initial: DateTime.parse(c['cutoff_at']).toLocal());
              if (dt == null || !context.mounted) return;
              if (await run(context, () => db.rpc('admin_set_cutoff', params: {'p_cycle': id, 'p_cutoff': dt.toUtc().toIso8601String()}), done: 'Cut-off changed')) changed();
            },
          ),
          act('Cancel cycle', Icons.close, () => db.rpc('admin_cancel_cycle', params: {'p_cycle': id}), primary: false, ask: 'All orders in this cycle will be cancelled.'),
        ];
      case 'cut_off':
        return [
          act('Issue purchase orders', Icons.send, () => db.rpc('admin_issue_pos', params: {'p_cycle': id}),
              ask: 'Vendors will see their POs in the vendor portal, and an email for each vendor is prepared under Emails to send.'),
          act('Cancel cycle', Icons.close, () => db.rpc('admin_cancel_cycle', params: {'p_cycle': id}), primary: false, ask: 'All orders in this cycle will be cancelled.'),
        ];
      case 'po_issued':
      case 'receiving':
        return [
          act('Generate household bills', Icons.receipt_long, () => db.rpc('admin_generate_bills', params: {'p_cycle': id}),
              ask: 'Every PO must be accepted first. Accepted quantities are shared out to households in the order they placed their orders.'),
        ];
      case 'billed':
        return [
          act('Close cycle', Icons.check_circle_outline, () => db.rpc('admin_close_cycle', params: {'p_cycle': id}),
              ask: 'Close this cycle? Check bills, vendor payments and distribution first.'),
        ];
    }
    return [];
  }
}

class _ProductsTab extends StatelessWidget {
  const _ProductsTab({required this.d, required this.changed});
  final Map<String, dynamic> d;
  final VoidCallback changed;
  @override
  Widget build(BuildContext context) {
    final products = (d['products'] as List).cast<Map<String, dynamic>>();
    final shortfalls = (d['shortfalls'] as List).cast<Map<String, dynamic>>();
    return ListView(padding: const EdgeInsets.all(20), children: [
      if (shortfalls.isNotEmpty) ...[
        const SectionTitle('Shortfall warnings from vendors'),
        for (final s in shortfalls)
          Card(
            color: const Color(0xFFFFF7E3),
            child: ListTile(
              title: Text('${s['vendor']['code']}: ${s['product']['name']} (${s['product']['pack']}) only ${s['available_qty']} available'),
              subtitle: Text('${s['note'] ?? ''}  ·  Decision: ${s['resolution']}'),
              trailing: s['resolution'] == 'pending' && d['c']['status'] == 'open'
                  ? Wrap(spacing: 6, children: [
                      TextButton(
                        onPressed: () async {
                          if (await run(context, () => db.from('shortfall_notice').update({'resolution': 'accepted'}).eq('id', s['id']))) changed();
                        },
                        child: const Text('Supply what is available'),
                      ),
                      TextButton(
                        onPressed: () async {
                          if (await run(context, () => db.from('shortfall_notice').update({'resolution': 'cancelled'}).eq('id', s['id']))) changed();
                        },
                        child: const Text('Drop item this cycle'),
                      ),
                    ])
                  : null,
            ),
          ),
      ],
      const SectionTitle('Placed orders by product'),
      if (products.isEmpty) const Text('No placed orders yet.'),
      if (products.isNotEmpty)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(columns: const [
            DataColumn(label: Text('Vendor')), DataColumn(label: Text('Product')), DataColumn(label: Text('Households')),
            DataColumn(label: Text('Total units')), DataColumn(label: Text('Stock')), DataColumn(label: Text('Slab price now')),
            DataColumn(label: Text('Next slab at')), DataColumn(label: Text('')),
          ], rows: [
            for (final p in products)
              DataRow(cells: [
                DataCell(Text(p['vendor_code'])), DataCell(Text('${p['name']} (${p['pack']})')), DataCell(Text('${p['households']}')),
                DataCell(Text('${p['total_qty']}')),
                DataCell(Text(p['stock'] == null ? '-' : '${p['stock']}',
                    style: TextStyle(color: p['stock'] != null && p['total_qty'] > p['stock'] ? Colors.red : null))),
                DataCell(Text(money(p['slab_price']))), DataCell(Text(p['next_slab_qty'] == null ? 'Top slab' : '${p['next_slab_qty']} units')),
                DataCell(p['near_slab'] == true ? const Pill('near next slab') : const SizedBox()),
              ]),
          ]),
        ),
    ]);
  }
}

class _PosTab extends StatelessWidget {
  const _PosTab({required this.d, required this.changed});
  final Map<String, dynamic> d;
  final VoidCallback changed;
  @override
  Widget build(BuildContext context) {
    final pos = (d['pos'] as List).cast<Map<String, dynamic>>();
    return ListView(padding: const EdgeInsets.all(20), children: [
      if (pos.isEmpty) const Text('Purchase orders are created at cut-off.'),
      for (final po in pos) _poCard(context, po),
    ]);
  }

  Widget _poCard(BuildContext context, Map<String, dynamic> po) {
    final lines = (po['po_line'] as List).cast<Map<String, dynamic>>();
    final due = lines.fold<num>(0, (s, l) => s + asNum(l['qty_accepted']) * asNum(l['unit_price']));
    final orderedValue = lines.fold<num>(0, (s, l) => s + asNum(l['qty_ordered']) * asNum(l['unit_price']));
    final receiving = ['issued', 'acknowledged', 'delivered'].contains(po['status']);
    final payouts = (po['vendor_payout'] as List).cast<Map<String, dynamic>>();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${po['po_number']} · ${po['vendor']['name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
            Pill(po['status']),
          ]),
          Text('Ordered value ${money(orderedValue)}${po['status'] == 'accepted' || po['status'] == 'paid' ? ' · Accepted value ${money(due)}' : ''}'),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(columns: const [
              DataColumn(label: Text('Product')), DataColumn(label: Text('Ordered')), DataColumn(label: Text('Unit price')),
              DataColumn(label: Text('Delivered')), DataColumn(label: Text('Accepted')), DataColumn(label: Text('Note')), DataColumn(label: Text('')),
            ], rows: [
              for (final l in lines)
                DataRow(cells: [
                  DataCell(Text('${l['product']['name']} (${l['product']['pack']})')), DataCell(Text('${l['qty_ordered']}')),
                  DataCell(Text(money(l['unit_price']))), DataCell(Text('${l['qty_delivered'] ?? '-'}')), DataCell(Text('${l['qty_accepted'] ?? '-'}')),
                  DataCell(Text(l['rejection_note'] ?? '')),
                  DataCell(receiving
                      ? TextButton(
                          onPressed: () async {
                            final v = await formDialog(context, title: 'Inspection: ${l['product']['name']}', fields: [
                              FieldSpec('delivered', 'Units delivered', required: true, number: true, initial: '${l['qty_delivered'] ?? l['qty_ordered']}'),
                              FieldSpec('accepted', 'Units accepted', required: true, number: true, initial: '${l['qty_accepted'] ?? l['qty_ordered']}'),
                              FieldSpec('note', 'Reason for rejection (if any)', initial: l['rejection_note']),
                            ]);
                            if (v == null || !context.mounted) return;
                            if (await run(context, () => db.rpc('admin_record_receipt', params: {
                                  'p_line': l['id'], 'p_delivered': int.parse(v['delivered']!), 'p_accepted': int.parse(v['accepted']!), 'p_note': v['note'],
                                }))) {
                              changed();
                            }
                          },
                          child: const Text('Inspect'),
                        )
                      : const SizedBox()),
                ]),
            ]),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (receiving)
              FilledButton(
                onPressed: () async {
                  if (!await confirm(context, 'Accept ${po['po_number']}?', 'The accepted quantities become final for billing.')) return;
                  if (context.mounted && await run(context, () => db.rpc('admin_accept_po', params: {'p_po': po['id']}), done: 'PO accepted')) changed();
                },
                child: const Text('Accept PO'),
              ),
            if (po['status'] == 'accepted')
              FilledButton(
                onPressed: () async {
                  final v = await formDialog(context, title: 'Record payment to ${po['vendor']['name']}', fields: [
                    FieldSpec('amount', 'Amount (Rs)', required: true, number: true, initial: due.toStringAsFixed(2)),
                    const FieldSpec('method', 'Method (UPI, bank transfer)', required: true),
                    const FieldSpec('reference', 'Transaction reference', required: true),
                  ]);
                  if (v == null || !context.mounted) return;
                  if (await run(context, () => db.rpc('admin_record_vendor_payout', params: {
                        'p_po': po['id'], 'p_amount': num.parse(v['amount']!), 'p_method': v['method'], 'p_reference': v['reference'],
                      }), done: 'Payment recorded')) {
                    changed();
                  }
                },
                child: const Text('Record vendor payment'),
              ),
            if (po['status'] != 'draft')
              OutlinedButton(
                onPressed: () => openEmail(
                  po['vendor']['email'],
                  'Purchase order ${po['po_number']}',
                  'Dear ${po['vendor']['name']},\n\nPurchase order ${po['po_number']}:\n\n'
                      '${lines.map((l) => '${l['product']['name']} (${l['product']['pack']}) x ${l['qty_ordered']} @ Rs ${l['unit_price']}').join('\n')}\n\n'
                      'Prices include GST.\n',
                ),
                child: const Text('Email vendor'),
              ),
          ]),
          for (final p in payouts) Text('Paid ${money(p['amount'])} by ${p['method']} (ref ${p['reference']}) on ${when(p['paid_at'])}'),
          if (po['vendor']['payout_details'] != null) Text('Vendor payment details: ${po['vendor']['payout_details']}', style: const TextStyle(color: Colors.black54)),
        ]),
      ),
    );
  }
}

class _BillsTab extends StatelessWidget {
  const _BillsTab({required this.d, required this.changed});
  final Map<String, dynamic> d;
  final VoidCallback changed;
  @override
  Widget build(BuildContext context) {
    final bills = (d['bills'] as List).cast<Map<String, dynamic>>()..sort((a, b) => '${a['household']['code']}'.compareTo('${b['household']['code']}'));
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Online payment is not connected yet. Record each payment when the household pays (for example by UPI to the community account).'),
      const SizedBox(height: 8),
      if (bills.isEmpty) const Text('Bills are generated after every PO is accepted.'),
      if (bills.isNotEmpty)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(columns: const [
            DataColumn(label: Text('Household')), DataColumn(label: Text('Amount')), DataColumn(label: Text('MRP value')),
            DataColumn(label: Text('Saving shown')), DataColumn(label: Text('Status')), DataColumn(label: Text('')),
          ], rows: [
            for (final b in bills)
              DataRow(cells: [
                DataCell(Text('${b['household']['code']} · ${b['household']['flat_number']}')), DataCell(Text(money(b['amount']))),
                DataCell(Text(money(b['mrp_total']))), DataCell(Text(money(b['saving']))), DataCell(Pill(b['status'])),
                DataCell(b['status'] == 'due'
                    ? TextButton(
                        onPressed: () async {
                          final v = await formDialog(context, title: 'Payment from ${b['household']['code']}', fields: const [
                            FieldSpec('method', 'Method (UPI, cash, bank)', required: true),
                            FieldSpec('reference', 'Reference'),
                          ]);
                          if (v == null || !context.mounted) return;
                          if (await run(context, () => db.rpc('admin_record_bill_payment', params: {'p_bill': b['id'], 'p_method': v['method'], 'p_reference': v['reference']}),
                              done: 'Payment recorded')) {
                            changed();
                          }
                        },
                        child: const Text('Record payment'),
                      )
                    : Text(b['paid_reference'] ?? '')),
              ]),
          ]),
        ),
    ]);
  }
}

class _DistributionTab extends StatelessWidget {
  const _DistributionTab({required this.orders, required this.changed, required this.editable});
  final List<Map<String, dynamic>> orders;
  final VoidCallback changed;
  final bool editable;
  @override
  Widget build(BuildContext context) {
    final sorted = [...orders]..sort((a, b) => '${a['household']['code']}'.compareTo('${b['household']['code']}'));
    return ListView(padding: const EdgeInsets.all(20), children: [
      if (sorted.isEmpty) const Text('No placed orders in this cycle.'),
      for (final o in sorted)
        Card(
          child: ExpansionTile(
            title: Text('${o['household']['code']} · Flat ${o['household']['flat_number']} · ${o['household']['person_in_charge']}'),
            subtitle: Text(o['distribution'] == null
                ? 'Not handed over'
                : 'Handed over ${when(o['distribution']['handed_over_at'])}${o['distribution']['received_by'] != null ? ' to ${o['distribution']['received_by']}' : ''}'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            children: [
              for (final l in (o['order_line'] as List))
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('${l['product']['name']} (${l['product']['pack']}): ordered ${l['qty']}${l['qty_accepted'] != null ? ', to hand over ${l['qty_accepted']}' : ''}'),
                ),
              if (editable && o['distribution'] == null)
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: () async {
                      final v = await formDialog(context, title: 'Hand over to ${o['household']['code']}', fields: const [
                        FieldSpec('by', 'Received by'),
                        FieldSpec('note', 'Note'),
                      ]);
                      if (v == null || !context.mounted) return;
                      if (await run(context, () => db.rpc('admin_record_distribution', params: {'p_order': o['id'], 'p_received_by': v['by'], 'p_note': v['note']}))) changed();
                    },
                    child: const Text('Mark handed over'),
                  ),
                ),
            ],
          ),
        ),
    ]);
  }
}

class _MoneyTab extends StatelessWidget {
  const _MoneyTab({required this.money});
  final Map<String, dynamic>? money;
  @override
  Widget build(BuildContext context) {
    final m = money;
    if (m == null) return const SizedBox();
    return ListView(padding: const EdgeInsets.all(20), children: [
      Wrap(spacing: 12, runSpacing: 12, children: [
        StatCard(label: 'Billed to households', value: moneyText(m['billed'])),
        StatCard(label: 'Collected from households', value: moneyText(m['collected'])),
        StatCard(label: 'Owed to vendors (accepted goods)', value: moneyText(m['vendor_due']), color: const Color(0xFFEDE7F6)),
        StatCard(label: 'Paid to vendors', value: moneyText(m['vendor_paid']), color: const Color(0xFFEDE7F6)),
        StatCard(label: 'Operator share', value: moneyText(m['operator_share']), color: const Color(0xFFFFF7E3)),
        StatCard(label: 'Savings shown to households', value: moneyText(m['household_saving']), color: const Color(0xFFE6F0FB)),
      ]),
    ]);
  }
}

String moneyText(dynamic v) => money(v);
