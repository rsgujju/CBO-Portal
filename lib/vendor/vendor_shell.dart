import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../common/common.dart';

class VendorShell extends StatefulWidget {
  const VendorShell({super.key, required this.profile});
  final Map<String, dynamic> profile;
  @override
  State<VendorShell> createState() => _VendorShellState();
}

class _VendorShellState extends State<VendorShell> {
  int _i = 0;
  @override
  Widget build(BuildContext context) {
    final vendorId = widget.profile['vendor_id'] as String;
    final pages = [VendorProducts(vendorId: vendorId), const VendorOrders(), const VendorPayments()];
    return Scaffold(
      appBar: AppBar(
        title: Loader<Map<String, dynamic>>(
          load: () => db.from('vendor').select('code, name').eq('id', vendorId).single(),
          builder: (_, v, _) => Text('${v['name']} · Vendor portal'),
        ),
        actions: [IconButton(tooltip: 'Sign out', onPressed: () => db.auth.signOut(), icon: const Icon(Icons.logout))],
      ),
      body: KeyedSubtree(key: ValueKey(_i), child: pages[_i]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: (i) => setState(() => _i = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'Products & prices'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Purchase orders'),
          NavigationDestination(icon: Icon(Icons.payments_outlined), label: 'Payments'),
        ],
      ),
    );
  }
}

/// Slabs written as "1-9:449.10, 10-24:424.15, 25+:409.18"
List<Map<String, dynamic>> parseSlabs(String text) {
  final out = <Map<String, dynamic>>[];
  for (final part in text.split(RegExp(r'[,;\n]')).map((s) => s.trim()).where((s) => s.isNotEmpty)) {
    final m = RegExp(r'^(\d+)\s*(?:-\s*(\d+)|\+)?\s*:\s*([\d.]+)$').firstMatch(part);
    if (m == null) throw 'Could not read slab "$part". Use the form 1-9:449.10, 10-24:424.15, 25+:409.18';
    out.add({'min_qty': int.parse(m[1]!), 'max_qty': m[2] == null ? null : int.parse(m[2]!), 'unit_price': num.parse(m[3]!)});
  }
  out.sort((a, b) => (a['min_qty'] as int).compareTo(b['min_qty'] as int));
  return out;
}

String slabText(List slabs) {
  final s = [...slabs]..sort((a, b) => (a['min_qty'] as int).compareTo(b['min_qty'] as int));
  return s.map((x) => '${x['min_qty']}${x['max_qty'] == null ? '+' : '-${x['max_qty']}'}:${x['unit_price']}').join(', ');
}

class VendorProducts extends StatelessWidget {
  const VendorProducts({super.key, required this.vendorId});
  final String vendorId;

  Future<Map<String, dynamic>> _load() async => {
        'products': await db.from('product').select('*, category(name), slab_price(min_qty, max_qty, unit_price)').eq('vendor_id', vendorId).order('name'),
        'cats': await db.from('category').select().order('name'),
        'open': await db.from('cycle').select('id, number, cutoff_at').eq('status', 'open').maybeSingle(),
      };

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: _load,
        builder: (context, d, reload) {
          final products = (d['products'] as List).cast<Map<String, dynamic>>();
          final cats = (d['cats'] as List).cast<Map<String, dynamic>>();
          final open = d['open'] as Map<String, dynamic>?;
          return ListView(padding: const EdgeInsets.all(16), children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(onPressed: () => _edit(context, null, cats, reload), icon: const Icon(Icons.add, size: 18), label: const Text('Add product')),
              OutlinedButton.icon(onPressed: () => _import(context, cats, reload), icon: const Icon(Icons.upload_file, size: 18), label: const Text('Import CSV')),
            ]),
            if (open != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('Cycle ${open['number']} is open for orders until ${when(open['cutoff_at'])}. '
                    'If you cannot supply enough of an item, report a shortfall before the cut-off.'),
              ),
            const SectionTitle('Your products'),
            if (products.isEmpty) const Text('No products yet. Add them one by one or import a CSV.'),
            for (final p in products)
              Card(
                child: ListTile(
                  title: Text('${p['name']} (${p['pack']})'),
                  subtitle: Text('${p['category']?['name'] ?? ''} · MRP ${money(p['mrp'])} · Stock ${p['stock'] ?? '-'} · Min order ${p['moq']}\n'
                      'Slab prices (community units: price incl. GST): ${slabText(p['slab_price'])}'),
                  isThreeLine: true,
                  trailing: Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (p['active'] != true) const Pill('off'),
                    if (open != null)
                      IconButton(
                        tooltip: 'Report shortfall',
                        icon: const Icon(Icons.warning_amber_outlined),
                        onPressed: () async {
                          final v = await formDialog(context, title: 'Shortfall: ${p['name']}', fields: const [
                            FieldSpec('qty', 'Units you can supply this cycle', required: true, number: true),
                            FieldSpec('note', 'Note for the manager'),
                          ], ok: 'Report');
                          if (v == null || !context.mounted) return;
                          if (await run(context, () => db.rpc('vendor_report_shortfall', params: {'p_product': p['id'], 'p_available': int.parse(v['qty']!), 'p_note': v['note']}),
                              done: 'The manager has been told')) {
                            reload();
                          }
                        },
                      ),
                    IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(context, p, cats, reload)),
                  ]),
                ),
              ),
          ]);
        },
      );

  Future<void> _edit(BuildContext context, Map<String, dynamic>? p, List<Map<String, dynamic>> cats, VoidCallback reload) async {
    if (cats.isEmpty) {
      toast(context, 'The manager has not set up categories yet', error: true);
      return;
    }
    String catId = p?['category_id'] ?? cats.first['id'];
    bool active = p?['active'] ?? true;
    final f = {
      'name': TextEditingController(text: p?['name']),
      'pack': TextEditingController(text: p?['pack']),
      'mrp': TextEditingController(text: p?['mrp']?.toString()),
      'stock': TextEditingController(text: p?['stock']?.toString()),
      'moq': TextEditingController(text: (p?['moq'] ?? 1).toString()),
      'image': TextEditingController(text: p?['image_url']),
      'slabs': TextEditingController(text: p == null ? '' : slabText(p['slab_price'])),
    };
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text(p == null ? 'Add product' : 'Edit product'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButtonFormField<String>(
                  initialValue: catId,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [for (final c in cats) DropdownMenuItem(value: c['id'] as String, child: Text(c['name']))],
                  onChanged: (v) => setSt(() => catId = v!),
                ),
                for (final e in {
                  'name': 'Product name *', 'pack': 'Pack size, e.g. 5 kg *', 'mrp': 'MRP (Rs, incl. GST) *', 'stock': 'Units available per cycle',
                  'moq': 'Minimum order per household', 'image': 'Photo link (optional)',
                }.entries)
                  Padding(padding: const EdgeInsets.only(top: 10), child: TextField(controller: f[e.key], decoration: InputDecoration(labelText: e.value))),
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextField(
                    controller: f['slabs'],
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Slab prices *',
                      helperText: 'Total community units : price incl. GST\ne.g. 1-9:449.10, 10-24:424.15, 25+:409.18',
                      helperMaxLines: 3,
                    ),
                  ),
                ),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Available to order'), value: active, onChanged: (v) => setSt(() => active = v)),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final ok = await run(ctx, () async {
                  final name = f['name']!.text.trim(), pack = f['pack']!.text.trim();
                  final mrp = num.tryParse(f['mrp']!.text.trim());
                  if (name.isEmpty || pack.isEmpty || mrp == null) throw 'Name, pack and MRP are required';
                  final slabs = parseSlabs(f['slabs']!.text);
                  if (slabs.isEmpty) throw 'Add at least one slab price';
                  if (slabs.any((s) => (s['unit_price'] as num) > mrp)) throw 'A slab price is higher than the MRP';
                  await _save(p?['id'], {
                    'category_id': catId, 'name': name, 'pack': pack, 'mrp': mrp,
                    'stock': int.tryParse(f['stock']!.text.trim()), 'moq': int.tryParse(f['moq']!.text.trim()) ?? 1,
                    'image_url': f['image']!.text.trim().isEmpty ? null : f['image']!.text.trim(), 'active': active,
                  }, slabs);
                }, done: 'Saved');
                if (ok && ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) reload();
  }

  Future<void> _save(String? id, Map<String, dynamic> row, List<Map<String, dynamic>> slabs) async {
    String pid;
    if (id == null) {
      pid = (await db.from('product').insert({...row, 'vendor_id': vendorId}).select('id').single())['id'];
    } else {
      pid = id;
      await db.from('product').update({...row, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', id);
      await db.from('slab_price').delete().eq('product_id', id);
    }
    await db.from('slab_price').insert([for (final s in slabs) {...s, 'product_id': pid}]);
  }

  Future<void> _import(BuildContext context, List<Map<String, dynamic>> cats, VoidCallback reload) async {
    final go = await confirm(
      context,
      'Import products from CSV',
      'Columns: Category, Product, Pack, MRP, Stock, MOQ, Slabs\n'
          'Slabs example: 1-9:449.10; 10-24:424.15; 25+:409.18\n'
          'Category must match one of: ${cats.map((c) => c['name']).join(', ')}.\n'
          'A product with the same name and pack is updated instead of added twice.',
      ok: 'Choose file',
    );
    if (!go) return;
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['csv']);
    if (files.isEmpty || !context.mounted) return;
    final recs = csvRecords(parseCsv(await files.first.readAsBytes()));
    final existing = (await db.from('product').select('id, name, pack').eq('vendor_id', vendorId)).cast<Map<String, dynamic>>();
    var done = 0;
    final failed = <String>[];
    for (var i = 0; i < recs.length; i++) {
      final r = recs[i];
      try {
        final cat = cats.firstWhere((c) => (c['name'] as String).toLowerCase() == (r['category'] ?? '').toLowerCase(),
            orElse: () => throw 'unknown category "${r['category']}"');
        final mrp = num.tryParse(r['mrp'] ?? '');
        if ((r['product'] ?? '').isEmpty || (r['pack'] ?? '').isEmpty || mrp == null) throw 'product, pack and MRP are required';
        final slabs = parseSlabs(r['slabs'] ?? '');
        if (slabs.isEmpty) throw 'no slab prices';
        final match = existing.where((e) => e['name'] == r['product'] && e['pack'] == r['pack']);
        await _save(match.isEmpty ? null : match.first['id'], {
          'category_id': cat['id'], 'name': r['product'], 'pack': r['pack'], 'mrp': mrp,
          'stock': int.tryParse(r['stock'] ?? ''), 'moq': int.tryParse(r['moq'] ?? '') ?? 1, 'active': true,
        }, slabs);
        done++;
      } catch (e) {
        failed.add('Row ${i + 2}: ${errorText(e)}');
      }
    }
    reload();
    if (!context.mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Saved $done products'),
        content: SingleChildScrollView(child: Text(failed.isEmpty ? 'All rows imported.' : failed.join('\n'))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  }
}

class VendorOrders extends StatelessWidget {
  const VendorOrders({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
        load: () => db.from('purchase_order').select('*, cycle(number), po_line(*, product(name, pack))').order('issued_at', ascending: false),
        builder: (context, pos, reload) => ListView(padding: const EdgeInsets.all(16), children: [
          if (pos.isEmpty) const Text('No purchase orders yet. They appear here when the manager issues them after the cut-off.'),
          for (final po in pos)
            Card(
              child: ExpansionTile(
                initiallyExpanded: ['issued', 'acknowledged'].contains(po['status']),
                title: Text('${po['po_number']} · Cycle ${po['cycle']['number']}'),
                subtitle: Text('Issued ${when(po['issued_at'])}'),
                trailing: Pill(po['status']),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: [
                  for (final l in (po['po_line'] as List))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${l['product']['name']} (${l['product']['pack']})'),
                      subtitle: l['qty_accepted'] != null
                          ? Text('Delivered ${l['qty_delivered']}, accepted ${l['qty_accepted']}${l['rejection_note'] != null ? ' · ${l['rejection_note']}' : ''}')
                          : null,
                      trailing: Text('${l['qty_ordered']} × ${money(l['unit_price'])}'),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Order value ${money((po['po_line'] as List).fold<num>(0, (s, l) => s + asNum(l['qty_ordered']) * asNum(l['unit_price'])))} (incl. GST)'),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, children: [
                    if (po['status'] == 'issued')
                      FilledButton(
                        onPressed: () async {
                          if (await run(context, () => db.rpc('vendor_update_po', params: {'p_po': po['id'], 'p_action': 'acknowledge'}), done: 'Acknowledged')) reload();
                        },
                        child: const Text('Acknowledge'),
                      ),
                    if (['issued', 'acknowledged'].contains(po['status']))
                      OutlinedButton(
                        onPressed: () async {
                          if (await run(context, () => db.rpc('vendor_update_po', params: {'p_po': po['id'], 'p_action': 'delivered'}), done: 'Marked as delivered')) reload();
                        },
                        child: const Text('Mark delivered'),
                      ),
                  ]),
                ],
              ),
            ),
        ]),
      );
}

class VendorPayments extends StatelessWidget {
  const VendorPayments({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
        load: () => db.from('purchase_order').select('po_number, status, accepted_at, cycle(number), po_line(qty_accepted, unit_price), vendor_payout(amount, method, reference, paid_at)').order('po_number'),
        builder: (context, pos, reload) {
          final rows = pos.where((p) => ['accepted', 'paid'].contains(p['status'])).toList();
          return ListView(padding: const EdgeInsets.all(16), children: [
            if (rows.isEmpty) const Text('Payments appear here once the manager accepts your deliveries.'),
            for (final p in rows)
              Card(
                child: ListTile(
                  title: Text('${p['po_number']} · Cycle ${p['cycle']['number']}'),
                  subtitle: Text([
                    'Accepted goods ${money((p['po_line'] as List).fold<num>(0, (s, l) => s + asNum(l['qty_accepted']) * asNum(l['unit_price'])))}',
                    for (final v in (p['vendor_payout'] as List)) 'Paid ${money(v['amount'])} by ${v['method']} (ref ${v['reference']}) on ${when(v['paid_at'])}',
                  ].join('\n')),
                  trailing: Pill(p['status'] == 'paid' ? 'paid' : 'due'),
                ),
              ),
          ]);
        },
      );
}
