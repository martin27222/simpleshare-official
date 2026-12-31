// WHAT: Netz-Fakten für Dart: eigene IPv4-Adressen mit Art der Schnittstelle, volumenbegrenzt ja/nein (PLAN D26, R11), bei WLAN Name + Sicherung (D27).  Meldet jede Änderung.
// WHY: nur Fakten: welche Adresse den Empfangs-Port bekommt, entscheidet `lib/core/discovery/own_addresses.dart` (Erlaubt-Liste).
import AppKit
import CoreLocation
import CoreWLAN
import Foundation
import Network

final class NetworkWatch: NSObject, CWEventDelegate, CLLocationManagerDelegate {
  private let monitor = NWPathMonitor()
  private let queue = DispatchQueue(label: "simpleshare.network")
  private let onChange: () -> Void
  private let wifi = CWWiFiClient.shared()
  // WHY eigener Manager: nur über ihn fragt macOS nach der Standort-Freigabe und meldet Änderungen.
  private let location = CLLocationManager()

  init(onChange: @escaping () -> Void) {
    self.onChange = onChange
    super.init()
    monitor.pathUpdateHandler = { _ in DispatchQueue.main.async(execute: onChange) }
    monitor.start(queue: queue)
    location.delegate = self
    wifi.delegate = self
    // WHY: ein Wechsel des WLANs bei gleicher Adresse ändert den Pfad nicht; der Port darf dann
    // nicht im alten Vertrauen offen bleiben (PLAN D27).
    // WHY auch BSSID und Verbindung: ein Nachbau gleichen Namens ändert die SSID nicht.
    for event in [CWEventType.ssidDidChange, .bssidDidChange, .linkDidChange] {
      do {
        try wifi.startMonitoringEvent(with: event)
      } catch {
        NSLog("SimpleShare: WLAN-Wechsel nicht beobachtbar: %@", "\(error)")
      }
    }
  }

  func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
    DispatchQueue.main.async(execute: onChange)
  }

  func bssidDidChangeForWiFiInterface(withName interfaceName: String) {
    DispatchQueue.main.async(execute: onChange)
  }

  func linkDidChangeForWiFiInterface(withName interfaceName: String) {
    DispatchQueue.main.async(execute: onChange)
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    DispatchQueue.main.async(execute: onChange)
  }

  /// Fragt nach der Standort-Freigabe (nur für den WLAN-Namen).  Antwort wie Dart
  /// `WifiPermission`: „blocked" = früher abgelehnt (macOS fragt nur einmal; Dart öffnet dann die
  /// Systemeinstellung).  Die Antwort auf den Dialog kommt als Netz-Änderung.
  func allowWifiName() -> String {
    switch location.authorizationStatus {
    case .notDetermined:
      location.requestWhenInUseAuthorization()
      return "granted"
    case .restricted, .denied:
      return "blocked"
    default:
      return "granted"
    }
  }

  func openLocationSettings() {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
    {
      NSWorkspace.shared.open(url)
    }
  }

  /// Form wie auf Android: `{interfaces: [{ip, transport}], metered}`.
  func facts() -> [String: Any] {
    let path = monitor.currentPath
    var kinds: [String: String] = [:]
    for interface in path.availableInterfaces {
      kinds[interface.name] = NetworkWatch.transport(interface)
    }
    let interfaces = NetworkWatch.ipv4Addresses().map { entry -> [String: Any] in
      let transport = kinds[entry.name] ?? NetworkWatch.transport(name: entry.name)
      let base: [String: Any] = ["ip": entry.ip, "transport": transport]
      // WHY nur bei WLAN: Dart liest Name + Sicherung genau für die Art „wifi".
      return transport == "wifi" ? base.merging(wifiFacts(entry.name)) { a, _ in a } : base
    }
    return ["interfaces": interfaces, "metered": path.isExpensive]
  }

  /// `ssid` + `wifiSecurity` (Rohwert von `CWSecurity`, Dart ordnet ihn zu) oder `wifiUnreadable`.
  /// WHY Rohwert: nativer Code entscheidet nichts (`lib/platform/wifi_report.dart`).
  private func wifiFacts(_ name: String) -> [String: Any] {
    guard let interface = wifi.interface(withName: name) else {
      return ["wifiUnreadable": "unknown"]
    }
    if let ssid = interface.ssid() {
      return ["ssid": ssid, "wifiSecurity": interface.security().rawValue]
    }
    return ["wifiUnreadable": unreadableReason()]
  }

  private func unreadableReason() -> String {
    if !CLLocationManager.locationServicesEnabled() {
      return "locationOff"
    }
    switch location.authorizationStatus {
    case .notDetermined, .restricted, .denied:
      return "permission"
    default:
      return "unknown"
    }
  }

  private static func transport(_ interface: NWInterface) -> String {
    switch interface.type {
    case .wifi:
      return "wifi"
    case .wiredEthernet:
      return "ethernet"
    case .cellular:
      return "cellular"
    default:
      return transport(name: interface.name)
    }
  }

  /// Tunnel (`utun…`, z. B. Tailscale) meldet macOS ohne eigene Art → am Namen erkannt.
  /// Alles Unbekannte (Brücken von Docker/VMs, …) bleibt `other` und bekommt nie einen Port.
  private static func transport(name: String) -> String {
    name.hasPrefix("utun") ? "vpn" : "other"
  }

  /// Alle aktiven IPv4-Adressen außer Loopback, mit Namen der Schnittstelle.
  private static func ipv4Addresses() -> [(name: String, ip: String)] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let first = list else {
      return []
    }
    defer { freeifaddrs(list) }
    var result: [(name: String, ip: String)] = []
    for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
      let flags = Int32(entry.pointee.ifa_flags)
      guard let address = entry.pointee.ifa_addr,
        address.pointee.sa_family == sa_family_t(AF_INET),
        flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0
      else {
        continue
      }
      var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      let status = getnameinfo(
        address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0,
        NI_NUMERICHOST)
      if status == 0 {
        result.append((name: String(cString: entry.pointee.ifa_name), ip: String(cString: host)))
      }
    }
    return result
  }
}
