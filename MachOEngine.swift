//
// MachOEngine.swift
// App
//
// Mach-O parser and Guest executable patcher.
//

import Foundation

// MARK: - Mach-O Constants

private enum MachOConstants {
    
    static let magic64: UInt32 = 0xFEEDFACF
    
    static let fatMagic: UInt32 = 0xCAFEBABE
    static let fatMagic64: UInt32 = 0xCAFEBABF
    
    static let cpuTypeARM64: UInt32 = 0x0100000C
    static let cpuSubtypeMask: UInt32 = 0x00FFFFFF
    static let cpuSubtypeFeatureMask: UInt32 = 0xFF000000
    static let cpuSubtypeARM64All: UInt32 = 0
    static let cpuSubtypeARM64E: UInt32 = 2
    static let cpuSubtypeARM64EABI: UInt32 = 0x80000000
    
    static let mhExecute: UInt32 = 2
    static let mhDylib: UInt32 = 6
    
    static let mhNoReexportedDylibs: UInt32 = 0x00100000
    static let mhPIE: UInt32 = 0x00200000
    
    static let lcSegment64: UInt32 = 0x19
    
    static let lcLoadDylib: UInt32 = 0x0C
    static let lcIDDylib: UInt32 = 0x0D
    static let lcLoadDylinker: UInt32 = 0x0E
    
    static let lcLazyLoadDylib: UInt32 = 0x20
    
    static let lcLoadWeakDylib: UInt32 = 0x80000018
    static let lcRPath: UInt32 = 0x8000001C
    static let lcReexportDylib: UInt32 = 0x8000001F
    static let lcLoadUpwardDylib: UInt32 = 0x80000023
    
    static let lcMain: UInt32 = 0x80000028
    static let lcUnixThread: UInt32 = 0x05
    static let lcCodeSignature: UInt32 = 0x1D
    static let lcDyldChainedFixups: UInt32 = 0x80000034
    
    static let pageZeroVMAddress: UInt64 = 0xFFFFC000
    static let pageZeroVMSize: UInt64 = 0x4000
    
    static let arm64PageZeroOriginalAddress: UInt64 = 0x1_0000_0000
    
    static let machHeader64Size = 32
    static let segmentCommand64Size = 72
    static let section64Size = 80
    static let dylibCommandSize = 24
    
    static let codeSignatureCommandSize = 16
    static let linkeditDataCommandSize = 16
    
    // thread_command (8) + flavor (4) + count (4)
    // + arm_thread_state64_t.__pc offset (256)
    static let unixThreadPCOffset = 272
}

// MARK: - Errors

enum MachOEngineError: LocalizedError {
    
    case unreadableFile(String)
    case invalidMachO
    case unsupportedMagic(UInt32)
    case unsupportedArchitecture
    case invalidUniversalBinary
    case invalidLoadCommand
    case invalidString
    case missingPageZero
    case missingEntryPoint
    case unsupportedExecutableType
    case patchFailed(String)
    
    var errorDescription: String? {
        
        switch self {
            
        case .unreadableFile(let path):
            return "Unable to read Mach-O file: \(path)"
            
        case .invalidMachO:
            return "Invalid Mach-O executable."
            
        case .unsupportedMagic(let magic):
            return "Unsupported Mach-O magic: 0x\(String(magic, radix: 16))"
            
        case .unsupportedArchitecture:
            return "No supported ARM64 architecture was found."
            
        case .invalidUniversalBinary:
            return "Invalid universal Mach-O binary."
            
        case .invalidLoadCommand:
            return "Invalid Mach-O load command."
            
        case .invalidString:
            return "Invalid Mach-O string."
            
        case .missingPageZero:
            return "__PAGEZERO segment was not found."
            
        case .missingEntryPoint:
            return "Neither LC_MAIN nor LC_UNIXTHREAD was found."
            
        case .unsupportedExecutableType:
            return "The Mach-O file is not an executable."
            
        case .patchFailed(let reason):
            return "Mach-O patch failed: \(reason)"
        }
    }
}

// MARK: - Public Models

struct MachODylib: Equatable {
    
    let name: String
    let command: UInt32
    let timestamp: UInt32
    let currentVersion: UInt32
    let compatibilityVersion: UInt32
}

struct MachORPath: Equatable {
    
    let path: String
}

struct MachOLoadCommandInfo {
    
    let cpuType: UInt32
    let cpuSubtype: UInt32
    let fileType: UInt32
    
    let dylibs: [MachODylib]
    let rpaths: [MachORPath]
    
    let installName: String?
    
    var dependentLibraries: [String] {
        dylibs
            .filter { $0.command != MachOConstants.lcIDDylib }
            .map(\.name)
    }
    
    var runPaths: [String] {
        rpaths.map(\.path)
    }
    
    var isExecutable: Bool {
        fileType == MachOConstants.mhExecute
    }
    
    var isDynamicLibrary: Bool {
        fileType == MachOConstants.mhDylib
    }
}

struct MachOEntryInfo {
    
    let entryOffsetFromHeader: UInt64
    let isMainCommand: Bool
}

// MARK: - Internal Slice

private struct MachOSlice {
    
    let offset: Int
    let size: Int
    let cpuSubtype: UInt32
}

// MARK: - Mach-O Engine

enum MachOEngine {
    
    // MARK: Public Reading API
    
    static func read(
        from url: URL
    ) throws -> MachOLoadCommandInfo {
        
        let data: Data
        
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw MachOEngineError.unreadableFile(url.path)
        }
        
        return try read(data: data)
    }
    
    static func read(
        data: Data
    ) throws -> MachOLoadCommandInfo {
        
        let slice = try selectARM64Slice(in: data)
        
        return try parseSlice(
            data,
            slice: slice
        )
    }
    
    // MARK: Entry Point
    
    static func readEntryInfo(
        at url: URL
    ) throws -> MachOEntryInfo {
        
        let data: Data
        
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw MachOEngineError.unreadableFile(url.path)
        }
        
        return try readEntryInfo(data: data)
    }
    
    static func readEntryInfo(
        data: Data
    ) throws -> MachOEntryInfo {
        
        let slice = try selectARM64Slice(in: data)
        
        let header = try parseHeader(
            data,
            slice: slice
        )
        
        let commands = try loadCommands(
            data,
            slice: slice,
            header: header
        )
        
        var unixThreadPC: UInt64?
        
        for command in commands {
            
            if command.command == MachOConstants.lcMain {
                
                guard command.size >= 24 else {
                    throw MachOEngineError.invalidLoadCommand
                }
                
                let entryOffset = readUInt64(
                    data,
                    at: command.offset + 8
                )
                
                return MachOEntryInfo(
                    entryOffsetFromHeader: entryOffset,
                    isMainCommand: true
                )
            }
            
            if command.command == MachOConstants.lcUnixThread {
                
                let pcOffset = command.offset
                + MachOConstants.unixThreadPCOffset
                
                guard command.size >=
                        MachOConstants.unixThreadPCOffset + 8 else {
                    continue
                }
                
                unixThreadPC = readUInt64(
                    data,
                    at: pcOffset
                )
            }
        }
        
        if let pc = unixThreadPC {
            
            let relativeOffset: UInt64
            
            if pc >= MachOConstants.arm64PageZeroOriginalAddress {
                relativeOffset = pc
                - MachOConstants.arm64PageZeroOriginalAddress
            } else {
                relativeOffset = pc
            }
            
            return MachOEntryInfo(
                entryOffsetFromHeader: relativeOffset,
                isMainCommand: false
            )
        }
        
        throw MachOEngineError.missingEntryPoint
    }
    
    // MARK: Guest Executable & Bundle Patching
    
    static func patchExecutableForGuest(
        at url: URL
    ) throws {
        
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw MachOEngineError.unreadableFile(url.path)
        }
        
        if isDirectory.boolValue {
            try patchAppBundleRecursively(at: url)
            return
        }
        
        var data: Data
        
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw MachOEngineError.unreadableFile(url.path)
        }
        
        let slices = try selectARM64Slices(in: data)
        
        for slice in slices {
            try patchExecutableSlice(
                data: &data,
                slice: slice,
                executableName: url.lastPathComponent
            )
        }
        
        do {
            try data.write(
                to: url,
                options: .atomic
            )
        } catch {
            throw MachOEngineError.patchFailed(
                error.localizedDescription
            )
        }
    }
    
    static func patchAppBundleRecursively(
        at bundleURL: URL
    ) throws {
        
        let fileManager = FileManager.default
        let resourceKeys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        
        guard let enumerator = fileManager.enumerator(
            at: bundleURL,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles]
        ) else {
            throw MachOEngineError.unreadableFile(bundleURL.path)
        }
        
        for case let fileURL as URL in enumerator {
            
            let values = try fileURL.resourceValues(forKeys: Set(resourceKeys))
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                continue
            }
            
            guard isMachOFile(at: fileURL) else {
                continue
            }
            
            let info = try read(from: fileURL)
            
            if info.isExecutable {
                try patchExecutableForGuest(at: fileURL)
            } else if info.isDynamicLibrary {
                try patchDylibSliceIfNeeded(at: fileURL)
            }
        }
    }
    
    private static func isMachOFile(
        at url: URL
    ) -> Bool {
        
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        
        guard let prefix = try? handle.read(upToCount: 4),
              prefix.count == 4 else {
            return false
        }
        
        let magicBE = readUInt32BE(prefix, at: 0)
        let magicLE = readUInt32(prefix, at: 0)
        
        return magicBE == MachOConstants.fatMagic
        || magicBE == MachOConstants.fatMagic64
        || magicLE == MachOConstants.magic64
    }
    
    private static func patchExecutableSlice(
        data: inout Data,
        slice: MachOSlice,
        executableName: String
    ) throws {
        
        var header = try parseHeader(
            data,
            slice: slice
        )
        
        guard header.fileType == MachOConstants.mhExecute else {
            throw MachOEngineError.unsupportedExecutableType
        }
        
        var commands = try loadCommands(
            data,
            slice: slice,
            header: header
        )
        try removeCodeSignatureLoadCommandIfPresent(
            in: &data,
            slice: slice,
            header: &header,
            commands: &commands
        )
        // 1. Patch __PAGEZERO.
        
        var foundPageZero = false
        
        for command in commands {
            
            guard command.command == MachOConstants.lcSegment64 else {
                continue
            }
            
            guard command.size >= MachOConstants.segmentCommand64Size else {
                throw MachOEngineError.invalidLoadCommand
            }
            
            let name = try readFixedString(
                data,
                offset: command.offset + 8,
                length: 16
            )
            
            guard name == "__PAGEZERO" else {
                continue
            }
            
            writeUInt64(
                MachOConstants.pageZeroVMAddress,
                to: &data,
                at: command.offset + 24
            )
            
            writeUInt64(
                MachOConstants.pageZeroVMSize,
                to: &data,
                at: command.offset + 32
            )
            
            foundPageZero = true
        }
        
        guard foundPageZero else {
            throw MachOEngineError.missingPageZero
        }
        
        // 2. Ensure an LC_ID_DYLIB exists.
        
        let hasInstallName = commands.contains {
            $0.command == MachOConstants.lcIDDylib
        }
        
        if !hasInstallName {
            
            try insertOrReplaceIDDylib(
                in: &data,
                slice: slice,
                header: header,
                commands: commands,
                executableName: executableName
            )
        }
        
        // 3. ARM64e subtype & chained fixups / pointer authentication handling.
        
        if isARM64ESlice(slice: slice, header: header) {
            try applyARM64EFixups(
                in: &data,
                slice: slice,
                header: header,
                commands: commands
            )
        }
        
        // 4. Change MH_EXECUTE to MH_DYLIB.
        // Match LiveContainer's executable conversion flags.
        
        let flagsOffset = slice.offset + 24
        
        var flags = readUInt32(
            data,
            at: flagsOffset
        )
        
        flags |= MachOConstants.mhNoReexportedDylibs
        flags &= ~MachOConstants.mhPIE
        
        writeUInt32(
            MachOConstants.mhDylib,
            to: &data,
            at: slice.offset + 12
        )
        
        writeUInt32(
            flags,
            to: &data,
            at: flagsOffset
        )
        
        // 5. Validate the patched Mach-O before writing.
        
        let patchedInfo = try parseSlice(
            data,
            slice: slice
        )
        
        guard patchedInfo.isDynamicLibrary,
              let installName = patchedInfo.installName,
              !installName.isEmpty else {
            
            throw MachOEngineError.patchFailed(
                "The patched executable does not contain a valid LC_ID_DYLIB."
            )
        }
        
    }
    private static func removeCodeSignatureLoadCommandIfPresent(
        in data: inout Data,
        slice: MachOSlice,
        header: inout Header,
        commands: inout [LoadCommand]
    ) throws {
        guard let sigIndex = commands.firstIndex(where: { $0.command == MachOConstants.lcCodeSignature }) else {
            return
        }
        
        let sigCmd = commands[sigIndex]
        guard sigCmd.size >= MachOConstants.linkeditDataCommandSize,
              sigCmd.size % 8 == 0 else {
            throw MachOEngineError.invalidLoadCommand
        }
        
        let sigOffset = Int(readUInt32(data, at: sigCmd.offset + 8))
        let sigSize = Int(readUInt32(data, at: sigCmd.offset + 12))
        
        let cmdStart = sigCmd.offset
        let cmdEnd = cmdStart + sigCmd.size
        let allCmdsEnd = slice.offset + MachOConstants.machHeader64Size + header.commandSize
        
        guard cmdEnd <= allCmdsEnd, allCmdsEnd <= data.count else {
            throw MachOEngineError.invalidMachO
        }
        
        // Shift subsequent load commands left to close the removed LC_CODE_SIGNATURE slot.
        if cmdEnd < allCmdsEnd {
            let trailingCmds = data.subdata(in: cmdEnd..<allCmdsEnd)
            data.replaceSubrange(cmdStart..<(cmdStart + trailingCmds.count), with: trailingCmds)
        }
        
        // Zero out the freed tail of the load-commands region.
        let freedStart = allCmdsEnd - sigCmd.size
        data.replaceSubrange(freedStart..<allCmdsEnd, with: Data(repeating: 0, count: sigCmd.size))
        
        // Update mach_header_64 ncmds and sizeofcmds.
        let newCommandCount = header.commandCount - 1
        let newCommandSize = header.commandSize - sigCmd.size
        
        writeUInt32(UInt32(newCommandCount), to: &data, at: slice.offset + 16)
        writeUInt32(UInt32(newCommandSize), to: &data, at: slice.offset + 20)
        
        // Truncate stale signature blob at the end of the slice/file if present.
        if sigOffset > 0, sigSize > 0 {
            let absSigStart = slice.offset + sigOffset
            let absSigEnd = absSigStart + sigSize
            if absSigStart > slice.offset, absSigEnd <= data.count {
                data.removeSubrange(absSigStart..<absSigEnd)
            }
        }
        
        // Refresh header and commands for subsequent patching steps.
        header = try parseHeader(data, slice: slice)
        commands = try loadCommands(data, slice: slice, header: header)
    }
    private static func patchDylibSliceIfNeeded(
        at url: URL
    ) throws {
        
        var data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw MachOEngineError.unreadableFile(url.path)
        }
        
        let slices = try selectARM64Slices(in: data)
        var modified = false
        
        for slice in slices {
            let header = try parseHeader(data, slice: slice)
            guard isARM64ESlice(slice: slice, header: header) else {
                continue
            }
            let commands = try loadCommands(data, slice: slice, header: header)
            try applyARM64EFixups(in: &data, slice: slice, header: header, commands: commands)
            modified = true
        }
        
        if modified {
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                throw MachOEngineError.patchFailed(error.localizedDescription)
            }
        }
    }
    
    // MARK: ARM64e Fixups
    
    private static func isARM64ESlice(
        slice: MachOSlice,
        header: Header
    ) -> Bool {
        let baseSubtype = slice.cpuSubtype & MachOConstants.cpuSubtypeMask
        let headerSubtype = header.cpuSubtype & MachOConstants.cpuSubtypeMask
        return baseSubtype == MachOConstants.cpuSubtypeARM64E
        || headerSubtype == MachOConstants.cpuSubtypeARM64E
    }
    
    private static func applyARM64EFixups(
        in data: inout Data,
        slice: MachOSlice,
        header: Header,
        commands: [LoadCommand]
    ) throws {
        
        guard slice.size >= MachOConstants.machHeader64Size + header.commandSize else {
            throw MachOEngineError.invalidMachO
        }
        
        for command in commands {
            
            if command.command == MachOConstants.lcSegment64 {
                guard command.size >= MachOConstants.segmentCommand64Size else {
                    throw MachOEngineError.invalidLoadCommand
                }
                let segName = try readFixedString(data, offset: command.offset + 8, length: 16)
                if segName == "__PAGEZERO" {
                    writeUInt64(MachOConstants.pageZeroVMAddress, to: &data, at: command.offset + 24)
                    writeUInt64(MachOConstants.pageZeroVMSize, to: &data, at: command.offset + 32)
                }
            }
            
            if command.command == MachOConstants.lcDyldChainedFixups {
                guard command.size >= MachOConstants.linkeditDataCommandSize else {
                    throw MachOEngineError.invalidLoadCommand
                }
                let dataOffset = Int(readUInt32(data, at: command.offset + 8))
                let dataSize = Int(readUInt32(data, at: command.offset + 12))
                
                if dataSize > 0 {
                    let absStart = slice.offset + dataOffset
                    let absEnd = absStart + dataSize
                    guard dataOffset >= 0,
                          absStart >= slice.offset,
                          absEnd <= slice.offset + slice.size,
                          absEnd <= data.count else {
                        throw MachOEngineError.patchFailed("LC_DYLD_CHAINED_FIXUPS payload out of slice bounds.")
                    }
                }
            }
        }
        
        // Normalize pointer-authentication subtype feature bits while preserving ARM64e identity.
        let normalizedSubtype = (header.cpuSubtype & MachOConstants.cpuSubtypeMask)
        | (header.cpuSubtype & MachOConstants.cpuSubtypeARM64EABI)
        if normalizedSubtype != header.cpuSubtype {
            writeUInt32(normalizedSubtype, to: &data, at: slice.offset + 8)
        }
    }
    
    // MARK: LC_ID_DYLIB Insertion
    
    private static func insertOrReplaceIDDylib(
        in data: inout Data,
        slice: MachOSlice,
        header: Header,
        commands: [LoadCommand],
        executableName: String
    ) throws {
        
        guard !executableName.isEmpty else {
            throw MachOEngineError.invalidString
        }
        
        let commandName = executableName
        
        let requiredSize = dylibCommandSize(
            name: commandName
        )
        
        let commandEnd = slice.offset
        + MachOConstants.machHeader64Size
        + header.commandSize
        
        let textOffset = findTextSectionOffset(
            data,
            commands: commands
        )
        
        let hasCodeSignature = commands.contains {
            $0.command == MachOConstants.lcCodeSignature
        }
        
        let reservedSize = hasCodeSignature
        ? 0
        : MachOConstants.codeSignatureCommandSize
        
        var availableSpace = 0
        
        if let textOffset {
            
            let absoluteTextOffset = slice.offset + textOffset
            
            if absoluteTextOffset >= commandEnd {
                availableSpace = absoluteTextOffset - commandEnd
            }
        }
        
        if availableSpace >= requiredSize + reservedSize {
            
            try insertIDDylibCommand(
                name: commandName,
                requiredSize: requiredSize,
                data: &data,
                slice: slice,
                header: header
            )
            
            return
        }
        
        // LiveContainer #1042:
        // Reuse LC_LOAD_DYLINKER space when there is not
        // enough room for a new LC_ID_DYLIB command.
        
        guard let dylinker = commands.first(where: {
            $0.command == MachOConstants.lcLoadDylinker
        }) else {
            
            throw MachOEngineError.patchFailed(
                "Insufficient load-command space for LC_ID_DYLIB, and LC_LOAD_DYLINKER is unavailable for reuse."
            )
        }
        
        try replaceDylinkerWithIDDylib(
            dylinker,
            executableName: commandName,
            data: &data
        )
    }
    
    // MARK: Insert LC_ID_DYLIB
    
    private static func insertIDDylibCommand(
        name: String,
        requiredSize: Int,
        data: inout Data,
        slice: MachOSlice,
        header: Header
    ) throws {
        
        guard requiredSize >= MachOConstants.dylibCommandSize,
              requiredSize % 8 == 0 else {
            throw MachOEngineError.invalidLoadCommand
        }
        
        guard header.commandCount < Int(UInt32.max),
              header.commandSize <= Int(UInt32.max) - requiredSize else {
            throw MachOEngineError.invalidMachO
        }
        
        let commandStart = slice.offset
        + MachOConstants.machHeader64Size
        
        let oldCommandEnd = commandStart + header.commandSize
        
        guard oldCommandEnd <= data.count,
              requiredSize <= data.count - oldCommandEnd else {
            throw MachOEngineError.invalidMachO
        }
        
        // Copy existing commands before moving them.
        let oldCommands = data.subdata(
            in: commandStart..<oldCommandEnd
        )
        
        let newCommandEnd = oldCommandEnd + requiredSize
        
        let destinationRange =
        (commandStart + requiredSize)..<newCommandEnd
        
        data.replaceSubrange(
            destinationRange,
            with: oldCommands
        )
        
        // Clear the newly allocated command area.
        data.replaceSubrange(
            commandStart..<(commandStart + requiredSize),
            with: Data(repeating: 0, count: requiredSize)
        )
        
        // Build LC_ID_DYLIB at the beginning of the load-command list.
        writeUInt32(
            MachOConstants.lcIDDylib,
            to: &data,
            at: commandStart
        )
        
        writeUInt32(
            UInt32(requiredSize),
            to: &data,
            at: commandStart + 4
        )
        
        writeUInt32(
            UInt32(MachOConstants.dylibCommandSize),
            to: &data,
            at: commandStart + 8
        )
        
        writeUInt32(
            2,
            to: &data,
            at: commandStart + 12
        )
        
        writeUInt32(
            0x10000,
            to: &data,
            at: commandStart + 16
        )
        
        writeUInt32(
            0x10000,
            to: &data,
            at: commandStart + 20
        )
        
        let nameData = Data(name.utf8) + Data([0])
        
        guard nameData.count <= requiredSize
                - MachOConstants.dylibCommandSize else {
            throw MachOEngineError.invalidString
        }
        
        let nameStart = commandStart + MachOConstants.dylibCommandSize
        let nameEnd = nameStart + nameData.count
        let nameRange = nameStart..<nameEnd
        
        guard nameEnd <= data.count else {
            throw MachOEngineError.patchFailed(
                "LC_ID_DYLIB name exceeds the Mach-O data boundary."
            )
        }
        
        data.replaceSubrange(nameRange, with: nameData)
        
        // Update mach_header_64.
        writeUInt32(
            UInt32(header.commandCount + 1),
            to: &data,
            at: slice.offset + 16
        )
        
        writeUInt32(
            UInt32(header.commandSize + requiredSize),
            to: &data,
            at: slice.offset + 20
        )
    }
    
    // MARK: Replace LC_LOAD_DYLINKER
    
    private static func replaceDylinkerWithIDDylib(
        _ command: LoadCommand,
        executableName: String,
        data: inout Data
    ) throws {
        
        let availableNameSize =
        command.size - MachOConstants.dylibCommandSize
        
        guard availableNameSize >= 2,
              command.size % 8 == 0,
              command.offset >= 0,
              command.offset <= data.count,
              command.size <= data.count - command.offset else {
            throw MachOEngineError.patchFailed(
                "LC_LOAD_DYLINKER does not have enough valid space to become LC_ID_DYLIB."
            )
        }
        
        let nameBytes = makeFallbackInstallName(
            executableName,
            maximumLength: availableNameSize - 1
        )
        
        guard !nameBytes.isEmpty else {
            throw MachOEngineError.invalidString
        }
        
        let commandStart = command.offset
        let commandEnd = commandStart + command.size
        
        // Clear the original LC_LOAD_DYLINKER command.
        data.replaceSubrange(
            commandStart..<commandEnd,
            with: Data(repeating: 0, count: command.size)
        )
        
        // Write LC_ID_DYLIB header.
        writeUInt32(
            MachOConstants.lcIDDylib,
            to: &data,
            at: commandStart
        )
        
        writeUInt32(
            UInt32(command.size),
            to: &data,
            at: commandStart + 4
        )
        
        writeUInt32(
            UInt32(MachOConstants.dylibCommandSize),
            to: &data,
            at: commandStart + 8
        )
        
        writeUInt32(
            2,
            to: &data,
            at: commandStart + 12
        )
        
        writeUInt32(
            0x10000,
            to: &data,
            at: commandStart + 16
        )
        
        writeUInt32(
            0x10000,
            to: &data,
            at: commandStart + 20
        )
        
        // Write the install name and null terminator.
        let nameData = nameBytes + Data([0])
        let nameStart = commandStart + MachOConstants.dylibCommandSize
        let nameEnd = nameStart + nameData.count
        
        guard nameEnd <= commandEnd else {
            throw MachOEngineError.patchFailed(
                "LC_ID_DYLIB install name exceeds the reused command space."
            )
        }
        
        data.replaceSubrange(
            nameStart..<nameEnd,
            with: nameData
        )
    }
    
    private static func makeFallbackInstallName(
        _ name: String,
        maximumLength: Int
    ) -> Data {
        
        guard maximumLength > 0 else {
            return Data()
        }
        
        let original = Array(name.utf8)
        
        if original.count <= maximumLength {
            return Data(original)
        }
        
        let truncated = Array(
            original.prefix(maximumLength)
        )
        
        let decoded = String(
            bytes: truncated,
            encoding: .utf8
        )
        
        if let decoded,
           Array(decoded.utf8) == truncated {
            return Data(truncated)
        }
        
        let fallback = Array("Guest".utf8)
        
        if fallback.count <= maximumLength {
            return Data(fallback)
        }
        
        return Data([0x47])
    }
    
    // MARK: Dylib Command Size
    
    private static func dylibCommandSize(
        name: String
    ) -> Int {
        
        let rawSize =
        MachOConstants.dylibCommandSize
        + name.utf8.count
        + 1
        
        return (rawSize + 7) & ~7
    }
    
    // MARK: Find __TEXT,__text
    
    private static func findTextSectionOffset(
        _ data: Data,
        commands: [LoadCommand]
    ) -> Int? {
        
        for command in commands {
            
            guard command.command == MachOConstants.lcSegment64,
                  command.size >= MachOConstants.segmentCommand64Size else {
                continue
            }
            
            guard let segmentName = try? readFixedString(
                data,
                offset: command.offset + 8,
                length: 16
            ),
                  segmentName == "__TEXT" else {
                continue
            }
            
            let sectionCount = Int(
                readUInt32(
                    data,
                    at: command.offset + 64
                )
            )
            
            guard sectionCount > 0,
                  sectionCount <=
                    (command.size - MachOConstants.segmentCommand64Size)
                    / MachOConstants.section64Size else {
                continue
            }
            
            for index in 0..<sectionCount {
                
                let sectionOffset = command.offset
                + MachOConstants.segmentCommand64Size
                + index * MachOConstants.section64Size
                
                guard let sectionName = try? readFixedString(
                    data,
                    offset: sectionOffset,
                    length: 16
                ),
                      sectionName == "__text" else {
                    continue
                }
                
                let offset = Int(
                    readUInt32(
                        data,
                        at: sectionOffset + 48
                    )
                )
                
                guard offset > 0 else {
                    continue
                }
                
                return offset
            }
        }
        
        return nil
    }
    
    // MARK: Universal Binary & Multiple ARM64 Slices
    
    private static func selectARM64Slices(
        in data: Data
    ) throws -> [MachOSlice] {
        
        guard data.count >= 4 else {
            throw MachOEngineError.invalidMachO
        }
        
        let magic = readUInt32BE(data, at: 0)
        
        if magic == MachOConstants.fatMagic {
            
            guard data.count >= 8 else {
                throw MachOEngineError.invalidUniversalBinary
            }
            
            let count = Int(readUInt32BE(data, at: 4))
            
            guard count > 0,
                  count <= 128,
                  count <= (data.count - 8) / 20 else {
                throw MachOEngineError.invalidUniversalBinary
            }
            
            var candidates: [MachOSlice] = []
            
            for index in 0..<count {
                
                let entryOffset = 8 + index * 20
                
                let cpuType = readUInt32BE(
                    data,
                    at: entryOffset
                )
                
                guard cpuType == MachOConstants.cpuTypeARM64 else {
                    continue
                }
                
                let cpuSubtype = readUInt32BE(
                    data,
                    at: entryOffset + 4
                )
                
                let offset = Int(
                    readUInt32BE(data, at: entryOffset + 8)
                )
                
                let size = Int(
                    readUInt32BE(data, at: entryOffset + 12)
                )
                
                guard size >= 32,
                      offset <= data.count,
                      offset >= 0,
                      size <= data.count - offset else {
                    throw MachOEngineError.invalidUniversalBinary
                }
                
                candidates.append(
                    MachOSlice(offset: offset, size: size, cpuSubtype: cpuSubtype)
                )
            }
            
            guard !candidates.isEmpty else {
                throw MachOEngineError.unsupportedArchitecture
            }
            
            return rankARM64Slices(candidates)
        }
        
        if magic == MachOConstants.fatMagic64 {
            
            guard data.count >= 8 else {
                throw MachOEngineError.invalidUniversalBinary
            }
            
            let count = Int(readUInt32BE(data, at: 4))
            
            guard count > 0,
                  count <= 128,
                  count <= (data.count - 8) / 32 else {
                throw MachOEngineError.invalidUniversalBinary
            }
            
            var candidates: [MachOSlice] = []
            
            for index in 0..<count {
                
                let entryOffset = 8 + index * 32
                
                let cpuType = readUInt32BE(
                    data,
                    at: entryOffset
                )
                
                guard cpuType == MachOConstants.cpuTypeARM64 else {
                    continue
                }
                
                let cpuSubtype = readUInt32BE(
                    data,
                    at: entryOffset + 4
                )
                
                let offset64 = readUInt64BE(
                    data,
                    at: entryOffset + 8
                )
                
                let size64 = readUInt64BE(
                    data,
                    at: entryOffset + 16
                )
                
                guard offset64 <= UInt64(Int.max),
                      size64 <= UInt64(Int.max) else {
                    throw MachOEngineError.invalidUniversalBinary
                }
                
                let offset = Int(offset64)
                let size = Int(size64)
                
                guard size >= 32,
                      offset <= data.count,
                      offset >= 0,
                      size <= data.count - offset else {
                    throw MachOEngineError.invalidUniversalBinary
                }
                
                candidates.append(
                    MachOSlice(offset: offset, size: size, cpuSubtype: cpuSubtype)
                )
            }
            
            guard !candidates.isEmpty else {
                throw MachOEngineError.unsupportedArchitecture
            }
            
            return rankARM64Slices(candidates)
        }
        
        // Thin ARM64 Mach-O.
        
        let littleEndianMagic = readUInt32(
            data,
            at: 0
        )
        
        guard littleEndianMagic == MachOConstants.magic64 else {
            throw MachOEngineError.unsupportedMagic(magic)
        }
        
        guard data.count >= 12 else {
            throw MachOEngineError.invalidMachO
        }
        
        let cpuType = readUInt32(data, at: 4)
        
        guard cpuType == MachOConstants.cpuTypeARM64 else {
            throw MachOEngineError.unsupportedArchitecture
        }
        
        let cpuSubtype = readUInt32(data, at: 8)
        
        return [
            MachOSlice(
                offset: 0,
                size: data.count,
                cpuSubtype: cpuSubtype
            )
        ]
    }
    
    private static func rankARM64Slices(
        _ candidates: [MachOSlice]
    ) -> [MachOSlice] {
        candidates.sorted { lhs, rhs in
            subtypePriority(lhs.cpuSubtype) < subtypePriority(rhs.cpuSubtype)
        }
    }
    
    private static func subtypePriority(
        _ subtype: UInt32
    ) -> Int {
        switch subtype & MachOConstants.cpuSubtypeMask {
        case MachOConstants.cpuSubtypeARM64E:
            return 0
        case MachOConstants.cpuSubtypeARM64All:
            return 1
        default:
            return 2
        }
    }
    
    private static func selectARM64Slice(
        in data: Data
    ) throws -> MachOSlice {
        let slices = try selectARM64Slices(in: data)
        guard let selected = slices.first else {
            throw MachOEngineError.unsupportedArchitecture
        }
        return selected
    }
    
    // MARK: Header
    
    private struct Header {
        
        let cpuType: UInt32
        let cpuSubtype: UInt32
        let fileType: UInt32
        let commandCount: Int
        let commandSize: Int
    }
    
    private static func parseHeader(
        _ data: Data,
        slice: MachOSlice
    ) throws -> Header {
        
        guard slice.size >= 32,
              slice.offset <= data.count,
              slice.size <= data.count - slice.offset else {
            throw MachOEngineError.invalidMachO
        }
        
        let base = slice.offset
        
        let magic = readUInt32(
            data,
            at: base
        )
        
        guard magic == MachOConstants.magic64 else {
            throw MachOEngineError.unsupportedMagic(magic)
        }
        
        let cpuType = readUInt32(
            data,
            at: base + 4
        )
        
        guard cpuType == MachOConstants.cpuTypeARM64 else {
            throw MachOEngineError.unsupportedArchitecture
        }
        
        let commandCount = Int(
            readUInt32(data, at: base + 16)
        )
        
        let commandSize = Int(
            readUInt32(data, at: base + 20)
        )
        
        guard commandCount <= 100_000,
              commandSize <= slice.size - 32 else {
            throw MachOEngineError.invalidMachO
        }
        
        return Header(
            cpuType: cpuType,
            cpuSubtype: readUInt32(data, at: base + 8),
            fileType: readUInt32(data, at: base + 12),
            commandCount: commandCount,
            commandSize: commandSize
        )
    }
    
    // MARK: Load Commands
    
    private struct LoadCommand {
        
        let offset: Int
        let command: UInt32
        let size: Int
    }
    
    private static func loadCommands(
        _ data: Data,
        slice: MachOSlice,
        header: Header
    ) throws -> [LoadCommand] {
        
        let start = slice.offset + 32
        let end = start + header.commandSize
        
        guard end <= slice.offset + slice.size,
              end <= data.count else {
            throw MachOEngineError.invalidMachO
        }
        
        var result: [LoadCommand] = []
        result.reserveCapacity(header.commandCount)
        
        var cursor = start
        
        for _ in 0..<header.commandCount {
            
            guard cursor <= end,
                  end - cursor >= 8 else {
                throw MachOEngineError.invalidLoadCommand
            }
            
            let command = readUInt32(
                data,
                at: cursor
            )
            
            let size = Int(
                readUInt32(data, at: cursor + 4)
            )
            
            guard size >= 8,
                  size % 8 == 0,
                  size <= end - cursor else {
                throw MachOEngineError.invalidLoadCommand
            }
            
            result.append(
                LoadCommand(
                    offset: cursor,
                    command: command,
                    size: size
                )
            )
            
            cursor += size
        }
        
        guard cursor == end else {
            throw MachOEngineError.invalidLoadCommand
        }
        
        return result
    }
    
    // MARK: Load Command Parsing
    
    private static func parseSlice(
        _ data: Data,
        slice: MachOSlice
    ) throws -> MachOLoadCommandInfo {
        
        let header = try parseHeader(
            data,
            slice: slice
        )
        
        let commands = try loadCommands(
            data,
            slice: slice,
            header: header
        )
        
        var dylibs: [MachODylib] = []
        var rpaths: [MachORPath] = []
        var installName: String?
        
        for command in commands {
            
            switch command.command {
                
            case MachOConstants.lcLoadDylib,
                MachOConstants.lcIDDylib,
                MachOConstants.lcLazyLoadDylib,
                MachOConstants.lcLoadWeakDylib,
                MachOConstants.lcReexportDylib,
                MachOConstants.lcLoadUpwardDylib:
                
                guard command.size >= 24 else {
                    throw MachOEngineError.invalidLoadCommand
                }
                
                let nameOffset = Int(
                    readUInt32(
                        data,
                        at: command.offset + 8
                    )
                )
                
                guard nameOffset >= 24,
                      nameOffset < command.size else {
                    throw MachOEngineError.invalidLoadCommand
                }
                
                let name = try readCString(
                    data,
                    offset: command.offset + nameOffset,
                    maximumLength: command.size - nameOffset
                )
                
                let timestamp = readUInt32(
                    data,
                    at: command.offset + 12
                )
                
                let currentVersion = readUInt32(
                    data,
                    at: command.offset + 16
                )
                
                let compatibilityVersion = readUInt32(
                    data,
                    at: command.offset + 20
                )
                
                dylibs.append(
                    MachODylib(
                        name: name,
                        command: command.command,
                        timestamp: timestamp,
                        currentVersion: currentVersion,
                        compatibilityVersion: compatibilityVersion
                    )
                )
                
                if command.command == MachOConstants.lcIDDylib {
                    installName = name
                }
                
            case MachOConstants.lcRPath:
                
                guard command.size >= 12 else {
                    throw MachOEngineError.invalidLoadCommand
                }
                
                let pathOffset = Int(
                    readUInt32(
                        data,
                        at: command.offset + 8
                    )
                )
                
                guard pathOffset >= 12,
                      pathOffset < command.size else {
                    throw MachOEngineError.invalidLoadCommand
                }
                
                let path = try readCString(
                    data,
                    offset: command.offset + pathOffset,
                    maximumLength: command.size - pathOffset
                )
                
                rpaths.append(
                    MachORPath(path: path)
                )
                
            default:
                continue
            }
        }
        
        return MachOLoadCommandInfo(
            cpuType: header.cpuType,
            cpuSubtype: header.cpuSubtype,
            fileType: header.fileType,
            dylibs: dylibs,
            rpaths: rpaths,
            installName: installName
        )
    }
    
    // MARK: String Reading
    
    private static func readCString(
        _ data: Data,
        offset: Int,
        maximumLength: Int
    ) throws -> String {
        
        guard offset >= 0,
              maximumLength > 0,
              offset <= data.count,
              maximumLength <= data.count - offset else {
            throw MachOEngineError.invalidString
        }
        
        let end = offset + maximumLength
        
        var cursor = offset
        
        while cursor < end && data[cursor] != 0 {
            cursor += 1
        }
        
        guard cursor < end else {
            throw MachOEngineError.invalidString
        }
        
        let stringData = data.subdata(
            in: offset..<cursor
        )
        
        guard let string = String(
            data: stringData,
            encoding: .utf8
        ) else {
            throw MachOEngineError.invalidString
        }
        
        return string
    }
    
    private static func readFixedString(
        _ data: Data,
        offset: Int,
        length: Int
    ) throws -> String {
        
        guard offset >= 0,
              length > 0,
              offset <= data.count,
              length <= data.count - offset else {
            throw MachOEngineError.invalidMachO
        }
        
        let bytes = data.subdata(
            in: offset..<(offset + length)
        )
        
        let content = bytes.prefix {
            $0 != 0
        }
        
        guard let string = String(
            data: Data(content),
            encoding: .utf8
        ) else {
            throw MachOEngineError.invalidString
        }
        
        return string
    }
    
    // MARK: Integer Reading
    
    private static func readUInt32(
        _ data: Data,
        at offset: Int
    ) -> UInt32 {
        
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1])
        let b2 = UInt32(data[offset + 2])
        let b3 = UInt32(data[offset + 3])
        
        return b0
        | (b1 << 8)
        | (b2 << 16)
        | (b3 << 24)
    }
    
    private static func readUInt64(
        _ data: Data,
        at offset: Int
    ) -> UInt64 {
        
        let low = UInt64(
            readUInt32(data, at: offset)
        )
        
        let high = UInt64(
            readUInt32(data, at: offset + 4)
        )
        
        return low | (high << 32)
    }
    
    private static func readUInt32BE(
        _ data: Data,
        at offset: Int
    ) -> UInt32 {
        
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1])
        let b2 = UInt32(data[offset + 2])
        let b3 = UInt32(data[offset + 3])
        
        return (b0 << 24)
        | (b1 << 16)
        | (b2 << 8)
        | b3
    }
    
    private static func readUInt64BE(
        _ data: Data,
        at offset: Int
    ) -> UInt64 {
        
        let high = UInt64(
            readUInt32BE(data, at: offset)
        )
        
        let low = UInt64(
            readUInt32BE(data, at: offset + 4)
        )
        
        return (high << 32) | low
    }
    
    // MARK: Integer Writing
    
    private static func writeUInt32(
        _ value: UInt32,
        to data: inout Data,
        at offset: Int
    ) {
        
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }
    
    private static func writeUInt64(
        _ value: UInt64,
        to data: inout Data,
        at offset: Int
    ) {
        
        writeUInt32(
            UInt32(value & 0xFFFF_FFFF),
            to: &data,
            at: offset
        )
        
        writeUInt32(
            UInt32(value >> 32),
            to: &data,
            at: offset + 4
        )
    }
}
