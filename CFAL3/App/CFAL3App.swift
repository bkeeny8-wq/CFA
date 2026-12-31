import SwiftUI
import SwiftData

/// UI tests need a known starting state on every run. Under this flag the app
/// keeps its store in memory and reads preferences from a throwaway suite, so
/// a test never inherits a previous run's answers or settings — and never
/// touches the real device's data.
enum UITestMode {
    static let launchArgument = "-uitesting"

    /// Keeps the throwaway suite from being wiped on launch, so a test can
    /// relaunch the app and check that something was actually remembered.
    /// Without it there is no way to tell a preference that persisted from one
    /// that was simply re-derived, because every launch starts empty.
    static let preserveDefaultsArgument = "-uitesting-preserve-defaults"

    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    private static var preservesDefaults: Bool {
        ProcessInfo.processInfo.arguments.contains(preserveDefaultsArgument)
    }

    private static let suiteName = "com.brandonkeeny.CFAL3.uitests"

    /// `let`, not `var`, and the distinction is load-bearing: as a computed
    /// property this wiped the suite on EVERY access, so anything written
    /// between two reads was silently thrown away.
    ///
    /// A `static let` is initialised once per process, which is exactly the
    /// lifetime wanted — every launch starts clean, and nothing is lost while
    /// the app is running.
    ///
    /// Everything that persists anything must read it from here rather than
    /// reach for `.standard` directly, or it survives across launches and one
    /// test inherits the last one's state. That is not hypothetical: the Study
    /// tab's section was a plain `@AppStorage`, so a test that opened Cards
    /// left the next test opening on Cards too.
    static let defaults: UserDefaults = {
        guard isActive, let suite = UserDefaults(suiteName: suiteName) else { return .standard }
        if !preservesDefaults {
            suite.removePersistentDomain(forName: suiteName)
        }
        return suite
    }()
}

@main
struct CFAL3App: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var contentLoader = ContentLoader()
    @State private var grader = ClaudeGrader()
    @State private var sessionCoordinator = StudySessionCoordinator()
    @State private var practicePref = PracticeBuilderPreference(defaults: UITestMode.defaults)
    @State private var leftColumns = LeftColumnPreference(defaults: UITestMode.defaults)
    /// Owned by the app, not the Audio page: an episode has to keep playing
    /// when you leave that tab, and a player held by a view dies with it.
    @State private var audioPlayer = AudioPlayer(defaults: UITestMode.defaults)

    /// True when the on-disk store could not be opened and the app is running
    /// against a temporary one, so the UI can say so instead of looking as if
    /// the user's progress vanished.
    let sharedModelContainer: ModelContainer
    let storeFailure: Error?

    init() {
        let schema = Schema([
            Attempt.self, ReviewCard.self, Session.self,
            LOSStudyStatus.self, DayCompletion.self, FlashcardProgress.self,
            ScheduleBlockResult.self
        ])
        // `cloudKitDatabase: .none` is load-bearing, not tidying.
        //
        // It defaults to `.automatic`, which means SwiftData decides whether
        // to drive this store through CloudKit by looking at the app's iCloud
        // entitlement. While there was no entitlement that inferred "off". The
        // moment one was added for ProgressSync, SwiftData began validating
        // this schema for CloudKit — and CloudKit forbids @Attribute(.unique),
        // which every model here uses and five use as a natural key. Container
        // creation threw, the in-memory fallback threw for the same reason,
        // and the app trapped in init() before showing a single pixel.
        //
        // That incompatibility is exactly why progress syncs as a file in
        // iCloud Drive instead of through CloudKit. The entitlement is still
        // needed — url(forUbiquityContainerIdentifier:) requires it — so the
        // two have to be stated separately: grant iCloud Drive, decline
        // CloudKit. Removing this line puts the launch crash straight back.
        let memoryOnly = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: UITestMode.isActive,
            cloudKitDatabase: .none
        )
        do {
            sharedModelContainer = try ModelContainer(for: schema, configurations: [config])
            storeFailure = nil
        } catch {
            // A migration the runtime declines to infer used to be a crash on
            // every launch, with the user's history locked inside a store they
            // could no longer even export. Fall back to an in-memory container
            // so the app opens and can explain itself — the file on disk is
            // left untouched and stays recoverable.
            storeFailure = error
            do {
                sharedModelContainer = try ModelContainer(for: schema, configurations: [memoryOnly])
            } catch let fallbackError {
                // Both routes gone means the schema itself is unusable, not
                // that a store is unreadable, so there is nothing to fall back
                // to. This was a bare `try!`, which crashes as an unlabelled
                // SIGTRAP and took a crash report and five rounds of
                // bisection to identify. Say what happened instead: a
                // fatalError message lands in the crash log's termination
                // reason, where whoever reads it next will see both errors.
                fatalError("""
                    SwiftData could not open any container, on disk or in memory.
                    Both failures below; the schema is the common factor.
                    on-disk:   \(error)
                    in-memory: \(fallbackError)
                    """)
            }
        }
        ProgressAutoExport.isEnabled = !UITestMode.isActive && storeFailure == nil
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(contentLoader)
                .environment(grader)
                .environment(sessionCoordinator)
                .environment(practicePref)
                .environment(leftColumns)
                .environment(audioPlayer)
                .environment(\.storeUnavailable, storeFailure != nil)
                .task {
                    GraderConfig.purgeLegacyAPIKey()
                    if !contentLoader.isLoaded {
                        await contentLoader.loadOffMainActor()
                    }
                    contentLoader.bootstrapReviewCards(context: sharedModelContainer.mainContext)
                    // Catch up on the other device, then mirror the result.
                    //
                    // Import first: exporting first would ship a view of the
                    // world from before the peer's file was read, and the
                    // other device would then import that back as news.
                    //
                    // Both no-op when iCloud is unavailable — not signed in,
                    // or the capability not yet added — and the export also
                    // no-ops while the last one is still fresh. Content is
                    // loaded by this point, which the import needs to resolve
                    // a card's reading and LOS.
                    //
                    // Never under UI tests. The store is in memory so every
                    // run starts fresh, but the iCloud folder is the real one:
                    // on a Mac signed in to iCloud the import pulled the real
                    // progress in (a "fresh install" showing 245 due), and the
                    // export would have mirrored a test run's state back out.
                    guard !UITestMode.isActive else { return }
                    ProgressSync.applyPeersIfNewer(
                        context: sharedModelContainer.mainContext,
                        content: contentLoader,
                        defaults: UITestMode.defaults
                    )
                    ProgressSync.exportIfStale(
                        context: sharedModelContainer.mainContext,
                        defaults: UITestMode.defaults
                    )
                }
        }
        .modelContainer(sharedModelContainer)
        // An answer given just before leaving the app is still inside the
        // export delay, and a suspended app would not get to it.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { ProgressAutoExport.flush() }
        }
    }
}
