import SwiftUI
import StoreKit

struct ContentView: View {
    @EnvironmentObject var exchangeRateManager: ExchangeRateManager
    @EnvironmentObject var currencyManager: CurrencyManager
    @EnvironmentObject var storeManager: StoreManager
    @EnvironmentObject var locationDetector: LocationCurrencyDetector
    // Launch arg `-initialTab N` opens another tab for screenshots.
    @State private var selectedTab = UserDefaults.standard.integer(forKey: "initialTab")
    @State private var converterMode: ConverterTab.Mode = ScreenshotDemo.startsInScan ? .scan : .calculator
    @State private var showPaywall = false
    @AppStorage(OnboardingState.key) private var hasOnboarded = false

    var body: some View {
        Group {
            if storeManager.isPro || storeManager.hasCheckedEntitlements {
                // Free users use the app freely; the paywall opens only when they try a
                // scan past today's free scans (or tap Unlock in Settings).
                mainTabs
                    .fullScreenCover(isPresented: $showPaywall) {
                        PaywallView(onClose: { showPaywall = false })
                            .environmentObject(storeManager)
                    }
                    .onChange(of: storeManager.isPro) { _, isPro in
                        if isPro { showPaywall = false }
                    }
                    .onAppear { if ScreenshotDemo.opensPaywall { showPaywall = true } }
            } else {
                // Brief logo while the purchase check runs, so the app doesn't flicker.
                LowPolyLogo(shimmer: false)
                    .frame(width: 96, height: 96)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppTheme.background)
            }
        }
        .font(.app(17))
        .fullScreenCover(isPresented: Binding(get: { !hasOnboarded }, set: { hasOnboarded = !$0 })) {
            OnboardingView {
                selectedTab = AppTab.convert
                hasOnboarded = true
                locationDetector.detectCountry { currencyManager.applyDetectedCountry($0) }
            }
            .environmentObject(exchangeRateManager)
            .environmentObject(currencyManager)
            .environmentObject(locationDetector)
        }
    }

    private var mainTabs: some View {
        VStack(spacing: 0) {
            TabView(selection: $selectedTab) {
                ConverterTab(mode: $converterMode, onScanLimitReached: { showPaywall = true })
                    .toolbar(.hidden, for: .tabBar)
                    .tag(AppTab.convert)

                SettingsView(selectedTab: $selectedTab, onUnlock: { showPaywall = true })
                    .toolbar(.hidden, for: .tabBar)
                    .tag(AppTab.settings)
            }

            // Docked at the bottom like a standard iOS tab bar, in the app's background.
            AppTabBar(selectedTab: $selectedTab, mode: $converterMode)
        }
    }
}

// MARK: - Tab Bar

/// Tab indices, in the order shown in the bar.
enum AppTab {
    static let convert = 0
    static let settings = 1
}

/// Standard docked tab bar with low-poly icons; the selected one is in full color
/// with a gold dot, the others greyed. Calculator and Scan are two modes of the same Convert screen, so the
/// currency cards (and a scanned price) carry across.
struct AppTabBar: View {
    @Binding var selectedTab: Int
    @Binding var mode: ConverterTab.Mode

    private enum Item: CaseIterable {
        case calculator, scan, settings

        var art: LowPolyIcon.Kind {
            switch self {
            case .calculator: return .calculator
            case .scan: return .tag
            case .settings: return .gear
            }
        }

        var label: String {
            switch self {
            case .calculator: return String(localized: "Calculator")
            case .scan: return String(localized: "Scan")
            case .settings: return String(localized: "Settings")
            }
        }
    }

    private func isSelected(_ item: Item) -> Bool {
        switch item {
        case .calculator: return selectedTab == AppTab.convert && mode == .calculator
        case .scan: return selectedTab == AppTab.convert && mode == .scan
        case .settings: return selectedTab == AppTab.settings
        }
    }

    private func select(_ item: Item) {
        switch item {
        case .calculator:
            selectedTab = AppTab.convert
            mode = .calculator
        case .scan:
            selectedTab = AppTab.convert
            mode = .scan
        case .settings:
            selectedTab = AppTab.settings
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.black.opacity(0.08))
                .frame(height: 0.5)

            HStack(spacing: 0) {
                ForEach(Item.allCases, id: \.self) { item in
                    let selected = isSelected(item)
                    Button(action: { select(item) }) {
                        VStack(spacing: 5) {
                            LowPolyIcon(kind: item.art, shimmer: item == .scan)
                                .frame(width: item == .scan ? 42 : 30, height: item == .scan ? 42 : 30)
                                .frame(height: 42)
                                // Unselected tabs sit back in grey, like a standard tab bar.
                                .saturation(selected ? 1 : 0)
                                .opacity(selected ? 1 : 0.45)
                            Rectangle()
                                .fill(AppTheme.gold)
                                .frame(width: 5, height: 5)
                                .opacity(selected ? 1 : 0)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .animation(.easeOut(duration: 0.2), value: selected)
                    }
                    .accessibilityLabel(item.label)
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                }
            }
            .padding(.vertical, 6)
        }
        .background(AppTheme.background.ignoresSafeArea(edges: .bottom))
    }
}

// MARK: - Currency Conversion Header (shared between tabs)

struct CurrencyConversionHeader: View {
    @EnvironmentObject var currencyManager: CurrencyManager
    let sourceAmount: Double
    let convertedAmount: Double
    var onSourceTap: (() -> Void)?
    var onDestinationTap: (() -> Void)?
    /// Override what happens when a currency is picked (e.g. to gate it behind Pro).
    var selectSource: ((Currency) -> Void)?
    var selectDestination: ((Currency) -> Void)?

    @State private var showingSourcePicker = false
    @State private var showingDestinationPicker = false

    var body: some View {
        HStack(spacing: 0) {
            // Source currency & amount
            Button(action: {
                showingSourcePicker = true
            }) {
                VStack(spacing: 4) {
                    Text(currencyManager.sourceCurrency.flag)
                        .font(.app(28, .bold))
                    Text(currencyManager.sourceCurrency.code)
                        .font(.app(12))
                        .foregroundColor(AppTheme.secondaryText)
                    Text(formatCurrency(sourceAmount, currency: currencyManager.sourceCurrency))
                        .font(.app(15, .semibold))
                        .foregroundColor(AppTheme.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
            .sheet(isPresented: $showingSourcePicker) {
                CurrencyListView(selectedCurrency: Binding(
                    get: { currencyManager.sourceCurrency },
                    set: { selectSource?($0) ?? currencyManager.setSourceCurrency($0) }
                ))
            }

            // Arrow with swap button
            Button(action: {
                withAnimation(.spring(response: 0.3)) {
                    currencyManager.swapCurrencies()
                }
            }) {
                Image(systemName: "arrow.left.arrow.right.circle.fill")
                    .font(.app(28, .bold))
                    .foregroundColor(AppTheme.gold)
            }

            // Destination currency & amount
            Button(action: {
                showingDestinationPicker = true
            }) {
                VStack(spacing: 4) {
                    Text(currencyManager.destinationCurrency.flag)
                        .font(.app(28, .bold))
                    Text(currencyManager.destinationCurrency.code)
                        .font(.app(12))
                        .foregroundColor(AppTheme.secondaryText)
                    Text(formatCurrency(convertedAmount, currency: currencyManager.destinationCurrency))
                        .font(.app(15, .bold))
                        .foregroundColor(AppTheme.gold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
            .sheet(isPresented: $showingDestinationPicker) {
                CurrencyListView(selectedCurrency: Binding(
                    get: { currencyManager.destinationCurrency },
                    set: { selectDestination?($0) ?? currencyManager.setDestinationCurrency($0) }
                ))
            }
        }
        .padding()
        .background(AppTheme.cardBackground)
        .cornerRadius(AppTheme.cornerRadius)
        .shadow(color: AppTheme.shadowColor, radius: AppTheme.shadowRadius, x: 0, y: 4)
    }

    private func formatCurrency(_ amount: Double, currency: Currency) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency.code
        formatter.currencySymbol = currency.symbol
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: amount)) ?? "\(currency.symbol)\(amount)"
    }
}

// MARK: - Converter Tab

/// The main screen: flag cards on top, then the keypad or the camera (switched
/// from the tab bar). Switching from Scan to Calculator carries the scanned
/// price over so you can do math on it.
struct ConverterTab: View {
    enum Mode { case calculator, scan }
    @EnvironmentObject var exchangeRateManager: ExchangeRateManager
    @EnvironmentObject var currencyManager: CurrencyManager

    @Binding var mode: Mode
    var onScanLimitReached: () -> Void = {}
    @State private var calculatorDisplay = "0"
    @State private var calculatorResult: Double?
    @State private var calculatorConverted: Double?
    @State private var scannedAmount: Double?
    @State private var convertedAmount: Double?
    @Environment(\.requestReview) private var requestReview

    var body: some View {
        VStack(spacing: 12) {
            ScanReadout(
                sourceAmount: mode == .scan ? scannedAmount : calculatorResult,
                convertedAmount: mode == .scan ? convertedAmount : calculatorConverted,
                selectSource: currencyManager.setSourceCurrency,
                selectDestination: currencyManager.setDestinationCurrency,
                popsOnChange: mode == .scan
            )
            .frame(height: 150)

            Group {
                switch mode {
                case .calculator:
                    CalculatorView(
                        displayValue: $calculatorDisplay,
                        calculatedResult: $calculatorResult,
                        onResultChanged: { updateCalculatorConversion(from: $0) }
                    )
                case .scan:
                    ScannerView(scannedAmount: $scannedAmount, convertedAmount: $convertedAmount, isActive: true,
                                onScanLimitReached: onScanLimitReached)
                }
            }
            .frame(maxHeight: .infinity)
            .clipShape(Rectangle())
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(AppTheme.background)
        .onAppear {
            if let value = ScreenshotDemo.calculatorValue {
                calculatorDisplay = formatNumber(value)
                calculatorResult = value
                updateCalculatorConversion(from: value)
            }
        }
        .onChange(of: mode) { _, newMode in
            switch newMode {
            case .calculator:
                // Carry the scanned price into the calculator.
                if let amount = scannedAmount {
                    calculatorDisplay = formatNumber(amount)
                    calculatorResult = amount
                    updateCalculatorConversion(from: amount)
                }
            case .scan:
                scannedAmount = nil
                convertedAmount = nil
            }
        }
        .onChange(of: scannedAmount) { _, newValue in
            if let amount = newValue {
                convertedAmount = convert(amount)
                if ReviewPrompt.recordSuccessfulScan() {
                    // Let the converted price land first, then ask.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        requestReview()
                    }
                }
            }
        }
        .onChange(of: currencyManager.sourceCurrency) { _, _ in refreshConversions() }
        .onChange(of: currencyManager.destinationCurrency) { _, _ in refreshConversions() }
    }

    private func convert(_ amount: Double) -> Double? {
        exchangeRateManager.convert(amount: amount, from: currencyManager.sourceCurrency, to: currencyManager.destinationCurrency)
    }

    private func refreshConversions() {
        updateCalculatorConversion(from: calculatorResult ?? 0)
        if let amount = scannedAmount {
            convertedAmount = convert(amount)
        }
    }

    private func updateCalculatorConversion(from value: Double) {
        calculatorConverted = convert(value)
    }

    private func formatNumber(_ number: Double) -> String {
        if number.truncatingRemainder(dividingBy: 1) == 0 && abs(number) < 1e10 {
            return String(format: "%.0f", number)
        }
        return String(format: "%.2f", number)
    }
}

// MARK: - Paywall

/// Full-screen unlock screen, opened when a free user tries a scan past today's
/// free scans (or from Settings). One offer: a one-time lifetime unlock.
struct PaywallView: View {
    @EnvironmentObject var storeManager: StoreManager
    let onClose: () -> Void

    @State private var showPurchaseError = false
    @State private var purchaseErrorMessage = ""
    @State private var showProductLoadError = false

    // Secret unlock sequence: left dot 4 times
    @State private var secretTapCount: Int = 0
    private let requiredTaps = 4

    var body: some View {
        ZStack(alignment: .topLeading) {
            FallingFlagsView()
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 28) {
                    Spacer().frame(height: 40)

                    AppLogoView()
                        .frame(width: 110, height: 110)
                        .clipShape(Rectangle())
                        .shadow(color: Color.black.opacity(0.15), radius: 10, x: 0, y: 5)

                    VStack(spacing: 10) {
                        Text("Unlimited Scans")
                            .font(.app(30, .bold))
                            .foregroundColor(AppTheme.primaryText)
                        Text("Free includes \(FreeScans.dailyLimit) camera scans a day. Unlock Tagwise to scan every price tag you see, on every trip. Typed conversions stay free.")
                            .font(.app(15))
                            .foregroundColor(AppTheme.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 32)

                    offer

                    Button(action: { Task { await storeManager.restorePurchases() } }) {
                        Text("Restore Purchases")
                            .font(.app(14))
                            .foregroundColor(AppTheme.secondaryText)
                    }
                    .disabled(storeManager.isLoading)

                    HStack(spacing: 12) {
                        Link("Privacy Policy", destination: URL(string: "https://okekedev.github.io/CoinConvert/privacy.html")!)
                        Text("•").foregroundColor(AppTheme.secondaryText.opacity(0.5))
                        Link("Terms of Use", destination: URL(string: "https://okekedev.github.io/CoinConvert/terms.html")!)
                    }
                    .font(.app(11))
                    .foregroundColor(AppTheme.secondaryText.opacity(0.7))

                    secretDots
                }
                .frame(maxWidth: .infinity)
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.app(15, .bold))
                    .foregroundColor(AppTheme.secondaryText)
                    .frame(width: 36, height: 36)
                    .background(AppTheme.secondaryBackground, in: Rectangle())
            }
            .padding(.leading, 16)
            .padding(.top, 8)
            .accessibilityLabel("Close")
        }
        .font(.app(17))
        .background(AppTheme.background)
        .alert("Purchase Error", isPresented: $showPurchaseError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(purchaseErrorMessage)
        }
    }

    @ViewBuilder
    private var offer: some View {
        if let product = storeManager.unlockProduct {
            VStack(spacing: 6) {
                Text(product.displayPrice)
                    .font(.app(44, .bold))
                    .foregroundColor(AppTheme.primaryText)
                Text("Lifetime unlock")
                    .font(.app(14, .semibold))
                    .foregroundColor(AppTheme.darkGold)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .overlay(Rectangle().stroke(AppTheme.gold, lineWidth: 2))

            Button(action: {
                Task {
                    do {
                        _ = try await storeManager.purchase(product)
                    } catch {
                        purchaseErrorMessage = String(localized: "Couldn't complete the purchase. Try again.")
                        showPurchaseError = true
                    }
                }
            }) {
                Group {
                    if storeManager.isLoading {
                        ProgressView().progressViewStyle(CircularProgressViewStyle(tint: .white))
                    } else {
                        Text("Unlock Forever for \(product.displayPrice)")
                            .font(.app(18, .bold))
                    }
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(LinearGradient(colors: [AppTheme.gold, AppTheme.darkGold], startPoint: .top, endPoint: .bottom))
                .cornerRadius(AppTheme.cornerRadius)
                .shadow(color: AppTheme.shadowColor, radius: 6, x: 0, y: 3)
            }
            .disabled(storeManager.isLoading)
            .padding(.horizontal, 24)

            Text("One-time purchase, no subscription.")
                .font(.app(11))
                .foregroundColor(AppTheme.secondaryText.opacity(0.8))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        } else if showProductLoadError {
            VStack(spacing: 16) {
                Text("Couldn't load the price. Check your connection.")
                    .font(.app(15, .semibold))
                    .foregroundColor(AppTheme.secondaryText)
                Button(action: {
                    showProductLoadError = false
                    Task {
                        await storeManager.loadProducts()
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if storeManager.unlockProduct == nil { showProductLoadError = true }
                    }
                }) {
                    Text("Try again")
                        .font(.app(17, .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 40)
                        .padding(.vertical, 14)
                        .background(AppTheme.gold)
                        .cornerRadius(AppTheme.cornerRadius)
                }
            }
        } else {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: AppTheme.gold))
                .onAppear {
                    Task {
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                        if storeManager.unlockProduct == nil { showProductLoadError = true }
                    }
                }
        }
    }

    private var secretDots: some View {
        HStack(spacing: 24) {
            ForEach(0..<3, id: \.self) { index in
                Rectangle()
                    .fill(AppTheme.blue)
                    .frame(width: 10, height: 10)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .onTapGesture { handleSecretTap(index) }
            }
        }
        .padding(.bottom, 30)
    }

    private func handleSecretTap(_ dotIndex: Int) {
        // Only taps on the left dot count; any other dot resets.
        guard dotIndex == 0 else {
            secretTapCount = 0
            return
        }
        secretTapCount += 1
        if secretTapCount >= requiredTaps {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            storeManager.secretUnlocked = true
            Task { await storeManager.updateProStatus() }
            secretTapCount = 0
        }
    }
}

// MARK: - Falling Item Model
struct FallingItem: Identifiable {
    let id = UUID()
    var symbol: String
    var position: CGPoint
    var size: CGFloat
    var speed: CGFloat
    var opacity: Double
}

// MARK: - Falling Flags Background (Canvas-based for performance)
struct FallingFlagsView: View {
    @State private var items: [FallingItem] = []

    // Currency flags and symbols to display
    private let symbols: [String] = [
        "🇺🇸", "🇪🇺", "🇬🇧", "🇯🇵", "🇨🇦", "🇦🇺", "🇨🇭", "🇨🇳",
        "🇮🇳", "🇧🇷", "🇲🇽", "🇰🇷", "🇸🇬", "🇭🇰", "🇳🇿", "🇸🇪",
        "🇳🇴", "🇩🇰", "🇿🇦", "🇹🇭", "🇵🇭", "🇮🇩", "🇲🇾", "🇻🇳",
        "$", "€", "£", "¥", "₹", "₩", "₽", "₿", "💰", "💵", "💴", "💶", "💷"
    ]

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        for item in items {
                            context.opacity = item.opacity
                            context.draw(
                                Text(item.symbol).font(.system(size: item.size)),
                                at: item.position
                            )
                        }
                    }
                    .onChange(of: timeline.date) {
                        updateItems(in: geometry.size)
                    }
                }

                // White gradient overlay for softer look
                LinearGradient(
                    colors: [
                        Color(.systemBackground).opacity(0.15),
                        Color(.systemBackground).opacity(0.05),
                        Color(.systemBackground).opacity(0.15)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .onAppear {
            items = createInitialItems(in: UIScreen.main.bounds.size)
        }
    }

    private func createInitialItems(in size: CGSize) -> [FallingItem] {
        var initialItems: [FallingItem] = []
        for _ in 0..<40 {
            initialItems.append(createItem(in: size, isInitial: true))
        }
        return initialItems
    }

    private func createItem(in size: CGSize, isInitial: Bool = false) -> FallingItem {
        let symbol = symbols.randomElement()!
        let x = CGFloat.random(in: 0...size.width)
        let y = isInitial ? CGFloat.random(in: 0...size.height) : -30
        let itemSize = CGFloat.random(in: 18...35)
        let speed = CGFloat.random(in: 0.8...2.5)
        let opacity = Double.random(in: 0.08...0.18)

        return FallingItem(
            symbol: symbol,
            position: CGPoint(x: x, y: y),
            size: itemSize,
            speed: speed,
            opacity: opacity
        )
    }

    private func updateItems(in size: CGSize) {
        for i in 0..<items.count {
            items[i].position.y += items[i].speed

            // Reset item if it goes off screen
            if items[i].position.y > size.height + 30 {
                items[i] = createItem(in: size)
            }
        }

        // Add new items periodically
        if items.count < 60 && Int.random(in: 0...15) == 0 {
            items.append(createItem(in: size))
        }
    }
}

// MARK: - App Logo View
struct AppLogoView: View {
    var body: some View {
        LowPolyLogo()
            .padding(14)
            .background(Color.white)
    }
}

// MARK: - Review Prompt

/// Asks for a rating after successful scans on 3 different days, then waits
/// 90 days before asking again (Apple also caps the prompt at 3 per year).
enum ReviewPrompt {
    private static let scanDaysKey = "reviewPrompt.scanDays"
    private static let lastAskedKey = "reviewPrompt.lastAsked"
    private static let requiredDays = 3
    private static let cooldown: TimeInterval = 90 * 24 * 60 * 60

    static func recordSuccessfulScan(now: Date = Date()) -> Bool {
        let defaults = UserDefaults.standard
        let today = Calendar.current.startOfDay(for: now).timeIntervalSince1970
        var days = Set(defaults.array(forKey: scanDaysKey) as? [Double] ?? [])
        guard days.insert(today).inserted else { return false }
        defaults.set(Array(days), forKey: scanDaysKey)

        let lastAsked = defaults.double(forKey: lastAskedKey)
        guard days.count >= requiredDays,
              now.timeIntervalSince1970 - lastAsked >= cooldown else { return false }
        defaults.set(now.timeIntervalSince1970, forKey: lastAskedKey)
        defaults.set([Double](), forKey: scanDaysKey)
        return true
    }
}
