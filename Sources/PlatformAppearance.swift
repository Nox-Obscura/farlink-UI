import SwiftUI

extension View {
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

    @ViewBuilder
    func farlinkTrailingScrollAnchor() -> some View {
        if #available(iOS 18, *) { defaultScrollAnchor(.trailing, for: .alignment) }
        else { defaultScrollAnchor(.trailing) }
    }
}

extension ToolbarContent {
    @ToolbarContentBuilder
    func farlinkHideSharedBackground() -> some ToolbarContent {
        if #available(iOS 26, *) { sharedBackgroundVisibility(.hidden) }
        else { self }
    }
}
