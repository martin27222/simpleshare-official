// WHAT: Umsetzung von `storage.h`: Dateien zwischen Linux und dem App-Ordner bewegen.
// WHY: Zweck und Grenzen stehen einmal in `storage.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/storage.h"

#include <fcntl.h>
#include <gio/gio.h>
#include <glib/gstdio.h>
#include <stdio.h>
#include <sys/stat.h>

#include <cerrno>
#include <climits>
#include <cstdlib>
#include <vector>

#include "runner/args.h"

namespace {

/// Eigener Unterordner von [base], nur für den Nutzer (0700).  Leer bei Fehler.
std::string own_dir(const char* base, std::string& error) {
  g_autofree gchar* dir = g_build_filename(base, "simpleshare", nullptr);
  // Auch ein schon vorhandener Ordner gehört nur dem Nutzer → `chmod` immer.
  if (g_mkdir_with_parents(dir, 0700) != 0 || g_chmod(dir, 0700) != 0) {
    fail(error, std::string("Ordner nicht nutzbar: ") + g_strerror(errno));
    return std::string();
  }
  return dir;
}

/// Echter Pfad ohne Verweise (`..`, symbolische Links).  Leer, wenn es ihn nicht gibt.
std::string real(const std::string& path) {
  char buffer[PATH_MAX];
  return realpath(path.c_str(), buffer) == nullptr ? std::string() : std::string(buffer);
}

bool starts_with(const std::string& text, const std::string& prefix) {
  return text.compare(0, prefix.size(), prefix) == 0;
}

std::string random_name() {
  g_autofree gchar* uuid = g_uuid_string_random();
  return uuid;
}

bool copy(const std::string& from, const std::string& to, std::string& error) {
  g_autoptr(GFile) source = g_file_new_for_path(from.c_str());
  g_autoptr(GFile) target = g_file_new_for_path(to.c_str());
  g_autoptr(GError) failure = nullptr;
  if (!g_file_copy(source, target, G_FILE_COPY_NONE, nullptr, nullptr, nullptr, &failure)) {
    fail(error, std::string("Kopieren gescheitert: ") + failure->message);
    // WHY löschen: bei vollem Speicher bliebe der angefangene Teil liegen.  Eine schon vorhandene
    // Datei (EXISTS) ist nicht die eigene und bleibt.
    if (!g_error_matches(failure, G_IO_ERROR, G_IO_ERROR_EXISTS)) {
      g_file_delete(target, nullptr, nullptr);
    }
    return false;
  }
  return true;
}

/// „bild.jpg", „bild (2).jpg", … – begrenzt, damit die Suche endet.
std::vector<std::string> candidates(const std::string& name) {
  const size_t dot = name.rfind('.');
  const bool has_ext = dot != std::string::npos && dot > 0;
  const std::string stem = has_ext ? name.substr(0, dot) : name;
  const std::string ext = has_ext ? name.substr(dot) : std::string();
  std::vector<std::string> list = {name};
  for (int i = 2; i <= 999; i++) {
    list.push_back(stem + " (" + std::to_string(i) + ")" + ext);
  }
  return list;
}

/// Erst unter verstecktem Namen kopieren, dann umbenennen: nie eine halbe Datei unter dem
/// richtigen Namen, und das Umbenennen überschreibt nichts (`RENAME_NOREPLACE`).
void place(const std::string& source, const std::string& dir, const std::string& name,
           std::string& error) {
  const std::string part = dir + "/." + random_name() + ".simpleshare-part";
  if (!copy(source, part, error)) {
    return;
  }
  for (const std::string& candidate : candidates(name)) {
    const std::string destination = dir + "/" + candidate;
    if (renameat2(AT_FDCWD, part.c_str(), AT_FDCWD, destination.c_str(), RENAME_NOREPLACE) == 0) {
      return;
    }
    if (errno != EEXIST) {
      fail(error, std::string("Speichern gescheitert: ") + g_strerror(errno));
      g_unlink(part.c_str());
      return;
    }
  }
  g_unlink(part.c_str());
  fail(error, "Kein freier Dateiname");
}

/// Ein vorhandener Ordner, als echter Pfad.  Leer bei Fehler.
std::string existing_dir(const std::string& path, std::string& error) {
  const std::string dir = real(path);
  if (dir.empty() || !g_file_test(dir.c_str(), G_FILE_TEST_IS_DIR)) {
    fail(error, "Ordner fehlt oder ist nicht mehr auffindbar");
    return std::string();
  }
  return dir;
}

/// [name] ist ein Name, kein Pfad (zweite Schranke neben Dart, PLAN D26).
bool plain_name(const std::string& name) {
  return !name.empty() && name != "." && name != ".." && name.find('/') == std::string::npos &&
         name.find('\0') == std::string::npos;
}

}  // namespace

std::string Storage::files_dir(std::string& error) const {
  return own_dir(g_get_user_data_dir(), error);
}

std::string Storage::cache_dir(std::string& error) const {
  return own_dir(g_get_user_cache_dir(), error);
}

std::string Storage::incoming_dir(std::string& error) const {
  const std::string cache = cache_dir(error);
  return cache.empty() ? std::string() : cache + "/incoming";
}

void Storage::clear_incoming() const {
  std::string error;
  const std::string dir = incoming_dir(error);
  g_autoptr(GDir) listing = dir.empty() ? nullptr : g_dir_open(dir.c_str(), 0, nullptr);
  if (listing == nullptr) {
    return;
  }
  // Der Ordner enthält nur flache Kopien (siehe [copy_in]).
  for (const gchar* entry = g_dir_read_name(listing); entry != nullptr;
       entry = g_dir_read_name(listing)) {
    g_unlink((dir + "/" + entry).c_str());
  }
}

FlValue* Storage::copy_in(const std::string& path) const {
  const std::string source = real(path);
  struct stat info;
  if (source.empty() || stat(source.c_str(), &info) != 0 || !S_ISREG(info.st_mode)) {
    return nullptr;
  }
  std::string error;
  const std::string dir = incoming_dir(error);
  if (dir.empty() || g_mkdir_with_parents(dir.c_str(), 0700) != 0) {
    return nullptr;
  }
  const std::string target = dir + "/" + random_name();
  if (!copy(source, target, error)) {
    return nullptr;
  }
  // WHY Anzeigename: Dateinamen unter Linux sind Bytes; ungültiges UTF-8 bräche den Kanal (Dart:
  // FormatException), Teilen scheiterte still.
  g_autofree gchar* name = g_filename_display_basename(path.c_str());
  FlValue* file = fl_value_new_map();
  fl_value_set_string_take(file, "path", fl_value_new_string(target.c_str()));
  fl_value_set_string_take(file, "name", fl_value_new_string(name));
  gboolean uncertain = FALSE;
  g_autofree gchar* type = g_content_type_guess(name, nullptr, 0, &uncertain);
  g_autofree gchar* mime = type == nullptr ? nullptr : g_content_type_get_mime_type(type);
  if (!uncertain && mime != nullptr) {
    fl_value_set_string_take(file, "mime", fl_value_new_string(mime));
  }
  return file;
}

void Storage::save(const std::string& path, const std::string& name, const std::string& target,
                   const std::optional<std::string>& folder, std::string& error) const {
  // Zweite Schranke neben Dart: nur Dateien aus dem eigenen Bereich verlassen die App so.
  const std::string source = real(path);
  const std::string files = real(files_dir(error));
  const std::string cache = real(cache_dir(error));
  const bool own = !source.empty() && !files.empty() && !cache.empty() &&
                   (starts_with(source, files + "/") || starts_with(source, cache + "/"));
  if (!own) {
    fail(error, "Quelle liegt nicht im App-Ordner");
    return;
  }
  if (!plain_name(name)) {
    fail(error, "Unerlaubter Dateiname");
    return;
  }
  std::string dir;
  if (target == "downloads") {
    const gchar* downloads = g_get_user_special_dir(G_USER_DIRECTORY_DOWNLOAD);
    if (downloads == nullptr) {
      fail(error, "Kein Downloads-Ordner eingerichtet");
      return;
    }
    dir = existing_dir(downloads, error);
  } else if (target == "folder") {
    if (!folder.has_value() || !g_path_is_absolute(folder->c_str())) {
      fail(error, "Ordner fehlt");
      return;
    }
    dir = existing_dir(*folder, error);
  } else {
    // `gallery`: gibt es unter Linux nicht (PLAN D31).
    fail(error, "Unbekanntes Ziel " + target);
    return;
  }
  if (!dir.empty()) {
    place(source, dir, name, error);
  }
}

FlValue* Storage::adopt_folder(const std::string& path, std::string& error) const {
  const std::string dir = existing_dir(path, error);
  if (dir.empty()) {
    return nullptr;
  }
  g_autofree gchar* label = g_path_get_basename(dir.c_str());
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "folder", fl_value_new_string(dir.c_str()));
  fl_value_set_string_take(map, "label", fl_value_new_string(label));
  return map;
}
