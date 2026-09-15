//
//  ConfigurationView.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//

import UIKit
import SwiftUI
import MillerKit
import Photos
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "Configuration")

struct ConfigurationView: View {
    @Binding var updateOriginals: Bool
    @Binding var defaultIntensity: Double
    @Binding var isConfigurationPresented: Bool
    @Binding var isRefsPickerPresented: Bool
    @State var showAlert: Bool = false
    @State var alertMessage: String?
    
    var body: some View {
        List {
            Section(header: Text("Photo Library")) {
                Button("Request Authorization") {
                    PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { authorized in
                        if authorized{
                            alertMessage = String(localized: "Luma can access your Photos Library.")
                        } else {
                            alertMessage = String(localized: "Luma is unable to access your Photos Library. Check your devices privacy settings to ensure Luma has access to your photos.")
                        }
                        showAlert = true
                        logger.debug("Photo Library Authorization updated")
                    }
                }
                Toggle("Update Original Photos", isOn: $updateOriginals)
            }
            Section(header: Text("Styled Photos")) {
                Button("Update Styles") {
                    isConfigurationPresented = false
                    isRefsPickerPresented = true
                }
            }
            Section(header: Text(verbatim: .init(format: "Default Intensity: %.0f%%", defaultIntensity))) {
                Slider(value: $defaultIntensity, in: 0.0...100.0, step: 10.0)
            }
            Section(header: Text("Usage Guide")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Welcome to Luma!").font(.title)
                    Text("An image editing app that automatically edits your photos in your own style")
                    Text("Let's Get Started:").font(.headline)
                    let items = [
                            "Use the Styles Button to select any of your previously developed photos you really like the look of. Luma automatically names each style for you, and once your styles are loaded the same button opens My Styles, where you can rename, delete, or update them.",
                            "After the styles are processed, a new Edits button will be available, use the Edits button to select photos you want to have developed",
                            "As your photos are developed you will be able to see the original photo, the matched style photo and the developed photo on the right.",
                            "Each developed photo has a menu on tap that allows you to adjust the intensity of the development, save individual photos or cancel their edits",
                            "Tapping Adjust opens the full editor: Luma turns the matched style into real adjustments — exposure, highlights, shadows, contrast, warmth, curves, a colour mixer and split toning — so you can pick a different style or fine-tune every slider yourself",
                            "Once you are happy with your results, tap the Save button to save your developed photos to your photo library.",
                            "If you want to make adjustments to a previous edit you saved. Tap the scrolling preview on the welcome screen to select from your previous edits"
                        ]

                    ForEach(0..<7) { index in
                        HStack {
                            Text("\(index + 1).")
                                .font(.title)
                            Text(items[index])
                        }
                        if index < items.count - 1 {
                            Divider()
                        }
                    }.listStyle(.plain)
                }.padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            SupportSection(app: .lumaEditor)
            LoveThisAppSection(app: .lumaEditor)
            // Luma had no version or privacy row anywhere. AboutSection reads
            // the version from the app bundle and links the one policy URL.
            AboutSection(app: .lumaEditor)
        }.alert(isPresented: $showAlert) {
            Alert(title: Text(
                alertMessage ?? "Could not determine Photo Library Access"
            ), dismissButton: .default(Text("OK"))
            )
        }
    }
}

#Preview {
    ConfigurationView(updateOriginals: .constant(true), defaultIntensity: .constant(50.0), isConfigurationPresented: .constant(false), isRefsPickerPresented: .constant(false))
}
