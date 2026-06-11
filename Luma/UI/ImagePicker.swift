//
//  ImagePicker.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//
//  The style picker grid: shows each saved style with its descriptive
//  title (Vision-generated or user-set), its similarity score when an
//  input photo is selected, a "Sort by match" toggle, and a context-menu
//  rename affordance (user titles always beat generated ones).
//

import UIKit
import SwiftUI

/// One style as displayed in the picker grid.
struct StylePickerItem: Identifiable {
    /// Style id (Photos local identifier).
    let id: String
    let image: UIImage
    /// Similarity score vs the selected input photo; -1 when no photo is selected.
    let score: Float
    /// Descriptive title (user or generated), falling back to "Style n".
    let title: String
}

struct ImagePicker: View {
    @Binding var isPresented: Bool
    @Binding var isRefsPickerPresented: Bool
    let items: [StylePickerItem]
    let onImageSelected: (String, UIImage) -> Void
    /// Called with (style id, new name) when the user renames a style.
    /// An empty name clears the user override (reverts to a generated title).
    var onRename: ((String, String) -> Void)? = nil

    @State private var sortByMatch = true
    @State private var renamingItemId: String?
    @State private var renameText = ""
    /// Local overlay so a rename shows immediately without reloading the grid.
    @State private var titleOverrides: [String: String] = [:]

    private var hasScores: Bool {
        items.contains { $0.score >= 0.0 }
    }

    private func displayTitle(_ item: StylePickerItem) -> String {
        titleOverrides[item.id] ?? item.title
    }

    private var displayedItems: [StylePickerItem] {
        if hasScores && sortByMatch {
            return items // already ranked best-first by ImageMatcher
        }
        return items.sorted { displayTitle($0).localizedCaseInsensitiveCompare(displayTitle($1)) == .orderedAscending }
    }

    var body: some View {
        NavigationView {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    if hasScores {
                        Toggle("Sort by match", isOn: $sortByMatch)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 4)
                    }
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(displayedItems) { item in
                                VStack(spacing: 4) {
                                    ZStack(alignment: .bottom) {
                                        Image(uiImage: item.image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: geometry.size.width / 3 - 10, height: geometry.size.width / 3 - 10)
                                            .cornerRadius(8)
                                            .clipped()
                                            .onTapGesture {
                                                self.isPresented = false
                                                self.onImageSelected(item.id, item.image)
                                            }
                                        if item.score >= 0.0 {
                                            Text(String(Int(round(item.score))) + "%")
                                                .font(.caption)
                                                .padding(.vertical, 4)
                                                .padding(.horizontal, 8)
                                                .background(Color(UIColor.systemBackground).opacity(0.70))
                                                .foregroundColor(Color(UIColor.label))
                                                .cornerRadius(8)
                                                .clipped()
                                                .padding(8)
                                        }
                                    }
                                    .contextMenu {
                                        if onRename != nil {
                                            Button {
                                                renameText = displayTitle(item)
                                                renamingItemId = item.id
                                            } label: {
                                                Label("Rename Style", systemImage: "pencil")
                                            }
                                        }
                                    }
                                    Text(displayTitle(item))
                                        .font(.caption2)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .frame(width: geometry.size.width / 3 - 10)
                                }
                            }
                        }
                        .padding(8)
                    }
                }
                .navigationTitle("Select Style")
                .navigationBarItems(leading: Button("Update Styles") {
                    self.isPresented = false
                    self.isRefsPickerPresented = true
                }, trailing: Button("Cancel") {
                    self.isPresented = false
                })
                .alert("Rename Style", isPresented: Binding(
                    get: { renamingItemId != nil },
                    set: { if !$0 { renamingItemId = nil } }
                )) {
                    TextField("Style name", text: $renameText)
                    Button("Save") {
                        if let id = renamingItemId {
                            let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                titleOverrides[id] = trimmed
                            }
                            onRename?(id, trimmed)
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
    }
}
