import 'package:material_ui/material_ui.dart';

import 'common/common.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _activate = false;
  bool _busy = false;
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _form = GlobalKey<FormState>();

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    await run(context, () async {
      if (_activate) {
        final r = await db.auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
          data: {
            'invite_code': _code.text.trim().toUpperCase(),
            'full_name': _name.text.trim(),
          },
        );
        if (r.session == null) {
          throw 'Account created. Email confirmation is switched on in Supabase, so this login cannot be used until it is switched off.';
        }
      } else {
        await db.auth.signInWithPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      height: 56,
                      width: 56,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFFDDF3E8),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Icon(
                        Icons.shopping_basket_outlined,
                        color: Color(0xFF2E7D6B),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Community Bulk Ordering',
                    style: t.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _activate
                        ? 'Activate your account with the invite code from your manager.'
                        : 'Sign in to continue.',
                    style: t.bodyMedium?.copyWith(color: Colors.black54),
                  ),
                  const SizedBox(height: 24),
                  TextFormField(
                    controller: _email,
                    decoration: const InputDecoration(labelText: 'Email'),
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    validator: (v) =>
                        (v ?? '').contains('@') ? null : 'Enter your email',
                  ),
                  if (_activate) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _code,
                      decoration: const InputDecoration(
                        labelText: 'Invite code',
                        helperText: '8 characters, from your manager',
                      ),
                      textCapitalization: TextCapitalization.characters,
                      validator: (v) => (v ?? '').trim().length == 8
                          ? null
                          : 'Enter the 8-character code',
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _name,
                      decoration: const InputDecoration(labelText: 'Your name'),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _password,
                    decoration: InputDecoration(
                      labelText: _activate
                          ? 'Choose a password (8+ characters)'
                          : 'Password',
                    ),
                    obscureText: true,
                    validator: (v) => (v ?? '').length >= (_activate ? 8 : 1)
                        ? null
                        : (_activate
                              ? 'At least 8 characters'
                              : 'Enter your password'),
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: Text(_activate ? 'Activate account' : 'Sign in'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => setState(() => _activate = !_activate),
                    child: Text(
                      _activate
                          ? 'I already have an account'
                          : 'First time here? Activate your account',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
