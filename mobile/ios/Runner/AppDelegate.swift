import CoreLocation
import CoreMotion
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, CLLocationManagerDelegate {
  private let channelName = "com.example.fog_mode/sensors"
  private lazy var locationManager: CLLocationManager = {
    let manager = CLLocationManager()
    manager.desiredAccuracy = kCLLocationAccuracyBest
    manager.delegate = self
    return manager
  }()

  private var pendingLocationPermissionResult: FlutterResult?
  private var pendingLocationReadResult: FlutterResult?
  private var locationReadTimer: Timer?
  private var activeAltimeter: CMAltimeter?
  private var trackingActive = false
  private var trackingAltimeter: CMAltimeter?
  private var latestTrackingLocation: CLLocation?
  private var latestTrackingPressureHpa: Double?
  private var latestTrackingRelAltM: Double?
  private var latestTrackingBaroTsMs: Int = 0

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "getSensorCapabilities":
        result(self.getCapabilities())
      case "requestLocationPermission":
        self.handleRequestLocationPermission(result: result)
      case "requestBarometerPermission":
        self.handleRequestBarometerPermission(result: result)
      case "readGpsAndAltitude":
        self.handleReadGpsAndAltitude(result: result)
      case "readBarometer":
        self.handleReadBarometer(result: result)
      case "startTrackingSession":
        self.handleStartTrackingSession(result: result)
      case "stopTrackingSession":
        self.stopNativeTrackingSession()
        result(true)
      case "readLatestSample":
        self.handleReadLatestSample(result: result)
      case "getOrCreateAnonymousUserId":
        result(self.getOrCreateAnonymousUserId())
      case "openAppSettings", "openLocationSettings":
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func locationStatusString() -> String {
    let status: CLAuthorizationStatus
    if #available(iOS 14.0, *) {
      status = locationManager.authorizationStatus
    } else {
      status = CLLocationManager.authorizationStatus()
    }
    switch status {
    case .authorizedAlways, .authorizedWhenInUse:
      return "granted"
    case .denied, .restricted:
      return "deniedForever"
    case .notDetermined:
      return "denied"
    @unknown default:
      return "denied"
    }
  }

  private func barometerStatusString() -> String {
    guard CMAltimeter.isRelativeAltitudeAvailable() else {
      return "unavailable"
    }
    if #available(iOS 11.0, *) {
      switch CMAltimeter.authorizationStatus() {
      case .authorized:
        return "granted"
      case .denied, .restricted:
        return "deniedForever"
      case .notDetermined:
        return "denied"
      @unknown default:
        return "denied"
      }
    }
    return "granted"
  }

  private func getCapabilities() -> [String: Any] {
    let barometerPresent = CMAltimeter.isRelativeAltitudeAvailable()
    return [
      "gpsHardwarePresent": true,
      "locationServiceEnabled": CLLocationManager.locationServicesEnabled(),
      "locationPermissionStatus": locationStatusString(),
      "barometerPresent": barometerPresent,
      "barometerPermissionStatus": barometerStatusString(),
    ]
  }

  private func handleRequestLocationPermission(result: @escaping FlutterResult) {
    let current = locationStatusString()
    if current == "granted" || current == "deniedForever" {
      result(current)
      return
    }
    if pendingLocationPermissionResult != nil {
      result(FlutterError(code: "BUSY", message: "Permission request already running.", details: nil))
      return
    }
    pendingLocationPermissionResult = result
    locationManager.requestWhenInUseAuthorization()
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    if let pending = pendingLocationPermissionResult {
      let status = locationStatusString()
      // Ignore the initial callback if status is still notDetermined.
      let authStatus: CLAuthorizationStatus
      if #available(iOS 14.0, *) {
        authStatus = manager.authorizationStatus
      } else {
        authStatus = CLLocationManager.authorizationStatus()
      }
      if authStatus != .notDetermined {
        pendingLocationPermissionResult = nil
        pending(status)
      }
    }
  }

  private func handleRequestBarometerPermission(result: @escaping FlutterResult) {
    guard CMAltimeter.isRelativeAltitudeAvailable() else {
      result("unavailable")
      return
    }
    if barometerStatusString() != "denied" {
      result(barometerStatusString())
      return
    }

    let altimeter = CMAltimeter()
    var finished = false
    altimeter.startRelativeAltitudeUpdates(to: OperationQueue.main) { [weak self] _, _ in
      altimeter.stopRelativeAltitudeUpdates()
      if !finished {
        finished = true
        result(self?.barometerStatusString() ?? "granted")
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
      if !finished {
        finished = true
        altimeter.stopRelativeAltitudeUpdates()
        result(self?.barometerStatusString() ?? "denied")
      }
    }
  }

  private func handleReadGpsAndAltitude(result: @escaping FlutterResult) {
    guard locationStatusString() == "granted" else {
      result(FlutterError(code: "PERMISSION_DENIED", message: "Location permission not granted.", details: nil))
      return
    }
    guard CLLocationManager.locationServicesEnabled() else {
      result(FlutterError(code: "LOCATION_DISABLED", message: "Location services are disabled.", details: nil))
      return
    }
    if pendingLocationReadResult != nil {
      result(FlutterError(code: "BUSY", message: "Location read already in progress.", details: nil))
      return
    }

    pendingLocationReadResult = result
    locationManager.requestLocation()
    locationReadTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: false) { [weak self] _ in
      guard let self = self, let pending = self.pendingLocationReadResult else { return }
      self.pendingLocationReadResult = nil
      pending(FlutterError(code: "LOCATION_TIMEOUT", message: "Timed out waiting for GPS fix.", details: nil))
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    if let latest = locations.last {
      latestTrackingLocation = latest
    }
    guard let pending = pendingLocationReadResult, let loc = locations.last else { return }
    pendingLocationReadResult = nil
    locationReadTimer?.invalidate()
    locationReadTimer = nil

    pending(locationToDict(loc))
  }

  private func locationToDict(_ loc: CLLocation) -> [String: Any] {
    return [
      "latitude": loc.coordinate.latitude,
      "longitude": loc.coordinate.longitude,
      "accuracyMeters": loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : NSNull(),
      "speedMps": loc.speed >= 0 ? loc.speed : NSNull(),
      "altitudeMeters": loc.verticalAccuracy >= 0 ? loc.altitude : NSNull(),
      "altitudeAccuracyMeters": loc.verticalAccuracy >= 0 ? loc.verticalAccuracy : NSNull(),
      "provider": "core_location",
      "timestampMs": Int(loc.timestamp.timeIntervalSince1970 * 1000.0),
    ]
  }

  private func getOrCreateAnonymousUserId() -> String {
    let key = "fog_mode_anonymous_user_id"
    if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
      return existing
    }
    let created = UUID().uuidString
    UserDefaults.standard.set(created, forKey: key)
    return created
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    guard let pending = pendingLocationReadResult else { return }
    pendingLocationReadResult = nil
    locationReadTimer?.invalidate()
    locationReadTimer = nil
    pending(FlutterError(code: "LOCATION_ERROR", message: error.localizedDescription, details: nil))
  }

  private func handleReadBarometer(result: @escaping FlutterResult) {
    guard CMAltimeter.isRelativeAltitudeAvailable() else {
      result(["available": false])
      return
    }
    if barometerStatusString() == "deniedForever" {
      result(FlutterError(code: "PERMISSION_DENIED", message: "Motion & Fitness permission denied.", details: nil))
      return
    }

    activeAltimeter?.stopRelativeAltitudeUpdates()
    let altimeter = CMAltimeter()
    activeAltimeter = altimeter
    var completed = false

    altimeter.startRelativeAltitudeUpdates(to: OperationQueue.main) { [weak self] data, error in
      guard !completed else { return }
      completed = true
      altimeter.stopRelativeAltitudeUpdates()
      self?.activeAltimeter = nil

      if let error = error {
        result(FlutterError(code: "BAROMETER_ERROR", message: error.localizedDescription, details: nil))
        return
      }
      guard let data = data else {
        result(["available": false])
        return
      }

      let pressureHpa = data.pressure.doubleValue * 10.0
      let baroAltitude = 44330.0 * (1.0 - pow(pressureHpa / 1013.25, 1.0 / 5.255))
      result([
        "available": true,
        "pressureHpa": pressureHpa,
        "altitudeMeters": baroAltitude,
        "relativeAltitudeMeters": data.relativeAltitude.doubleValue,
        "sensorName": "CoreMotion Barometer",
        "timestampMs": Int(Date().timeIntervalSince1970 * 1000.0),
      ])
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
      guard !completed else { return }
      completed = true
      altimeter.stopRelativeAltitudeUpdates()
      self?.activeAltimeter = nil
      result(FlutterError(code: "BAROMETER_TIMEOUT", message: "Timed out reading barometer.", details: nil))
    }
  }

  private func handleStartTrackingSession(result: @escaping FlutterResult) {
    guard locationStatusString() == "granted" else {
      result(FlutterError(code: "PERMISSION_DENIED", message: "Location permission not granted.", details: nil))
      return
    }
    if trackingActive {
      result(true)
      return
    }

    trackingActive = true
    locationManager.startUpdatingLocation()
    if CMAltimeter.isRelativeAltitudeAvailable() && barometerStatusString() == "granted" {
      let altimeter = CMAltimeter()
      trackingAltimeter = altimeter
      altimeter.startRelativeAltitudeUpdates(to: OperationQueue.main) { [weak self] data, _ in
        guard let self = self, let data = data else { return }
        self.latestTrackingPressureHpa = data.pressure.doubleValue * 10.0
        self.latestTrackingRelAltM = data.relativeAltitude.doubleValue
        self.latestTrackingBaroTsMs = Int(Date().timeIntervalSince1970 * 1000.0)
      }
    }
    result(true)
  }

  private func stopNativeTrackingSession() {
    trackingActive = false
    locationManager.stopUpdatingLocation()
    trackingAltimeter?.stopRelativeAltitudeUpdates()
    trackingAltimeter = nil
  }

  private func handleReadLatestSample(result: @escaping FlutterResult) {
    let gpsDict: Any = latestTrackingLocation.map { locationToDict($0) } ?? NSNull()
    let baroAvailable = CMAltimeter.isRelativeAltitudeAvailable()
    var baroDict: [String: Any] = ["available": baroAvailable]
    if baroAvailable, let pressureHpa = latestTrackingPressureHpa {
      let baroAltitude = 44330.0 * (1.0 - pow(pressureHpa / 1013.25, 1.0 / 5.255))
      baroDict["pressureHpa"] = pressureHpa
      baroDict["altitudeMeters"] = baroAltitude
      if let rel = latestTrackingRelAltM {
        baroDict["relativeAltitudeMeters"] = rel
      }
      baroDict["sensorName"] = "CoreMotion Barometer"
      baroDict["timestampMs"] = latestTrackingBaroTsMs
    }
    result([
      "gps": gpsDict,
      "barometer": baroDict,
    ])
  }
}
