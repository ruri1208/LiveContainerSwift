//
// SimulatorModeController.swift
// App
//
// Pure Swift runtime hook for native guest app UI launches.
// Auto-enables 9:16 portrait simulator mode when Info.plist UIDeviceFamily
// contains 1 (iPhone) and excludes 2 (iPad), clamping width to screen width.
//

import UIKit
import ObjectiveC

@MainActor
final class SimulatorModeController {
    
    static let shared = SimulatorModeController()
    
    private(set) var isArmedForNativeGuest = false
    private(set) var activeGuestBundleIdentifier: String?
    private(set) var targetSimulatorSize: CGSize = .zero
    
    private var hasSwizzledUIWindow = false
    
    private init() {}
    
    /// Call right before launching/loading a native guest app.
    /// Returns true if 9:16 portrait simulator mode is armed for this guest.
    @discardableResult
    func prepareForNativeGuestLaunch(
        bundleURL: URL,
        screenSize: CGSize? = nil,
        fileManager: FileManager = .default
    ) -> Bool {
        let infoDict = Self.loadInfoPlist(
            from: bundleURL,
            fileManager: fileManager
        )
        let bundleID = infoDict?["CFBundleIdentifier"] as? String
        
        guard Self.shouldEnablePortraitSimulator(infoDictionary: infoDict) else {
            disarm()
            return false
        }
        
        let referenceSize = screenSize ?? Self.currentScreenSize()
        targetSimulatorSize = Self.computePortrait9x16Size(
            availableSize: referenceSize
        )
        activeGuestBundleIdentifier = bundleID
        isArmedForNativeGuest = true
        
        installNativeWindowHooksIfNeeded()
        return true
    }
    
    /// Disarms simulator adjustment when returning to host or stopping guest launch.
    func disarm() {
        isArmedForNativeGuest = false
        activeGuestBundleIdentifier = nil
        targetSimulatorSize = .zero
    }
    
    /// Checks whether UIDeviceFamily includes 1 (iPhone) and does not include 2 (iPad).
    static func shouldEnablePortraitSimulator(
        infoDictionary: [String: Any]?
    ) -> Bool {
        guard let rawFamily = infoDictionary?["UIDeviceFamily"] else {
            return false
        }
        
        let values: [Int]
        if let intArray = rawFamily as? [Int] {
            values = intArray
        } else if let nsNumbers = rawFamily as? [NSNumber] {
            values = nsNumbers.map { $0.intValue }
        } else if let strings = rawFamily as? [String] {
            values = strings.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        } else {
            return false
        }
        
        let familySet = Set(values)
        return familySet.contains(1) && !familySet.contains(2)
    }
    
    static func currentScreenSize() -> CGSize {
        let screenBoundsSize = UIScreen.main.bounds.size
        if screenBoundsSize.width > 0, screenBoundsSize.height > 0 {
            return screenBoundsSize
        }
        
        for scene in UIApplication.shared.connectedScenes {
            if let windowScene = scene as? UIWindowScene {
                let sceneBoundsSize = windowScene.screen.bounds.size
                if sceneBoundsSize.width > 0, sceneBoundsSize.height > 0 {
                    return sceneBoundsSize
                }
            }
        }
        
        return CGSize(width: 390, height: 844)
    }
    
    /// Computes a 9:16 portrait size and clamps width so it never exceeds screen width.
    static func computePortrait9x16Size(
        availableSize: CGSize
    ) -> CGSize {
        let maxWidth = max(1, availableSize.width)
        let maxHeight = max(1, availableSize.height)
        
        var targetHeight = maxHeight
        var targetWidth = targetHeight * (9.0 / 16.0)
        
        // If calculated width is wider than screen width, clamp width to screen width.
        if targetWidth > maxWidth {
            targetWidth = maxWidth
        }
        
        let proportionalHeight = targetWidth * (16.0 / 9.0)
        if proportionalHeight <= maxHeight {
            targetHeight = proportionalHeight
        } else {
            targetHeight = maxHeight
            targetWidth = min(maxWidth, targetHeight * (9.0 / 16.0))
        }
        
        return CGSize(
            width: floor(targetWidth),
            height: floor(targetHeight)
        )
    }
    
    static func centered9x16Frame(
        in bounds: CGRect
    ) -> CGRect {
        let simSize = computePortrait9x16Size(availableSize: bounds.size)
        let width = min(simSize.width, bounds.width)
        let height = min(simSize.height, bounds.height)
        let originX = bounds.minX + floor((bounds.width - width) * 0.5)
        let originY = bounds.minY + floor((bounds.height - height) * 0.5)
        
        return CGRect(
            x: originX,
            y: originY,
            width: width,
            height: height
        )
    }
    
    private static func loadInfoPlist(
        from bundleURL: URL,
        fileManager: FileManager
    ) -> [String: Any]? {
        let infoPlistURL = bundleURL.appendingPathComponent("Info.plist")
        guard fileManager.fileExists(atPath: infoPlistURL.path),
              let data = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ) as? [String: Any] else {
            return nil
        }
        return plist
    }
    
    private func installNativeWindowHooksIfNeeded() {
        guard !hasSwizzledUIWindow else { return }
        hasSwizzledUIWindow = true
        
        swapInstanceMethod(
            targetClass: UIWindow.self,
            original: #selector(UIWindow.init(frame:)),
            swizzled: #selector(UIWindow.lc_nativeGuest_init(frame:))
        )
        
        swapInstanceMethod(
            targetClass: UIWindow.self,
            original: #selector(UIWindow.init(windowScene:)),
            swizzled: #selector(UIWindow.lc_nativeGuest_init(windowScene:))
        )
        
        swapInstanceMethod(
            targetClass: UIWindow.self,
            original: #selector(UIWindow.makeKeyAndVisible),
            swizzled: #selector(UIWindow.lc_nativeGuest_makeKeyAndVisible)
        )
    }
    
    private func swapInstanceMethod(
        targetClass: AnyClass,
        original: Selector,
        swizzled: Selector
    ) {
        guard let originalMethod = class_getInstanceMethod(targetClass, original),
              let swizzledMethod = class_getInstanceMethod(targetClass, swizzled) else {
            return
        }
        method_exchangeImplementations(originalMethod, swizzledMethod)
    }
}

private extension UIWindow {
    
    @objc func lc_nativeGuest_init(
        frame: CGRect
    ) -> UIWindow {
        var adjustedFrame = frame
        if SimulatorModeController.shared.isArmedForNativeGuest {
            let baseSize = (frame.width > 0 && frame.height > 0)
            ? frame.size
            : SimulatorModeController.currentScreenSize()
            adjustedFrame = SimulatorModeController.centered9x16Frame(
                in: CGRect(origin: .zero, size: baseSize)
            )
        }
        return self.lc_nativeGuest_init(frame: adjustedFrame)
    }
    
    @objc func lc_nativeGuest_init(
        windowScene: UIWindowScene
    ) -> UIWindow {
        let window = self.lc_nativeGuest_init(windowScene: windowScene)
        if SimulatorModeController.shared.isArmedForNativeGuest {
            let bounds = windowScene.coordinateSpace.bounds
            if bounds.width > 0, bounds.height > 0 {
                window.frame = SimulatorModeController.centered9x16Frame(in: bounds)
            }
        }
        return window
    }
    
    @objc func lc_nativeGuest_makeKeyAndVisible() {
        if SimulatorModeController.shared.isArmedForNativeGuest {
            let referenceBounds: CGRect
            if let sceneBounds = windowScene?.coordinateSpace.bounds,
               sceneBounds.width > 0,
               sceneBounds.height > 0 {
                referenceBounds = sceneBounds
            } else {
                let screenSize = SimulatorModeController.currentScreenSize()
                referenceBounds = CGRect(origin: .zero, size: screenSize)
            }
            self.frame = SimulatorModeController.centered9x16Frame(in: referenceBounds)
        }
        self.lc_nativeGuest_makeKeyAndVisible()
    }
}
