import 'dart:convert';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseClient get db => Supabase.instance.client;

final _money = NumberFormat.currency(locale: 'en_IN', symbol: 'Rs ', decimalDigits: 2);
String money(dynamic v) => v == null ? '-' : _money.format(num.parse(v.toString()));
num asNum(dynamic v) => v == null ? 0 : num.parse(v.toString());

final _dt = DateFormat('EEE d MMM yyyy, h:mm a');
String when(dynamic iso) => iso == null ? '-' : _dt.format(DateTime.parse(iso.toString()).toLocal());

String errorText(Object e) {
  if (e is PostgrestException) return e.message;
  if (e is AuthException) {
    if (e.message.contains('Database error saving new user')) {
      return 'This email and invite code do not match an open invite. Check both with your manager.';
    }
    return e.message;
  }
  return e.toString();
}

void toast(BuildContext context, String msg, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(msg),
    backgroundColor: error ? const Color(0xFFB3261E) : null,
  ));
}

/// Runs an action, shows its error as a message, and returns true on success.
Future<bool> run(BuildContext context, Future<void> Function() action, {String? done}) async {
  try {
    await action();
    if (context.mounted && done != null) toast(context, done);
    return true;
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
    return false;
  }
}

/// Loads data and rebuilds; call reload() after changes.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload) builder;
  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _f = widget.load();
  void _reload() => setState(() => _f = widget.load());
  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: _f,
        builder: (context, s) {
          if (s.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(errorText(s.error!), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _reload, child: const Text('Try again')),
                ]),
              ),
            );
          }
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          return widget.builder(context, s.data as T, _reload);
        },
      );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
          if (trailing != null) trailing!,
        ]),
      );
}

class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.label, required this.value, this.color});
  final String label;
  final String value;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
        width: 220,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color ?? const Color(0xFFEFF7F4),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          Text(value, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
        ]),
      );
}

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key});
  final String text;
  static const _colors = {
    'active': Color(0xFFDDF3E8), 'paid': Color(0xFFDDF3E8), 'accepted': Color(0xFFDDF3E8), 'closed': Color(0xFFE8E8EE),
    'invited': Color(0xFFFFF3D6), 'due': Color(0xFFFFF3D6), 'open': Color(0xFFDCEBFA), 'issued': Color(0xFFDCEBFA),
    'suspended': Color(0xFFFBE1E1), 'cancelled': Color(0xFFFBE1E1), 'left': Color(0xFFE8E8EE),
  };
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: _colors[text] ?? const Color(0xFFEDE7F6), borderRadius: BorderRadius.circular(20)),
        child: Text(text.replaceAll('_', ' '), style: const TextStyle(fontSize: 12)),
      );
}

/// Simple form dialog: returns the entered values or null.
Future<Map<String, String>?> formDialog(BuildContext context,
    {required String title, required List<FieldSpec> fields, String ok = 'Save'}) {
  final ctrls = {for (final f in fields) f.key: TextEditingController(text: f.initial ?? '')};
  final formKey = GlobalKey<FormState>();
  return showDialog<Map<String, String>>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final f in fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextFormField(
                    controller: ctrls[f.key],
                    decoration: InputDecoration(labelText: f.label + (f.required ? ' *' : ''), helperText: f.help),
                    keyboardType: f.number ? const TextInputType.numberWithOptions(decimal: true) : null,
                    maxLines: f.multiline ? 4 : 1,
                    validator: (v) {
                      final t = (v ?? '').trim();
                      if (f.required && t.isEmpty) return 'Required';
                      if (t.isNotEmpty && f.number && num.tryParse(t) == null) return 'Enter a number';
                      if (t.isNotEmpty && f.email && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(t)) return 'Enter a valid email';
                      return null;
                    },
                  ),
                ),
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (formKey.currentState!.validate()) {
              Navigator.pop(ctx, {for (final e in ctrls.entries) e.key: e.value.text.trim()});
            }
          },
          child: Text(ok),
        ),
      ],
    ),
  );
}

class FieldSpec {
  const FieldSpec(this.key, this.label,
      {this.initial, this.required = false, this.number = false, this.email = false, this.multiline = false, this.help});
  final String key, label;
  final String? initial, help;
  final bool required, number, email, multiline;
}

Future<bool> confirm(BuildContext context, String title, String body, {String ok = 'Continue'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}

/// Minimal CSV reader (handles quoted fields, commas and new lines inside quotes).
List<List<String>> parseCsv(Uint8List bytes) {
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.startsWith('﻿')) text = text.substring(1);
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      inQuotes = true;
    } else if (ch == ',') {
      row.add(cell.toString().trim());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString().trim());
      cell.clear();
      if (row.any((c) => c.isNotEmpty)) rows.add(row);
      row = <String>[];
    } else {
      cell.write(ch);
    }
  }
  row.add(cell.toString().trim());
  if (row.any((c) => c.isNotEmpty)) rows.add(row);
  return rows;
}

/// Maps CSV rows to header names (case-insensitive).
List<Map<String, String>> csvRecords(List<List<String>> rows) {
  if (rows.isEmpty) return [];
  final header = rows.first.map((h) => h.toLowerCase().trim()).toList();
  return [
    for (final r in rows.skip(1))
      {for (var i = 0; i < header.length; i++) header[i]: i < r.length ? r[i] : ''}
  ];
}

Future<DateTime?> pickDateTime(BuildContext context, {DateTime? initial}) async {
  final now = DateTime.now();
  final start = initial ?? now.add(const Duration(days: 3));
  final d = await showDatePicker(context: context, initialDate: start, firstDate: now, lastDate: now.add(const Duration(days: 120)));
  if (d == null || !context.mounted) return null;
  final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(start));
  if (t == null) return null;
  return DateTime(d.year, d.month, d.day, t.hour, t.minute);
}
