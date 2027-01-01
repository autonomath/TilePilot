import SwiftUI

struct WorkAreaDashboardView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedDisplayKey: String?
    @State private var lockAspectRatio = false
    @State private var newExcludedApp = ""

    var body: some View {
        NavigationStack {
            PageScaffold(.workArea, start: introStart) {
                ScrollView {
                    settings
                        .padding()
                }
            }
            .navigationTitle("TilePilot")
        }
    }

    /// Starts with the suggested area, which someone can then draw over.
    private var introStart: IntroStart {
        let display = selectedDisplay
        return IntroStart(disabledReason: display == nil ? "Can't read the displays right now. Come back in a moment." : nil) {
            guard let display else { return false }
            model.setWorkAreaEnabled(true, for: display)
            return true
        }
    }

    @ViewBuilder
    private var settings: some View {
        if let display = selectedDisplay {
            VStack(alignment: .leading, spacing: 16) {
                headerCard(display: display)
                // The area itself is simple to pick, so it gets a compact column and the settings sit
                // beside it.
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 16) {
                        editorCard(display: display)
                        backgroundCard(display: display)
                    }
                    .frame(width: Self.editorColumnWidth)
                    VStack(alignment: .leading, spacing: 16) {
                        systemBarCard(display: display)
                        behaviorCard(display: display)
                        exceptionsCard(display: display)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            unavailableCard
        }
    }

    private static let editorColumnWidth: CGFloat = 400
    /// The preview's largest size: the editor column less the group box's padding.
    private static let canvasMaxSize = CGSize(width: editorColumnWidth - 24, height: 300)

    /// The preview keeps the display's shape: full column width, or capped height for a
    /// portrait display.
    private static func canvasSize(for displaySize: CGSize) -> CGSize {
        let aspect = displaySize.width / max(displaySize.height, 1)
        let width = min(canvasMaxSize.width, canvasMaxSize.height * aspect)
        return CGSize(width: width.rounded(), height: (width / max(aspect, 0.01)).rounded())
    }

    // MARK: - Display selection

    private var displays: [DisplayState] {
        (model.liveStateSnapshot?.displays ?? [])
            .filter { $0.frameW > 1 && $0.frameH > 1 && $0.source != .fallback }
    }

    private func displayKey(_ display: DisplayState) -> String {
        display.uuid ?? "display-\(display.id)"
    }

    private var selectedDisplay: DisplayState? {
        let all = displays
        if let selectedDisplayKey, let match = all.first(where: { displayKey($0) == selectedDisplayKey }) {
            return match
        }
        // Default to the largest display, the one most likely to need a smaller area.
        return all.max { ($0.frameW * $0.frameH) < ($1.frameW * $1.frameH) }
    }

    private var unavailableCard: some View {
        GroupBox {
            Text("Can't read the displays right now. Come back in a moment.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Work Area", systemImage: "rectangle.inset.filled")
        }
    }

    // MARK: - Header

    /// The display and the switch that turns its Work Area on, across the top of the tab, tinted
    /// while the area is on.
    private func headerCard(display: DisplayState) -> some View {
        let configuration = model.workAreaConfiguration(for: display)
        let isOn = configuration?.enabled == true
        let shape = RoundedRectangle(cornerRadius: 10)
        return HStack(alignment: .center, spacing: 16) {
            Image(systemName: "rectangle.inset.filled")
                .font(.title2)
                .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
            Text("Use a Work Area on this display")
                .font(.title3.weight(.semibold))
            Spacer(minLength: 12)
            displayPicker(selected: display)
                .frame(maxWidth: 300)
            Toggle("Use a Work Area on this display", isOn: Binding(
                get: { isOn },
                set: { model.setWorkAreaEnabled($0, for: display) }
            ))
            .toggleStyle(.switch)
            .controlSize(.large)
            .labelsHidden()
        }
        .padding(14)
        .background(shape.fill(isOn ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08)))
        .overlay(shape.stroke(isOn ? Color.accentColor.opacity(0.7) : Color(nsColor: .separatorColor), lineWidth: 1))
    }

    @ViewBuilder
    private func displayPicker(selected display: DisplayState) -> some View {
        if displays.count > 1 {
            Picker("Display", selection: Binding(
                get: { displayKey(display) },
                set: { selectedDisplayKey = $0 }
            )) {
                ForEach(displays, id: \.id) { item in
                    Text(verbatim: "\(item.name) · \(Int(item.frameW)) × \(Int(item.frameH))").tag(displayKey(item))
                }
            }
        } else {
            Text(verbatim: "\(display.name) · \(Int(display.frameW)) × \(Int(display.frameH)) pt")
                .font(.subheadline.weight(.semibold))
        }
    }

    // MARK: - Editor

    private func editorCard(display: DisplayState) -> some View {
        let configuration = model.workAreaConfiguration(for: display)
        let rect = model.workAreaEditorNormalizedRect(for: display)
        let displaySize = CGSize(width: display.frameW, height: display.frameH)
        let canvasSize = Self.canvasSize(for: displaySize)

        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                WorkAreaCanvas(
                    displaySize: displaySize,
                    normalizedRect: rect,
                    reservedRects: reservedRects(for: display),
                    windowRects: windowRects(for: display),
                    systemBarRect: systemBarPreviewRect(for: display),
                    backgroundColor: configuration?.activeBackgroundColor?.swiftUIColor,
                    isEnabled: configuration?.enabled ?? false,
                    lockAspectRatio: lockAspectRatio,
                    onChange: { model.setWorkAreaNormalizedRect($0, for: display, debounce: true) },
                    onCommit: { model.setWorkAreaNormalizedRect($0, for: display, debounce: false) }
                )
                .frame(width: canvasSize.width, height: canvasSize.height)
                .frame(maxWidth: .infinity)

                Text("Drag to move or resize. Drag outside the area to draw a new one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(alignment: .bottom, spacing: 8) {
                    pointField("Width", value: pointBinding(display: display, rect: rect, dimension: .width))
                    pointField("Height", value: pointBinding(display: display, rect: rect, dimension: .height))
                    pointField("From left", value: pointBinding(display: display, rect: rect, dimension: .x))
                    pointField("From top", value: pointBinding(display: display, rect: rect, dimension: .y))
                }
                Toggle("Lock aspect ratio", isOn: $lockAspectRatio)

                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow {
                        Text("Size")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(WorkAreaSizePreset.allCases) { preset in
                                Button(preset.title) { applySizePreset(preset, display: display, rect: rect) }
                            }
                        }
                    }
                    GridRow {
                        Text("Position")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(WorkAreaPositionPreset.allCases) { preset in
                                Button(preset.title) { applyPositionPreset(preset, display: display, rect: rect) }
                            }
                        }
                    }
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Size and Position", systemImage: "rectangle.dashed")
        }
    }

    private enum PointDimension {
        case width, height, x, y
    }

    private func pointBinding(display: DisplayState, rect: CGRect, dimension: PointDimension) -> Binding<Int> {
        Binding(
            get: {
                switch dimension {
                case .width: return Int((rect.width * display.frameW).rounded())
                case .height: return Int((rect.height * display.frameH).rounded())
                case .x: return Int((rect.minX * display.frameW).rounded())
                case .y: return Int((rect.minY * display.frameH).rounded())
                }
            },
            set: { value in
                var updated = rect
                let points = Double(value)
                switch dimension {
                case .width: updated.size.width = points / display.frameW
                case .height: updated.size.height = points / display.frameH
                case .x: updated.origin.x = points / display.frameW
                case .y: updated.origin.y = points / display.frameH
                }
                if dimension == .width || dimension == .height {
                    // Keep the area on screen when it grows past the edge.
                    updated.origin.x = min(updated.minX, max(0, 1 - updated.width))
                    updated.origin.y = min(updated.minY, max(0, 1 - updated.height))
                }
                model.setWorkAreaNormalizedRect(updated, for: display, debounce: false)
            }
        )
    }

    private func pointField(_ title: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(title, value: value, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .frame(width: 82)
        }
    }

    private func applySizePreset(_ preset: WorkAreaSizePreset, display: DisplayState, rect: CGRect) {
        let displaySize = CGSize(width: display.frameW, height: display.frameH)
        let size = preset.size(for: displaySize)
        let width = size.width / displaySize.width
        let height = size.height / displaySize.height
        let updated = CGRect(
            x: rect.midX - width / 2,
            y: rect.midY - height / 2,
            width: width,
            height: height
        )
        model.setWorkAreaNormalizedRect(updated, for: display, debounce: false)
    }

    private func applyPositionPreset(_ preset: WorkAreaPositionPreset, display: DisplayState, rect: CGRect) {
        let updated = WorkAreaGeometry.normalizedRect(
            size: CGSize(width: rect.width * display.frameW, height: rect.height * display.frameH),
            position: preset,
            displaySize: CGSize(width: display.frameW, height: display.frameH)
        )
        model.setWorkAreaNormalizedRect(updated, for: display, debounce: false)
    }

    private func reservedRects(for display: DisplayState) -> [CGRect] {
        guard let visible = model.workAreaVisibleFrame(for: display) else { return [] }
        let displayFrame = model.workAreaDisplayFrame(for: display)
        let usable = WorkAreaGeometry.normalizedRect(absolute: visible.intersection(displayFrame), displayFrame: displayFrame)
        var rects: [CGRect] = []
        if usable.minY > 0.001 { rects.append(CGRect(x: 0, y: 0, width: 1, height: usable.minY)) }
        if usable.maxY < 0.999 { rects.append(CGRect(x: 0, y: usable.maxY, width: 1, height: 1 - usable.maxY)) }
        if usable.minX > 0.001 { rects.append(CGRect(x: 0, y: usable.minY, width: usable.minX, height: usable.height)) }
        if usable.maxX < 0.999 { rects.append(CGRect(x: usable.maxX, y: usable.minY, width: 1 - usable.maxX, height: usable.height)) }
        return rects
    }

    /// The System Bar strip as a fraction of the display, for the canvas preview.
    private func systemBarPreviewRect(for display: DisplayState) -> CGRect? {
        guard let layout = model.resolvedSystemBarLayout(for: display) else { return nil }
        return WorkAreaGeometry.normalizedRect(absolute: layout.bar, displayFrame: model.workAreaDisplayFrame(for: display))
    }

    private func windowRects(for display: DisplayState) -> [CGRect] {
        guard let snapshot = model.liveStateSnapshot else { return [] }
        let visibleSpaces = Set(snapshot.spaces.filter(\.visible).map(\.index))
        let displayFrame = model.workAreaDisplayFrame(for: display)
        return snapshot.windows
            .filter { $0.display == display.id && visibleSpaces.contains($0.space) && $0.isVisible && !$0.isMinimized && !$0.isHidden }
            .map {
                WorkAreaGeometry.normalizedRect(
                    absolute: CGRect(x: $0.frameX, y: $0.frameY, width: $0.frameW, height: $0.frameH),
                    displayFrame: displayFrame
                )
            }
    }

    private func backgroundCard(display: DisplayState) -> some View {
        let configuration = model.workAreaConfiguration(for: display)
        let enabled = configuration?.backgroundEnabled == true
        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle("Hide desktop", isOn: Binding(
                        get: { enabled },
                        set: { model.setWorkAreaBackgroundEnabled($0, for: display) }
                    ))
                    .toggleStyle(.switch)
                    Spacer()
                    ColorPicker("Color", selection: Binding(
                        get: { (configuration?.backgroundColor ?? .workAreaBackgroundDefault).swiftUIColor },
                        set: { color in
                            if let converted = OverlayAccentColor.from(swiftUIColor: color) {
                                model.setWorkAreaBackgroundColor(converted, for: display)
                            }
                        }
                    ), supportsOpacity: false)
                    .disabled(!enabled)
                }
                if enabled && configuration?.enabled != true {
                    Text("The background appears when this Work Area is on.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } label: {
            Label("Background", systemImage: "rectangle.fill")
        }
    }

    // MARK: - Behavior

    private func behaviorCard(display: DisplayState) -> some View {
        let configuration = model.workAreaConfiguration(for: display)
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Keep windows inside", isOn: Binding(
                    get: { configuration?.containmentEnabled ?? true },
                    set: { model.setWorkAreaContainmentEnabled($0, for: display) }
                ))
                .toggleStyle(.switch)
                .disabled(configuration?.enabled != true)

                Text("Floating windows dragged outside move back in. Tiled windows always stay inside.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button("Undo Last Fit") { model.undoLastWorkAreaFit() }
                        .disabled(!model.canUndoLastWorkAreaFit)
                    Text("Moves the windows TilePilot just fitted back, and lets them stay outside.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HelpSectionLabel(title: "Keeping Windows Inside", systemImage: "arrow.down.right.and.arrow.up.left", topic: .workAreaContainment)
        }
    }

    // MARK: - Menu bar

    private func systemBarCard(display: DisplayState) -> some View {
        let configuration = model.workAreaConfiguration(for: display)
        let barOn = configuration?.systemBarEnabled == true
        let screenRecordingOn = model.megamapScreenRecordingAuthorized
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Show the menu bar at the top of the Work Area", isOn: Binding(
                    get: { barOn },
                    set: { model.setSystemBarEnabled($0, for: display) }
                ))
                .toggleStyle(.switch)

                Text("App menus and menu bar icons right above your windows. Clicks go to the real ones.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("Size", selection: Binding(
                    get: { model.systemBarScale },
                    set: { model.setSystemBarScale($0) }
                )) {
                    Text("Standard").tag(1.0)
                    Text("Large").tag(1.25)
                    Text("Larger").tag(1.5)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(!barOn)

                Toggle("Also show icons from other displays", isOn: Binding(
                    get: { model.systemBarOtherDisplayIconsEnabled },
                    set: { model.setSystemBarOtherDisplayIconsEnabled($0) }
                ))
                .toggleStyle(.switch)
                .disabled(!barOn)

                Text("Every display's icons once, in a row that stays put when you switch displays.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Match the real icons", isOn: Binding(
                    get: { model.systemBarMatchingIconsEnabled },
                    set: { model.setSystemBarMatchingIconsEnabled($0) }
                ))
                .toggleStyle(.switch)
                .disabled(!barOn)

                HStack(spacing: 8) {
                    Text(!model.systemBarMatchingIconsEnabled
                        ? "Off: symbols and app icons. Nothing is captured."
                        : screenRecordingOn
                            ? "Copies each icon's pixels, in memory only."
                            : "Needs Screen Recording. Until then: symbols and app icons.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if model.systemBarMatchingIconsEnabled, !screenRecordingOn {
                        Button("Allow Screen Recording…") { model.requestScreenRecordingAccessPrompt() }
                            .controlSize(.small)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HelpSectionLabel(title: "Menu Bar", systemImage: "menubar.rectangle", topic: .workAreaMenuBar)
        }
    }

    // MARK: - Exceptions

    private func exceptionsCard(display: DisplayState) -> some View {
        let configuration = model.workAreaConfiguration(for: display)
        let excludedApps = configuration?.excludedApps ?? []
        let unfitWindows = model.workAreaUnfitWindows.filter { $0.displayID == display.id }
        let openApps = model.availableAppNamesFromLiveState.filter { app in
            !(configuration?.excludesApp(app) ?? false)
        }

        return GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Apps Allowed Outside").font(.headline)
                    Text("These apps' windows can sit anywhere on this display.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        TextField("App name (e.g. Finder)", text: $newExcludedApp)
                            .onSubmit(addExcludedApp(display: display))
                        Button("Add", action: addExcludedApp(display: display))
                            .disabled(newExcludedApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if !openApps.isEmpty {
                            Menu("Add Open App") {
                                ForEach(openApps, id: \.self) { app in
                                    Button(app) { model.addWorkAreaExcludedApp(app, for: display) }
                                }
                            }
                            .fixedSize()
                        }
                    }
                    if excludedApps.isEmpty {
                        Text("None yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(excludedApps, id: \.self) { app in
                            HStack(spacing: 8) {
                                AppNameWithIconView(appName: app)
                                Button("Remove") { model.removeWorkAreaExcludedApp(app, for: display) }
                                    .font(.caption)
                                    .buttonStyle(.borderless)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }

                if !unfitWindows.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Windows That Couldn't Fit").font(.headline)
                        Text("These refused to fit. TilePilot tries again every 30 seconds.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(unfitWindows) { window in
                            HStack(spacing: 8) {
                                AppNameWithIconView(appName: window.app)
                                if !window.title.isEmpty {
                                    Text(window.title)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Button("Allow Outside") { model.allowWorkAreaWindowOutside(windowID: window.windowID) }
                                    .font(.caption)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Exceptions", systemImage: "rectangle.portrait.and.arrow.right")
        }
    }

    private func addExcludedApp(display: DisplayState) -> () -> Void {
        {
            model.addWorkAreaExcludedApp(newExcludedApp, for: display)
            newExcludedApp = ""
        }
    }
}

// MARK: - Canvas

private enum WorkAreaHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
    var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
    var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
    var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
    var isCorner: Bool { (movesLeft || movesRight) && (movesTop || movesBottom) }

    func point(in rect: CGRect) -> CGPoint {
        let x = movesLeft ? rect.minX : (movesRight ? rect.maxX : rect.midX)
        let y = movesTop ? rect.minY : (movesBottom ? rect.maxY : rect.midY)
        return CGPoint(x: x, y: y)
    }
}

private enum WorkAreaDragMode {
    case move
    case resize(WorkAreaHandle)
    case draw(anchor: CGPoint)
}

private struct WorkAreaCanvas: View {
    let displaySize: CGSize
    let normalizedRect: CGRect
    let reservedRects: [CGRect]
    let windowRects: [CGRect]
    let systemBarRect: CGRect?
    let backgroundColor: Color?
    let isEnabled: Bool
    let lockAspectRatio: Bool
    let onChange: (CGRect) -> Void
    let onCommit: (CGRect) -> Void

    @State private var dragMode: WorkAreaDragMode?
    @State private var dragOriginRect: CGRect = .zero
    @State private var liveRect: CGRect?

    private var minimumNormalizedSize: CGSize {
        CGSize(
            width: min(1, WorkAreaConfiguration.minimumSize.width / max(displaySize.width, 1)),
            height: min(1, WorkAreaConfiguration.minimumSize.height / max(displaySize.height, 1))
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let rect = liveRect ?? normalizedRect
            let canvasRect = scaled(rect, to: size)
            let accent = isEnabled ? Color.accentColor : Color.secondary

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(backgroundColor ?? Color(nsColor: .windowBackgroundColor))

                ForEach(Array(reservedRects.enumerated()), id: \.offset) { _, reserved in
                    let frame = scaled(reserved, to: size)
                    Rectangle()
                        .fill(Color.secondary.opacity(0.18))
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }

                ForEach(Array(windowRects.enumerated()), id: \.offset) { _, window in
                    let frame = scaled(window, to: size)
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(Color.secondary.opacity(0.45), lineWidth: 1)
                        .frame(width: max(frame.width, 2), height: max(frame.height, 2))
                        .position(x: frame.midX, y: frame.midY)
                }

                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(canvasRect)
                }
                .fill(Color.black.opacity(isEnabled ? 0.22 : 0.08), style: FillStyle(eoFill: true))

                Rectangle()
                    .fill(accent.opacity(0.10))
                    .overlay(Rectangle().stroke(accent, lineWidth: 2))
                    .frame(width: canvasRect.width, height: canvasRect.height)
                    .position(x: canvasRect.midX, y: canvasRect.midY)

                if let systemBarRect, liveRect == nil {
                    let barFrame = scaled(systemBarRect, to: size)
                    Rectangle()
                        .fill(accent.opacity(0.55))
                        .frame(width: barFrame.width, height: max(barFrame.height, 3))
                        .position(x: barFrame.midX, y: barFrame.midY)
                }

                Text(verbatim: "\(Int((rect.width * displaySize.width).rounded())) × \(Int((rect.height * displaySize.height).rounded()))")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.regularMaterial, in: Capsule())
                    .position(x: canvasRect.midX, y: canvasRect.midY)

                ForEach(WorkAreaHandle.allCases, id: \.self) { handle in
                    let point = handle.point(in: canvasRect)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.white)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(accent, lineWidth: 1.5))
                        .frame(width: 9, height: 9)
                        .position(point)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .local)
                    .onChanged { value in handleDragChanged(value, canvasSize: size) }
                    .onEnded { _ in handleDragEnded() }
            )
        }
        .aspectRatio(displaySize.width / max(displaySize.height, 1), contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Work Area preview")
        .accessibilityValue("\(Int((normalizedRect.width * displaySize.width).rounded())) by \(Int((normalizedRect.height * displaySize.height).rounded())) points")
    }

    private func scaled(_ rect: CGRect, to size: CGSize) -> CGRect {
        CGRect(
            x: rect.minX * size.width,
            y: rect.minY * size.height,
            width: rect.width * size.width,
            height: rect.height * size.height
        )
    }

    private func handleDragChanged(_ value: DragGesture.Value, canvasSize: CGSize) {
        guard canvasSize.width > 1, canvasSize.height > 1 else { return }
        if dragMode == nil {
            dragOriginRect = normalizedRect
            dragMode = mode(at: value.startLocation, canvasSize: canvasSize)
        }
        guard let dragMode else { return }

        let dx = value.translation.width / canvasSize.width
        let dy = value.translation.height / canvasSize.height
        let updated: CGRect
        switch dragMode {
        case .move:
            updated = CGRect(
                x: min(max(0, dragOriginRect.minX + dx), 1 - dragOriginRect.width),
                y: min(max(0, dragOriginRect.minY + dy), 1 - dragOriginRect.height),
                width: dragOriginRect.width,
                height: dragOriginRect.height
            )
        case .resize(let handle):
            updated = resized(dragOriginRect, handle: handle, dx: dx, dy: dy)
        case .draw(let anchor):
            let current = CGPoint(
                x: min(max(0, value.location.x / canvasSize.width), 1),
                y: min(max(0, value.location.y / canvasSize.height), 1)
            )
            updated = CGRect(
                x: min(anchor.x, current.x),
                y: min(anchor.y, current.y),
                width: abs(current.x - anchor.x),
                height: abs(current.y - anchor.y)
            )
        }
        liveRect = updated
        if case .draw = dragMode { return }
        onChange(updated)
    }

    private func handleDragEnded() {
        if let liveRect {
            onCommit(liveRect)
        }
        liveRect = nil
        dragMode = nil
    }

    private func mode(at location: CGPoint, canvasSize: CGSize) -> WorkAreaDragMode {
        let canvasRect = scaled(normalizedRect, to: canvasSize)
        let hitRadius: CGFloat = 10
        if let handle = WorkAreaHandle.allCases.first(where: { handle in
            let point = handle.point(in: canvasRect)
            return hypot(point.x - location.x, point.y - location.y) <= hitRadius
        }) {
            return .resize(handle)
        }
        if canvasRect.insetBy(dx: -hitRadius / 2, dy: -hitRadius / 2).contains(location) {
            // Near an edge but between handles still resizes that edge.
            let edgeBand = hitRadius / 2
            if abs(location.x - canvasRect.minX) <= edgeBand { return .resize(.left) }
            if abs(location.x - canvasRect.maxX) <= edgeBand { return .resize(.right) }
            if abs(location.y - canvasRect.minY) <= edgeBand { return .resize(.top) }
            if abs(location.y - canvasRect.maxY) <= edgeBand { return .resize(.bottom) }
            return .move
        }
        return .draw(anchor: CGPoint(
            x: min(max(0, location.x / canvasSize.width), 1),
            y: min(max(0, location.y / canvasSize.height), 1)
        ))
    }

    private func resized(_ origin: CGRect, handle: WorkAreaHandle, dx: CGFloat, dy: CGFloat) -> CGRect {
        let minSize = minimumNormalizedSize
        var minX = origin.minX
        var maxX = origin.maxX
        var minY = origin.minY
        var maxY = origin.maxY
        if handle.movesLeft { minX = min(max(0, origin.minX + dx), maxX - minSize.width) }
        if handle.movesRight { maxX = max(min(1, origin.maxX + dx), minX + minSize.width) }
        if handle.movesTop { minY = min(max(0, origin.minY + dy), maxY - minSize.height) }
        if handle.movesBottom { maxY = max(min(1, origin.maxY + dy), minY + minSize.height) }

        guard lockAspectRatio, origin.height > 0, displaySize.height > 0 else {
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }

        // Aspect ratio in points, so the lock matches what the user sees on the real display.
        let aspect = (origin.width * displaySize.width) / (origin.height * displaySize.height)
        let heightForWidth: (CGFloat) -> CGFloat = { width in width * displaySize.width / aspect / displaySize.height }
        let widthForHeight: (CGFloat) -> CGFloat = { height in height * displaySize.height * aspect / displaySize.width }

        if handle.isCorner || handle.movesLeft || handle.movesRight {
            var width = maxX - minX
            var height = heightForWidth(width)
            if height > 1 {
                height = 1
                width = widthForHeight(height)
            }
            if handle.isCorner {
                if handle.movesLeft { minX = maxX - width } else { maxX = minX + width }
                if handle.movesTop { minY = maxY - height } else { maxY = minY + height }
            } else {
                let centerY = origin.midY
                minY = centerY - height / 2
                maxY = centerY + height / 2
            }
        } else {
            var height = maxY - minY
            var width = widthForHeight(height)
            if width > 1 {
                width = 1
                height = heightForWidth(width)
                if handle.movesTop { minY = maxY - height } else { maxY = minY + height }
            }
            let centerX = origin.midX
            minX = centerX - width / 2
            maxX = centerX + width / 2
        }

        var rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        rect.origin.x = min(max(0, rect.minX), max(0, 1 - rect.width))
        rect.origin.y = min(max(0, rect.minY), max(0, 1 - rect.height))
        return rect
    }
}
