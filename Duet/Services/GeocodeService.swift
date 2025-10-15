//
//  GeocodeService.swift
//  Duet
//
//  Background geocoding service for map locations
//

import Foundation
import CoreLocation
import Combine

/// Manages background geocoding of idea locations for map display
@MainActor
class GeocodeService: ObservableObject {
    static let shared = GeocodeService()

    @Published var isGeocoding = false
    @Published var progress: Double = 0.0

    private let cache = GeocodeCache.shared
    private var geocoder = CLGeocoder()
    private var isRunning = false

    private init() {}

    /// Geocodes all locations from ideas in background
    /// - Parameter ideas: Array of ideas to geocode
    /// - Returns: Number of newly geocoded locations
    @discardableResult
    func geocodeLocations(for ideas: [DateIdeaResponse]) async -> Int {
        guard !isRunning else {
            print("⚠️ Geocoding already in progress")
            return 0
        }

        isRunning = true
        isGeocoding = true
        progress = 0.0

        // Filter and deduplicate locations
        let validLocations = extractValidLocations(from: ideas)
        let uniqueLocations = Array(Set(validLocations))

        // Filter out already cached locations
        let locationsToGeocode = uniqueLocations.filter { location in
            cache.getCoordinate(for: location) == nil
        }

        guard !locationsToGeocode.isEmpty else {
            print("✅ All locations already cached")
            isGeocoding = false
            isRunning = false
            return 0
        }

        print("📍 Starting background geocoding for \(locationsToGeocode.count) unique locations")

        var successCount = 0

        for (index, location) in locationsToGeocode.enumerated() {
            // Add progressive delay to avoid rate limiting
            if index > 0 {
                // Start with 0.5s delay, increase to max 2s
                let delay = UInt64(min(500_000_000 + (index * 100_000_000), 2_000_000_000))
                try? await Task.sleep(nanoseconds: delay)
            }

            do {
                let placemarks = try await geocoder.geocodeAddressString(location)

                if let coordinate = placemarks.first?.location?.coordinate {
                    cache.setCoordinate(coordinate, for: location)
                    successCount += 1
                    print("✅ Geocoded [\(index + 1)/\(locationsToGeocode.count)]: \(location)")
                }
            } catch let error as NSError {
                if error.domain == kCLErrorDomain {
                    switch error.code {
                    case 2:
                        print("⚠️ Location not found: '\(location)'")
                    case 8:
                        print("⚠️ Rate limit hit, waiting longer...")
                        try? await Task.sleep(nanoseconds: 3_000_000_000) // 3 seconds
                    default:
                        print("⚠️ Geocoding error for '\(location)': \(error.localizedDescription)")
                    }
                }
            }

            // Update progress
            await MainActor.run {
                self.progress = Double(index + 1) / Double(locationsToGeocode.count)
            }
        }

        print("📍 Geocoding complete: \(successCount)/\(locationsToGeocode.count) successful")

        isGeocoding = false
        isRunning = false

        return successCount
    }

    /// Geocodes a single location immediately (for new ideas)
    func geocodeSingleLocation(_ location: String) async -> CLLocationCoordinate2D? {
        // Check cache first
        if let cached = cache.getCoordinate(for: location) {
            return cached
        }

        // Filter out invalid locations
        let normalized = location.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidLocation(normalized) else {
            return nil
        }

        do {
            let placemarks = try await geocoder.geocodeAddressString(location)

            if let coordinate = placemarks.first?.location?.coordinate {
                cache.setCoordinate(coordinate, for: location)
                print("✅ Geocoded new location: \(location)")
                return coordinate
            }
        } catch {
            print("⚠️ Failed to geocode '\(location)': \(error.localizedDescription)")
        }

        return nil
    }

    /// Extracts valid location strings from ideas
    private func extractValidLocations(from ideas: [DateIdeaResponse]) -> [String] {
        return ideas.compactMap { idea in
            let location = idea.summary.location.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !location.isEmpty, isValidLocation(location.lowercased()) else {
                return nil
            }
            return location
        }
    }

    /// Checks if a location string is valid for geocoding
    private func isValidLocation(_ location: String) -> Bool {
        // Skip home-based locations
        let homeKeywords = ["at home", "home", "your home", "your place", "my place", "your house", "my house", "at your place", "at my place"]
        return !homeKeywords.contains(where: { location.contains($0) })
    }
}

/// Caches geocoded coordinates to avoid repeated API calls
class GeocodeCache {
    static let shared = GeocodeCache()

    private let userDefaults = UserDefaults.standard
    private let cacheKey = "geocodeCache_v2"
    private var memoryCache: [String: CLLocationCoordinate2D] = [:]
    private let queue = DispatchQueue(label: "com.duet.geocache", qos: .utility)

    private init() {
        loadFromDisk()
    }

    func getCoordinate(for location: String) -> CLLocationCoordinate2D? {
        let key = normalizeKey(location)
        return queue.sync {
            memoryCache[key]
        }
    }

    func setCoordinate(_ coordinate: CLLocationCoordinate2D, for location: String) {
        let key = normalizeKey(location)
        queue.async {
            self.memoryCache[key] = coordinate
            self.saveToDisk()
        }
    }

    private func normalizeKey(_ location: String) -> String {
        location.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func loadFromDisk() {
        queue.async {
            guard let data = self.userDefaults.data(forKey: self.cacheKey),
                  let dict = try? JSONDecoder().decode([String: CachedCoordinate].self, from: data) else {
                return
            }

            self.memoryCache = dict.mapValues { cached in
                CLLocationCoordinate2D(latitude: cached.latitude, longitude: cached.longitude)
            }

            print("📍 Loaded \(self.memoryCache.count) cached coordinates from disk")
        }
    }

    private func saveToDisk() {
        let dict = memoryCache.mapValues { coord in
            CachedCoordinate(latitude: coord.latitude, longitude: coord.longitude)
        }

        if let data = try? JSONEncoder().encode(dict) {
            userDefaults.set(data, forKey: cacheKey)
        }
    }
}

struct CachedCoordinate: Codable {
    let latitude: Double
    let longitude: Double
}
