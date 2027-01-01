// WHAT: Zwischenablage lesen (Text oder Dateien), Text setzen und nach Frist leeren (PLAN D12, D28, D29).  Bilder gibt es in der Alpha nicht (wie unter Linux).
// WHY: gesetzter Text ist vom Verlauf und von der Cloud-Zwischenablage ausgenommen: Empfangenes (z. B. Passwörter) verlässt das Gerät so nicht über Windows.
#ifndef RUNNER_CLIPBOARD_H_
#define RUNNER_CLIPBOARD_H_

#include <windows.h>

#include <string>
#include <vector>

class Clipboard {
 public:
  struct Content {
    std::vector<std::wstring> paths;
    std::string text;
  };

  /// [window] besitzt die Zwischenablage und bekommt den Zeitgeber `kClipboardTimer`.
  explicit Clipboard(HWND window) : window_(window) {}
  /// Leert eine noch angesetzte Frist sofort: der Text soll das Ende der App nicht überdauern.
  ~Clipboard();
  Clipboard(const Clipboard&) = delete;
  Clipboard& operator=(const Clipboard&) = delete;

  /// Dateien (aus dem Explorer kopiert) vor Text.  Leer, wenn nichts davon da ist.
  Content read(std::string& error) const;
  void set_text(const std::string& text, std::string& error);
  /// Leert nach [ms], aber nur, wenn noch der eigene Text darin liegt.
  void schedule_clear(UINT ms);
  /// Für `WM_TIMER` mit `kClipboardTimer`.  Ist die Ablage belegt, neuer Versuch nach 1 s.
  void clear_now();

 private:
  /// `true` = geleert oder nicht mehr der eigene Text; `false` = Ablage belegt.
  bool try_clear();

  HWND window_;
  /// `GetClipboardSequenceNumber` nach dem eigenen Setzen; 0 = nichts Eigenes darin.
  DWORD own_sequence_ = 0;
  /// Eine Frist zum Leeren läuft.
  bool clear_pending_ = false;
};

#endif  // RUNNER_CLIPBOARD_H_
