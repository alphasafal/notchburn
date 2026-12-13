import AppKit
import EventKit
import IOKit.ps
import MapKit
import Network

@MainActor final class Sources {
  let calendar = EKEventStore()
  private var allowed = Set<String>()
  private var denied = Set<String>()
  private let location = CLLocationManager()
  private var forecast: [String: (Date, String)] = [:]
  private var previous: (UInt64, UInt64)?
  private let network = NWPathMonitor()
  /// Latest connectivity, updated by the monitor; nil until the first report arrives.
  private var link: String?
  private var monitoring = false
  /// Starts once, the first time system status is requested, and caches every update.
  private func monitor() {
    guard !monitoring else { return }
    monitoring = true
    network.pathUpdateHandler = { [weak self] path in
      let value =
        path.status == .satisfied
        ? (path.usesInterfaceType(.wifi) ? "Wi-Fi" : "Connected") : "Offline"
      Task { @MainActor in self?.link = value }
    }
    network.start(queue: .global(qos: .utility))
  }
  private func permit(_ feature: String, _ message: String) throws {
    if allowed.contains(feature) { return }
    let store = Store.shared
    // Another prompt is already open: try again later instead of recording a denial.
    if store.confirming { throw Problem("Waiting for another permission") }
    guard !denied.contains(feature), store.expanded else { throw Problem("Access unavailable") }
    guard store.confirm("Allow \(feature)?", message) else {
      denied.insert(feature)
      throw Problem("Access unavailable")
    }
    allowed.insert(feature)
  }
  func system() async -> String {
    monitor()
    let battery = power()
    let load = cpu()
    let disk =
      (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityKey])
        .volumeAvailableCapacity) ?? 0
    let memory = ProcessInfo.processInfo.physicalMemory / 1_073_741_824
    let link = self.link ?? "Checking network"
    return
      "\(battery)  ·  CPU \(load)  ·  \(memory) GB RAM\n\(disk/1_000_000_000) GB disk free  ·  \(link)"
  }
  private func power() -> String {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
      let source = sources.first,
      let props = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
        as? [String: Any],
      let charge = props[kIOPSCurrentCapacityKey] as? Int
    else { return "AC" }
    return "\(charge)% battery"
  }
  private func cpu() -> String {
    var data = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: data) / 4)
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    let result = withUnsafeMutablePointer(to: &data) { p in
      p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return "unavailable" }
    let ticks = data.cpu_ticks
    let total = UInt64(ticks.0) + UInt64(ticks.1) + UInt64(ticks.2) + UInt64(ticks.3)
    let idle = UInt64(ticks.2)
    defer { previous = (total, idle) }
    let (old, free) = previous ?? (0, 0)
    guard total > old, idle >= free else { return "sampling" }
    return "\(Int(100*(1-Double(idle-free)/Double(total-old))))%"
  }
  func events(_ range: String) async throws -> String {
    try permit("calendar", "Read upcoming events on this Mac. Event titles stay local.")
    guard try await calendar.requestFullAccessToEvents() else {
      throw Problem("Calendar unavailable")
    }
    let end = Date.now.addingTimeInterval(range == "week" ? 604800 : 86400)
    let predicate = calendar.predicateForEvents(withStart: .now, end: end, calendars: nil)
    return calendar.events(matching: predicate).prefix(6).map {
      "\($0.startDate.formatted())  \($0.title ?? "Event")"
    }.joined(separator: "\n").nonempty ?? "No upcoming events"
  }
  func weather(_ place: String?) async throws -> String {
    guard let city = place?.nonempty, city.count <= 100 else {
      throw Problem("Include a city for the forecast.")
    }
    if let cached = forecast[city], Date.now.timeIntervalSince(cached.0) < 900 { return cached.1 }
    try permit(
      "weather for " + city, "Send this place to Open-Meteo to look up current conditions.")
    struct Geocode: Decodable {
      struct City: Decodable { let latitude, longitude: Double }
      let results: [City]?
    }
    struct Result: Decodable {
      struct Current: Decodable { let temperature_2m, wind_speed_10m: Double }
      let current: Current
    }
    var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
    c.queryItems = [
      URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "1"),
    ]
    guard let url = c.url else { throw Problem("Check city name") }
    let (data, _) = try await URLSession.shared.data(from: url)
    guard let point = try JSONDecoder().decode(Geocode.self, from: data).results?.first else {
      throw Problem("Place not found")
    }
    let query =
      "https://api.open-meteo.com/v1/forecast?latitude=\(point.latitude)&longitude=\(point.longitude)&current=temperature_2m,wind_speed_10m"
    guard let weatherURL = URL(string: query) else { throw Problem("Check coordinates") }
    let (raw, _) = try await URLSession.shared.data(from: weatherURL)
    let current = try JSONDecoder().decode(Result.self, from: raw).current
    let value =
      "\(city) · \(current.temperature_2m)°C · wind \(current.wind_speed_10m) km/h · Open-Meteo"
    forecast[city] = (.now, value)
    return value
  }
  func eta(_ destination: String) async throws -> Double {
    // Consent is per destination: approving one place must not let later answers send others.
    let place = String(
      destination.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
    ).prefix(120)
    guard !place.isEmpty else { throw Problem("Include a destination.") }
    try permit(
      "driving directions to \(place)",
      "Use your current location and send this destination to Apple Maps:\n\(place)")
    if location.authorizationStatus == .notDetermined {
      location.requestWhenInUseAuthorization()
      for _ in 0..<60 where location.authorizationStatus == .notDetermined {
        try await Task.sleep(for: .milliseconds(250))
      }
    }
    guard location.authorizationStatus == .authorizedAlways else {
      throw Problem("Location unavailable")
    }
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = String(place)
    let places = try await MKLocalSearch(request: request).start()
    guard let first = places.mapItems.first else { throw Problem("Destination not found") }
    let route = MKDirections.Request()
    route.source = .forCurrentLocation()
    route.destination = first
    route.transportType = .automobile
    return ceil(try await MKDirections(request: route).calculateETA().expectedTravelTime / 60)
  }
}
