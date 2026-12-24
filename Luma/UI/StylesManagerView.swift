//
//  StylesManagerView.swift
//  Luma
//
//  "My Styles" — the style management screen, opened from the Styles
//  button in the main header. Lists every saved style with its thumbnail
//  and descriptive title (Vision-generated or user-set), and offers
//  rename (user titles always beat generated ones), delete, and an
//  Update Styles button to re-pick the style photos.
//

import SwiftUI

struct StylesManagerView: View {
    @Binding var isPresented: Bool
    @Binding var isRefsPickerPresented: Bool
    /// Called with (style id, new name); an empty name clears the user
    /// override so a fresh generated title can take over.
    let onRename: (String, String) -> Void
    /// Called with the style id when the user deletes a style.
    let onDelete: (String) -> Void
    /// Called with the style id when the user asks for a fresh generated
    /// name; the completion delivers the new title (nil on failure) on main.
    let onRegenerate: (String, @escaping (String?) -> Void) -> Void

    @State private var items: [StylePickerItem]
    @State private var renamingItemId: String?
    @State private var renameText = ""

    init(isPresented: Binding<Bool>,
         isRefsPickerPresented: Binding<Bool>,
         items: [StylePickerItem],
         onRename: @escaping (String, String) -> Void,
         onDelete: @escaping (String) -> Void,
         onRegenerate: @escaping (String, @escaping (String?) -> Void) -> Void = { _, completion in completion(nil) }) {
        self._isPresented = isPresented
        self._isRefsPickerPresented = isRefsPickerPresented
        self._items = State(initialValue: items.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        })
        self.onRename = onRename
        self.onDelete = onDelete
        self.onRegenerate = onRegenerate
    }

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("No Styles Yet", systemImage: "photo.artframe")
                    } description: {
                        Text("Pick photos you love the look of — your own past work, or someone else's. Luma names each one for you and can fit it to anything.")
                    } actions: {
                        Button("Pick Photos") { pickStyles() }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("stylesPickPhotos")
                    }
                } else {
                    List {
                        Section {
                            ForEach(items) { item in
                                row(for: item)
                            }
                        } footer: {
                            #if targetEnvironment(macCatalyst)
                            Text("Right-click a style to rename it, delete it or give it a fresh generated name.")
                            #else
                            Text("Swipe a style for rename, delete or a fresh generated name.")
                            #endif
                        }
                    }
                }
            }
            .navigationTitle("My Styles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // One accented action. "Update Styles" used to sit opposite
                // Done as a second bare text button, which made leaving the
                // screen and replacing its whole contents look equally
                // routine.
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            pickStyles()
                        } label: {
                            Label("Add or Replace Styles", systemImage: "photo.badge.plus")
                        }
                        .accessibilityIdentifier("stylesReplace")
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel(Text("Style options"))
                    .accessibilityIdentifier("stylesOptions")
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("My Styles").font(LumaDesign.Face.title)
                        if !items.isEmpty {
                            Text(items.count == 1
                                 ? String(localized: "1 style")
                                 : String(localized: "\(items.count) styles"))
                                .font(LumaDesign.Face.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("stylesCount")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { isPresented = false }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("stylesDone")
                }
            }
            .alert("Rename Style", isPresented: Binding(
                get: { renamingItemId != nil },
                set: { if !$0 { renamingItemId = nil } }
            )) {
                TextField("Style name", text: $renameText)
                Button("Save") {
                    if let id = renamingItemId {
                        commitRename(id: id, name: renameText)
                    }
                    renamingItemId = nil
                }
                Button("Cancel", role: .cancel) {
                    renamingItemId = nil
                }
            } message: {
                Text("Your name replaces the generated title. Leave it empty to go back to an automatic title.")
            }
        }
    }

    private func pickStyles() {
        isPresented = false
        isRefsPickerPresented = true
    }

    private func row(for item: StylePickerItem) -> some View {
        HStack(spacing: LumaDesign.Space.snug) {
            Image(uiImage: item.image)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: LumaDesign.Radius.small))
            Text(item.title)
                .font(LumaDesign.Face.control)
                .lineLimit(2)
                .accessibilityIdentifier("styleTitle")
            Spacer()
            Button {
                beginRename(item)
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Rename \(item.title)")
            .accessibilityIdentifier("styleRename")
        }
        .contentShape(Rectangle())
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                delete(item)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            Button {
                beginRename(item)
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                regenerate(item)
            } label: {
                Label("Regenerate Name", systemImage: "sparkles")
            }
            .accessibilityIdentifier("styleRegenerate")
        }
        .contextMenu {
            Button {
                beginRename(item)
            } label: {
                Label("Rename Style", systemImage: "pencil")
            }
            .accessibilityIdentifier("styleRenameMenu")
            Button {
                regenerate(item)
            } label: {
                Label("Regenerate Name", systemImage: "sparkles")
            }
            .accessibilityIdentifier("styleRegenerate")
            Button(role: .destructive) {
                delete(item)
            } label: {
                Label("Delete Style", systemImage: "trash")
            }
            .accessibilityIdentifier("styleDelete")
        }
    }

    /// Asks for a fresh generated title and reflects it in the list when it
    /// arrives (replaces even a user-set name — it's an explicit request).
    private func regenerate(_ item: StylePickerItem) {
        onRegenerate(item.id) { newTitle in
            guard let newTitle,
                  let index = items.firstIndex(where: { $0.id == item.id }) else { return }
            let old = items[index]
            items[index] = StylePickerItem(id: old.id, image: old.image, score: old.score, title: newTitle)
        }
    }

    private func beginRename(_ item: StylePickerItem) {
        renameText = item.title
        renamingItemId = item.id
    }

    private func commitRename(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let index = items.firstIndex(where: { $0.id == id }) {
            let old = items[index]
            items[index] = StylePickerItem(id: old.id, image: old.image, score: old.score, title: trimmed)
        }
        onRename(id, trimmed)
    }

    private func delete(_ item: StylePickerItem) {
        items.removeAll { $0.id == item.id }
        onDelete(item.id)
    }
}
