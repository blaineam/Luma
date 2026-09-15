//
//  StyleGridPicker.swift
//  Luma
//
//  The compact style chooser the editor uses.
//
//  Deliberately not the app's full `ImagePicker` (which also renames,
//  deletes and sorts by match): the editor only needs "pick the look to fit
//  against", and keeping it small is what lets the Photos editing extension
//  share this screen without dragging the whole style manager along.
//

import SwiftUI

struct StyleGridPicker: View {
    let items: [StylePickerItem]
    let onSelect: (StylePickerItem) -> Void

    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView(
                        String(localized: "No Styles Yet"),
                        systemImage: "photo.artframe",
                        description: Text("Add styles in Luma — pick photos whose look you like, and the editor can fit any of them to this photo.")
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(items) { item in
                                Button {
                                    onSelect(item)
                                    dismiss()
                                } label: {
                                    VStack(spacing: 6) {
                                        Image(uiImage: item.image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(height: 104)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                        Text(item.title)
                                            .font(.caption)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.center)
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle(Text("Choose a Style"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
