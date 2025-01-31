//
//  PhotoPickerView.swift
//  Luma
//
//  Created by Blaine Miller on 1/24/25.
//


import SwiftUI
import PhotosUI

struct PhotoPickerView: UIViewControllerRepresentable {
    @Binding var selectedImages: [PHAsset]
    @Binding var isLoading: Bool
    var onImagesSelected: (([PHAsset]) -> Void)?

    func makeUIViewController(context: Context) -> PHPickerViewController {
        self.isLoading = true
        var config = PHPickerConfiguration(photoLibrary: PHPhotoLibrary.shared())
        config.filter = .images
        config.selectionLimit = 0
        config.preferredAssetRepresentationMode = .current

        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {
        // No update needed
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoPickerView

        init(_ parent: PhotoPickerView) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            let identifiers = results.compactMap(\.assetIdentifier)
            self.parent.selectedImages.removeAll()
            
            PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).enumerateObjects { (asset, _, _) in
                self.parent.selectedImages.append(asset)
            }
            self.parent.onImagesSelected?(self.parent.selectedImages)
            picker.dismiss(animated: true)
        }
    }
}
