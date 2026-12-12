import 'package:url_launcher/url_launcher.dart';

import '../config.dart';

/// Opens the manager's own email app with a ready message (no email service needed for the pilot).
Future<bool> openEmail(String to, String subject, String body) {
  final uri = Uri(scheme: 'mailto', path: to, query: _encode({'subject': subject, 'body': body}));
  return launchUrl(uri);
}

String _encode(Map<String, String> p) =>
    p.entries.map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}').join('&');

String inviteBody(String name, String code, String role) {
  final link = appWebUrl.isEmpty ? 'the CBO Portal app' : appWebUrl;
  return 'Dear $name,\n\n'
      'You have been added to our community bulk-ordering portal as a $role.\n\n'
      'To activate your account, open $link, choose "First time here? Activate your account", '
      'and enter this email address with the invite code below, then choose a password.\n\n'
      'Invite code: $code\n\n'
      'Please do not share this code.\n';
}
