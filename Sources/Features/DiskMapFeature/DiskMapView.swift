import DesignSystem
import DiskUsage
import FolderNotes
import Platform
public import SwiftUI

/// Disk Map: every folder on the disk sized the way Finder does, as a list and a map, one folder at a time.
public struct DiskMapView: View {
    let model: DiskMapModel
    @State private var hovered: String?
    @State private var focusedID: String?
    @State private var message: String?
    @State private var showsAccess = false
    @State private var showsSmall = false
    let reviewInClean: ((URL) -> Void)?

    public init(model: DiskMapModel, reviewInClean: ((URL) -> Void)? = nil) {
        self.model = model
        self.reviewInClean = reviewInClean
    }

    public var body: some View {
        Group {
            if model.hasMeasured { map } else { ready }
        }
        .sheet(isPresented: $showsAccess) { DiskAccessSheet() }
    }

    /// When the last measurement was, with a way to see it.
    @ViewBuilder
    private var lastMeasurement: some View {
        if let measured = model.measuredAt {
            HStack(spacing: 8) {
                Text("Measured \(Format.relative(measured))").foregroundStyle(.primary.opacity(0.7))
                Button("Show It") { model.showLastMeasurement() }.buttonStyle(.link)
            }
            .font(.system(size: 12))
        }
    }

    /// Before anything is read: what Disk Map does and the button that starts it.
    private var ready: some View {
        StartScreen(
            "See what fills Macintosh HD", line: "Every folder sized the way Finder’s Get Info does, largest first.",
            button: "Scan Now", action: { Task { await model.refresh() } }, below: { lastMeasurement }
        )
        // Laid over the bottom, so the screen above sits exactly where every other tab's start screen does.
        .overlay(alignment: .bottom) {
            if !model.access.fullDiskAccess {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").foregroundStyle(Palette.warning).accessibilityHidden(true)
                    Text("Folders locked by macOS show an estimate").foregroundStyle(.primary.opacity(0.7))
                    Button("Allow Disk Access…") { showsAccess = true }.buttonStyle(.link)
                }
                .font(.system(size: 12))
                .padding(.bottom, 20)
            }
        }
    }

    private var map: some View {
        VStack(spacing: 0) {
            header
            HStack(alignment: .top, spacing: 16) {
                // About half each, as on the board, so a folder's note fits beside its name.
                switch model.section {
                case .map:
                    list.frame(minWidth: 320, maxWidth: .infinity)
                    treemap.frame(maxWidth: .infinity, maxHeight: .infinity)
                case .files:
                    LargestFilesSection(model: model, message: $message)
                case .insights:
                    unchangedList.frame(minWidth: 320, maxWidth: .infinity)
                    InsightsCards(profile: model.insights, total: model.totalBytes).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 20)
            if let message {
                Text(message).font(.system(size: 12)).foregroundStyle(Palette.checkFirst).padding(.bottom, 10)
            }
            if model.isSelecting && model.section == .map {
                DiskMapSelectBar(model: model, reviewInClean: reviewInClean, message: $message)
            }
        }
    }

    private var header: some View {
        @Bindable var model = self.model
        return HStack(spacing: 6) {
            ForEach(Array(model.path.enumerated()), id: \.offset) { index, url in
                if index > 0 {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.primary.opacity(0.5))
                }
                Button(url == model.volume ? "Macintosh HD" : url.lastPathComponent) { Task { await model.goTo(index: index) } }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: index == model.path.count - 1 ? .semibold : .regular))
                    .foregroundStyle(index == model.path.count - 1 ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.7)))
            }
            Spacer()
            if let since = sinceLine {
                Text(since).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7)).lineLimit(1).padding(.trailing, 4)
            }
            SectionSwitch([DiskMapModel.Section.map, .files, .insights], selection: $model.section) {
                switch $0 {
                case .map: "Map"
                case .files: "Largest Files"
                case .insights: "Insights"
                }
            }
            if model.isWorking {
                Button("Stop") { model.stop() }.secondaryActionStyle()
            } else {
                Button("Scan Again") { Task { await model.refresh() } }.primaryActionStyle(large: false).help("Measure this folder again")
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 40)
    }

    // MARK: List

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            DiskMapListHeader(model: model).padding(.horizontal, 10).frame(height: 40)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(listed.enumerated()), id: \.element.id) { index, item in
                        row(item).rowDivider(index > 0 && focusedID != item.id)
                    }
                    if !small.isEmpty && !showsSmall {
                        Button {
                            withAnimation(.smooth) { showsSmall = true }
                        } label: {
                            rowContent(
                                tile: SymbolTile("folder", color: Color(white: 0.45)), title: "\(small.count) more",
                                note: "Smaller folders", size: Format.bytes(small.reduce(0) { $0 + $1.bytes }), opens: false,
                                checkbox: model.isSelecting ? AnyView(Color.clear.frame(width: 15, height: 15)) : nil)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(model.pending, id: \.self) { _ in SizingPlaceholder() }
                }
                if model.showsDiskTotals { DiskNotes(model: model) }
                if model.sizingStopped && !model.isWorking {
                    Text("Sizing stopped. Refresh to measure everything here.")
                        .font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7)).padding(10)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// Insights' list: items in which nothing changed for a year, with when they last did.
    private var unchangedList: some View {
        let items = model.unchangedForAYear
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Unused for a year").font(.system(size: 13, weight: .semibold))
                    .help("Nothing in it was changed, opened or added in over a year")
                if !items.isEmpty {
                    Text(Format.bytes(items.reduce(0) { $0 + $1.bytes })).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let changed = item.profile?.newestChange.map { "Last changed \($0.formatted(.dateTime.month(.wide).year()))" }
                        row(item, note: changed).rowDivider(index > 0 && focusedID != item.id)
                    }
                    if model.isLoading { ForEach(0..<min(model.pending.count, 3), id: \.self) { _ in SizingPlaceholder() } }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .overlay {
                if items.isEmpty && !model.isLoading {
                    Text("Everything here was used in the last year").font(.system(size: 13)).foregroundStyle(.primary.opacity(0.7))
                }
            }
        }
    }

    private func row(_ item: DiskItem, note: String? = nil) -> some View {
        let opens = item.isFolder && !item.needsAccess && !item.protectedByMacOS
        return rowContent(
            tile: tile(for: item), title: item.label, note: note ?? self.note(item), size: size(item), opens: opens,
            focused: focusedID == item.id || hovered == item.id, growth: growthLabel(item),
            checkbox: model.isSelecting ? AnyView(SelectBox(model: model, item: item)) : nil,
            open: { Task { await model.open(item) } }
        )
        .onTapGesture { click(item, opens: opens) }
        .onHover { hovered = $0 ? item.id : nil }
        .contextMenu { contextMenu(item) }
    }

    private func rowContent(
        tile: some View,
        title: String,
        note: String?,
        size: String,
        opens: Bool,
        focused: Bool = false,
        growth: some View = EmptyView(),
        checkbox: AnyView? = nil,
        open: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 10) {
            if let checkbox { checkbox }
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7)).lineLimit(1) }
            }
            Spacer(minLength: 8)
            growth
            Text(size).font(.system(size: 12, weight: .semibold)).monospacedDigit()
            Button {
                open?()
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.primary.opacity(0.5))
                    .frame(width: 22, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(opens ? 1 : 0)
            .disabled(!opens || open == nil)
            .accessibilityLabel("Open \(title)")
        }
        .padding(.horizontal, 10)
        .frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(focused ? Color.primary.opacity(0.1) : .clear))
        .contentShape(Rectangle())
    }

    // MARK: Map

    /// Items under 1% of the folder share one "more" tile, so every tile is big enough to read.
    private var large: [DiskItem] {
        let total = Double(max(model.totalBytes, 1))
        return Array(model.items.prefix(24).filter { Double($0.bytes) / total >= 0.01 || $0.needsAccess })
    }

    private var small: [DiskItem] {
        let shown = Set(large.map(\.id))
        return model.items.filter { !shown.contains($0.id) }
    }

    /// The list follows the map: its large items in the chosen order, the small ones folded into one row until opened.
    private var listed: [DiskItem] {
        let shown = Set((showsSmall ? model.items : large).map(\.id))
        return model.sortedItems.filter { shown.contains($0.id) }
    }

    private var treemap: some View {
        let large = large
        let small = small
        let others = small.reduce(Int64(0)) { $0 + $1.bytes }
        let pendingTiles = model.isLoading ? max(0, min(model.pending.count, 3)) : 0
        let average = large.isEmpty ? 1 : Double(model.totalBytes) / Double(large.count) / 3
        return GeometryReader { proxy in
            let sizes =
                large.map { Double(max($0.bytes, 1)) } + (small.isEmpty ? [] : [Double(others)])
                + Array(repeating: average, count: pendingTiles)
            let tiles = Treemap.layout(sizes: sizes, in: TreemapRect(x: 0, y: 0, width: proxy.size.width, height: proxy.size.height))
            ZStack(alignment: .topLeading) {
                ForEach(Array(large.enumerated()), id: \.element.id) { index, item in
                    tileView(
                        title: item.label, size: size(item), tile: tiles[index], highlighted: hovered == item.id || focusedID == item.id
                    ) {
                        if item.needsAccess {
                            Stripes(color: Palette.warning.opacity(0.85))
                        } else {
                            Rectangle().fill(color(for: item).gradient)
                        }
                    }
                    .onHover { hovered = $0 ? item.id : nil }
                    .onTapGesture { click(item, opens: item.isFolder && !item.needsAccess && !item.protectedByMacOS) }
                    .contextMenu { contextMenu(item) }
                    .accessibilityLabel("\(item.label), \(size(item))")
                }
                if !small.isEmpty, tiles.indices.contains(large.count) {
                    tileView(title: "\(small.count) more", size: Format.bytes(others), tile: tiles[large.count], highlighted: false) {
                        Color(white: 0.42)
                    }
                    .onTapGesture { withAnimation(.smooth) { showsSmall = true } }
                }
                ForEach(0..<pendingTiles, id: \.self) { offset in
                    let index = large.count + (small.isEmpty ? 0 : 1) + offset
                    if tiles.indices.contains(index) {
                        tileView(title: "", size: "", tile: tiles[index], highlighted: false) { Color.primary.opacity(0.05) }
                    }
                }
            }
        }
    }

    private func tileView(title: String, size: String, tile: TreemapRect, highlighted: Bool, @ViewBuilder fill: () -> some View)
        -> some View
    {
        let showsLabel = !title.isEmpty && tile.width >= 56 && tile.height >= 40
        let radius = min(12, tile.width / 4, tile.height / 4)
        return VStack(alignment: .leading, spacing: 1) {
            Spacer(minLength: 0)
            if showsLabel {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(size).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .padding(tile.width < 100 ? 7 : 10)
        .frame(width: max(0, tile.width - 6), height: max(0, tile.height - 6), alignment: .bottomLeading)
        .background(fill())
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(highlighted ? Color.white.opacity(0.9) : .clear, lineWidth: 2)
        )
        .offset(x: tile.x, y: tile.y)
    }
}

extension DiskMapView {
    fileprivate static let palette: [Color] = [
        Color(red: 0.35, green: 0.64, blue: 1), Color(red: 0.61, green: 0.48, blue: 1), Color(red: 1, green: 0.56, blue: 0.78),
        Color(red: 0.25, green: 0.82, blue: 0.79), Color(red: 1, green: 0.42, blue: 0.42), Color(red: 0.49, green: 0.85, blue: 0.47),
        Color(red: 1, green: 0.70, blue: 0.25),
    ]

    /// One color per item in the list and on the map. While sizes come in, an item keeps the color of when it arrived;
    /// once all are in, colors follow size order, as on the board, so items next to each other never share one.
    fileprivate func color(for item: DiskItem) -> Color {
        let index = model.isLoading ? model.arrival[item.id] ?? 0 : model.items.firstIndex { $0.id == item.id } ?? 0
        return Self.palette[index % Self.palette.count]
    }

    fileprivate func tile(for item: DiskItem) -> some View { DiskItemIcon(item: item, color: color(for: item)) }

    /// One click opens a folder; in Select mode it ticks the item, and the arrow still opens it. A locked folder says how
    /// to allow it; anything else is only highlighted.
    fileprivate func click(_ item: DiskItem, opens: Bool) {
        if model.isSelecting, model.canSelect(item) {
            if model.selection.contains(item.id) { model.selection.remove(item.id) } else { model.selection.insert(item.id) }
        } else if item.needsAccess {
            showsAccess = true
        } else if opens {
            Task { await model.open(item) }
        } else {
            focusedID = item.id
        }
    }

    fileprivate func note(_ item: DiskItem) -> String? {
        // After Stop, the list says so once; the row keeps its at-least size and its usual line.
        if item.stillSizing && !model.sizingStopped { return "Still sizing" }
        if model.isOtherAccount(item) { return "Another account, manage it in Users & Groups" }
        if item.protectedByMacOS { return "Protected by macOS" }
        if item.needsAccess { return "Needs Disk Access" }
        // With Full Disk Access, what is left out is cloud files and media libraries the app does not open, or folders
        // macOS keeps closed.
        if !item.complete { return model.access.fullDiskAccess ? "Some places inside are not read" : "Partly locked, estimated" }
        return model.title(for: item)
    }

    fileprivate func size(_ item: DiskItem) -> String {
        if item.stillSizing { return "≥ \(Format.bytes(item.bytes))" }
        if item.protectedByMacOS && !(model.isOtherAccount(item) && item.complete) { return "Can’t read" }
        if item.needsAccess && item.bytes == 0 { return "Locked" }
        return item.complete ? Format.bytes(item.bytes) : "about \(Format.bytes(item.bytes))"
    }

    @ViewBuilder
    fileprivate func contextMenu(_ item: DiskItem) -> some View {
        if item.isFolder { Button("Open") { Task { await model.open(item) } } }
        Button("Show in Finder") { revealInFinder([item.url.path]) }
        if let command = model.note(for: item)?.command {
            Button("Copy Command: \(command)") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
        }
        if model.isOtherAccount(item) {
            Button("Measure with Administrator Password") { Task { message = await model.measureAsAdmin(item) } }
        }
        Divider()
        Button("Move to Trash") { Task { message = await model.remove(item, mode: .trash) } }
    }
}
