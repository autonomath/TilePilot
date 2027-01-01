import SwiftUI

/// What windows do once they are tiled: how much room is around them, and what dropping one on another
/// does.
struct TiledWindowsCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        GroupBox {
            HStack(alignment: .top, spacing: 24) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        Text("Tiled window dropped on another")
                        Picker("Tiled window dropped on another", selection: Binding(
                            get: { model.windowBehaviorPolicyDraft.mouseDropAction },
                            set: { model.updateMouseDropActionDraft($0) }
                        )) {
                            ForEach(MouseDropAction.allCases, id: \.self) { action in
                                Text(action.pickerDisplayName).tag(action)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                    GridRow {
                        Text("Padding around tiled windows")
                        IntegerField(
                            title: "Padding around tiled windows",
                            unit: "pt",
                            value: Binding(
                                get: { model.windowBehaviorPolicyDraft.outerPadding },
                                set: { model.updateOuterPaddingDraft($0) }
                            ),
                            range: 0 ... 100
                        )
                    }
                    GridRow {
                        Text("Gap between tiled windows")
                        IntegerField(
                            title: "Gap between tiled windows",
                            unit: "pt",
                            value: Binding(
                                get: { model.windowBehaviorPolicyDraft.windowGap },
                                set: { model.updateWindowGapDraft($0) }
                            ),
                            range: 0 ... 100
                        )
                    }
                }

                Spacer(minLength: 0)

                DesktopPreview(
                    showBadges: false,
                    showOutlines: false,
                    outlineWidth: 0,
                    tiledColor: model.tiledOverlayAccentColor.swiftUIColor,
                    floatingColor: model.floatingOverlayAccentColor.swiftUIColor,
                    edgePadding: CGFloat(model.windowBehaviorPolicyDraft.outerPadding),
                    gap: CGFloat(model.windowBehaviorPolicyDraft.windowGap),
                    showsFloatingWindow: false
                )
                .frame(width: 300)
                .help("Drawn to scale for a display \(Int(DesktopPreview.referenceScreenWidth)) points wide")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Tiled Windows", systemImage: "rectangle.split.3x1")
        }
    }
}
