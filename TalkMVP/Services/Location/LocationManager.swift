//
//  LocationManager.swift
//  TalkMVP
//
//  Reads where the device is, once, when the user shares it
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import CoreLocation
import Observation
import os

private let locationLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TalkMVP", category: "LocationManager")

/// What `LocationManager` needs of Core Location.
@MainActor
protocol LocationSource: AnyObject {
    var delegate: (any CLLocationManagerDelegate)? { get set }
    var authorizationStatus: CLAuthorizationStatus { get }
    func requestWhenInUseAuthorization()
    func requestLocation()
}

extension CLLocationManager: LocationSource {}

/// Reads the location only when asked, and fresh each time: opening a chat doesn't read it, and
/// what is shared is where the user is now, not where they were when the chat was opened.
@MainActor
final class LocationManager: NSObject, CLLocationManagerDelegate {
    enum Reading {
        case located(CLLocation)
        case denied
        case failed
    }

    private let source: LocationSource
    private var waiting: CheckedContinuation<Reading, Never>?

    init(source: LocationSource = CLLocationManager()) {
        self.source = source
        super.init()
        source.delegate = self
    }

    /// Where the user is, asking for permission first if they haven't been asked. Nil when a
    /// reading is already under way.
    func currentLocation() async -> Reading? {
        guard waiting == nil else { return nil }
        return await withCheckedContinuation { continuation in
            waiting = continuation
            switch source.authorizationStatus {
            case .notDetermined: source.requestWhenInUseAuthorization()
            default: readIfAllowed()
            }
        }
    }

    private func readIfAllowed() {
        switch source.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: source.requestLocation()
        case .denied, .restricted: finish(.denied)
        case .notDetermined: break // still being asked
        @unknown default: finish(.failed)
        }
    }

    private func finish(_ reading: Reading) {
        waiting?.resume(returning: reading)
        waiting = nil
    }

    // CLLocationManager calls back on the thread that made it, the main one here.

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        finish(.located(location))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        locationLogger.error("Failed to read the location: \(error.localizedDescription, privacy: .public)")
        finish(.failed)
    }

    /// Also called when the manager is made, when nobody is waiting for a location.
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if waiting != nil { readIfAllowed() }
    }
}
