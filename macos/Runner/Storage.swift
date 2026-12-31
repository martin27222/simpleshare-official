// WHAT: Dateien zwischen macOS und dem App-Ordner bewegen: Geteiltes hereinkopieren, Empfangenes in Downloads oder einen gewählten Ordner schreiben (PLAN D11).
// WHY: alles über diese Datei: die App läuft in der Sandbox; nach außen schreibt sie nur hier, und nur in `Downloads` oder einen Ordner, den der Nutzer selbst gewählt hat.
import Foundation
import UniformTypeIdentifiers

final class Storage {
  private let files = FileManager.default

  /// App-Datenordner (in der Sandbox: im Container der App).
  func filesDir() throws -> URL {
    let base = try files.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let dir = base.appendingPathComponent("SimpleShare", isDirectory: true)
    // 0700: nur der angemeldete Nutzer.
    try files.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return dir
  }

  func cacheDir() throws -> URL {
    try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
  }

  private func incomingDir() throws -> URL {
    try cacheDir().appendingPathComponent("incoming", isDirectory: true)
  }

  /// Reste eines früheren Laufs (Kopien, die Dart nie abgeholt hat).
  func clearIncoming() {
    if let dir = try? incomingDir() {
      try? files.removeItem(at: dir)
    }
  }

  /// Kopiert die Datei hinter [url] in den Zwischenordner.  `nil`, wenn sie keine lesbare
  /// einfache Datei ist (Ordner, fremde Adresse, kein Zugriff).
  func copyIn(_ url: URL) -> [String: Any]? {
    guard url.isFileURL else {
      return nil
    }
    // Vom System gewährter Zugriff auf Gewähltes/Gedropptes; ohne Sandbox ohne Wirkung.
    let scoped = url.startAccessingSecurityScopedResource()
    defer {
      if scoped {
        url.stopAccessingSecurityScopedResource()
      }
    }
    let source = url.resolvingSymlinksInPath()
    guard (try? source.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else {
      return nil
    }
    do {
      let dir = try incomingDir()
      try files.createDirectory(at: dir, withIntermediateDirectories: true)
      let target = dir.appendingPathComponent(UUID().uuidString)
      try files.copyItem(at: source, to: target)
      var file: [String: Any] = ["path": target.path, "name": url.lastPathComponent]
      if let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType {
        file["mime"] = mime
      }
      return file
    } catch {
      return nil
    }
  }

  /// Legt [data] als Datei in den Zwischenordner (Bild aus der Zwischenablage).
  func writeIncoming(_ data: Data, name: String, mime: String) throws -> [String: Any] {
    let dir = try incomingDir()
    try files.createDirectory(at: dir, withIntermediateDirectories: true)
    let target = dir.appendingPathComponent(UUID().uuidString)
    try data.write(to: target)
    return ["path": target.path, "name": name, "mime": mime]
  }

  /// [target]: `downloads` oder `folder` (dann mit [folder]).  Wirft, wenn es scheitert.
  /// Überschreibt nie: bei Namensgleichheit entsteht „name (2).ext".
  func save(path: String, name: String, target: String, folder: String?) throws {
    let source = URL(fileURLWithPath: path).standardizedFileURL
    // Zweite Schranke neben Dart: nur Dateien aus dem eigenen Bereich verlassen die App so.
    let own = [try filesDir(), try cacheDir()].map { $0.standardizedFileURL.path + "/" }
    guard own.contains(where: { source.path.hasPrefix($0) }) else {
      throw BridgeError("Quelle liegt nicht im App-Ordner")
    }
    // Zweite Schranke neben Dart (PLAN D26): ein Name, kein Pfad.
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0")
    else {
      throw BridgeError("Unerlaubter Dateiname")
    }
    switch target {
    case "downloads":
      let dir = try files.url(
        for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
      try place(source, in: dir, name: name)
    case "folder":
      guard let folder = folder, let dir = folderUrl(folder) else {
        throw BridgeError("Ordner fehlt oder ist nicht mehr auffindbar")
      }
      guard dir.startAccessingSecurityScopedResource() else {
        throw BridgeError("Kein Zugriff auf den gewählten Ordner")
      }
      defer { dir.stopAccessingSecurityScopedResource() }
      try place(source, in: dir, name: name)
    default:
      // `gallery`: gibt es auf dem Mac nicht (PLAN D31).
      throw BridgeError("Unbekanntes Ziel \(target)")
    }
  }

  /// Erst unter verstecktem Namen kopieren, dann umbenennen: nie eine halbe Datei unter dem
  /// richtigen Namen, und das Umbenennen überschreibt nichts (`RENAME_EXCL`).
  private func place(_ source: URL, in dir: URL, name: String) throws {
    let part = dir.appendingPathComponent(".\(UUID().uuidString).simpleshare-part")
    try files.copyItem(at: source, to: part)
    for candidate in candidates(name) {
      let destination = dir.appendingPathComponent(candidate)
      if renamex_np(part.path, destination.path, UInt32(RENAME_EXCL)) == 0 {
        return
      }
      if errno != EEXIST {
        let code = errno
        try? files.removeItem(at: part)
        throw BridgeError("Speichern gescheitert (errno \(code))")
      }
    }
    try? files.removeItem(at: part)
    throw BridgeError("Kein freier Dateiname")
  }

  /// „bild.jpg", „bild (2).jpg", … – begrenzt, damit die Suche endet.
  private func candidates(_ name: String) -> [String] {
    let ext = (name as NSString).pathExtension
    let stem = (name as NSString).deletingPathExtension
    return [name] + (2...999).map { ext.isEmpty ? "\(stem) (\($0))" : "\(stem) (\($0)).\(ext)" }
  }

  /// Ordner hinter einer Kennung aus [adoptFolder].  `nil` = keine gültige Kennung oder der
  /// Ordner ist weg.  Zugriff gibt es erst mit `startAccessingSecurityScopedResource`.
  func folderUrl(_ folder: String) -> URL? {
    guard let bookmark = Data(base64Encoded: folder) else {
      return nil
    }
    // Veraltet (Ordner verschoben/umbenannt) → macOS löst trotzdem auf, solange es ihn findet.
    var stale = false
    return try? URL(
      resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil,
      bookmarkDataIsStale: &stale)
  }

  /// Merkt die Freigabe für einen gewählten Zielordner dauerhaft und liefert Kennung + Namen.
  /// Die Kennung ist ein Lesezeichen von macOS, das nur für diese App gilt.
  func adoptFolder(_ url: URL) throws -> [String: Any] {
    let bookmark = try url.bookmarkData(
      options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    return ["folder": bookmark.base64EncodedString(), "label": url.lastPathComponent]
  }
}
