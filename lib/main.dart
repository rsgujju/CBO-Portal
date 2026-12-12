import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin/admin_shell.dart';
import 'common/common.dart';
import 'config.dart';
import 'household/household_shell.dart';
import 'login.dart';
import 'vendor/vendor_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: supabaseUrl, publishableKey: supabasePublishableKey);
  runApp(const CboApp());
}

class CboApp extends StatelessWidget {
  const CboApp({super.key});
  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF5BAE9A); // soft teal
    final scheme = ColorScheme.fromSeed(seedColor: seed, surface: Colors.white);
    return MaterialApp(
      title: 'CBO Portal',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: Colors.white,
        appBarTheme: const AppBarTheme(backgroundColor: Colors.white, surfaceTintColor: Colors.white, elevation: 0),
        cardTheme: CardThemeData(
          color: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Color(0xFFE6ECEA))),
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          isDense: true,
        ),
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final StreamSubscription<AuthState> _sub;
  Session? _session = db.auth.currentSession;

  @override
  void initState() {
    super.initState();
    _sub = db.auth.onAuthStateChange.listen((s) => setState(() => _session = s.session));
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_session == null) return const LoginScreen();
    return Loader<Map<String, dynamic>?>(
      key: ValueKey(_session!.user.id),
      load: () => db.from('profile').select().eq('user_id', _session!.user.id).maybeSingle(),
      builder: (context, profile, _) {
        if (profile == null || profile['active'] != true) return const NoAccessScreen();
        switch (profile['role']) {
          case 'admin':
            return AdminShell(profile: profile);
          case 'vendor':
            return VendorShell(profile: profile);
          case 'household':
            return HouseholdShell(profile: profile);
        }
        return const NoAccessScreen();
      },
    );
  }
}

class NoAccessScreen extends StatelessWidget {
  const NoAccessScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('This login has no access yet. Please contact your community manager.'),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: () => db.auth.signOut(), child: const Text('Sign out')),
          ]),
        ),
      );
}
