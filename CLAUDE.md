# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Duet is an iOS SwiftUI app that processes video content (from TikTok, Instagram, YouTube, etc.) to generate date ideas, recipes, and activity suggestions. The app uses Firebase for authentication and Firestore for real-time data, with a Python backend for AI-powered video processing.

## Build & Development Commands

### Building the Project
```bash
# Open in Xcode
open Duet.xcodeproj

# Build from command line
xcodebuild -project Duet.xcodeproj -scheme Duet -configuration Debug build
```

### Testing
```bash
# Run all tests
xcodebuild test -project Duet.xcodeproj -scheme Duet -destination 'platform=iOS Simulator,name=iPhone 15 Pro'
```

### Configuration
- **Config Files**: `Duet/Config.xcconfig` contains build configuration variables
- **API Keys**: Set via build configuration (e.g., `REVENUECAT_API_KEY`)
- **Backend URL**: Hardcoded in `NetworkClient.swift:46` (production: `https://duet-backend-490xp.kinsta.app`)

## Architecture Overview

### Core App Structure

**DuetApp.swift** - Main app entry point with extensive environment object setup:
- Initializes Firebase, RevenueCat, and AudioSession
- Sets up 13+ StateObjects for app-wide state management
- Handles deep linking for group invites, share extension, and payment callbacks
- Manages notification permissions and scene phase changes

**ContentView.swift** - Tab-based navigation (Home, Explore, Groups, Profile)
- Home tab: URL input, processing jobs, and activity history
- Implements notification deep linking to open completed ideas
- Manages ProcessingManager lifecycle (start/stop listeners)

### Key Design Patterns

#### MVVM Architecture
- **Models** (`Models/`): Data structures matching backend API responses
- **ViewModels** (`ViewModel/`): Business logic and state management
- **Views** (`Views/`): SwiftUI UI components organized by feature
- **Services** (`Services/`): Reusable business logic (credits, subscriptions, recipes, etc.)
- **Managers** (`Managers/`): App-wide coordinators (ProcessingManager, NotificationManager, etc.)

#### Environment Objects Pattern
All major ViewModels are injected as `@EnvironmentObject` from DuetApp.swift:
- `AuthenticationViewModel` - User authentication state
- `ProcessingManager` - Real-time video processing status
- `GroupsViewModel` - Group management and invites
- `ToastManager` - App-wide toast notifications
- `SubscriptionService` - RevenueCat subscription management
- And 8+ more...

### Real-Time Processing System

**ProcessingManager** (`Managers/ProcessingManager.swift`) - Central coordinator for video processing:
- Listens to Firestore `processing_status` collection for real-time job updates
- Manages both user-specific and group-based processing jobs
- Integrates with NotificationManager to send local notifications when processing completes
- Updates ActivityHistoryViewModel and MyLibraryViewModel when jobs complete
- Handles subscription checks via `SubscriptionService.requiresSubscriptionWithPaywall()`

**ProcessingJob Model** (`Models/ProcessingJob.swift`):
- Status: `downloading`, `processing`, `completed`, `failed`
- Contains thumbnail, title, error messages, and result ID
- Stored in Firestore with real-time sync

**Flow**:
1. User submits URL → `DateIdeaViewModel.summariseVideo()` or `ProcessingManager.processVideoForGroup()`
2. Backend creates Firestore processing job → Status updates stream to app
3. Job completion → ProcessingManager fetches result → Updates UI + sends notification
4. Result appears in ActivityHistoryView or GroupDetailView

### Firebase Integration

**Authentication**: Firebase Auth with email/password
- Managed by `AuthenticationViewModel`
- All API requests include Firebase ID token in Authorization header
- Token automatically refreshed via `Auth.auth().currentUser?.getIDToken()`

**Firestore Collections**:
- `processing_status` - Real-time processing job status (listened to by ProcessingManager)
- Groups and related data (listened to by GroupsViewModel)

### Networking Layer

**NetworkClient** (`Network/NetworkClient.swift`) - Centralized HTTP client:
- Base URL: `https://duet-backend-490xp.kinsta.app`
- Automatic Firebase Auth token injection for protected endpoints
- Both callback-based and async/await methods
- Automatic snake_case ↔ camelCase conversion via `JSONEncoder.keyEncodingStrategy`
- Profile image URL conversion from S3 to CloudFront for performance

**Key Endpoints**:
- `POST /summarise` - Process personal video (requires auth + subscription)
- `POST /groups/add-url` - Process video for group (requires auth + subscription)
- `GET /feed` - Paginated public feed with auth
- `GET /activities/{userId}` - User's activity history
- `GET /activity/{id}` - Single activity details
- `POST /users/by-ids` - Batch user profile fetching

**Caching Strategy**:
- `UserCache.shared` - In-memory user profile cache with stale data detection
- `VideoCacheManager` - Video file caching for offline playback
- Profile images converted to CloudFront URLs before caching

### Subscription & Monetization

**RevenueCat Integration** (`Services/SubscriptionService.swift`):
- Entitlement ID: `"Pro"`
- Checks subscription status before allowing video processing
- Two paywall approaches available:
  1. **RevenueCat Native**: `.presentPaywallIfNeeded()` modifier (recommended)
  2. **Custom Paywall**: `SubscriptionPaywallView` with custom UI
- Toggle between approaches in ProfileView for testing

**Credit System** (`Services/CreditService.swift`):
- Credits are NOT deducted if user has active subscription
- Subscription takes precedence over credits
- Managed by `CreditUIManager` for showing upgrade prompts

### Groups & Collaboration

**Groups** (`Views/Groups/`, `ViewModel/Groups/`):
- Users can create/join groups via invite links (`duet://join?groupId=...`)
- Each group has dedicated processing queue and shared ideas
- ProcessingManager tracks group jobs separately (`groupProcessingJobs` dictionary)
- Deep link format: `duet://join?groupId={GROUP_ID}`

### Notification System

**NotificationManager** (`Managers/NotificationManager.swift`):
- Local notifications only (no push notifications yet)
- Sends notification when video processing completes (if app is backgrounded)
- Smart app state detection - only notifies when app is inactive
- Deep linking: Tapping notification opens `DateIdeaDetailView` for completed idea
- Notifications cleared automatically when app becomes active

**Deep Link Flow**:
1. Notification tapped → NotificationCenter.default posts `.openCompletedIdea`
2. DuetApp observes notification → Sets `pendingNotificationData`
3. NavigationManager handles navigation → ContentView fetches idea and opens sheet

### Share Extension

**DuetExtension** (`DuetExtension/`):
- Appears in iOS share sheet for video content
- SwiftUI-based UI matching app design
- Uses App Group (`group.com.Duet.Duet`) for data sharing
- Launches main app via `duet://share?videoUrl=...` URL scheme

### Theme System

**Theme** (`Theme.swift`):
- Adaptive color system with light/dark mode support
- Key colors: `.appPrimary` (warm orange), `.appSecondary` (soft blue), `.appAccent` (green)
- Custom backgrounds: `.appBackground` (dark slate in dark mode)
- Apply with `.withAppTheme()` modifier on root view
- ThemeManager singleton for app-wide theme state

### Navigation Patterns

**NavigationManager** (`Managers/NavigationManager.swift`):
- Centralized deep link coordination
- Manages `selectedTab` for TabView
- `PendingIdeaNavigation` for notification-triggered navigation
- ContentView observes pending navigation and opens ideas in sheets

**Tab Navigation**:
- Tapping active tab resets to root (e.g., Explore tab → posts `.exploreTabTapped` notification)
- Each tab maintains its own NavigationStack

## Key Data Models

### DateIdeaResponse
Main content model returned from backend:
- `summary: DateIdea` - Title, description, tags, itinerary, recipe metadata
- `id: String` - Unique idea ID
- `cloudFrontVideoURL: String?` - Video URL for playback
- `authorId: String` - Creator user ID
- `isPublic: Bool` - Visibility flag (controlled by `defaultPublishIdeas` UserDefaults key)
- `contentType: ContentType` - `.recipe`, `.dateIdea`, `.activity`, `.travel`

### User Model
- `uid: String` - Firebase Auth UID
- `displayName: String` - User's name
- `profileImageUrl: String?` - CloudFront URL (converted from S3)
- `playerLevel: String?` - User's progression level
- `credits: Int?` - Available credits (ignored if subscribed)

### ProcessingJob
- Real-time job status from Firestore
- `status: String` - Current processing state
- `progressMessage: String` - User-facing progress text
- `thumbnailB64: String?` - Base64 thumbnail preview
- `resultId: String?` - ID of completed DateIdeaResponse

## Important Implementation Notes

### Video Processing Flow
1. User enters URL in `URLInputView` or `GroupURLInputView`
2. ViewModel validates URL and checks subscription status
3. If subscribed: Direct API call to `/summarise` or `/groups/add-url`
4. Backend creates Firestore job → Real-time updates via ProcessingManager
5. On completion: Fetch result, show toast, send notification, update UI caches

### Subscription vs Credits Logic
**Always check subscription first**:
```swift
// In ProcessingManager
if subscriptionService.requiresSubscriptionWithPaywall() {
    throw ProcessingError.subscriptionRequired
}
// No credit deduction if subscribed
```

### User Data Freshness
- `UserCache.shared.clearCacheOnAppStartup()` ensures fresh profile data on app launch
- `AuthenticationViewModel.forceRefreshCurrentUser()` used after:
  - Payment success
  - Idea creation (to update player level)
  - Profile updates
- Cache entries can be stale (30 min) for profile data (names/images)

### State Management Best Practices
- Use `@EnvironmentObject` for app-wide state (never pass down manually)
- Use `@StateObject` for view-owned ViewModels
- ProcessingManager requires manual reference injection:
  ```swift
  processingManager.updateToast(toastManager)
  processingManager.updateAuthViewModel(authVM)
  processingManager.updateMyLibraryViewModel(myLibraryVM)
  ```

### Async/Await Patterns
- Network calls use modern async/await (e.g., `NetworkClient.shared.postJSON`)
- View-level async work in `Task { }` blocks
- Always use `@MainActor.run { }` for UI updates in async contexts

### Firestore Listeners
- ProcessingManager: Single user listener filters all user jobs (personal + group)
- Group jobs are synced from user listener (no separate Firestore queries)
- Always call `.remove()` on listeners in deinit or cleanup

### Common Pitfalls
1. **Don't forget Auth token**: Protected endpoints need `Authorization: Bearer {token}`
2. **Handle subscription first**: Check subscription before credit logic
3. **Update player level**: Call `forceRefreshCurrentUser()` after idea creation
4. **Clear cache properly**: Use `UserCache.shared.clearCacheOnAppStartup()` pattern
5. **Deep link timing**: Wait for auth state before handling deep links

## File Organization

```
Duet/
├── DuetApp.swift              # App entry point, environment setup
├── ContentView.swift          # Main tab navigation
├── Theme.swift                # Color system and theme management
├── Config/                    # Build configuration
├── Models/                    # Data models matching API
│   ├── Models.swift           # Core models (DateIdea, Activity, Tag, etc.)
│   ├── ProcessingJob.swift   # Real-time job model
│   ├── User.swift             # User profile model
│   └── CreditModels.swift     # Credit/payment models
├── Views/                     # SwiftUI views by feature
│   ├── Auth/                  # Login/signup flows
│   ├── Groups/                # Group collaboration UI
│   ├── Profile/               # User profile, settings, roadmap
│   ├── Components/            # Reusable UI components
│   ├── Subscription/          # Paywall views
│   └── Processing/            # Processing job cards
├── ViewModel/                 # Business logic layer
│   ├── DateIdeaViewModel.swift
│   ├── ExploreViewModel.swift
│   ├── ActivityViewModels.swift
│   └── Groups/                # Group-related VMs
├── Services/                  # Business logic services
│   ├── CreditService.swift
│   ├── SubscriptionService.swift
│   ├── RecipeService.swift
│   └── ItineraryService.swift
├── Managers/                  # App-wide coordinators
│   ├── ProcessingManager.swift    # Real-time processing
│   ├── NotificationManager.swift  # Local notifications
│   ├── NavigationManager.swift    # Deep linking
│   └── ThemeManager.swift
├── Network/
│   ├── NetworkClient.swift    # HTTP client
│   └── VideoCacheManager.swift
└── Helpers/                   # Utility functions
    ├── UserCache.swift
    ├── DateHelpers.swift
    └── URLHelpers.swift

DuetExtension/                 # Share extension target
```

## Common Development Workflows

### Adding a New Feature That Processes Videos
1. Create/update ViewModel with processing logic
2. Add UI in appropriate Views/ subdirectory
3. Use ProcessingManager for job submission and tracking
4. Listen to job updates via `processingManager.userProcessingJobs` or `groupProcessingJobs`
5. Update ActivityHistoryViewModel when job completes

### Adding a New API Endpoint
1. Add method to NetworkClient with proper auth token handling
2. Create response model in Models/
3. Call from ViewModel with error handling
4. Update relevant cache if needed (UserCache, CreditService, etc.)

### Modifying Subscription Logic
1. Update SubscriptionService if changing RevenueCat integration
2. Modify ProcessingManager if changing access control
3. Test both custom and native paywall approaches
4. Update CreditService if changing credit/subscription interaction

### Adding New Group Features
1. Add Firestore listener setup in GroupsViewModel
2. Create UI in Views/Groups/
3. Update ProcessingManager if involves video processing
4. Handle group-specific navigation in GroupDetailView

### Updating Theme/Colors
1. Modify color definitions in Theme.swift
2. Use adaptive colors (`.appPrimary`, `.appSecondary`, etc.)
3. Test in both light and dark mode
4. Update Assets.xcassets if adding new color assets

## Testing Notes

- Use sandbox accounts for RevenueCat testing
- Firebase emulators can be used for local development (update NetworkClient baseUrl)
- Test notifications on physical device (simulator has limitations)
- Test share extension from real social media apps for full integration
- Check both personal and group processing flows

## Related Documentation

See additional documentation files in the repository:
- `LOCAL_NOTIFICATIONS_README.md` - Local notification implementation details
- `ShareExtensionSetup.md` - Share extension setup and configuration
- `Duet/SUBSCRIPTION_SETUP.md` - RevenueCat subscription integration guide
