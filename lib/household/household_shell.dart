import 'package:material_ui/material_ui.dart';

import '../common/common.dart';

class HouseholdShell extends StatefulWidget {
  const HouseholdShell({super.key, required this.profile});
  final Map<String, dynamic> profile;
  @override
  State<HouseholdShell> createState() => _HouseholdShellState();
}

class _HouseholdShellState extends State<HouseholdShell> {
  int _i = 0;
  int _version = 0; // bump to refresh pages after cart changes
  void _go(int i) => setState(() {
        _i = i;
        _version++;
      });

  @override
  Widget build(BuildContext context) {
    final pages = [
      HouseholdHome(onShop: () => _go(1), onOrder: () => _go(2)),
      const ShopPage(),
      const MyOrderPage(),
      const BillsPage(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Loader<List>(
          load: () async => await db.rpc('my_community') as List,
          builder: (_, c, _) => Text(c.isEmpty ? 'My orders' : c.first['name']),
        ),
        actions: [IconButton(tooltip: 'Sign out', onPressed: () => db.auth.signOut(), icon: const Icon(Icons.logout))],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: KeyedSubtree(key: ValueKey('$_i-$_version'), child: pages[_i]),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: _go,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.storefront_outlined), label: 'Shop'),
          NavigationDestination(icon: Icon(Icons.shopping_cart_outlined), label: 'My order'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Bills'),
        ],
      ),
    );
  }
}

Future<Map<String, dynamic>?> _currentCycle() async =>
    await db.from('cycle').select().not('status', 'in', '(closed,cancelled)').order('number', ascending: false).limit(1).maybeSingle();

class HouseholdHome extends StatelessWidget {
  const HouseholdHome({super.key, required this.onShop, required this.onOrder});
  final VoidCallback onShop, onOrder;

  Future<Map<String, dynamic>> _load() async {
    final s = await db.rpc('household_summary') as List;
    final cycle = await _currentCycle();
    Map<String, dynamic>? order;
    if (cycle != null) {
      order = await db.from('household_order').select('status, order_line(qty)').eq('cycle_id', cycle['id']).maybeSingle();
    }
    return {'s': s.isEmpty ? null : s.first, 'cycle': cycle, 'order': order};
  }

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: _load,
        builder: (context, d, reload) {
          final s = d['s'] as Map<String, dynamic>?;
          final cycle = d['cycle'] as Map<String, dynamic>?;
          final order = d['order'] as Map<String, dynamic>?;
          final items = order == null ? 0 : (order['order_line'] as List).fold<int>(0, (a, l) => a + (l['qty'] as int));
          return RefreshIndicator(
            onRefresh: () async => reload(),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              if (s != null) Text('Flat ${s['flat_number']} · ${s['household_code']}', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(color: const Color(0xFFDDF3E8), borderRadius: BorderRadius.circular(20)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Total saved so far'),
                  const SizedBox(height: 4),
                  Text(money(s?['total_saving'] ?? 0), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text('Compared with MRP, across ${s?['cycles_ordered'] ?? 0} cycles', style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 12, runSpacing: 12, children: [
                StatCard(label: 'Bills due', value: money(s?['bills_due'] ?? 0), color: const Color(0xFFFFF7E3)),
                StatCard(label: 'Deposit held', value: money(s?['deposit_balance'] ?? 0), color: const Color(0xFFEDE7F6)),
              ]),
              const SectionTitle('This cycle'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: cycle == null
                      ? const Text('No ordering cycle is open right now. You will be able to order when the manager opens the next one.')
                      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [Expanded(child: Text('Cycle ${cycle['number']}', style: const TextStyle(fontWeight: FontWeight.w600))), Pill(cycle['status'])]),
                          const SizedBox(height: 4),
                          Text(cycle['status'] == 'open' ? 'Order before ${when(cycle['cutoff_at'])}' : 'Ordering closed on ${when(cycle['cutoff_at'])}'),
                          const SizedBox(height: 8),
                          Text(order == null || items == 0
                              ? 'You have not added anything yet.'
                              : order['status'] == 'submitted'
                                  ? 'Your order is placed: $items items.'
                                  : order['status'] == 'cancelled'
                                      ? 'Your cart was not placed before the cut-off.'
                                      : '$items items in your cart, not placed yet.'),
                          const SizedBox(height: 12),
                          if (cycle['status'] == 'open')
                            Wrap(spacing: 8, children: [
                              FilledButton(onPressed: onShop, child: const Text('Shop')),
                              OutlinedButton(onPressed: onOrder, child: const Text('My order')),
                            ]),
                        ]),
                ),
              ),
            ]),
          );
        },
      );
}

class ShopPage extends StatefulWidget {
  const ShopPage({super.key});
  @override
  State<ShopPage> createState() => _ShopPageState();
}

class _ShopPageState extends State<ShopPage> {
  String? _cat;
  String _q = '';
  final _busy = <String>{};

  Future<Map<String, dynamic>> _load() async => {
        'items': await db.rpc('household_catalogue') as List,
        'cycle': await db.from('cycle').select().eq('status', 'open').maybeSingle(),
      };

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: _load,
        builder: (context, d, reload) {
          final cycle = d['cycle'] as Map<String, dynamic>?;
          final all = (d['items'] as List).cast<Map<String, dynamic>>();
          final cats = all.map((p) => p['category'] as String).toSet().toList();
          final items = all.where((p) => (_cat == null || p['category'] == _cat) && (_q.isEmpty || '${p['name']}'.toLowerCase().contains(_q.toLowerCase()))).toList();
          final canOrder = cycle != null && DateTime.parse(cycle['cutoff_at']).isAfter(DateTime.now());
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search products'), onChanged: (v) => setState(() => _q = v)),
            ),
            SizedBox(
              height: 52,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), children: [
                Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: ChoiceChip(label: const Text('All'), selected: _cat == null, onSelected: (_) => setState(() => _cat = null))),
                for (final c in cats)
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: ChoiceChip(label: Text(c), selected: _cat == c, onSelected: (_) => setState(() => _cat = c))),
              ]),
            ),
            if (!canOrder)
              const Padding(padding: EdgeInsets.all(8), child: Text('Ordering is closed. Prices shown are for your information.')),
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
                if (items.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No products found.')),
                for (final p in items) _tile(context, p, canOrder, reload),
              ]),
            ),
          ]);
        },
      );

  Widget _tile(BuildContext context, Map<String, dynamic> p, bool canOrder, VoidCallback reload) {
    final mine = p['my_qty'] as int;
    final mrp = asNum(p['mrp']);
    final now = asNum(p['price_now']);
    final off = mrp > 0 ? ((mrp - now) / mrp * 100) : 0;
    Future<void> setQty(int q) async {
      if (q > 0 && q < (p['moq'] as int)) q = p['moq'] as int;
      setState(() => _busy.add(p['product_id']));
      await run(context, () => db.rpc('set_cart_qty', params: {'p_product': p['product_id'], 'p_qty': q}));
      if (mounted) setState(() => _busy.remove(p['product_id']));
      reload();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: const Color(0xFFF3F7F5), borderRadius: BorderRadius.circular(12)),
            clipBehavior: Clip.antiAlias,
            child: p['image_url'] != null
                ? Image.network(p['image_url'], fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.shopping_bag_outlined))
                : const Icon(Icons.shopping_bag_outlined, color: Color(0xFF5BAE9A)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p['name'], style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(p['pack'], style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 4),
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
                Text(money(now), style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(money(mrp), style: const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.black45, fontSize: 12)),
                if (off > 0) Pill('${off.toStringAsFixed(0)}% off'),
              ]),
              const SizedBox(height: 4),
              Text(
                p['next_slab_qty'] == null
                    ? '${p['community_qty']} ordered in the community · best price reached'
                    : '${p['community_qty']} ordered in the community · price drops to ${money(p['price_at_next_slab'])} at ${p['next_slab_qty']}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF2E7D6B)),
              ),
              if (p['stock_left'] != null && (p['stock_left'] as int) < 10)
                Text('Only ${p['stock_left']} left', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.deepOrange)),
            ]),
          ),
          if (canOrder)
            _busy.contains(p['product_id'])
                ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
                : mine == 0
                    ? OutlinedButton(onPressed: () => setQty(1), child: const Text('Add'))
                    : Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(onPressed: () => setQty(mine - 1 < (p['moq'] as int) ? 0 : mine - 1), icon: const Icon(Icons.remove_circle_outline)),
                        Text('$mine', style: const TextStyle(fontWeight: FontWeight.w600)),
                        IconButton(onPressed: () => setQty(mine + 1), icon: const Icon(Icons.add_circle_outline)),
                      ]),
        ]),
      ),
    );
  }
}

class MyOrderPage extends StatelessWidget {
  const MyOrderPage({super.key});

  Future<Map<String, dynamic>> _load() async {
    final cycle = await db.from('cycle').select().eq('status', 'open').maybeSingle();
    final items = cycle == null ? [] : (await db.rpc('household_catalogue') as List).where((p) => (p['my_qty'] as int) > 0).toList();
    final order = cycle == null ? null : await db.from('household_order').select('status, submitted_at').eq('cycle_id', cycle['id']).maybeSingle();
    return {'cycle': cycle, 'items': items, 'order': order};
  }

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: _load,
        builder: (context, d, reload) {
          final cycle = d['cycle'] as Map<String, dynamic>?;
          final items = (d['items'] as List).cast<Map<String, dynamic>>();
          final order = d['order'] as Map<String, dynamic>?;
          if (cycle == null) return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No cycle is open for ordering.')));
          final total = items.fold<num>(0, (s, p) => s + asNum(p['price_now']) * (p['my_qty'] as int));
          final mrpTotal = items.fold<num>(0, (s, p) => s + asNum(p['mrp']) * (p['my_qty'] as int));
          final placed = order?['status'] == 'submitted';
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text('Cycle ${cycle['number']} · order before ${when(cycle['cutoff_at'])}'),
            const SizedBox(height: 8),
            if (placed)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFFDDF3E8), borderRadius: BorderRadius.circular(12)),
                child: Text('Order placed on ${when(order!['submitted_at'])}. You can still change it until the cut-off; changes are saved straight away.'),
              ),
            if (items.isEmpty) const Padding(padding: EdgeInsets.only(top: 16), child: Text('Your cart is empty. Add items from Shop.')),
            for (final p in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${p['name']} (${p['pack']})'),
                subtitle: Text('${p['my_qty']} × ${money(p['price_now'])}'),
                trailing: Text(money(asNum(p['price_now']) * (p['my_qty'] as int))),
              ),
            if (items.isNotEmpty) ...[
              const Divider(),
              ListTile(contentPadding: EdgeInsets.zero, title: const Text('Estimated total'), trailing: Text(money(total), style: const TextStyle(fontWeight: FontWeight.w700))),
              Text('MRP value ${money(mrpTotal)} · you save ${money(mrpTotal - total)} at today\'s community totals. '
                  'The final price is set at the cut-off and can only go down as more households order. '
                  'You pay after the goods are delivered and checked.',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 16),
              if (!placed)
                FilledButton(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: () async {
                    if (await run(context, () => db.rpc('submit_order'), done: 'Order placed')) reload();
                  },
                  child: const Text('Place order'),
                )
              else
                OutlinedButton(
                  onPressed: () async {
                    if (!await confirm(context, 'Withdraw order?', 'Your items stay in the cart but will not be ordered unless you place the order again before the cut-off.')) return;
                    if (context.mounted && await run(context, () => db.rpc('withdraw_order'), done: 'Order withdrawn')) reload();
                  },
                  child: const Text('Withdraw order'),
                ),
            ],
          ]);
        },
      );
}

class BillsPage extends StatelessWidget {
  const BillsPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
        load: () => db.from('household_bill').select('*, cycle(number), household_order(order_line(qty, qty_accepted, unit_price, product(name, pack)))').order('created_at', ascending: false),
        builder: (context, bills, reload) => ListView(padding: const EdgeInsets.all(16), children: [
          if (bills.isEmpty) const Text('No bills yet. A bill appears after your goods are delivered and checked by the manager.'),
          for (final b in bills)
            Card(
              child: ExpansionTile(
                title: Text('Cycle ${b['cycle']['number']} · ${money(b['amount'])}'),
                subtitle: Text('You saved ${money(b['saving'])} on MRP ${money(b['mrp_total'])}'),
                trailing: Pill(b['status']),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: [
                  for (final l in (b['household_order']['order_line'] as List))
                    if (asNum(l['qty_accepted']) > 0)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${l['product']?['name'] ?? 'Item'} (${l['product']?['pack'] ?? ''})'),
                        subtitle: l['qty_accepted'] != l['qty'] ? Text('Ordered ${l['qty']}, delivered ${l['qty_accepted']}') : null,
                        trailing: Text('${l['qty_accepted']} × ${money(l['unit_price'])}'),
                      ),
                  if (b['status'] == 'due')
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text('Please pay the community manager. Online payment will be added soon.', style: TextStyle(color: Colors.black54)),
                    ),
                  if (b['status'] == 'paid') Align(alignment: Alignment.centerLeft, child: Text('Paid on ${when(b['paid_at'])}')),
                ],
              ),
            ),
        ]),
      );
}
