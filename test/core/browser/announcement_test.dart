// WHAT: Ankündigung aus dem Browser (B4, B6): Namen bereinigt, Absender gekürzt, ungültige abgelehnt.

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/browser/announcement.dart';

void main() {
  const AnnounceLimits limits = AnnounceLimits(maxBytes: 1000, maxFiles: 3, maxTextBytes: 10);

  group('Ankündigung aus dem Browser (B4, B6)', () {
    test('gültig: Namen bereinigt, Absender gekürzt und ohne Steuerzeichen', () {
      final Announcement a = parseAnnouncement(<String, Object?>{
        'sender': '  Max\u0007 ${'x' * 100}',
        'files': <Object?>[
          <String, Object?>{'name': '../../etc/passwd', 'size': 10},
          <String, Object?>{'name': 'foto.jpg', 'size': 0},
        ],
        'text': 'hallo',
      }, limits);
      expect(a.files.map((AnnouncedFile f) => f.name), <String>['passwd', 'foto.jpg']);
      expect(a.totalBytes, 10);
      expect(a.text, 'hallo');
      expect(a.sender, startsWith('Max xxx'));
      expect(a.sender!.length, AnnounceLimits.maxSenderChars);
    });

    test('leerer Absender und leerer Text gelten als nicht angegeben', () {
      final Announcement a = parseAnnouncement(<String, Object?>{
        'sender': '   ',
        'files': <Object?>[
          <String, Object?>{'name': 'a.txt', 'size': 1},
        ],
        'text': '',
      }, limits);
      expect(a.sender, isNull);
      expect(a.text, isNull);
    });

    for (final (String why, Object? json) in <(String, Object?)>[
      ('kein Objekt', <Object?>[]),
      ('nichts angekündigt', <String, Object?>{'files': <Object?>[]}),
      (
        'zu viele Dateien',
        <String, Object?>{
          'files': List<Object?>.filled(4, <String, Object?>{'name': 'a', 'size': 1}),
        },
      ),
      (
        'zusammen zu groß',
        <String, Object?>{
          'files': <Object?>[
            <String, Object?>{'name': 'a', 'size': 600},
            <String, Object?>{'name': 'b', 'size': 401},
          ],
        },
      ),
      (
        'negative Größe',
        <String, Object?>{
          'files': <Object?>[
            <String, Object?>{'name': 'a', 'size': -1},
          ],
        },
      ),
      (
        'Größe keine Ganzzahl',
        <String, Object?>{
          'files': <Object?>[
            <String, Object?>{'name': 'a', 'size': 1.5},
          ],
        },
      ),
      (
        'Überlauf der Summe (Größen nahe 2^62)',
        <String, Object?>{
          'files': <Object?>[
            <String, Object?>{'name': 'a', 'size': 1 << 62},
            <String, Object?>{'name': 'b', 'size': 1 << 62},
            <String, Object?>{'name': 'c', 'size': (1 << 62) + 500},
          ],
        },
      ),
      ('Text zu lang (UTF-8-Bytes)', <String, Object?>{'text': 'ääääää'}),
      ('Absender kein Text', <String, Object?>{'sender': 3, 'text': 'x'}),
    ]) {
      test('ungültig: $why', () {
        expect(() => parseAnnouncement(json, limits), throwsFormatException);
      });
    }
  });
}
