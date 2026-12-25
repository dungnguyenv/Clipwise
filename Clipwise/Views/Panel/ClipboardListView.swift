import SwiftUI

struct ClipboardListView: View {
    @Bindable var appState: AppState
    var onDismiss: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(appState.filteredItems.enumerated()), id: \.element.id) { index, item in
                        let isPreviewTarget = appState.previewItem?.id == item.id

                        ClipboardRowView(
                            item: item,
                            isSelected: index == appState.selectedIndex,
                            isHovering: appState.hoveredItemID == item.id,
                            matchSnippet: appState.matchSnippets[item.id],
                            onEdit: { appState.editItem(at: index) }
                        )
                        .id(item.id)
                        .onHover { hovering in
                            appState.hoveredItemID = hovering ? item.id : nil
                        }
                        .onTapGesture {
                            appState.selectedIndex = index
                            appState.selectAndPaste()
                        }
                        .contextMenu {
                            if item.isEditable {
                                Button("Edit") {
                                    appState.editItem(at: index)
                                }
                                Divider()
                            }
                            Button(item.isPinned ? "Unpin" : "Pin") {
                                appState.togglePin(at: index)
                            }
                            // Offered regardless of the hide toggle: the mark is a fact
                            // about the item (it also drives secret expiry), the toggle
                            // only decides whether marked items are masked on screen.
                            Button(item.isSensitive ? "Mark as Not Sensitive" : "Mark as Sensitive") {
                                appState.toggleSensitivity(at: index)
                            }
                            Button("Delete") {
                                appState.deleteItem(at: index)
                            }
                            Divider()
                            Button("Copy") {
                                appState.pasteService.writeToPasteboard(item)
                            }
                            if let text = item.recognizedText, !text.isEmpty {
                                Button("Copy Text from Image") {
                                    appState.pasteService.writeToPasteboard(text: text)
                                }
                            }
                        }
                        // Not `.popover` — that one is transient and swallows the first
                        // click on every row. See `PreviewPopoverAnchor`.
                        .overlay {
                            PreviewPopoverAnchor(
                                // `isPanelVisible` is part of the condition because
                                // `hidePanel()` leaves `hoveredItemID` set and
                                // `previewItem` falls back to the selected row, so this
                                // is never nil on its own — and an .applicationDefined
                                // popover has nothing else to close it.
                                isPresented: isPreviewTarget && appState.isPanelVisible,
                                item: item
                            )
                            .allowsHitTesting(false)
                        }

                        if index < appState.filteredItems.count - 1 {
                            Divider()
                                .padding(.leading, 44)
                        }
                    }
                }
            }
            .onChange(of: appState.selectedIndex) { _, newIndex in
                guard newIndex < appState.filteredItems.count else { return }
                withAnimation(.easeInOut(duration: 0.1)) {
                    proxy.scrollTo(appState.filteredItems[newIndex].id, anchor: .center)
                }
            }
        }
    }
}
