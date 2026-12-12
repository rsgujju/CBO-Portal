import 'package:material_ui/material_ui.dart';

import '../common/common.dart';
import 'admin_pages.dart';
import 'cycle_page.dart';

class AdminShell extends StatefulWidget {
  const AdminShell({super.key, required this.profile});
  final Map<String, dynamic> profile;
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _Dest {
  const _Dest(this.label, this.icon, this.group, this.page);
  final String label;
  final IconData icon;
  final String group;
  final Widget Function() page;
}

class _AdminShellState extends State<AdminShell> {
  int _i = 0;
  late final List<_Dest> _dests = [
    _Dest('Dashboard', Icons.space_dashboard_outlined, 'Operations', () => const AdminDashboard()),
    _Dest('Current cycle', Icons.autorenew, 'Operations', () => const CyclePage()),
    _Dest('Past cycles', Icons.history, 'Operations', () => const PastCyclesPage()),
    _Dest('Emails to send', Icons.mail_outline, 'Operations', () => const NoticesPage()),
    _Dest('Households', Icons.home_outlined, 'Admin', () => const HouseholdsPage()),
    _Dest('Vendors', Icons.storefront_outlined, 'Admin', () => const VendorsPage()),
    _Dest('Products', Icons.inventory_2_outlined, 'Admin', () => const AdminProductsPage()),
    _Dest('Categories', Icons.category_outlined, 'Admin', () => const CategoriesPage()),
    _Dest('Settings', Icons.tune, 'Admin', () => const SettingsPage()),
    _Dest('Managers', Icons.admin_panel_settings_outlined, 'Admin', () => const ManagersPage()),
  ];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final menu = ListView(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
          child: Text('Manager portal', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(widget.profile['email'] ?? '', style: Theme.of(context).textTheme.bodySmall),
        ),
        for (final group in ['Operations', 'Admin']) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
            child: Text(group.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.black45, letterSpacing: 1)),
          ),
          for (var k = 0; k < _dests.length; k++)
            if (_dests[k].group == group)
              ListTile(
                dense: true,
                leading: Icon(_dests[k].icon, size: 20),
                title: Text(_dests[k].label),
                selected: _i == k,
                selectedTileColor: const Color(0xFFEFF7F4),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                onTap: () {
                  setState(() => _i = k);
                  if (!wide) Navigator.of(context).maybePop();
                },
              ),
        ],
        const SizedBox(height: 12),
        ListTile(dense: true, leading: const Icon(Icons.logout, size: 20), title: const Text('Sign out'), onTap: () => db.auth.signOut()),
      ],
    );
    final body = KeyedSubtree(key: ValueKey(_i), child: _dests[_i].page());
    if (wide) {
      return Scaffold(
        body: Row(children: [
          SizedBox(width: 250, child: Material(color: const Color(0xFFFAFCFB), child: Padding(padding: const EdgeInsets.all(8), child: menu))),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(_dests[_i].label)),
      drawer: Drawer(backgroundColor: Colors.white, child: menu),
      body: body,
    );
  }
}

/// Standard page frame with title and optional actions.
class AdminPage extends StatelessWidget {
  const AdminPage({super.key, required this.title, required this.child, this.actions = const []});
  final String title;
  final Widget child;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(children: [
            Expanded(child: Text(title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600))),
            ...actions.map((a) => Padding(padding: const EdgeInsets.only(left: 8), child: a)),
          ]),
          const SizedBox(height: 12),
          child,
        ],
      );
}
