
import SwiftUI

// MARK: - StoreProjectAccent

enum StoreProjectAccent: String, Hashable {
    case purple
    case orange
    case cyan
    case blue
    
    var color: Color {
        switch self {
        case .purple:
            return Color(red: 0.58, green: 0.40, blue: 0.92)
        case .orange:
            return Color(red: 1.00, green: 0.56, blue: 0.25)
        case .cyan:
            return Color(red: 0.20, green: 0.75, blue: 0.88)
        case .blue:
            return Color(red: 0.28, green: 0.53, blue: 0.96)
        }
    }
    
    var gradient: [Color] {
        [
            color.opacity(0.95),
            color.opacity(0.55)
        ]
    }
}

// MARK: - StoreFeaturedApp

struct StoreFeaturedApp: Identifiable, Hashable {
    
    let id: String
    let name: String
    let subtitle: String
    let description: String
    let longDescription: String
    let symbol: String
    let accent: StoreProjectAccent
    let platform: String
    let repositoryURL: String
    let features: [String]
    
    static let all: [StoreFeaturedApp] = [
        
        // MARK: DiaryX
        
        StoreFeaturedApp(
            id: "diaryx",
            name: "DiaryX",
            subtitle: "Your Journal, Your Rules.",
            description: "A free-form canvas journal designed around privacy and personal customization.",
            longDescription: """
            DiaryX is a free-form canvas journaling and scrapbooking app for iOS and iPadOS.
            
            Create your own journal pages by freely arranging text, symbols, and imported images. Customize the appearance of your journal with personal backgrounds, toolbar icons, and colors.
            
            DiaryX is designed to keep your memories private. Journal data stays locally on your device without requiring an account or cloud service.
            """,
            symbol: "book.pages",
            accent: .purple,
            platform: "iOS · iPadOS",
            repositoryURL: "https://github.com/ruri1208/DiaryX",
            features: [
                "Free-form canvas with movable, scalable, and rotatable elements",
                "Custom backgrounds and toolbar icons",
                "Flexible text color customization",
                "Local sandbox storage",
                "Offline-first and privacy-focused design",
                "Export journal pages as PNG images"
            ]
        ),
        
        // MARK: ChargingPower
        
        StoreFeaturedApp(
            id: "chargingpower",
            name: "ChargingPower",
            subtitle: "Understand Your Charging Power.",
            description: "A lightweight USB-C charging monitor for real-time voltage, current, and power readings.",
            longDescription: """
            ChargingPower is a lightweight iOS USB-C charging monitor built with SwiftUI.
            
            It displays available hardware sensor readings for USB-C input voltage, current, and power.
            
            The app focuses on meaningful measurements instead of unnecessary estimates, with a live power chart and historical peak-power tracking.
            """,
            symbol: "bolt.fill",
            accent: .orange,
            platform: "iOS · iPadOS",
            repositoryURL: "https://github.com/ruri1208/ChargingPower",
            features: [
                "Real-time USB-C input voltage monitoring",
                "Real-time current monitoring",
                "USB-C input power display",
                "60-second power chart",
                "All-time peak power record",
                "Simple and focused monitoring interface"
            ]
        ),
        
        // MARK: FloatingIsland
        
        StoreFeaturedApp(
            id: "floatingisland",
            name: "FloatingIsland",
            subtitle: "System Monitoring, Always in View.",
            description: "An iOS system monitor that displays live metrics through Picture-in-Picture.",
            longDescription: """
            FloatingIsland, also known as IslandX, is a lightweight iOS system monitoring project built with SwiftUI.
            
            It uses Apple's Picture-in-Picture API to display system metrics in a floating interface, allowing information to remain visible while using other apps.
            
            Its interface includes a synchronized Dynamic Island-style preview and customizable metric layouts.
            """,
            symbol: "waveform.path.ecg",
            accent: .cyan,
            platform: "iOS · iPadOS",
            repositoryURL: "https://github.com/ruri1208/FloatingIsland",
            features: [
                "Picture-in-Picture system monitoring",
                "CPU usage display",
                "RAM usage display",
                "Disk capacity monitoring",
                "Network speed monitoring",
                "Combined metric layouts",
                "Dynamic in-app preview",
                "System load and thermal state indicators",
                "Sandbox cache management"
            ]
        ),
        
        // MARK: LiveContainerStudio
        
        StoreFeaturedApp(
            id: "livecontainerstudio",
            name: "LiveContainerStudio",
            subtitle: "A Pure Swift iOS Developer Hub.",
            description: "An integrated iOS Developer Hub combining an IPA container and a native Swift IDE with multi-target build support.",
            longDescription: """
            LiveContainerStudio, formerly known as LiveContainerSwift, is a lightweight, pure Swift iOS Developer Hub.
            
            It combines an IPA Container with an integrated Swift IDE, bringing app management, development, and project workflows together in one application.
            
            The IDE supports multi-target projects, allowing users to build an application together with its extensions and package them into a single IPA.
            
            The project emphasizes native Swift implementation, straightforward operation, and reliable behavior.
            """,
            symbol: "shippingbox.fill",
            accent: .blue,
            platform: "iOS · iPadOS",
            repositoryURL: "https://github.com/ruri1208/LiveContainerStudio",
            features: [
                "Native Swift IPA Container",
                "Guest App installation and management",
                "Per-app storage management",
                "Certificate and signing management",
                "Integrated Swift IDE",
                "On-device project building",
                "Multi-target application and extension builds",
                "IPA export workflow",
                "Unified Developer Hub interface"
            ]
        )
    ]
}

// MARK: - StoreView

struct StoreView: View {
    
    private let projects = StoreFeaturedApp.all
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    
                    headerSection
                    
                    featuredSection
                    
                    footerSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Store")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: StoreFeaturedApp.self) { project in
                StoreAppDetailView(project: project)
            }
        }
    }
    
    // MARK: Header
    
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            
            HStack(spacing: 8) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 13, weight: .semibold))
                
                Text("ORIGINAL PROJECTS")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(1.5)
            }
            .foregroundStyle(.secondary)
            
            Text("Discover My Apps")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
            
            Text("""
            A collection of original apps and projects, independently developed with a focus on functionality, simplicity, and thoughtful design.
            """)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            
            HStack(spacing: 8) {
                Label("4 Original Projects", systemImage: "square.stack.3d.up.fill")
                Spacer()
                Label("Built with Swift", systemImage: "swift")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    
    // MARK: Featured Projects
    
    private var featuredSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            
            HStack {
                Text("Featured Apps")
                    .font(.title3.weight(.bold))
                
                Spacer()
                
                Text("\(projects.count) PROJECTS")
                    .font(.caption2.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(.secondary)
            }
            
            VStack(spacing: 12) {
                ForEach(projects) { project in
                    NavigationLink(value: project) {
                        StoreProjectCard(project: project)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
    
    // MARK: Footer
    
    private var footerSection: some View {
        VStack(spacing: 14) {
            
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
            
            VStack(spacing: 8) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.secondary)
                
                Text("Independent Development")
                    .font(.headline)
                
                Text("""
                Created and maintained independently. Explore the source code, development progress, and releases on GitHub.
                """)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                
                Link(
                    destination: URL(
                        string: "https://github.com/ruri1208?tab=repositories"
                    )!
                ) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                        Text("Explore GitHub")
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(
                        Color.primary.opacity(0.06),
                        in: Capsule()
                    )
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }
}

// MARK: - StoreProjectCard

struct StoreProjectCard: View {
    
    let project: StoreFeaturedApp
    
    var body: some View {
        HStack(spacing: 15) {
            
            projectIcon
            
            VStack(alignment: .leading, spacing: 6) {
                
                HStack(spacing: 6) {
                    Text(project.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    
                    Spacer(minLength: 0)
                    
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                
                Text(project.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                
                HStack(spacing: 6) {
                    Circle()
                        .fill(project.accent.color)
                        .frame(width: 6, height: 6)
                    
                    Text(project.platform)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(
            RoundedRectangle(
                cornerRadius: 20,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: 20,
                style: .continuous
            )
            .strokeBorder(
                Color.primary.opacity(0.04),
                lineWidth: 1
            )
        }
        .contentShape(
            RoundedRectangle(
                cornerRadius: 20,
                style: .continuous
            )
        )
    }
    
    private var projectIcon: some View {
        ZStack {
            RoundedRectangle(
                cornerRadius: 17,
                style: .continuous
            )
            .fill(
                LinearGradient(
                    colors: project.accent.gradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            
            Image(systemName: project.symbol)
                .font(.system(size: 27, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 64, height: 64)
    }
}

// MARK: - StoreAppDetailView

struct StoreAppDetailView: View {
    
    let project: StoreFeaturedApp
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                
                heroSection
                
                descriptionSection
                
                featuresSection
                
                repositorySection
                
                disclaimerSection
            }
            .padding(20)
            .padding(.bottom, 32)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
    }
    
    // MARK: Hero
    
    private var heroSection: some View {
        VStack(spacing: 16) {
            
            ZStack {
                RoundedRectangle(
                    cornerRadius: 30,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        colors: project.accent.gradient,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                
                Image(systemName: project.symbol)
                    .font(.system(size: 58, weight: .medium))
                    .foregroundStyle(.white)
            }
            .frame(height: 180)
            
            VStack(spacing: 7) {
                Text(project.name)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                
                Text(project.subtitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                
                Text(project.platform)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(project.accent.color)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        project.accent.color.opacity(0.10),
                        in: Capsule()
                    )
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
    }
    
    // MARK: Description
    
    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            
            sectionTitle("About This Project", symbol: "info.circle.fill")
            
            Text(project.longDescription)
                .font(.body)
                .foregroundStyle(.secondary)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    // MARK: Features
    
    private var featuresSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            
            sectionTitle("Key Features", symbol: "sparkles")
            
            VStack(alignment: .leading, spacing: 13) {
                ForEach(project.features, id: \.self) { feature in
                    HStack(alignment: .top, spacing: 11) {
                        
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(project.accent.color)
                            .padding(.top, 2)
                        
                        Text(feature)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(
                RoundedRectangle(
                    cornerRadius: 18,
                    style: .continuous
                )
            )
        }
    }
    
    // MARK: Repository
    
    private var repositorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            
            sectionTitle("Project Repository", symbol: "chevron.left.forwardslash.chevron.right")
            
            VStack(alignment: .leading, spacing: 12) {
                
                HStack(spacing: 12) {
                    Image(systemName: "github")
                        .font(.system(size: 28))
                        .foregroundStyle(.primary)
                    
                    VStack(alignment: .leading, spacing: 3) {
                        Text("GitHub Repository")
                            .font(.headline)
                        
                        Text("Source code and project information")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    
                    Spacer()
                }
                
                if let url = URL(string: project.repositoryURL) {
                    Link(destination: url) {
                        HStack {
                            Spacer()
                            
                            Text("View on GitHub")
                                .font(.subheadline.weight(.semibold))
                            
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.bold))
                            
                            Spacer()
                        }
                        .foregroundStyle(.white)
                        .padding(.vertical, 13)
                        .background(
                            project.accent.color,
                            in: RoundedRectangle(
                                cornerRadius: 13,
                                style: .continuous
                            )
                        )
                    }
                }
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(
                RoundedRectangle(
                    cornerRadius: 18,
                    style: .continuous
                )
            )
        }
    }
    
    // MARK: Disclaimer
    
    private var disclaimerSection: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            
            Text("Project information is provided for reference. Visit the GitHub repository for the latest source code, releases, requirements, and usage information.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }
    
    // MARK: Section Title
    
    private func sectionTitle(
        _ title: String,
        symbol: String
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(project.accent.color)
            
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
        }
    }
}
