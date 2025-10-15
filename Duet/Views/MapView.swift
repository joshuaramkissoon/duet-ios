//
//  MapView.swift
//  Duet
//
//  Map view displaying all saved ideas with beautiful pin annotations
//

import SwiftUI
import MapKit
import CoreLocation
import FirebaseFirestore

struct SavedIdeasMapView: View {
    @EnvironmentObject private var myLibraryVM: MyLibraryViewModel
    @EnvironmentObject private var groupsVM: GroupsViewModel
    @EnvironmentObject private var toast: ToastManager
    @Environment(\.dismiss) private var dismiss

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var selectedIdea: DateIdeaResponse?
    @State private var showDetailSheet = false
    @State private var mapAnnotations: [IdeaAnnotation] = []
    @State private var isLoadingAnnotations = false
    @StateObject private var dateIdeaViewModel: DateIdeaViewModel

    init() {
        self._dateIdeaViewModel = StateObject(wrappedValue: DateIdeaViewModel(toast: ToastManager(), videoUrl: ""))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Full screen map
            Map(position: $cameraPosition) {
                ForEach(mapAnnotations) { annotation in
                    Annotation(annotation.title, coordinate: annotation.coordinate) {
                        IdeaMapPin(
                            idea: annotation.idea,
                            isSelected: selectedIdea?.id == annotation.idea.id
                        )
                        .onTapGesture {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                selectedIdea = annotation.idea
                            }
                            HapticFeedbacks.soft()
                        }
                    }
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .ignoresSafeArea()

            // Custom navigation bar
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    // Back button - iOS 18 style
                    Button(action: {
                        HapticFeedbacks.soft()
                        dismiss()
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                            Text("Explore")
                                .font(.system(size: 17))
                        }
                        .foregroundColor(.appPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(.ultraThinMaterial)
                        )
                    }

                    Spacer()

                    // Info badge
                    HStack(spacing: 6) {
                        Image(systemName: isLoadingAnnotations ? "arrow.clockwise" : "map.fill")
                            .font(.system(size: 14))
                        Text(isLoadingAnnotations ? "Loading..." : "\(mapAnnotations.count) ideas")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.appPrimary)
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 50)
                .padding(.bottom, 12)

                Spacer()
            }

            // Map controls - bottom right
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    VStack(spacing: 12) {
                        MapCompass()
                        MapUserLocationButton()
                    }
                    .padding(.trailing, 16)
                    .padding(.bottom, selectedIdea != nil ? 280 : 100)
                }
            }

            // Bottom card for selected idea
            if let selected = selectedIdea {
                VStack {
                    Spacer()
                    SelectedIdeaCard(
                        idea: selected,
                        onViewDetails: {
                            dateIdeaViewModel.setCurrentDateIdea(selected)
                            showDetailSheet = true
                        },
                        onDismiss: {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                selectedIdea = nil
                            }
                        }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
        }
        .navigationBarHidden(true)
        .onAppear {
            // Update the dateIdeaViewModel with the correct toast manager
            dateIdeaViewModel.updateToastManager(toast)

            // Generate map annotations from user's saved ideas and group ideas
            Task {
                await generateMapAnnotations()

                // If we have uncached locations, trigger background geocoding
                if !mapAnnotations.isEmpty {
                    let allIdeas = myLibraryVM.userIdeas
                    let uncachedCount = allIdeas.filter { idea in
                        let location = idea.summary.location
                        return GeocodeCache.shared.getCoordinate(for: location) == nil &&
                               idea.latitude == nil && idea.longitude == nil
                    }.count

                    if uncachedCount > 0 {
                        print("📍 Found \(uncachedCount) uncached locations, starting background geocoding")
                        Task.detached(priority: .utility) {
                            await GeocodeService.shared.geocodeLocations(for: allIdeas)
                            // Refresh map after geocoding completes
                            await MainActor.run {
                                Task {
                                    await self.generateMapAnnotations()
                                }
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showDetailSheet) {
            if let selected = selectedIdea {
                NavigationView {
                    DateIdeaDetailView(
                        dateIdea: selected,
                        viewModel: dateIdeaViewModel
                    )
                }
            }
        }
    }

    // MARK: - Helper Methods

    private func generateMapAnnotations() async {
        isLoadingAnnotations = true
        var allIdeas: [DateIdeaResponse] = []

        // Get user's personal ideas
        allIdeas.append(contentsOf: myLibraryVM.userIdeas)
        print("📍 Found \(myLibraryVM.userIdeas.count) personal ideas")

        // Get ideas from all groups the user is a member of
        for group in groupsVM.groups {
            if let groupId = group.id {
                let groupIdeas = await fetchGroupIdeas(groupId: groupId)
                allIdeas.append(contentsOf: groupIdeas)
                print("📍 Found \(groupIdeas.count) ideas in group: \(group.name)")
            }
        }

        print("📍 Total ideas before filtering: \(allIdeas.count)")

        // Filter out invalid/home-based locations
        let validIdeas = allIdeas.filter { idea in
            let location = idea.summary.location.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

            // Skip empty locations
            guard !location.isEmpty else { return false }

            // Skip home-based locations
            let homeKeywords = ["at home", "home", "your home", "your place", "my place", "your house", "my house", "at your place", "at my place"]
            if homeKeywords.contains(where: { location.contains($0) }) {
                print("⏭️ Skipping home-based location: '\(idea.summary.location)' for '\(idea.summary.title)'")
                return false
            }

            return true
        }

        print("📍 Valid ideas to geocode: \(validIdeas.count)")

        // Geocode locations with smart caching
        let annotations = await geocodeIdeasWithCache(validIdeas)

        await MainActor.run {
            self.mapAnnotations = annotations
            self.isLoadingAnnotations = false

            print("📍 Successfully loaded \(annotations.count) pins out of \(validIdeas.count) valid ideas")

            // Center map on annotations
            if !annotations.isEmpty {
                let coordinates = annotations.map { $0.coordinate }
                cameraPosition = .region(regionForCoordinates(coordinates))
            } else {
                toast.error("No locations found to display on map")
            }
        }
    }

    private func fetchGroupIdeas(groupId: String) async -> [DateIdeaResponse] {
        return await withCheckedContinuation { continuation in
            let db = Firestore.firestore()
            db.collection("groups")
                .document(groupId)
                .collection("ideas")
                .getDocuments { snapshot, error in
                    guard let snapshot = snapshot, error == nil else {
                        print("❌ Error fetching group ideas: \(error?.localizedDescription ?? "unknown")")
                        continuation.resume(returning: [])
                        return
                    }

                    let groupIdeas = snapshot.documents.compactMap { doc -> DateIdeaResponse? in
                        guard let groupIdea = try? doc.data(as: GroupIdea.self) else {
                            return nil
                        }
                        return DateIdeaResponse.fromGroupIdea(groupIdea)
                    }

                    continuation.resume(returning: groupIdeas)
                }
        }
    }

    private func geocodeIdeasWithCache(_ ideas: [DateIdeaResponse]) async -> [IdeaAnnotation] {
        var annotations: [IdeaAnnotation] = []
        let cache = GeocodeCache.shared

        // Use backend coordinates or cache - should be instant for most ideas
        for idea in ideas {
            // 1. Check if backend already has coordinates (future optimization)
            if let lat = idea.latitude, let lng = idea.longitude {
                let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                let annotation = IdeaAnnotation(idea: idea, coordinate: coordinate)
                annotations.append(annotation)
                continue
            }

            // 2. Check cache (should have most locations from background geocoding)
            let locationString = idea.summary.location
            if let cachedCoord = cache.getCoordinate(for: locationString) {
                let annotation = IdeaAnnotation(idea: idea, coordinate: cachedCoord)
                annotations.append(annotation)
                continue
            }

            print("⚠️ Location not cached: '\(locationString)' for '\(idea.summary.title)'")
        }

        return annotations
    }

    private func regionForCoordinates(_ coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        guard !coordinates.isEmpty else {
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060),
                span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5)
            )
        }

        var minLat = coordinates[0].latitude
        var maxLat = coordinates[0].latitude
        var minLon = coordinates[0].longitude
        var maxLon = coordinates[0].longitude

        for coordinate in coordinates {
            minLat = min(minLat, coordinate.latitude)
            maxLat = max(maxLat, coordinate.latitude)
            minLon = min(minLon, coordinate.longitude)
            maxLon = max(maxLon, coordinate.longitude)
        }

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLon + maxLon) / 2
        )

        let span = MKCoordinateSpan(
            latitudeDelta: (maxLat - minLat) * 1.5,
            longitudeDelta: (maxLon - minLon) * 1.5
        )

        return MKCoordinateRegion(center: center, span: span)
    }
}

// MARK: - Map Annotation Model

struct IdeaAnnotation: Identifiable {
    let id: String
    let idea: DateIdeaResponse
    let coordinate: CLLocationCoordinate2D
    let title: String

    init(idea: DateIdeaResponse, coordinate: CLLocationCoordinate2D) {
        self.id = idea.id
        self.idea = idea
        self.coordinate = coordinate
        self.title = idea.summary.title
    }
}

// MARK: - Custom Map Pin

struct IdeaMapPin: View {
    let idea: DateIdeaResponse
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Thumbnail in a circle
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.appPrimary, Color.appSecondary],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: isSelected ? 70 : 50, height: isSelected ? 70 : 50)
                    .shadow(color: .black.opacity(0.25), radius: 8, x: 0, y: 4)

                if let thumbnail = idea.thumbnail_b64 {
                    Base64ThumbnailView(base64String: thumbnail, size: isSelected ? 60 : 42)
                } else {
                    Image(systemName: idea.summary.activity.icon.isValidSFSymbol ? idea.summary.activity.icon : "heart.fill")
                        .font(.system(size: isSelected ? 24 : 18))
                        .foregroundColor(.white)
                }
            }

            // Pin pointer
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: isSelected ? 16 : 12))
                .foregroundColor(Color.appPrimary)
                .offset(y: isSelected ? -6 : -4)
        }
        .scaleEffect(isSelected ? 1.0 : 0.85)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isSelected)
    }
}

// MARK: - Base64 Thumbnail View for Map Pin

struct Base64ThumbnailView: View {
    let base64String: String
    let size: CGFloat

    var body: some View {
        if let data = Data(base64Encoded: base64String),
           let uiImage = UIImage(data: data) {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            Circle()
                .fill(Color.gray.opacity(0.3))
                .frame(width: size, height: size)
        }
    }
}

// MARK: - Selected Idea Card

struct SelectedIdeaCard: View {
    let idea: DateIdeaResponse
    let onViewDetails: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                // Thumbnail
                if let thumbnail = idea.thumbnail_b64 {
                    Base64ImageView(base64String: thumbnail, thumbWidth: 80, thumbHeight: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.appPrimary.opacity(0.6), Color.appSecondary.opacity(0.6)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 80, height: 80)
                        .overlay(
                            Image(systemName: idea.summary.activity.icon.isValidSFSymbol ? idea.summary.activity.icon : "heart.fill")
                                .font(.system(size: 28))
                                .foregroundColor(.white)
                        )
                }

                // Content
                VStack(alignment: .leading, spacing: 6) {
                    Text(idea.summary.title)
                        .font(.headline)
                        .fontWeight(.semibold)
                        .lineLimit(2)
                        .foregroundColor(.primary)

                    HStack(spacing: 4) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.caption)
                        Text(idea.summary.location)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .foregroundColor(.secondary)

                    // Tags
                    HStack(spacing: 6) {
                        ForEach(idea.summary.tags.prefix(2), id: \.title) { tag in
                            HStack(spacing: 3) {
                                if UIImage(systemName: tag.icon) != nil {
                                    Image(systemName: tag.icon)
                                        .font(.system(size: 10))
                                }
                                Text(tag.title)
                                    .font(.system(size: 11))
                                    .fontWeight(.medium)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.appPrimary.opacity(0.1))
                            )
                            .foregroundColor(.appPrimary)
                        }
                    }
                }

                Spacer()

                // Close button
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundColor(.secondary)
                }
            }
            .padding(16)

            // View Details Button
            Button(action: onViewDetails) {
                HStack {
                    Spacer()
                    Text("View Details")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Image(systemName: "arrow.right")
                        .font(.subheadline)
                    Spacer()
                }
                .foregroundColor(.white)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.appPrimary)
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.15), radius: 20, x: 0, y: 10)
        )
    }
}

#Preview {
    SavedIdeasMapView()
        .environmentObject(MyLibraryViewModel())
        .environmentObject(ToastManager())
}
