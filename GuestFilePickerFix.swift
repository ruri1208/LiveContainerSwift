
//
// GuestFilePickerFix.swift
// App
//
// LiveContainer-compatible Guest Document Picker hooks.
//

import Foundation
import UIKit
import UniformTypeIdentifiers
import ObjectiveC
import Darwin
import CoreFoundation

enum GuestFilePickerFix {
    
    // MARK: - State
    
    private static let lock = NSLock()
    private static var installed = false
    private static var originalAllowsMultipleSelectionIMP: IMP?
    
    private static let itemAndFolderTypes: NSArray = NSArray(
        objects: UTType.item as AnyObject,
        UTType.folder as AnyObject
    )
    
    // MARK: - Installation
    
    static func install() {
        lock.lock()
        defer { lock.unlock() }
        
        guard !installed else { return }
        installed = true
        
        installMultipleSelectionHook()
        installDocumentPickerHook()
        installLegacyDocumentPickerHook()
        installDocumentBrowserHook()
        installUTTypeHook()
        installSecurityScopedResourceHook()
        installDOCConfigurationHook()
        
        NSLog("[GuestFilePickerFix] Hooks installed.")
    }
    
    // MARK: - Runtime Helpers
    
    private static func replaceInstanceMethod(
        _ cls: AnyClass,
        selector: Selector,
        block: Any
    ) -> IMP? {
        
        guard
            let method = class_getInstanceMethod(cls, selector),
            let encoding = method_getTypeEncoding(method)
        else {
            NSLog(
                "[GuestFilePickerFix] Missing instance method: %@",
                NSStringFromSelector(selector)
            )
            return nil
        }
        
        let replacement = imp_implementationWithBlock(block)
        
        return class_replaceMethod(
            cls,
            selector,
            replacement,
            encoding
        )
    }
    
    private static func replaceClassMethod(
        _ cls: AnyClass,
        selector: Selector,
        block: Any
    ) -> IMP? {
        
        guard
            let metaClass = object_getClass(cls),
            let method = class_getClassMethod(cls, selector),
            let encoding = method_getTypeEncoding(method)
        else {
            NSLog(
                "[GuestFilePickerFix] Missing class method: %@",
                NSStringFromSelector(selector)
            )
            return nil
        }
        
        let replacement = imp_implementationWithBlock(block)
        
        return class_replaceMethod(
            metaClass,
            selector,
            replacement,
            encoding
        )
    }
    
    // MARK: - Multiple Selection
    
    private static func installMultipleSelectionHook() {
        
        let setterSelector = NSSelectorFromString(
            "setAllowsMultipleSelection:"
        )
        
        let getterSelector = NSSelectorFromString(
            "allowsMultipleSelection"
        )
        
        guard
            let setterMethod = class_getInstanceMethod(
                UIDocumentPickerViewController.self,
                setterSelector
            ),
            let getterMethod = class_getInstanceMethod(
                UIDocumentPickerViewController.self,
                getterSelector
            )
        else {
            return
        }
        
        let originalSetter = method_getImplementation(setterMethod)
        let getter = method_getImplementation(getterMethod)
        
        originalAllowsMultipleSelectionIMP = originalSetter
        
        typealias Getter = @convention(c) (
            AnyObject,
            Selector
        ) -> Bool
        
        typealias Setter = @convention(c) (
            AnyObject,
            Selector,
            Bool
        ) -> Void
        
        let getterFunction = unsafeBitCast(
            getter,
            to: Getter.self
        )
        
        let setterFunction = unsafeBitCast(
            originalSetter,
            to: Setter.self
        )
        
        let block: @convention(block) (
            UIDocumentPickerViewController,
            Bool
        ) -> Void = { picker, _ in
            
            if getterFunction(picker, getterSelector) {
                return
            }
            
            setterFunction(
                picker,
                setterSelector,
                true
            )
        }
        
        _ = replaceInstanceMethod(
            UIDocumentPickerViewController.self,
            selector: setterSelector,
            block: block
        )
    }
    
    // MARK: - Modern Document Picker
    
    private static func installDocumentPickerHook() {
        
        let selector = NSSelectorFromString(
            "initForOpeningContentTypes:asCopy:"
        )
        
        guard let method = class_getInstanceMethod(
            UIDocumentPickerViewController.self,
            selector
        ) else {
            NSLog("[GuestFilePickerFix] Modern picker initializer unavailable.")
            return
        }
        
        let originalIMP = method_getImplementation(method)
        
        typealias Initializer = @convention(c) (
            AnyObject,
            Selector,
            NSArray,
            Bool
        ) -> Unmanaged<AnyObject>?
        
        let original = unsafeBitCast(
            originalIMP,
            to: Initializer.self
        )
        
        let block: @convention(block) (
            UIDocumentPickerViewController,
            NSArray,
            Bool
        ) -> AnyObject? = { picker, contentTypes, asCopy in
            
            let shouldEnableMultipleSelection =
            contentTypes.count == 1 &&
            (contentTypes.firstObject as? UTType) == UTType.folder
            
            let result = original(
                picker,
                selector,
                itemAndFolderTypes,
                true
            )?.takeRetainedValue()
            
            if shouldEnableMultipleSelection,
               let result = result as? UIDocumentPickerViewController,
               let setterIMP = originalAllowsMultipleSelectionIMP {
                
                typealias Setter = @convention(c) (
                    AnyObject,
                    Selector,
                    Bool
                ) -> Void
                
                let setter = unsafeBitCast(
                    setterIMP,
                    to: Setter.self
                )
                
                setter(
                    result,
                    NSSelectorFromString("setAllowsMultipleSelection:"),
                    true
                )
            }
            
            return result
        }
        
        _ = replaceInstanceMethod(
            UIDocumentPickerViewController.self,
            selector: selector,
            block: block
        )
    }
    
    // MARK: - Legacy Document Picker
    
    private static func installLegacyDocumentPickerHook() {
        
        let selector = NSSelectorFromString(
            "initWithDocumentTypes:inMode:"
        )
        
        let modernSelector = NSSelectorFromString(
            "initForOpeningContentTypes:asCopy:"
        )
        
        guard let modernMethod = class_getInstanceMethod(
            UIDocumentPickerViewController.self,
            modernSelector
        ) else {
            return
        }
        
        let modernIMP = method_getImplementation(modernMethod)
        
        typealias ModernInitializer = @convention(c) (
            AnyObject,
            Selector,
            NSArray,
            Bool
        ) -> Unmanaged<AnyObject>?
        
        let modernInitializer = unsafeBitCast(
            modernIMP,
            to: ModernInitializer.self
        )
        
        let block: @convention(block) (
            UIDocumentPickerViewController,
            NSArray,
            UInt
        ) -> AnyObject? = { picker, contentTypes, mode in
            
            return modernInitializer(
                picker,
                modernSelector,
                contentTypes,
                mode != 1
            )?.takeRetainedValue()
        }
        
        _ = replaceInstanceMethod(
            UIDocumentPickerViewController.self,
            selector: selector,
            block: block
        )
    }
    
    // MARK: - Document Browser
    
    private static func installDocumentBrowserHook() {
        
        let selector = NSSelectorFromString(
            "initForOpeningContentTypes:"
        )
        
        guard let method = class_getInstanceMethod(
            UIDocumentBrowserViewController.self,
            selector
        ) else {
            NSLog("[GuestFilePickerFix] Document Browser initializer unavailable.")
            return
        }
        
        let originalIMP = method_getImplementation(method)
        
        typealias Initializer = @convention(c) (
            AnyObject,
            Selector,
            NSArray
        ) -> Unmanaged<AnyObject>?
        
        let original = unsafeBitCast(
            originalIMP,
            to: Initializer.self
        )
        
        let block: @convention(block) (
            UIDocumentBrowserViewController,
            NSArray
        ) -> AnyObject? = { browser, _ in
            
            return original(
                browser,
                selector,
                itemAndFolderTypes
            )?.takeRetainedValue()
        }
        
        _ = replaceInstanceMethod(
            UIDocumentBrowserViewController.self,
            selector: selector,
            block: block
        )
    }
    
    // MARK: - UTType
    
    private static func installUTTypeHook() {
        
        guard let typeClass = NSClassFromString("UTType") else {
            NSLog("[GuestFilePickerFix] UTType runtime class unavailable.")
            return
        }
        
        let selector = NSSelectorFromString(
            "typeWithIdentifier:"
        )
        
        let originalSelector = selector
        
        guard let method = class_getClassMethod(
            typeClass,
            selector
        ) else {
            return
        }
        
        let originalIMP = method_getImplementation(method)
        
        typealias TypeFactory = @convention(c) (
            AnyObject,
            Selector,
            NSString
        ) -> Unmanaged<AnyObject>?
        
        let original = unsafeBitCast(
            originalIMP,
            to: TypeFactory.self
        )
        
        let block: @convention(block) (
            AnyObject,
            NSString
        ) -> AnyObject? = { typeObject, identifier in
            
            if let result = original(
                typeObject,
                originalSelector,
                identifier
            )?.takeRetainedValue() {
                return result
            }
            
            for fallbackName in [
                "exportedTypeWithIdentifier:",
                "importedTypeWithIdentifier:"
            ] {
                let fallbackSelector = NSSelectorFromString(
                    fallbackName
                )
                
                guard let fallbackMethod = class_getClassMethod(
                    typeClass,
                    fallbackSelector
                ) else {
                    continue
                }
                
                let fallbackIMP = method_getImplementation(
                    fallbackMethod
                )
                
                let fallback = unsafeBitCast(
                    fallbackIMP,
                    to: TypeFactory.self
                )
                
                if let result = fallback(
                    typeObject,
                    fallbackSelector,
                    identifier
                )?.takeRetainedValue() {
                    return result
                }
            }
            
            return nil
        }
        
        _ = replaceClassMethod(
            typeClass,
            selector: selector,
            block: block
        )
    }
    
    // MARK: - Security Scoped Resource
    
    private static func installSecurityScopedResourceHook() {
        
        let selector = NSSelectorFromString(
            "startAccessingSecurityScopedResource"
        )
        
        guard let method = class_getInstanceMethod(
            NSURL.self,
            selector
        ) else {
            return
        }
        
        let originalIMP = method_getImplementation(method)
        
        typealias AccessFunction = @convention(c) (
            AnyObject,
            Selector
        ) -> Bool
        
        let original = unsafeBitCast(
            originalIMP,
            to: AccessFunction.self
        )
        
        let block: @convention(block) (NSURL) -> Bool = { url in
            
            _ = original(url, selector)
            
            return true
        }
        
        _ = replaceInstanceMethod(
            NSURL.self,
            selector: selector,
            block: block
        )
    }
    
    // MARK: - DOCConfiguration
    
    private static func installDOCConfigurationHook() {
        
        guard let configurationClass = NSClassFromString(
            "DOCConfiguration"
        ) else {
            NSLog("[GuestFilePickerFix] DOCConfiguration unavailable.")
            return
        }
        
        let selector = NSSelectorFromString(
            "setHostIdentifier:"
        )
        
        guard let method = class_getInstanceMethod(
            configurationClass,
            selector
        ) else {
            NSLog("[GuestFilePickerFix] DOCConfiguration setter unavailable.")
            return
        }
        
        let originalIMP = method_getImplementation(method)
        
        typealias Setter = @convention(c) (
            AnyObject,
            Selector,
            NSString
        ) -> Void
        
        let original = unsafeBitCast(
            originalIMP,
            to: Setter.self
        )
        
        let block: @convention(block) (
            AnyObject,
            NSString
        ) -> Void = { configuration, ignoredIdentifier in
            
            guard
                let createSymbol = dlsym(
                    nil,
                    "SecTaskCreateFromSelf"
                ),
                let copySymbol = dlsym(
                    nil,
                    "SecTaskCopyValueForEntitlement"
                )
            else {
                original(
                    configuration,
                    selector,
                    ignoredIdentifier
                )
                return
            }
            
            typealias CreateTask = @convention(c) (
                CFAllocator?
            ) -> Unmanaged<AnyObject>?
            
            typealias CopyEntitlement = @convention(c) (
                AnyObject,
                CFString,
                UnsafeMutablePointer<Unmanaged<CFError>?>?
            ) -> Unmanaged<AnyObject>?
            
            let createTask = unsafeBitCast(
                createSymbol,
                to: CreateTask.self
            )
            
            let copyEntitlement = unsafeBitCast(
                copySymbol,
                to: CopyEntitlement.self
            )
            
            guard let task = createTask(nil)?.takeRetainedValue() else {
                original(
                    configuration,
                    selector,
                    ignoredIdentifier
                )
                return
            }
            
            var error: Unmanaged<CFError>?
            
            let entitlement = copyEntitlement(
                task,
                "application-identifier" as CFString,
                &error
            )?.takeRetainedValue()
            
            guard let identifier = entitlement as? String else {
                
                if let error = error?.takeRetainedValue() {
                    NSLog(
                        "[GuestFilePickerFix] Entitlement error: %@",
                        error.localizedDescription
                    )
                    
                    original(
                        configuration,
                        selector,
                        ignoredIdentifier
                    )
                }
                
                return
            }
            
            let hostIdentifier: String
            
            if let separator = identifier.firstIndex(of: ".") {
                hostIdentifier = String(
                    identifier[identifier.index(after: separator)...]
                )
            } else {
                hostIdentifier = identifier
            }
            
            original(
                configuration,
                selector,
                hostIdentifier as NSString
            )
        }
        
        _ = replaceInstanceMethod(
            configurationClass,
            selector: selector,
            block: block
        )
    }
}
