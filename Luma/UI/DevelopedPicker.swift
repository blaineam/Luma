//
//  DevelopedPicker.swift
//  Luma
//
//  Created by Blaine Miller on 1/29/25.
//

import SwiftUI
import Photos

struct DevelopedPicker: View {
    @ObservedObject var resultsModel: PhotoStyleModel
    // Owned here: an observed object with a default value is rebuilt, empty, whenever the
    // parent redraws.
    @StateObject var developedModel: PhotoStyleModel = PhotoStyleModel.previousEdits(false)
    @Binding var selectedAssets: [PHAsset]
    @Binding var isPresented: Bool
    @State var selection = Set<PhotoStyle>()
    
    var body: some View {
        NavigationView {
            GeometryReader { geometry in
                editList
                .navigationTitle("Change")
                .navigationBarItems(leading: Button("Cancel") {
                    self.isPresented = false
                }.accessibilityIdentifier("developedCancel"), trailing: Button("Edit") {
                    resultsModel.results.removeAll()
                    selectedAssets.removeAll()
                    for style in selection {
                        resultsModel.append(style)
                        selectedAssets.append(PhotoLibraryManager.shared.asset(id: style.assetId ?? "") ?? PHAsset())
                    }
                    self.isPresented = false
                    
                }.accessibilityIdentifier("developedEdit"))
            }
        }
    }

    @ViewBuilder
    private var editList: some View {
        #if targetEnvironment(macCatalyst)
        // A Mac list replaces its selection on a plain click (only ⌘-click adds to it), which
        // made these checkmarks behave like radio buttons. Each row toggles itself instead.
        List(developedModel.results, id: \.self) { style in
            let chosen = selection.contains(style)
            Button {
                if chosen { selection.remove(style) } else { selection.insert(style) }
            } label: {
                HStack {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(chosen ? Color.accentColor : Color.secondary)
                    EditCardStatic(selectedPhotoStyle: style, delayMultiplier: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
        #else
        List(developedModel.results, id: \.self, selection: $selection) { style in
            EditCardStatic(selectedPhotoStyle: style, delayMultiplier: 0).disabled(false).selectionDisabled(false)
        }
        .environment(\.editMode, .constant(EditMode.active))
        #endif
    }
}

#Preview {
    DevelopedPicker(resultsModel: PhotoStyleModel.placeholder(), developedModel: PhotoStyleModel.placeholder(), selectedAssets: .constant([]), isPresented: .constant(true))
}
