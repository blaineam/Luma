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
        NavigationView {
            List {
                if items.isEmpty {
                    Text("No styles yet. Tap Update Styles to pick photos you love the look of — Luma names each style for you.")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(items) { item in
                        row(for: item)
                    }
                }
            }
            .navigationTitle("My Styles")
            .navigationBarItems(
                leading: Button("Update Styles") {
                    self.isPresented = false
                    self.isRefsPickerPresented = true
                },
                trailing: Button("Done") {
                    self.isPresented = false
                }
            )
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

    private func row(for item: StylePickerItem) -> some View {
        HStack(spacing: 12) {
            Image(uiImage: item.image)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .cornerRadius(8)
                .clipped()
            Text(item.title)
                .lineLimit(2)
            Spacer()
            Button {
                beginRename(item)
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Rename \(item.title)")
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
        }
        .contextMenu {
            Button {
                beginRename(item)
            } label: {
                Label("Rename Style", systemImage: "pencil")
            }
            Button {
                regenerate(item)
            } label: {
                Label("Regenerate Name", systemImage: "sparkles")
            }
            Button(role: .destructive) {
                delete(item)
            } label: {
                Label("Delete Style", systemImage: "trash")
            }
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
