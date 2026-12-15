import Foundation

// MARK: - ASN.1 Errors

enum ASN1Error: Error, LocalizedError {
    case truncatedData
    case invalidLength
    case unsupportedLengthEncoding
    case unexpectedIdentifier(expected: ASN1Identifier, actual: ASN1Identifier)
    case invalidOID
    case invalidValue(String)
    case trailingBytes
    
    var errorDescription: String? {
        switch self {
        case .truncatedData:
            return "ASN.1 data ended unexpectedly."
        case .invalidLength:
            return "ASN.1 length exceeds remaining buffer."
        case .unsupportedLengthEncoding:
            return "ASN.1 length encoding is not supported."
        case let .unexpectedIdentifier(expected, actual):
            return "Expected ASN.1 identifier \(expected), got \(actual)."
        case .invalidOID:
            return "Invalid ASN.1 OBJECT IDENTIFIER encoding."
        case let .invalidValue(reason):
            return "Invalid ASN.1 value: \(reason)."
        case .trailingBytes:
            return "Unexpected trailing bytes in ASN.1 structure."
        }
    }
}

// MARK: - ASN.1 Identifier

struct ASN1Identifier: Equatable, CustomStringConvertible {
    enum TagClass: UInt8 {
        case universal = 0x00
        case application = 0x40
        case contextSpecific = 0x80
        case `private` = 0xC0
    }
    
    static let boolean = ASN1Identifier(tagClass: .universal, tagNumber: 1, isConstructed: false)
    static let integer = ASN1Identifier(tagClass: .universal, tagNumber: 2, isConstructed: false)
    static let bitString = ASN1Identifier(tagClass: .universal, tagNumber: 3, isConstructed: false)
    static let octetString = ASN1Identifier(tagClass: .universal, tagNumber: 4, isConstructed: false)
    static let null = ASN1Identifier(tagClass: .universal, tagNumber: 5, isConstructed: false)
    static let objectIdentifier = ASN1Identifier(tagClass: .universal, tagNumber: 6, isConstructed: false)
    static let utf8String = ASN1Identifier(tagClass: .universal, tagNumber: 12, isConstructed: false)
    static let sequence = ASN1Identifier(tagClass: .universal, tagNumber: 16, isConstructed: true)
    static let set = ASN1Identifier(tagClass: .universal, tagNumber: 17, isConstructed: true)
    static let bmpString = ASN1Identifier(tagClass: .universal, tagNumber: 30, isConstructed: false)
    
    let tagClass: TagClass
    let tagNumber: UInt64
    let isConstructed: Bool
    
    var description: String {
        "[\(tagClass) \(tagNumber)\(isConstructed ? " C" : "")]"
    }
}

// MARK: - ASN.1 Object Identifier

struct ASN1ObjectIdentifier: Hashable, CustomStringConvertible {
    let rawValue: String
    
    init(_ rawValue: String) {
        self.rawValue = rawValue
    }
    
    init(derEncodedBytes bytes: ArraySlice<UInt8>) throws {
        guard let first = bytes.first else { throw ASN1Error.invalidOID }
        
        var components: [UInt64] = []
        if first < 40 {
            components.append(0)
            components.append(UInt64(first))
        } else if first < 80 {
            components.append(1)
            components.append(UInt64(first - 40))
        } else {
            components.append(2)
            components.append(UInt64(first - 80))
        }
        
        var current: UInt64 = 0
        var hasOpenSubidentifier = false
        for byte in bytes.dropFirst() {
            hasOpenSubidentifier = true
            let (shifted, overflow1) = current.multipliedReportingOverflow(by: 128)
            let (sum, overflow2) = shifted.addingReportingOverflow(UInt64(byte & 0x7F))
            if overflow1 || overflow2 {
                throw ASN1Error.invalidOID
            }
            current = sum
            if (byte & 0x80) == 0 {
                components.append(current)
                current = 0
                hasOpenSubidentifier = false
            }
        }
        
        if hasOpenSubidentifier || components.count < 2 {
            throw ASN1Error.invalidOID
        }
        
        self.rawValue = components.map(String.init).joined(separator: ".")
    }
    
    var description: String { rawValue }
}

// MARK: - ASN.1 Node

struct ASN1Node {
    let identifier: ASN1Identifier
    let contentBytes: ArraySlice<UInt8>
    let encodedBytes: ArraySlice<UInt8>
    
    var isConstructed: Bool { identifier.isConstructed }
    
    func childNodes() throws -> [ASN1Node] {
        guard isConstructed else {
            throw ASN1Error.invalidValue("Node \(identifier) is not constructed.")
        }
        return try ASN1Parser.parseNodes(from: contentBytes)
    }
    
    func requireIdentifier(_ expected: ASN1Identifier) throws {
        // 允許 Constructed flag 一致或呼叫端明確指定 Universal/Context 標籤
        let matchesClassAndTag = (identifier.tagClass == expected.tagClass) && (identifier.tagNumber == expected.tagNumber)
        guard matchesClassAndTag else {
            throw ASN1Error.unexpectedIdentifier(expected: expected, actual: identifier)
        }
    }
}

// MARK: - Parser & DER Helpers

enum ASN1Parser {
    static func parseRootNode(from data: Data) throws -> ASN1Node {
        let slice = ArraySlice(data)
        let nodes = try parseNodes(from: slice)
        guard let root = nodes.first else {
            throw ASN1Error.truncatedData
        }
        guard nodes.count == 1 else {
            throw ASN1Error.trailingBytes
        }
        return root
    }
    
    static func parseNodes(from slice: ArraySlice<UInt8>) throws -> [ASN1Node] {
        var nodes: [ASN1Node] = []
        var index = slice.startIndex
        
        while index < slice.endIndex {
            let nodeStart = index
            let (identifier, afterTag) = try parseIdentifier(in: slice, from: index)
            let (length, afterLength) = try parseLength(in: slice, from: afterTag)
            
            let remaining = slice.endIndex - afterLength
            guard length <= remaining else {
                throw ASN1Error.invalidLength
            }
            
            let contentEnd = slice.index(afterLength, offsetBy: Int(length))
            let content = slice[afterLength..<contentEnd]
            let fullEncoded = slice[nodeStart..<contentEnd]
            
            nodes.append(
                ASN1Node(
                    identifier: identifier,
                    contentBytes: content,
                    encodedBytes: fullEncoded
                )
            )
            index = contentEnd
        }
        
        return nodes
    }
    
    private static func parseIdentifier(
        in slice: ArraySlice<UInt8>,
        from startIndex: ArraySlice<UInt8>.Index
    ) throws -> (ASN1Identifier, ArraySlice<UInt8>.Index) {
        guard startIndex < slice.endIndex else {
            throw ASN1Error.truncatedData
        }
        
        let first = slice[startIndex]
        var index = slice.index(after: startIndex)
        
        let rawClass = first & 0xC0
        guard let tagClass = ASN1Identifier.TagClass(rawValue: rawClass) else {
            throw ASN1Error.invalidValue("Unknown tag class \(rawClass).")
        }
        let isConstructed = (first & 0x20) != 0
        let lowTag = first & 0x1F
        
        if lowTag < 0x1F {
            return (
                ASN1Identifier(tagClass: tagClass, tagNumber: UInt64(lowTag), isConstructed: isConstructed),
                index
            )
        }
        
        var tagNumber: UInt64 = 0
        var hasMore = true
        while hasMore {
            guard index < slice.endIndex else {
                throw ASN1Error.truncatedData
            }
            let byte = slice[index]
            index = slice.index(after: index)
            
            let (shifted, overflow1) = tagNumber.multipliedReportingOverflow(by: 128)
            let (added, overflow2) = shifted.addingReportingOverflow(UInt64(byte & 0x7F))
            if overflow1 || overflow2 {
                throw ASN1Error.unsupportedLengthEncoding
            }
            tagNumber = added
            hasMore = (byte & 0x80) != 0
        }
        
        return (
            ASN1Identifier(tagClass: tagClass, tagNumber: tagNumber, isConstructed: isConstructed),
            index
        )
    }
    
    private static func parseLength(
        in slice: ArraySlice<UInt8>,
        from startIndex: ArraySlice<UInt8>.Index
    ) throws -> (UInt64, ArraySlice<UInt8>.Index) {
        guard startIndex < slice.endIndex else {
            throw ASN1Error.truncatedData
        }
        
        let first = slice[startIndex]
        var index = slice.index(after: startIndex)
        
        if (first & 0x80) == 0 {
            return (UInt64(first), index)
        }
        
        let numOctets = Int(first & 0x7F)
        guard numOctets > 0, numOctets <= 8 else {
            throw ASN1Error.unsupportedLengthEncoding
        }
        
        var length: UInt64 = 0
        for _ in 0..<numOctets {
            guard index < slice.endIndex else {
                throw ASN1Error.truncatedData
            }
            length = (length << 8) | UInt64(slice[index])
            index = slice.index(after: index)
        }
        
        return (length, index)
    }
}

enum DER {
    @discardableResult
    static func sequence<T>(
        _ node: ASN1Node,
        identifier: ASN1Identifier = .sequence,
        _ body: (inout IndexingIterator<[ASN1Node]>) throws -> T
    ) throws -> T {
        try node.requireIdentifier(identifier)
        let children = try node.childNodes()
        var iterator = children.makeIterator()
        return try body(&iterator)
    }
    
    static func integerBytes(_ node: ASN1Node) throws -> Data {
        try node.requireIdentifier(.integer)
        return Data(node.contentBytes)
    }
    
    static func intValue(_ node: ASN1Node) throws -> Int {
        let bytes = try integerBytes(node)
        guard !bytes.isEmpty else {
            throw ASN1Error.invalidValue("Empty INTEGER.")
        }
        var value: Int = 0
        for b in bytes {
            value = (value << 8) | Int(b)
        }
        return value
    }
    
    static func octetString(_ node: ASN1Node) throws -> Data {
        try node.requireIdentifier(.octetString)
        return Data(node.contentBytes)
    }
    
    static func oid(_ node: ASN1Node) throws -> ASN1ObjectIdentifier {
        try node.requireIdentifier(.objectIdentifier)
        return try ASN1ObjectIdentifier(derEncodedBytes: node.contentBytes)
    }
    
    static func stringValue(_ node: ASN1Node) throws -> String {
        switch node.identifier.tagNumber {
        case 12: // UTF8String
            guard let str = String(data: Data(node.contentBytes), encoding: .utf8) else {
                throw ASN1Error.invalidValue("Invalid UTF8String.")
            }
            return str
        case 30: // BMPString (UTF-16BE)
            guard let str = String(data: Data(node.contentBytes), encoding: .utf16BigEndian) else {
                throw ASN1Error.invalidValue("Invalid BMPString.")
            }
            return str
        case 19, 22: // PrintableString, IA5String
            guard let str = String(data: Data(node.contentBytes), encoding: .ascii) else {
                throw ASN1Error.invalidValue("Invalid ASCII string.")
            }
            return str
        default:
            throw ASN1Error.invalidValue("Unsupported string tag \(node.identifier).")
        }
    }
}
