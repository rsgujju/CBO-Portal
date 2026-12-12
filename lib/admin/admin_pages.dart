import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../common/common.dart';
import '../common/mail.dart';
import 'admin_shell.dart';
import 'cycle_page.dart';

// ======================= Dashboard =======================
class AdminDashboard extends StatelessWidget {
  const AdminDashboard({super.key});

  Future<Map<String, dynamic>> _load() async {
    final hh = await db.from('household').select('status');
    final vendors = await db.from('vendor').select('status');
    final cycles = await db.from('cycle').select().order('number', ascending: false).limit(1);
    final pending = await db.from('notice').select('id').eq('status', 'pending');
    Map<String, dynamic>? money;
    if (cycles.isNotEmpty) {
      final m = await db.rpc('admin_cycle_money', params: {'p_cycle': cycles.first['id']});
      money = (m as List).isEmpty ? null : Map<String, dynamic>.from(m.first);
    }
    return {'hh': hh, 'vendors': vendors, 'cycle': cycles.isEmpty ? null : cycles.first, 'pending': pending.length, 'money': money};
  }

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: _load,
        builder: (context, d, reload) {
          final hh = d['hh'] as List;
          final vendors = d['vendors'] as List;
          final cycle = d['cycle'] as Map<String, dynamic>?;
          final cm = d['money'] as Map<String, dynamic>?;
          int count(List l, String s) => l.where((r) => r['status'] == s).length;
          return AdminPage(
            title: 'Dashboard',
            actions: [IconButton(onPressed: reload, icon: const Icon(Icons.refresh))],
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 12, runSpacing: 12, children: [
                StatCard(label: 'Households active', value: '${count(hh, 'active')} of ${hh.length}'),
                StatCard(label: 'Households yet to activate', value: '${count(hh, 'invited')}', color: const Color(0xFFFFF7E3)),
                StatCard(label: 'Vendors active', value: '${count(vendors, 'active')} of ${vendors.length}', color: const Color(0xFFEDE7F6)),
                StatCard(label: 'Emails waiting to be sent', value: '${d['pending']}', color: const Color(0xFFE6F0FB)),
              ]),
              const SectionTitle('Latest cycle'),
              if (cycle == null)
                const Text('No cycle yet. Open one from Current cycle.')
              else
                Card(
                  child: ListTile(
                    title: Text('Cycle ${cycle['number']}'),
                    subtitle: Text('Cut-off: ${when(cycle['cutoff_at'])}'),
                    trailing: Pill(cycle['status']),
                  ),
                ),
              if (cm != null) ...[
                const SectionTitle('Money for this cycle'),
                Wrap(spacing: 12, runSpacing: 12, children: [
                  StatCard(label: 'Billed to households', value: money(cm['billed'])),
                  StatCard(label: 'Collected', value: money(cm['collected'])),
                  StatCard(label: 'Owed to vendors', value: money(cm['vendor_due']), color: const Color(0xFFEDE7F6)),
                  StatCard(label: 'Paid to vendors', value: money(cm['vendor_paid']), color: const Color(0xFFEDE7F6)),
                  StatCard(label: 'Operator share', value: money(cm['operator_share']), color: const Color(0xFFFFF7E3)),
                  StatCard(label: 'Household savings', value: money(cm['household_saving']), color: const Color(0xFFE6F0FB)),
                ]),
              ],
            ]),
          );
        },
      );
}

// ======================= Past cycles =======================
class PastCyclesPage extends StatelessWidget {
  const PastCyclesPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
        load: () => db.from('cycle').select().order('number', ascending: false),
        builder: (context, cycles, reload) => AdminPage(
          title: 'All cycles',
          child: Column(children: [
            if (cycles.isEmpty) const Text('No cycles yet.'),
            for (final c in cycles)
              Card(
                child: ListTile(
                  title: Text('Cycle ${c['number']}'),
                  subtitle: Text('Opened ${when(c['opens_at'])} · Cut-off ${when(c['cutoff_at'])}'),
                  trailing: Pill(c['status']),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => Scaffold(appBar: AppBar(title: Text('Cycle ${c['number']}')), body: CycleDetail(cycleId: c['id'])),
                  )),
                ),
              ),
          ]),
        ),
      );
}

// ======================= Emails to send =======================
class NoticesPage extends StatelessWidget {
  const NoticesPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
        load: () => db.from('notice').select().order('created_at', ascending: false).limit(200),
        builder: (context, rows, reload) => AdminPage(
          title: 'Emails to send',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Each email opens in your own email app, ready to send. Mark it as sent afterwards.'),
            const SizedBox(height: 8),
            if (rows.isEmpty) const Text('Nothing here yet. Purchase order emails appear when POs are issued.'),
            for (final n in rows)
              Card(
                child: ExpansionTile(
                  title: Text(n['subject']),
                  subtitle: Text('To ${n['to_email']} · ${when(n['created_at'])}'),
                  trailing: Text(n['status'] == 'sent' ? 'Sent' : 'Not sent'),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  children: [
                    Align(alignment: Alignment.centerLeft, child: SelectableText(n['body'])),
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, children: [
                      FilledButton.icon(
                        icon: const Icon(Icons.send, size: 18),
                        label: const Text('Open in email app'),
                        onPressed: () => openEmail(n['to_email'], n['subject'], n['body']),
                      ),
                      if (n['status'] != 'sent')
                        OutlinedButton(
                          onPressed: () async {
                            if (await run(context, () => db.from('notice').update({'status': 'sent', 'sent_at': DateTime.now().toUtc().toIso8601String()}).eq('id', n['id']))) {
                              reload();
                            }
                          },
                          child: const Text('Mark as sent'),
                        ),
                    ]),
                  ],
                ),
              ),
          ]),
        ),
      );
}

// ======================= Households =======================
class HouseholdsPage extends StatefulWidget {
  const HouseholdsPage({super.key});
  @override
  State<HouseholdsPage> createState() => _HouseholdsPageState();
}

class _HouseholdsPageState extends State<HouseholdsPage> {
  String _q = '';

  Future<Map<String, dynamic>> _load() async {
    final hh = await db.from('household').select().order('code');
    final dep = await db.from('deposit').select('household_id, amount, kind');
    final inv = await db.from('member_invite').select('household_id, code').isFilter('used_at', null).not('household_id', 'is', null);
    final balance = <String, num>{};
    for (final d in dep) {
      final sign = d['kind'] == 'refunded' ? -1 : 1;
      balance[d['household_id']] = (balance[d['household_id']] ?? 0) + sign * asNum(d['amount']);
    }
    return {'hh': hh, 'balance': balance, 'codes': {for (final i in inv) i['household_id']: i['code']}};
  }

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: _load,
        builder: (context, d, reload) {
          final all = (d['hh'] as List).cast<Map<String, dynamic>>();
          final balance = d['balance'] as Map<String, num>;
          final codes = d['codes'] as Map;
          final q = _q.toLowerCase();
          final rows = all.where((h) => q.isEmpty || '${h['code']} ${h['flat_number']} ${h['person_in_charge']} ${h['email']}'.toLowerCase().contains(q)).toList();
          return AdminPage(
            title: 'Households (${all.length})',
            actions: [
              OutlinedButton.icon(onPressed: () => _import(reload), icon: const Icon(Icons.upload_file, size: 18), label: const Text('Import CSV')),
              FilledButton.icon(onPressed: () => _add(reload), icon: const Icon(Icons.add, size: 18), label: const Text('Add household')),
            ],
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search flat, name or email'),
                onChanged: (v) => setState(() => _q = v),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  showCheckboxColumn: false,
                  columns: const [
                    DataColumn(label: Text('ID')), DataColumn(label: Text('Flat')), DataColumn(label: Text('Person in charge')),
                    DataColumn(label: Text('Email')), DataColumn(label: Text('Status')), DataColumn(label: Text('Deposit held')),
                    DataColumn(label: Text('Invite code')),
                  ],
                  rows: [
                    for (final h in rows)
                      DataRow(
                        onSelectChanged: (_) => _detail(h, balance[h['id']] ?? 0, codes[h['id']], reload),
                        cells: [
                          DataCell(Text(h['code'])), DataCell(Text(h['flat_number'])), DataCell(Text(h['person_in_charge'])),
                          DataCell(Text(h['email'])), DataCell(Pill(h['status'])), DataCell(Text(money(balance[h['id']] ?? 0))),
                          DataCell(Text(codes[h['id']] ?? (h['status'] == 'invited' ? '-' : 'used'))),
                        ],
                      ),
                  ],
                ),
              ),
            ]),
          );
        },
      );

  Future<void> _add(VoidCallback reload) async {
    final v = await formDialog(context, title: 'Add household', fields: const [
      FieldSpec('code', 'Household ID', required: true, help: 'e.g. HH-001'),
      FieldSpec('flat', 'Flat number', required: true),
      FieldSpec('floor', 'Floor'),
      FieldSpec('person', 'Person in charge', required: true),
      FieldSpec('email', 'Email', required: true, email: true),
      FieldSpec('phone', 'Phone'),
    ]);
    if (v == null || !mounted) return;
    String? code;
    final ok = await run(context, () async {
      code = await db.rpc('admin_add_household', params: {
        'p_code': v['code'], 'p_flat': v['flat'], 'p_floor': v['floor'], 'p_person': v['person'], 'p_email': v['email'], 'p_phone': v['phone'],
      }) as String;
    });
    if (ok && mounted) {
      reload();
      await _showInvite(v['person']!, v['email']!, code!, 'household');
    }
  }

  Future<void> _import(VoidCallback reload) async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['csv']);
    if (files.isEmpty || !mounted) return;
    final recs = csvRecords(parseCsv(await files.first.readAsBytes()));
    String col(Map<String, String> r, List<String> names) {
      for (final n in names) {
        if ((r[n] ?? '').isNotEmpty) return r[n]!;
      }
      return '';
    }

    final parsed = [
      for (final r in recs)
        {
          'code': col(r, ['household id', 'id', 'code']),
          'flat': col(r, ['flat number', 'flat']),
          'floor': col(r, ['floor']),
          'person': col(r, ['person in charge', 'person in charge (fictional)', 'name']),
          'email': col(r, ['email', 'email address']),
          'phone': col(r, ['phone', 'mobile']),
        }
    ];
    final problems = <String>[];
    for (var i = 0; i < parsed.length; i++) {
      final p = parsed[i];
      final missing = ['code', 'flat', 'person', 'email'].where((k) => p[k]!.isEmpty).toList();
      if (missing.isNotEmpty) problems.add('Row ${i + 2}: missing ${missing.join(', ')}');
    }
    if (!mounted) return;
    final go = await confirm(
      context,
      'Import ${parsed.length} households?',
      problems.isEmpty
          ? 'Expected columns: Household ID, Flat number, Floor, Person in charge, Email, Phone. Each household gets its own invite code.'
          : 'These rows will be skipped:\n${problems.take(15).join('\n')}${problems.length > 15 ? '\n...and ${problems.length - 15} more' : ''}',
      ok: 'Import',
    );
    if (!go || !mounted) return;
    var added = 0;
    final failed = <String>[];
    for (final p in parsed) {
      if (['code', 'flat', 'person', 'email'].any((k) => p[k]!.isEmpty)) continue;
      try {
        await db.rpc('admin_add_household', params: {
          'p_code': p['code'], 'p_flat': p['flat'], 'p_floor': p['floor'], 'p_person': p['person'], 'p_email': p['email'], 'p_phone': p['phone'],
        });
        added++;
      } catch (e) {
        failed.add('${p['code']}: ${errorText(e)}');
      }
    }
    reload();
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Added $added households'),
        content: SingleChildScrollView(child: Text(failed.isEmpty ? 'All rows imported.' : 'Not imported:\n${failed.join('\n')}')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  }

  Future<void> _showInvite(String name, String email, String code, String role) => showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Invite code'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Give this code to $name ($email). It works once, only with this email.'),
            const SizedBox(height: 12),
            SelectableText(code, style: const TextStyle(fontSize: 28, letterSpacing: 4, fontWeight: FontWeight.w600)),
          ]),
          actions: [
            TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: code)), child: const Text('Copy')),
            TextButton(onPressed: () => openEmail(email, 'Your invite to the community ordering portal', inviteBody(name, code, role)), child: const Text('Email it')),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ),
      );

  Future<void> _detail(Map<String, dynamic> h, num deposit, String? code, VoidCallback reload) async {
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${h['code']} · Flat ${h['flat_number']}'),
        content: SizedBox(
          width: 460,
          child: Loader<List<Map<String, dynamic>>>(
            load: () => db.from('deposit').select().eq('household_id', h['id']).order('recorded_at'),
            builder: (context, deps, reloadDeps) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${h['person_in_charge']} · ${h['email']}${h['phone'] != null ? ' · ${h['phone']}' : ''}'),
              const SizedBox(height: 6),
              Row(children: [const Text('Status: '), Pill(h['status'])]),
              if (code != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Open invite code: $code')),
              const SectionTitle('Deposit'),
              if (deps.isEmpty) const Text('No deposit recorded.'),
              for (final dp in deps) Text('${when(dp['recorded_at'])}: ${dp['kind']} ${money(dp['amount'])}${dp['reference'] != null ? ' (ref ${dp['reference']})' : ''}'),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () async {
            final v = await formDialog(ctx, title: 'Record deposit', fields: const [
              FieldSpec('amount', 'Amount (Rs)', required: true, number: true, initial: '3000'),
              FieldSpec('kind', 'Type: received, refunded or adjusted', required: true, initial: 'received'),
              FieldSpec('method', 'Method (UPI, cash, bank)'),
              FieldSpec('reference', 'Reference'),
            ]);
            if (v == null || !ctx.mounted) return;
            if (!['received', 'refunded', 'adjusted'].contains(v['kind'])) {
              toast(ctx, 'Type must be received, refunded or adjusted', error: true);
              return;
            }
            if (await run(ctx, () => db.from('deposit').insert({
                  'household_id': h['id'], 'amount': num.parse(v['amount']!), 'kind': v['kind'], 'method': v['method'], 'reference': v['reference'],
                }), done: 'Deposit recorded')) {
              if (ctx.mounted) Navigator.pop(ctx);
              reload();
            }
          }, child: const Text('Record deposit')),
          TextButton(onPressed: () async {
            final v = await formDialog(ctx, title: 'Edit household', fields: [
              FieldSpec('person', 'Person in charge', required: true, initial: h['person_in_charge']),
              FieldSpec('phone', 'Phone', initial: h['phone']),
              FieldSpec('floor', 'Floor', initial: h['floor']),
              FieldSpec('email', 'Email', required: true, email: true, initial: h['email'], help: 'Changing the email needs a new invite code'),
            ]);
            if (v == null || !ctx.mounted) return;
            final ok = await run(ctx, () async {
              await db.from('household').update({'person_in_charge': v['person'], 'phone': v['phone'], 'floor': v['floor'], 'email': v['email']!.toLowerCase()}).eq('id', h['id']);
              if (v['email']!.toLowerCase() != h['email'] && h['status'] == 'invited') {
                await db.rpc('admin_reissue_invite', params: {'p_household': h['id'], 'p_vendor': null});
              }
            }, done: 'Saved');
            if (ok && ctx.mounted) Navigator.pop(ctx);
            reload();
          }, child: const Text('Edit')),
          if (h['status'] == 'invited')
            TextButton(onPressed: () async {
              String? c;
              if (await run(ctx, () async => c = await db.rpc('admin_reissue_invite', params: {'p_household': h['id'], 'p_vendor': null}) as String)) {
                if (ctx.mounted) Navigator.pop(ctx);
                reload();
                await _showInvite(h['person_in_charge'], h['email'], c!, 'household');
              }
            }, child: const Text('New invite code')),
          if (h['status'] == 'invited' && code != null)
            TextButton(onPressed: () => _showInvite(h['person_in_charge'], h['email'], code, 'household'), child: const Text('Show invite')),
          TextButton(onPressed: () async {
            final next = h['status'] == 'suspended' ? 'active' : 'suspended';
            if (await run(ctx, () => db.from('household').update({'status': next}).eq('id', h['id']), done: 'Household is now $next')) {
              if (ctx.mounted) Navigator.pop(ctx);
              reload();
            }
          }, child: Text(h['status'] == 'suspended' ? 'Reactivate' : 'Suspend')),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }
}

// ======================= Vendors =======================
class VendorsPage extends StatefulWidget {
  const VendorsPage({super.key});
  @override
  State<VendorsPage> createState() => _VendorsPageState();
}

class _VendorsPageState extends State<VendorsPage> {
  Future<Map<String, dynamic>> _load() async => {
        'vendors': await db.from('vendor').select().order('code'),
        'cats': await db.from('category').select().order('name'),
        'vc': await db.from('vendor_category').select(),
        'codes': {
          for (final i in await db.from('member_invite').select('vendor_id, code').isFilter('used_at', null).not('vendor_id', 'is', null))
            i['vendor_id']: i['code']
        },
      };

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: _load,
        builder: (context, d, reload) {
          final vendors = (d['vendors'] as List).cast<Map<String, dynamic>>();
          final cats = (d['cats'] as List).cast<Map<String, dynamic>>();
          final vc = (d['vc'] as List).cast<Map<String, dynamic>>();
          final codes = d['codes'] as Map;
          String catNames(String vid) => vc
              .where((x) => x['vendor_id'] == vid)
              .map((x) => '${cats.firstWhere((c) => c['id'] == x['category_id'], orElse: () => {'name': '?'})['name']}${x['priority'] == 2 ? ' (backup)' : ''}')
              .join(', ');
          return AdminPage(
            title: 'Vendors (${vendors.length})',
            actions: [FilledButton.icon(onPressed: () => _add(reload), icon: const Icon(Icons.add, size: 18), label: const Text('Add vendor'))],
            child: Column(children: [
              if (vendors.isEmpty) const Text('No vendors yet.'),
              for (final v in vendors)
                Card(
                  child: ListTile(
                    title: Text('${v['code']} · ${v['name']}'),
                    subtitle: Text([
                      v['email'],
                      if (v['phone'] != null) v['phone'],
                      catNames(v['id']).isEmpty ? 'No categories assigned' : catNames(v['id']),
                      if (codes[v['id']] != null) 'Invite code ${codes[v['id']]}',
                    ].join(' · ')),
                    trailing: Pill(v['status']),
                    onTap: () => _detail(v, cats, vc, codes[v['id']], reload),
                  ),
                ),
            ]),
          );
        },
      );

  Future<void> _add(VoidCallback reload) async {
    final v = await formDialog(context, title: 'Add vendor', fields: const [
      FieldSpec('code', 'Vendor code', required: true, help: 'e.g. GHI - 01'),
      FieldSpec('name', 'Business name', required: true),
      FieldSpec('contact', 'Contact person'),
      FieldSpec('email', 'Email (POs are sent here)', required: true, email: true),
      FieldSpec('phone', 'Phone'),
      FieldSpec('gstin', 'GSTIN'),
      FieldSpec('payout', 'UPI ID or bank details for payments'),
    ]);
    if (v == null || !mounted) return;
    String? code;
    final ok = await run(context, () async {
      code = await db.rpc('admin_add_vendor', params: {
        'p_code': v['code'], 'p_name': v['name'], 'p_contact': v['contact'], 'p_email': v['email'], 'p_phone': v['phone'],
        'p_gstin': v['gstin'], 'p_payout': v['payout'],
      }) as String;
    });
    if (ok && mounted) {
      reload();
      await _invite(v['contact']!.isEmpty ? v['name']! : v['contact']!, v['email']!, code!);
    }
  }

  Future<void> _invite(String name, String email, String code) => showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Vendor invite code'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Send this code to $email. It works once, only with this email.'),
            const SizedBox(height: 12),
            SelectableText(code, style: const TextStyle(fontSize: 28, letterSpacing: 4, fontWeight: FontWeight.w600)),
          ]),
          actions: [
            TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: code)), child: const Text('Copy')),
            TextButton(onPressed: () => openEmail(email, 'Your vendor login for the community ordering portal', inviteBody(name, code, 'vendor')), child: const Text('Email it')),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ),
      );

  Future<void> _detail(Map<String, dynamic> v, List<Map<String, dynamic>> cats, List<Map<String, dynamic>> vc, String? code, VoidCallback reload) async {
    final sel = <String, int>{for (final x in vc.where((x) => x['vendor_id'] == v['id'])) x['category_id']: x['priority']};
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text('${v['code']} · ${v['name']}'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([v['contact_name'], v['email'], v['phone'], if (v['gstin'] != null) 'GSTIN ${v['gstin']}'].whereType<String>().join(' · ')),
                if (v['payout_details'] != null) Text('Payments to: ${v['payout_details']}'),
                const SectionTitle('Categories served'),
                for (final c in cats)
                  Row(children: [
                    Expanded(child: Text(c['name'])),
                    DropdownButton<int>(
                      value: sel[c['id']] ?? 0,
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('No')),
                        DropdownMenuItem(value: 1, child: Text('Primary')),
                        DropdownMenuItem(value: 2, child: Text('Backup')),
                      ],
                      onChanged: (p) => setSt(() => p == 0 ? sel.remove(c['id']) : sel[c['id']] = p!),
                    ),
                  ]),
              ]),
            ),
          ),
          actions: [
            if (v['status'] == 'invited')
              TextButton(onPressed: () async {
                String? c;
                if (await run(ctx, () async => c = await db.rpc('admin_reissue_invite', params: {'p_household': null, 'p_vendor': v['id']}) as String)) {
                  if (ctx.mounted) Navigator.pop(ctx);
                  reload();
                  await _invite(v['contact_name'] ?? v['name'], v['email'], c!);
                }
              }, child: const Text('New invite code')),
            if (code != null) TextButton(onPressed: () => _invite(v['contact_name'] ?? v['name'], v['email'], code), child: const Text('Show invite')),
            TextButton(onPressed: () async {
              final e = await formDialog(ctx, title: 'Edit vendor', fields: [
                FieldSpec('name', 'Business name', required: true, initial: v['name']),
                FieldSpec('contact', 'Contact person', initial: v['contact_name']),
                FieldSpec('email', 'Email', required: true, email: true, initial: v['email']),
                FieldSpec('phone', 'Phone', initial: v['phone']),
                FieldSpec('gstin', 'GSTIN', initial: v['gstin']),
                FieldSpec('payout', 'UPI ID or bank details', initial: v['payout_details']),
              ]);
              if (e == null || !ctx.mounted) return;
              if (await run(ctx, () => db.from('vendor').update({
                    'name': e['name'], 'contact_name': e['contact'], 'email': e['email']!.toLowerCase(), 'phone': e['phone'], 'gstin': e['gstin'], 'payout_details': e['payout'],
                  }).eq('id', v['id']), done: 'Saved')) {
                if (ctx.mounted) Navigator.pop(ctx);
                reload();
              }
            }, child: const Text('Edit')),
            TextButton(onPressed: () async {
              final next = v['status'] == 'suspended' ? 'active' : 'suspended';
              if (await run(ctx, () => db.from('vendor').update({'status': next}).eq('id', v['id']), done: 'Vendor is now $next')) {
                if (ctx.mounted) Navigator.pop(ctx);
                reload();
              }
            }, child: Text(v['status'] == 'suspended' ? 'Reactivate' : 'Suspend')),
            FilledButton(onPressed: () async {
              if (await run(ctx, () async {
                await db.from('vendor_category').delete().eq('vendor_id', v['id']);
                if (sel.isNotEmpty) {
                  await db.from('vendor_category').insert([for (final e in sel.entries) {'vendor_id': v['id'], 'category_id': e.key, 'priority': e.value}]);
                }
              }, done: 'Categories saved')) {
                if (ctx.mounted) Navigator.pop(ctx);
                reload();
              }
            }, child: const Text('Save categories')),
          ],
        ),
      ),
    );
  }
}

// ======================= Products (all vendors, read and switch off) =======================
class AdminProductsPage extends StatelessWidget {
  const AdminProductsPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
        load: () => db.from('product').select('*, vendor(code), category(name), slab_price(min_qty, max_qty, unit_price)').order('name'),
        builder: (context, rows, reload) => AdminPage(
          title: 'Products (${rows.length})',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Vendors load their own products and slab prices. You can switch a product off here.'),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(columns: const [
                DataColumn(label: Text('Vendor')), DataColumn(label: Text('Category')), DataColumn(label: Text('Product')),
                DataColumn(label: Text('Pack')), DataColumn(label: Text('MRP')), DataColumn(label: Text('Stock')),
                DataColumn(label: Text('Slabs (units: price)')), DataColumn(label: Text('Available')),
              ], rows: [
                for (final p in rows)
                  DataRow(cells: [
                    DataCell(Text(p['vendor']?['code'] ?? '')), DataCell(Text(p['category']?['name'] ?? '')), DataCell(Text(p['name'])),
                    DataCell(Text(p['pack'])), DataCell(Text(money(p['mrp']))), DataCell(Text('${p['stock'] ?? '-'}')),
                    DataCell(Text(((p['slab_price'] as List)..sort((a, b) => (a['min_qty'] as int).compareTo(b['min_qty'] as int)))
                        .map((s) => '${s['min_qty']}${s['max_qty'] == null ? '+' : '-${s['max_qty']}'}: ${money(s['unit_price'])}')
                        .join('  '))),
                    DataCell(Switch(
                      value: p['active'] == true,
                      onChanged: (on) async {
                        if (await run(context, () => db.from('product').update({'active': on}).eq('id', p['id']))) reload();
                      },
                    )),
                  ]),
              ]),
            ),
          ]),
        ),
      );
}

// ======================= Categories =======================
class CategoriesPage extends StatelessWidget {
  const CategoriesPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Map<String, dynamic>>>(
        load: () => db.from('category').select().order('name'),
        builder: (context, rows, reload) => AdminPage(
          title: 'Categories',
          actions: [
            FilledButton.icon(
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add category'),
              onPressed: () async {
                final v = await formDialog(context, title: 'Add category', fields: const [FieldSpec('name', 'Name', required: true)]);
                if (v == null || !context.mounted) return;
                final community = (await db.rpc('my_community') as List).first['id'];
                if (context.mounted && await run(context, () => db.from('category').insert({'community_id': community, 'name': v['name']}))) reload();
              },
            ),
          ],
          child: Column(children: [
            for (final c in rows)
              Card(
                child: ListTile(
                  title: Text(c['name']),
                  trailing: IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () async {
                      final v = await formDialog(context, title: 'Rename category', fields: [FieldSpec('name', 'Name', required: true, initial: c['name'])]);
                      if (v == null || !context.mounted) return;
                      if (await run(context, () => db.from('category').update({'name': v['name']}).eq('id', c['id']))) reload();
                    },
                  ),
                ),
              ),
          ]),
        ),
      );
}

// ======================= Settings =======================
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: () async => (await db.from('community').select().single()),
        builder: (context, c, reload) => AdminPage(
          title: 'Settings',
          actions: [
            FilledButton.icon(
              icon: const Icon(Icons.edit, size: 18),
              label: const Text('Edit'),
              onPressed: () async {
                final v = await formDialog(context, title: 'Community settings', fields: [
                  FieldSpec('name', 'Community name', required: true, initial: c['name']),
                  FieldSpec('cycle_type', 'Cycle type: weekly or monthly', required: true, initial: c['cycle_type']),
                  FieldSpec('share', 'Operator share (% of saving, hidden from households)', required: true, number: true, initial: '${c['operator_share_pct']}'),
                  FieldSpec('deposit', 'Security deposit (Rs)', required: true, number: true, initial: '${c['deposit_amount']}'),
                  FieldSpec('near', 'Near-slab alert (% of next slab)', required: true, number: true, initial: '${c['near_slab_threshold_pct']}'),
                  FieldSpec('reply', 'Reply-to email for notices', email: true, initial: c['reply_to_email']),
                ]);
                if (v == null || !context.mounted) return;
                if (!['weekly', 'monthly'].contains(v['cycle_type'])) {
                  toast(context, 'Cycle type must be weekly or monthly', error: true);
                  return;
                }
                if (await run(context, () => db.from('community').update({
                      'name': v['name'], 'cycle_type': v['cycle_type'], 'operator_share_pct': num.parse(v['share']!),
                      'deposit_amount': num.parse(v['deposit']!), 'near_slab_threshold_pct': num.parse(v['near']!),
                      'reply_to_email': v['reply']!.isEmpty ? null : v['reply'],
                    }).eq('id', c['id']), done: 'Settings saved')) {
                  reload();
                }
              },
            ),
          ],
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final e in {
                  'Community': c['name'],
                  'Cycle type': c['cycle_type'],
                  'Operator share': '${c['operator_share_pct']}% of saving (hidden from households)',
                  'Security deposit': money(c['deposit_amount']),
                  'Near-slab alert': '${c['near_slab_threshold_pct']}% of next slab',
                  'Reply-to email': c['reply_to_email'] ?? '-',
                }.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [SizedBox(width: 180, child: Text(e.key, style: const TextStyle(color: Colors.black54))), Expanded(child: Text('${e.value}'))]),
                  ),
              ]),
            ),
          ),
        ),
      );
}

// ======================= Managers =======================
class ManagersPage extends StatelessWidget {
  const ManagersPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        load: () async => {
          'profiles': await db.from('profile').select().order('role').order('email'),
          'invites': await db.from('member_invite').select().eq('role', 'admin').isFilter('used_at', null),
        },
        builder: (context, d, reload) {
          final profiles = (d['profiles'] as List).cast<Map<String, dynamic>>();
          final invites = (d['invites'] as List).cast<Map<String, dynamic>>();
          final me = db.auth.currentUser?.id;
          return AdminPage(
            title: 'Managers and logins',
            actions: [
              FilledButton.icon(
                icon: const Icon(Icons.person_add_alt, size: 18),
                label: const Text('Add manager'),
                onPressed: () async {
                  final v = await formDialog(context, title: 'Invite another manager', fields: const [FieldSpec('email', 'Email', required: true, email: true)]);
                  if (v == null || !context.mounted) return;
                  String? code;
                  if (await run(context, () async => code = await db.rpc('admin_add_manager', params: {'p_email': v['email']}) as String)) {
                    reload();
                    if (context.mounted) toast(context, 'Invite code for ${v['email']}: $code');
                  }
                },
              ),
            ],
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (invites.isNotEmpty) ...[
                const SectionTitle('Manager invites not yet used'),
                for (final i in invites) Text('${i['email']}: code ${i['code']}'),
              ],
              const SectionTitle('All logins'),
              for (final p in profiles)
                Card(
                  child: ListTile(
                    title: Text(p['email']),
                    subtitle: Text('${p['role']}${p['full_name'] != null ? ' · ${p['full_name']}' : ''}'),
                    trailing: p['user_id'] == me
                        ? const Text('You')
                        : Switch(
                            value: p['active'] == true,
                            onChanged: (on) async {
                              if (await run(context, () => db.from('profile').update({'active': on}).eq('user_id', p['user_id']), done: on ? 'Login enabled' : 'Login disabled')) {
                                reload();
                              }
                            },
                          ),
                  ),
                ),
            ]),
          );
        },
      );
}
