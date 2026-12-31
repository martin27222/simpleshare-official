// WHAT: UX W1 (keine menschliche Stimme) über alle Texte: App (`strings.dart` + `strings/`) und Browser-Seiten.
// Prüft die Textbausteine im Quelltext, damit auch Texte mit Parametern ohne Aufruf erfasst sind.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Dateien mit Texten, die Menschen lesen (README.md § Rules: Texte nur aus `strings.dart` und
/// seinen Teilen in `lib/l10n/strings/`).  WHY Ordner auflisten: eine neue Themen-Datei fällt sonst
/// still aus der Prüfung.
List<String> _textFiles() {
  final List<String> parts = <String>[
    for (final FileSystemEntity file in Directory('lib/l10n/strings').listSync())
      if (file is File && file.path.endsWith('.dart')) file.path,
  ]..sort();
  expect(parts, isNotEmpty, reason: 'lib/l10n/strings/ ohne Texte');
  return <String>[
    'lib/l10n/strings.dart',
    ...parts,
    'assets/browser/app.js',
    'assets/publiclink/index.html',
  ];
}

/// Ich/Wir/Du, Höflichkeit, Bedauern – de und en.  WHY ohne „Sie“/„Ihr“: gleich geschrieben wie
/// „sie“ (Plural) am Satzanfang; die Texte siezen ohnehin nicht (Infinitiv-Stil).
final RegExp _voice = RegExp(
  r'\b(ich|wir|uns|unser\w*|du|dich|dein\w*|dir|Ihnen|[Bb]itte|[Dd]anke\w*|[Gg]erne?|[Ll]eider|'
  r'[Ee]ntschuldig\w*|I|we|We|us|our|Our|you|You|your\w*|Your\w*|[Pp]lease|[Tt]hanks?|[Tt]hank|'
  r'[Ss]orry|[Gg]ladly)\b',
);

/// Ausrufezeichen, aber nicht `!=`.
final RegExp _bang = RegExp(r'!(?!=)');

/// Inhalt aller Text-Literale ('…' und "…") außerhalb von Kommentarzeilen; `${…}` entfernt.
List<String> _literals(String source) {
  final RegExp literal = RegExp(
    r"'((?:[^'\\]|\\.)*)'"
    '|'
    r'"((?:[^"\\]|\\.)*)"',
  );
  final RegExp interpolation = RegExp(r'\$\{[^}]*\}');
  return <String>[
    for (final String line in source.split('\n'))
      if (!RegExp(r'^\s*(//|\*|/\*)').hasMatch(line))
        for (final RegExpMatch m in literal.allMatches(line))
          (m.group(1) ?? m.group(2)!).replaceAll(interpolation, ''),
  ];
}

void main() {
  // ux-regel: W1
  test('Texte ohne Ich/Wir/Du, ohne Bitte/Danke/Leider und ohne Ausrufezeichen', () {
    final List<String> found = <String>[];
    for (final String path in _textFiles()) {
      final List<String> texts = _literals(File(path).readAsStringSync());
      expect(texts, isNotEmpty, reason: '$path enthält keine Texte');
      found.addAll(<String>[
        for (final String text in texts)
          if (_voice.hasMatch(text) || _bang.hasMatch(text)) '$path: $text',
      ]);
    }
    expect(found, isEmpty);
  });

  test('Prüfung erkennt Verstöße (sonst bewiese der Test oben nichts)', () {
    for (final String bad in <String>[
      'Bitte warten.',
      'Please wait.',
      'Fertig!',
      'Copy your text.',
    ]) {
      final String text = _literals("x = '$bad';").single;
      expect(_voice.hasMatch(text) || _bang.hasMatch(text), isTrue, reason: bad);
    }
    expect(_voice.hasMatch(_literals("x = 'Noch einmal versuchen.';").single), isFalse);
  });
}
