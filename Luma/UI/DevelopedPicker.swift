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
    @ObservedObject var developedModel: PhotoStyleModel = PhotoStyleModel.previousEdits(false)
    @Binding var selectedAssets: [PHAsset]
    @Binding var isPresented: Bool
    @State var selection = Set<PhotoStyle>()
    
    var body: some View {
        NavigationView {
            GeometryReader { geometry in
                List(developedModel.results, id: \.self, selection: $selection) { style in
                    EditCardStatic(selectedPhotoStyle: style, delayMultiplier: 0).disabled(false).selectionDisabled(false)
                }
                .environment(\.editMode, .constant(EditMode.active))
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
}

#Preview {
    DevelopedPicker(resultsModel: PhotoStyleModel.placeholder(), developedModel: PhotoStyleModel.placeholder(), selectedAssets: .constant([]), isPresented: .constant(true))
}
