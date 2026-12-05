import DesignSystem

public enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case clean = "Clean"
    case apps = "Apps"
    case aiTools = "AI Tools"
    case optimize = "Optimize"
    case diskMap = "Disk Map"
    case rules = "Rules"

    public var id: String { rawValue }
}

extension AppTab {
    var tint: WindowTint {
        switch self {
        case .clean: .clean
        case .apps: .apps
        case .aiTools: .aiTools
        case .optimize: .optimize
        case .diskMap: .diskMap
        case .rules: .rules
        }
    }
}
