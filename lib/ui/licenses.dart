// WHAT: Lizenzen für alles, was die Lizenzseite von Flutter nicht selbst sieht (UX S2): Wortliste, Browser-Krypto.
// WHY: CC BY und MIT verlangen den Hinweis in jeder ausgegebenen Kopie; ein Kommentar im Quelltext sieht kein Nutzer.  Pakete aus pubspec listet `LicensePage` von selbst.

import 'package:flutter/foundation.dart';

/// Eigene Einträge der Lizenzseite.  Neue Wortliste, neues Asset oder portierter Code → hier ergänzen.
const List<LicenseEntryWithLineBreaks> ownLicenses = <LicenseEntryWithLineBreaks>[
  // WHY Link statt Volltext: CC BY 3.0 § 4(a) erlaubt Kopie ODER URI der Lizenz.
  LicenseEntryWithLineBreaks(
    <String>['EFF Large Wordlist for Passphrases'],
    '''
Created by the Electronic Frontier Foundation (https://www.eff.org/dice), used unmodified.

Licensed under the Creative Commons Attribution 3.0 United States license:
https://creativecommons.org/licenses/by/3.0/us/''',
  ),
  LicenseEntryWithLineBreaks(
    <String>['@noble/ciphers'],
    '''
The MIT License (MIT)

Copyright (c) 2022 Paul Miller (https://paulmillr.com)
Copyright (c) 2016 Thomas Pornin <pornin@bolet.org>

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.''',
  ),
];

bool _registered = false;

/// Einmal beim Start; ein zweiter Aufruf tut nichts (sonst stünde jeder Eintrag doppelt).
void registerOwnLicenses() {
  if (_registered) {
    return;
  }
  _registered = true;
  LicenseRegistry.addLicense(() => Stream<LicenseEntry>.fromIterable(ownLicenses));
}
