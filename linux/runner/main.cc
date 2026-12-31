// WHAT: Einstieg der Linux-App: startet die GApplication aus `my_application.h`.
// WHY: genau ein Prozess je Nutzer; jeder weitere Aufruf reicht nur an den laufenden weiter (README_plattform.md).

#include "my_application.h"

int main(int argc, char** argv) {
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
