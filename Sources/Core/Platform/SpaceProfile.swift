public import Foundation

/// What kind of file takes the space, read from its name or the package it sits in.
public enum FileKind: Int, CaseIterable, Sendable {
    case code, aiModels, videos, photos, archives, apps, documents, music, other

    public var title: String {
        switch self {
        case .code: "Code and build files"
        case .aiModels: "AI models"
        case .videos: "Videos"
        case .photos: "Photos"
        case .archives: "Archives"
        case .apps: "Apps"
        case .documents: "Documents"
        case .music: "Music"
        case .other: "Other"
        }
    }

    static let byExtension: [String: Self] = {
        var map: [String: Self] = [:]
        func add(_ kind: Self, _ list: String) { for ext in list.split(separator: " ") { map[String(ext)] = kind } }
        add(.videos, "mov mp4 m4v mkv avi webm mpg mpeg mts m2ts wmv flv 3gp prores braw r3d")
        add(.photos, "jpg jpeg png heic heif gif tif tiff webp bmp raw cr2 cr3 nef arw dng orf raf rw2 psd psb xcf svg ico icns")
        add(.music, "mp3 m4a m4b aac wav flac aif aiff caf ogg opus alac mid midi")
        add(
            .documents,
            "pdf doc docx pages key numbers xls xlsx ppt pptx txt md rtf rtfd csv tsv epub odt ods odp tex log json xml yaml yml")
        add(.archives, "zip dmg pkg mpkg tar gz tgz xz bz2 7z rar iso ipsw zst lz4 sparseimage sparsebundle xip")
        add(.aiModels, "gguf ggml safetensors onnx mlmodel mlmodelc mlpackage pt pth ckpt tflite npz")
        add(
            .code,
            "o a dylib so swiftmodule swiftdoc swiftinterface pcm pch dia d class jar war js mjs cjs ts tsx jsx map wasm py pyc "
                + "rs go c cc cpp h hpp m mm swift java kt kts rb php cs lua zig dart sql sqlite db idx pack rlib rmeta"
        )
        return map
    }()

    /// Folders whose whole contents are of one kind, by the folder's extension or exact name.
    static func ofFolder(_ name: String) -> Self? {
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            switch name[name.index(after: dot)...].lowercased() {
            case "app", "appex", "framework": return .apps
            case "photoslibrary", "aplibrary": return .photos
            case "fcpbundle", "imovielibrary", "tvlibrary": return .videos
            case "musiclibrary", "logicx", "band": return .music
            case "xcarchive", "dsym", "xcframework": return .code
            case "mlmodelc", "mlpackage": return .aiModels
            default: break
            }
        }
        switch name {
        case "node_modules", ".git", "DerivedData", ".build", "Pods", ".gradle", ".cargo", ".rustup", ".npm", ".pnpm-store",
            "site-packages", ".venv", "venv", "__pycache__", ".swiftpm", "Carthage", ".next", ".turbo", ".cache":
            return .code
        case ".ollama", ".lmstudio", "huggingface", ".cache/huggingface": return .aiModels
        default: return nil
        }
    }

    static func ofFile(_ name: String) -> Self {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return .other }
        return byExtension[name[name.index(after: dot)...].lowercased()] ?? .other
    }
}

/// How long ago a file last changed.
public enum ChangeAge: Int, CaseIterable, Sendable {
    case thisMonth, upTo6Months, upTo12Months, upTo2Years, older

    public var title: String {
        switch self {
        case .thisMonth: "This month"
        case .upTo6Months: "1 to 6 months"
        case .upTo12Months: "6 to 12 months"
        case .upTo2Years: "1 to 2 years"
        case .older: "Over 2 years"
        }
    }

    public var isOverAYear: Bool { self == .upTo2Years || self == .older }

    static func of(_ changed: Date, now: Date) -> Self {
        let days = now.timeIntervalSince(changed) / 86_400
        if days < 30 { return .thisMonth }
        if days < 182 { return .upTo6Months }
        if days < 365 { return .upTo12Months }
        if days < 730 { return .upTo2Years }
        return .older
    }
}

/// The bytes of a folder's files by kind and by last change, and when its newest file changed.
public struct SpaceProfile: Codable, Equatable, Sendable {
    private var kinds = [Int64](repeating: 0, count: FileKind.allCases.count)
    private var ages = [Int64](repeating: 0, count: ChangeAge.allCases.count)
    public private(set) var newestChange: Date?

    public init() {}

    public func bytes(of kind: FileKind) -> Int64 { kinds[kind.rawValue] }
    public func bytes(of age: ChangeAge) -> Int64 { ages[age.rawValue] }

    public mutating func add(_ bytes: Int64, kind: FileKind, age: ChangeAge, changed: Date) {
        kinds[kind.rawValue] += bytes
        ages[age.rawValue] += bytes
        if newestChange.map({ changed > $0 }) ?? true { newestChange = changed }
    }

    public static func += (lhs: inout Self, rhs: Self) { lhs = lhs + rhs }

    public static func + (lhs: Self, rhs: Self) -> Self {
        var sum = lhs
        for index in sum.kinds.indices { sum.kinds[index] += rhs.kinds[index] }
        for index in sum.ages.indices { sum.ages[index] += rhs.ages[index] }
        if let newest = rhs.newestChange, sum.newestChange.map({ newest > $0 }) ?? true { sum.newestChange = newest }
        return sum
    }
}
