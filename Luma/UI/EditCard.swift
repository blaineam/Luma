//
//  EditCard.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//

import SwiftUI
import Photos
import UIKit
import os
import UniformTypeIdentifiers

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "EditCard")

struct EditCard: View {
    var editCardId: UUID
    @ObservedObject var resultsModel: PhotoStyleModel
    @Binding var isRefPickerPresented: Bool
    @Binding var updateOriginals: Bool
    @Binding var intensityAdjustmentIsPresented: Bool
    @Binding var isDone: Bool
    @State private var isVisible = false
    @State private var showTools: Bool = false
    
    var body: some View {
        if let selectedPhotoStyle = resultsModel.get(id: editCardId) {
            Button {
                if isDone {
                    showTools.toggle()
                }
            } label: {
                GeometryReader { geometry in
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            VStack(spacing: 12) {
                                Image(uiImage: selectedPhotoStyle.edit ?? UIImage()).resizable()
                                    .scaledToFill()
                                    .frame(width: geometry.size.width * 1 / 3 - 20, height: 138)
                                    .clipped()
                                    .cornerRadius(8)
                                    .opacity(isVisible ? 1 : 0)
                                    .animation(.easeIn(duration: 0.3), value: isVisible)
                                if selectedPhotoStyle.cantRef == false && selectedPhotoStyle.ref == nil {
                                    Image(systemName: "magnifyingglass").imageScale(.large).symbolEffect(.breathe, options: .speed(2).repeat(.continuous))
                                        .symbolEffect(.breathe.plain.byLayer, options: .repeat(.continuous))
                                        .frame(width: geometry.size.width * 1 / 3 - 20, height: 138)
                                        .clipped()
                                        .cornerRadius(8)
                                    
                                } else if selectedPhotoStyle.cantRef == true {
                                    Image(systemName: "x.square.fill").imageScale(.large).symbolEffect(.wiggle.left, options: .nonRepeating)
                                        .frame(width: geometry.size.width * 1 / 3 - 20, height: 138)
                                        .clipped()
                                        .cornerRadius(8)
                                } else {
                                    Image(uiImage: selectedPhotoStyle.ref ?? UIImage())
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: geometry.size.width * 1 / 3 - 20, height: 138)
                                        .clipped()
                                        .cornerRadius(8)
                                        .opacity(isVisible ? 1 : 0)
                                        .animation(.easeInOut(duration: 0.3).delay(0.3), value: isVisible)
                                }
                            }
                            if selectedPhotoStyle.cantDevelop == false && selectedPhotoStyle.developed == nil {
                                Image(systemName:"gearshape.fill").imageScale(.large).symbolEffect(.rotate.clockwise.wholeSymbol, options: .repeat(.continuous))
                                    .frame(width: geometry.size.width * 2 / 3 - 16, height: 288)
                                    .clipped()
                                    .cornerRadius(8)
                            } else if selectedPhotoStyle.cantDevelop == true {
                                Image(systemName: "x.square.fill").imageScale(.large).symbolEffect(.wiggle.left, options: .nonRepeating)
                                    .frame(width: geometry.size.width * 2 / 3 - 16, height: 288)
                                    .clipped()
                                    .cornerRadius(8)
                            } else {
                                Image(uiImage: selectedPhotoStyle.developed ?? UIImage())
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: geometry.size.width * 2 / 3 - 16, height: 288)
                                    .clipped()
                                    .cornerRadius(8)
                                    .opacity(isVisible ? 1 : 0) // Control opacity
                                    .animation(.easeInOut(duration: 0.3).delay(0.6), value: isVisible)
                            }
                        }
                        .frame(width: geometry.size.width, height: 300)
                        
                        if showTools {
                            VStack(spacing: 0) {
                                HStack(spacing: 0) {
                                    Button(action: {
                                        showTools.toggle()
                                        DispatchQueue.global(qos: .userInitiated).async {
                                            let develops = ImageManager.loadImagesFromDisk(folderName: "developed", ids: [selectedPhotoStyle.id.uuidString])
                                            if develops.count > 0, let developed = develops.first{
                                                DispatchQueue.main.async {
                                                    if let imageData = developed.value.pngData() {
                                                        UIPasteboard.general.setItems(
                                                            [[UTType.png.identifier: imageData]],
                                                            options: [.expirationDate: Date().addingTimeInterval(60)]
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    }) {
                                        VStack {
                                            Image(systemName: "document.on.document").imageScale(.large)
                                            Text("Copy").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color.green)
                                        .foregroundColor(Color(UIColor.systemBackground))
                                        .cornerRadius(8)
                                    }
                                    Spacer()
                                    Button(action: {
                                        showTools.toggle()
                                        DispatchQueue.global(qos: .userInitiated).async {
                                            PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { allowed in
                                                guard allowed else { return }
                                                autoreleasepool {
                                                    let develops = ImageManager.loadImagesFromDisk(folderName: "developed", ids: [selectedPhotoStyle.id.uuidString])
                                                    if develops.count > 0, let developed = develops.first, let asset = PhotoLibraryManager.shared.asset(id: selectedPhotoStyle.assetId ?? "") {
                                                        
                                                        // Pre-compute ID conversions to avoid repeated calls
                                                        let saveRefId = PhotoLibraryManager.shared.localId2CloudId([selectedPhotoStyle.refId ?? ""]).first ?? ""
                                                        let originalAssetId = (selectedPhotoStyle.assetId == asset.localIdentifier) ? "" : PhotoLibraryManager.shared.localId2CloudId([selectedPhotoStyle.assetId ?? ""]).first ?? ""
                                                        let metadata = ["LumaStyleAssetId": saveRefId, "LumaIntensity": String(selectedPhotoStyle.intensity), "LumaOriginalAssetId": originalAssetId]
                                                        
                                                        if updateOriginals {
                                                            PhotoLibraryManager.shared.saveEdit(asset: asset, with: developed.value) { success, _ in
                                                                if success {
                                                                    // Track successful save for app store rating
                                                                    AppStoreRatingManager.shared.incrementSignificantActionCount()
                                                                    AppStoreRatingManager.shared.requestReviewIfAppropriate()
                                                                }
                                                                PhotoLibraryManager.shared.addExifMetadata(to: asset, metadata: metadata)
                                                            }
                                                        } else {
                                                            PhotoLibraryManager.shared.saveImageToAlbum(image: developed.value) { success, _, identifier in
                                                                if success {
                                                                    // Track successful save for app store rating
                                                                    AppStoreRatingManager.shared.incrementSignificantActionCount()
                                                                    AppStoreRatingManager.shared.requestReviewIfAppropriate()
                                                                }
                                                                PhotoLibraryManager.shared.addExifMetadata(to: asset, metadata: metadata)
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }) {
                                        VStack {
                                            Image(systemName: "square.and.arrow.up").imageScale(.large)
                                            Text("Save").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color(UIColor(.accentColor)))
                                        .foregroundColor(Color(.systemBackground))
                                        .cornerRadius(8)
                                    }
                                    Spacer()
                                    Button(action: {
                                        showTools.toggle()
                                        resultsModel.selectedId = selectedPhotoStyle.id
                                        isRefPickerPresented.toggle()
                                    }) {
                                        VStack {
                                            Image(systemName: "photo.artframe").imageScale(.large)
                                            Text("Style").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color.blue)
                                        .foregroundColor(Color(.systemBackground))
                                        .cornerRadius(8)
                                    }
                                    Spacer()
                                    Button(action: {
                                        showTools.toggle()
                                        DispatchQueue.main.async {
                                            exportColorGradingParameters(for: selectedPhotoStyle)
                                        }
                                    }) {
                                        VStack {
                                            Image(systemName: "square.and.arrow.up.on.square").imageScale(.large)
                                            Text("Export").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color.orange)
                                        .foregroundColor(Color(.systemBackground))
                                        .cornerRadius(8)
                                    }
                                    Spacer()
                                    Button(action: {
                                        resultsModel.remove(id: selectedPhotoStyle.id)
                                    }) {
                                        VStack {
                                            Image(systemName:"trash")
                                            Text("Delete").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color.red)
                                        .foregroundColor(Color(.systemBackground))
                                        .cornerRadius(8)
                                    }
                                }
                                Spacer()
                                Text(verbatim: .init(format: "Change Intensity: %.0f%%", selectedPhotoStyle.intensity)).font(.body)
                                Slider(value: Binding<Double>(get: { Double(resultsModel.get(id: selectedPhotoStyle.id)?.intensity ?? 50.0) }, set: { value in
                                    resultsModel.updateIntensity(id: selectedPhotoStyle.id, newIntensity: Float(value))
                                }), in: 0.0...100.0, step: 10.0) { editing in
                                    if !editing, let result = resultsModel.get(id: selectedPhotoStyle.id) {
                                        DispatchQueue.main.async {
                                            resultsModel.updateDeveloped(id: result.id, newDeveloped: nil, newMatched: result.matched?.scaleImage(toWidth: 640), cantDevelop: false)
                                        }
                                        
                                        // Move all heavy operations to background queue to prevent UI blocking
                                        DispatchQueue.global(qos: .userInitiated).async {
                                            autoreleasepool {
                                                guard let edit = PhotoLibraryManager.shared.fetchOriginal(for: PhotoLibraryManager.shared.asset(id: result.assetId ?? "") ?? PHAsset()) else { return }
                                                let matches = ImageManager.loadImagesFromDisk(folderName: "matched", ids: [result.id.uuidString])
                                                logger.debug("Matches: \(matches.count)")
                                                if matches.count > 0, let matched = matches.first, let developed = ColorMatchFilter()?.blendImages(base: edit, overlay: matched.value, intensity: result.intensity) {
                                                    ImageManager.saveImagesToDisk([result.id.uuidString:developed], folderName: "developed")
                                                    DispatchQueue.main.async {
                                                        resultsModel.updateDeveloped(id: result.id, newDeveloped: developed.scaleImage(toWidth: 640), newMatched: result.matched?.scaleImage(toWidth: 640))
                                                        logger.debug("Intensity updated")
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.init(top: 6, leading: 12, bottom: 6, trailing: 12))
                            //.background(Color(UIColor.secondarySystemBackground))
                            .frame(width: geometry.size.width, height: 140, alignment: .bottom)
                            .cornerRadius(8)
                        }
                    }
                }
            }
            .cornerRadius(12)
            .frame(height: 300 + (showTools ? 140 : 0))
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .selectionDisabled()
            .listRowBackground(Color.clear)
            .onAppear {
                isVisible = true
            }
        }else {
            Spacer()
        }
    }
    
    private func exportColorGradingParameters(for photoStyle: PhotoStyle) {
        guard let editImage = photoStyle.edit,
              let refImage = photoStyle.ref else { return }
        
        // Pre-analyze parameters in background to avoid blocking UI when export is selected
        DispatchQueue.global(qos: .userInitiated).async {
            let parameters = ColorGradingAnalyzer.analyzeColorGrading(referenceImage: refImage, targetImage: editImage)
            
            DispatchQueue.main.async {
                // Create the export options
                let alert = UIAlertController(title: String(localized: "Export Color Grading"), message: String(localized: "Choose export format:"), preferredStyle: .actionSheet)
                
                alert.addAction(UIAlertAction(title: String(localized: "Adobe Lightroom (XMP)"), style: .default) { _ in
                    let xmpData = parameters.toLightroomXMP()
                    self.shareText(xmpData, filename: "luma-adjustments.xmp")
                })
                
                alert.addAction(UIAlertAction(title: String(localized: "Final Cut Pro (XML)"), style: .default) { _ in
                    let xmlData = parameters.toFinalCutProXML()
                    self.shareText(xmlData, filename: "luma-adjustments.fcpxml")
                })
                
                alert.addAction(UIAlertAction(title: String(localized: "JSON Parameters"), style: .default) { _ in
                    if let jsonData = parameters.toJSON(),
                       let jsonString = String(data: jsonData, encoding: .utf8) {
                        self.shareText(jsonString, filename: "luma-parameters.json")
                    }
                })
                
                alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
                
                // Present the alert
                if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                   let window = windowScene.windows.first {
                    window.rootViewController?.present(alert, animated: true)
                }
            }
        }
    }
    
    private func shareText(_ text: String, filename: String) {
        let uniqueFilename = "\(UUID().uuidString)_\(filename)"
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(uniqueFilename)

        do {
            try text.write(to: tempURL, atomically: true, encoding: .utf8)
            try (tempURL as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)

            let activityVC = UIActivityViewController(activityItems: [tempURL], applicationActivities: nil)
            activityVC.completionWithItemsHandler = { _, _, _, _ in
                try? FileManager.default.removeItem(at: tempURL)
            }

            if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let window = windowScene.windows.first {

                // For iPad compatibility
                if let popover = activityVC.popoverPresentationController {
                    popover.sourceView = window.rootViewController?.view
                    popover.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 0, height: 0)
                }

                window.rootViewController?.present(activityVC, animated: true)
            }
        } catch {
            logger.error("Failed to create export file: \(error.localizedDescription, privacy: .public)")
        }
    }
}

#Preview {
    struct PreviewWrapper: View {
        @State var id = UUID()
        @StateObject var model = PhotoStyleModel()
        var body: some View {
            List {
                ForEach(model.results) { result in
                    EditCard(editCardId: result.id, resultsModel: model, isRefPickerPresented: .constant(false), updateOriginals: .constant(true), intensityAdjustmentIsPresented: .constant(false), isDone: .constant(true))
                }
            }.onAppear() {
                model.append(PhotoStyle(id: id, ref: UIImage(named: "refs-1"), edit: UIImage(named: "edit-1"), matched: UIImage(named: "developed-1"), developed: UIImage(named: "developed-1"), intensity: 100.0))
            }
        }
    }
    return PreviewWrapper()
}
