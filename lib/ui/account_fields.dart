// WHAT: Eingabe eines WebDAV-Zugangs (Adresse, Benutzer, Passwort): Einrichtung, Server-Umzug, Links.
// WHY: eine Stelle: dieselben Felder und Prüfregeln an drei Bildschirmen (Constitution: DRY).

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';

/// Hält die drei Eingaben.  Der Besitzer ruft [dispose].
class AccountInput {
  AccountInput({required Uri url, String user = '', String password = ''})
    : url = TextEditingController(text: url.toString()),
      user = TextEditingController(text: user),
      password = TextEditingController(text: password);

  final TextEditingController url;
  final TextEditingController user;
  final TextEditingController password;

  WebDavAccount get account => WebDavAccount(
    baseUrl: Uri.parse(url.text.trim()),
    user: user.text.trim(),
    password: password.text,
  );

  void dispose() {
    url.dispose();
    user.dispose();
    password.dispose();
  }
}

String? requiredField(Strings s, String? value) =>
    value == null || value.trim().isEmpty ? s.fieldRequired : null;

String? httpsUrl(Strings s, String? value) {
  final Uri? uri = Uri.tryParse(value?.trim() ?? '');
  return uri != null && uri.isScheme('https') && uri.host.isNotEmpty && uri.userInfo.isEmpty
      ? null
      : s.urlInvalid;
}

/// Die drei Felder mit Prüfung; braucht ein umgebendes `Form`.
class AccountFields extends StatelessWidget {
  const AccountFields({required this.input, this.passwordHint, super.key});

  final AccountInput input;
  final String? passwordHint;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    return Column(
      children: <Widget>[
        TextFormField(
          controller: input.url,
          decoration: InputDecoration(labelText: s.davUrl),
          keyboardType: TextInputType.url,
          autocorrect: false,
          validator: (String? v) => httpsUrl(s, v),
        ),
        TextFormField(
          controller: input.user,
          decoration: InputDecoration(labelText: s.davUser),
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          validator: (String? v) => requiredField(s, v),
        ),
        TextFormField(
          controller: input.password,
          decoration: InputDecoration(
            labelText: s.davPassword,
            helperText: passwordHint ?? s.davPasswordHint,
            helperMaxLines: 2,
          ),
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          validator: (String? v) => requiredField(s, v),
        ),
      ],
    );
  }
}
