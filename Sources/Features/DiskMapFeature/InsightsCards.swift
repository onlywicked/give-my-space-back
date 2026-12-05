import DesignSystem
import Platform
import SwiftUI

/// The right side of Disk Map's insights: the folder's files by kind and by last change.
struct InsightsCards: View {
    let profile: SpaceProfile
    let total: Int64

    var body: some View {
        VStack(spacing: 12) {
            card("By kind", meta: Format.bytes(total)) { byKind }
            card("By last change", meta: nil) { byAge }
            Spacer(minLength: 0)
        }
    }

    private var kinds: [FileKind] {
        FileKind.allCases.filter { profile.bytes(of: $0) > 0 }.sorted { profile.bytes(of: $0) > profile.bytes(of: $1) }
    }

    private var byKind: some View {
        let kinds = kinds
        let sum = Double(max(kinds.reduce(0) { $0 + profile.bytes(of: $1) }, 1))
        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                let gaps = CGFloat(max(kinds.count - 1, 0)) * 2
                HStack(spacing: 2) {
                    ForEach(kinds, id: \.self) { kind in
                        Rectangle().fill(Self.color(kind))
                            .frame(width: max(1, (proxy.size.width - gaps) * Double(profile.bytes(of: kind)) / sum))
                    }
                }
            }
            .frame(height: 12)
            .clipShape(Capsule())
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], alignment: .leading, spacing: 0) {
                ForEach(kinds, id: \.self) { kind in
                    HStack(spacing: 8) {
                        Circle().fill(Self.color(kind)).frame(width: 8, height: 8)
                        Text(kind.title).foregroundStyle(.primary.opacity(0.82)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(Format.bytes(profile.bytes(of: kind))).fontWeight(.semibold).monospacedDigit()
                    }
                    .font(.system(size: 12))
                    .frame(height: 22)
                }
            }
        }
    }

    private var byAge: some View {
        let top = Double(max(ChangeAge.allCases.map { profile.bytes(of: $0) }.max() ?? 1, 1))
        return VStack(spacing: 0) {
            ForEach(ChangeAge.allCases, id: \.self) { age in
                HStack(spacing: 12) {
                    Text(age.title).foregroundStyle(.primary.opacity(0.82)).frame(width: 92, alignment: .leading)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.storageTrack)
                            Capsule().fill(age.isOverAYear ? Palette.warning : Self.color(.code))
                                .frame(width: proxy.size.width * Double(profile.bytes(of: age)) / top)
                        }
                    }
                    .frame(height: 8)
                    Text(Format.bytes(profile.bytes(of: age))).fontWeight(.semibold).monospacedDigit().frame(
                        width: 64, alignment: .trailing)
                }
                .font(.system(size: 12))
                .frame(height: 26)
            }
        }
    }

    private func card(_ title: String, meta: String?, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if let meta { Text(meta).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7)).monospacedDigit() }
            }
            content()
        }
        .padding(EdgeInsets(top: 14, leading: 18, bottom: 16, trailing: 18))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    static func color(_ kind: FileKind) -> Color {
        switch kind {
        case .code: Color(red: 0.35, green: 0.64, blue: 1)
        case .aiModels: Color(red: 1, green: 0.56, blue: 0.78)
        case .videos: Color(red: 1, green: 0.48, blue: 0.48)
        case .photos: Color(red: 1, green: 0.70, blue: 0.25)
        case .archives: Color(red: 0.89, green: 0.76, blue: 0.36)
        case .apps: Color(red: 0.25, green: 0.82, blue: 0.79)
        case .documents: Color(red: 0.49, green: 0.86, blue: 0.55)
        case .music: Color(red: 0.61, green: 0.48, blue: 1)
        case .other: Color.primary.opacity(0.38)
        }
    }
}
