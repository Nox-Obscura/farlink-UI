import SwiftUI
import UIKit

extension View {
    @ViewBuilder
    func farlinkComposerSurface<S: Shape>(in shape: S) -> some View {
        if #available(iOS 18, *) {
            background(Color(uiColor: .systemBackground).opacity(0.72), in: shape)
                .farlinkGlass(in: shape)
        } else {
            background {
                shape.fill(Color(uiColor: .systemBackground))
                    .overlay { shape.fill(Color(uiColor: .tertiarySystemFill)) }
            }
        }
    }

    @ViewBuilder
    func farlinkGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    @ViewBuilder
    func farlinkGlassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if prominent { buttonStyle(.glassProminent) }
            else { buttonStyle(.glass) }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    func farlinkGalleryDestination(_ id: String, namespace: Namespace.ID) -> some View {
        if #available(iOS 18, *) { navigationTransition(.zoom(sourceID: id, in: namespace)) }
        else { self }
    }

    @ViewBuilder
    func farlinkGallerySource(_ id: String, namespace: Namespace.ID) -> some View {
        if #available(iOS 18, *) { matchedTransitionSource(id: id, in: namespace) }
        else { self }
    }

}

struct FarlinkMessageAttachmentStrip<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 18, *) {
            scrollable.defaultScrollAnchor(.trailing, for: .alignment)
        } else {
            ViewThatFits(in: .horizontal) {
                row.fixedSize(horizontal: true, vertical: false)
                scrollable.defaultScrollAnchor(.trailing)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var row: some View {
        HStack(spacing: 6, content: content)
    }

    private var scrollable: some View {
        ScrollView(.horizontal) { row }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .clipped()
    }
}

extension ToolbarContent {
    @ToolbarContentBuilder
    func farlinkHideSharedBackground() -> some ToolbarContent {
        if #available(iOS 26, *) { sharedBackgroundVisibility(.hidden) }
        else { self }
    }
}
