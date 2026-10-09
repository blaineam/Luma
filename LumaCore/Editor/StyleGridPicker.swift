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

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: LumaDesign.Space.snug)]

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
                        LazyVGrid(columns: columns, spacing: LumaDesign.Space.regular) {
                            ForEach(items) { item in
                                Button {
                                    onSelect(item)
                                    dismiss()
                                } label: {
                                    VStack(spacing: LumaDesign.Space.tight) {
                                        // A square cell the image fills from
                                        // behind. `scaledToFill` with only a
                                        // height set leaves the width
                                        // unconstrained — a wide photo then
                                        // proposes its full width, spills out
                                        // of its cell and overlaps the
                                        // neighbouring one. Sizing a clear
                                        // square first and overlaying the
                                        // image gives the grid something
                                        // definite to lay out.
                                        Color.clear
                                            .aspectRatio(1, contentMode: .fit)
                                            .overlay {
                                                Image(uiImage: item.image)
                                                    .resizable()
                                                    .scaledToFill()
                                            }
                                            .clipShape(RoundedRectangle(cornerRadius: LumaDesign.Radius.medium))

                                        Text(item.title)
                                            .font(LumaDesign.Face.caption)
                                            // Reserved space keeps every row
                                            // on the same baseline whether a
                                            // title wraps or not.
                                            .lineLimit(2, reservesSpace: true)
                                            .multilineTextAlignment(.center)
                                            .foregroundStyle(.primary)
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("styleGridItem")
                            }
                        }
                        .padding(LumaDesign.Space.regular)
                    }
                }
            }
            .navigationTitle(Text("Choose a Style"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("styleGridCancel")
                }
            }
        }
    }
}
