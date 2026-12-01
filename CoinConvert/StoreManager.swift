import Foundation
import StoreKit

@MainActor
class StoreManager: ObservableObject {

    // MARK: - Development Flag
    // Set to true to enable Pro features without purchase (for testing only)
    private let ENABLE_PRO_FOR_DEVELOPMENT = false

    // MARK: - Published Properties
    @Published var isPro: Bool = false
    @Published var hasLifetime: Bool = false
    /// False until the first purchase check finishes, so the app can wait
    /// instead of flashing the paywall at subscribers.
    @Published var hasCheckedEntitlements: Bool = false
    @Published var isLoading: Bool = false
    @Published var products: [Product] = []
    @Published var secretUnlocked: Bool = false  // Secret unlock - persists until app force-close

    // MARK: - Product IDs
    // Weekly, monthly and the original lifetime are no longer sold, but anyone who
    // owns or subscribes to one of them keeps Pro, so every ID still counts below.
    static let weeklyID = "com.christianokeke.liveexchange.pro.weekly"
    static let monthlyID = "com.christianokeke.liveexchange.pro.monthly"
    static let lifetimeID = "com.christianokeke.liveexchange.pro.lifetime"
    static let lifetimeOfferID = "com.christianokeke.liveexchange.pro.lifetime.offer"
    static let productIDs = [weeklyID, monthlyID, lifetimeID, lifetimeOfferID]
    static let lifetimeIDs: Set<String> = [lifetimeID, lifetimeOfferID]

    /// The one thing the paywall sells: a one-time lifetime unlock (non-consumable).
    /// Its price is whatever App Store Connect has set for this ID.
    static let unlockID = lifetimeOfferID
    var unlockProduct: Product? { products.first { $0.id == Self.unlockID } }

    // MARK: - Transaction Updates
    private var updateListenerTask: Task<Void, Error>? = nil

    // MARK: - Initialization
    init() {
        updateListenerTask = listenForTransactions()

        Task {
            await loadProducts()
            await updateProStatus()
        }
    }

    deinit {
        updateListenerTask?.cancel()
    }

    // MARK: - Product Loading
    func loadProducts() async {
        isLoading = true
        defer { isLoading = false }

        do {
            // Only the unlock is offered; the older products are still checked in updateProStatus().
            let loadedProducts = try await Product.products(for: [Self.unlockID])

            DispatchQueue.main.async {
                self.products = loadedProducts
                print("✅ Loaded \(loadedProducts.count) products")
            }
        } catch {
            print("❌ Failed to load products: \(error)")
        }
    }

    // MARK: - Purchase
    func purchase(_ product: Product) async throws -> Bool {
        isLoading = true
        defer { isLoading = false }

        let result = try await product.purchase()

        switch result {
        case .success(let verification):
            let transaction = try StoreManager.checkVerified(verification)
            await updateProStatus()
            await transaction.finish()
            print("✅ Purchase successful")
            return true

        case .userCancelled:
            print("ℹ️ User cancelled purchase")
            return false

        case .pending:
            print("⏳ Purchase pending")
            return false

        @unknown default:
            print("⚠️ Unknown purchase result")
            return false
        }
    }

    // MARK: - Restore Purchases
    func restorePurchases() async {
        isLoading = true
        defer { isLoading = false }

        do {
            try await AppStore.sync()
            await updateProStatus()
            print("✅ Purchases restored")
        } catch {
            print("❌ Failed to restore purchases: \(error)")
        }
    }

    // MARK: - Pro Status
    func updateProStatus() async {
        if ENABLE_PRO_FOR_DEVELOPMENT || ScreenshotDemo.isPro {
            DispatchQueue.main.async {
                self.isPro = true
                self.hasCheckedEntitlements = true
                print("🔓 Pro features enabled (development mode)")
            }
            return
        }

        // Check secret unlock first
        if secretUnlocked {
            DispatchQueue.main.async {
                self.isPro = true
                self.hasCheckedEntitlements = true
                print("🔓 Pro features unlocked (secret code)")
            }
            return
        }

        var isProUser = false
        var ownsLifetime = false

        for await result in Transaction.currentEntitlements {
            do {
                let transaction = try StoreManager.checkVerified(result)

                if Self.productIDs.contains(transaction.productID), transaction.revocationDate == nil {
                    isProUser = true
                    if Self.lifetimeIDs.contains(transaction.productID) {
                        ownsLifetime = true
                    }
                }
            } catch {
                print("❌ Transaction verification failed: \(error)")
            }
        }

        DispatchQueue.main.async {
            self.isPro = isProUser
            self.hasLifetime = ownsLifetime
            self.hasCheckedEntitlements = true
            print(self.isPro ? "✅ User is Pro" : "ℹ️ User is Free")
        }
    }

    // MARK: - Transaction Listener
    func listenForTransactions() -> Task<Void, Error> {
        return Task.detached {
            for await result in Transaction.updates {
                do {
                    let transaction = try StoreManager.checkVerified(result)

                    Task { @MainActor in
                        await self.updateProStatus()
                    }

                    await transaction.finish()
                } catch {
                    print("❌ Transaction verification failed: \(error)")
                }
            }
        }
    }

    // MARK: - Transaction Verification
    nonisolated static func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified:
            throw StoreError.failedVerification
        case .verified(let safe):
            return safe
        }
    }
}

// MARK: - Free Scans

/// Free users get a few camera scans a day; typed conversions are always free and
/// unlimited. The count lives in UserDefaults under the local calendar date, so it
/// starts over at local midnight and a time-zone change on the same date keeps it.
/// A sweep over a shelf counts once: after a scan is counted, further price locks
/// convert for free until `burstWindow` passes with no lock.
enum FreeScans {
    static let dailyLimit = 5
    static let burstWindow: TimeInterval = 8
    static let countKey = "freeScans.count"
    static let dateKey = "freeScans.date"

    /// The local calendar date, e.g. "2026-12-01", as stored under `dateKey`.
    static func today(_ now: Date = Date()) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Free scans left today, given the stored count and the date it was counted on.
    static func remaining(count: Int, date: String, now: Date = Date()) -> Int {
        date == today(now) ? max(dailyLimit - count, 0) : dailyLimit
    }
}

// MARK: - Store Errors
enum StoreError: Error {
    case failedVerification
}
