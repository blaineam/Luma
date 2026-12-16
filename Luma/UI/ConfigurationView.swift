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
    @ObservedObject private var suiteGate = LumaGate.shared
    
    var body: some View {
        NavigationStack {
            List {
                Section(String(localized: "Photo Library")) {
                    Button("Check Access") {
                        PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { authorized in
                            alertMessage = authorized
                                ? String(localized: "Luma can access your Photos Library.")
                                : String(localized: "Luma is unable to access your Photos Library. Check your devices privacy settings to ensure Luma has access to your photos.")
                            showAlert = true
                            logger.debug("Photo Library Authorization updated")
                        }
                    }
                    .accessibilityIdentifier("settingsCheckAccess")
                    Toggle(isOn: $updateOriginals) {
                        Text("Update Original Photos")
                        Text("Edits are saved onto the photo itself, where Revert to Original still works.")
                    }
                    .accessibilityIdentifier("settingsUpdateOriginals")
                }

                Section(String(localized: "Styles")) {
                    Button("Update Styles") {
                        isConfigurationPresented = false
                        isRefsPickerPresented = true
                    }
                    .accessibilityIdentifier("settingsUpdateStyles")
                }

                Section {
                    VStack(alignment: .leading, spacing: LumaDesign.Space.hairline) {
                        HStack {
                            Text("Default Intensity")
                            Spacer()
                            Text(verbatim: .init(format: "%.0f%%", defaultIntensity))
                                .font(LumaDesign.Face.value)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("settingsDefaultIntensityValue")
                        }
                        Slider(value: $defaultIntensity, in: 0.0...100.0, step: 10.0)
                            .accessibilityIdentifier("settingsDefaultIntensity")
                    }
                } header: {
                    Text("Developing")
                } footer: {
                    Text("How strongly a matched style is applied to start with. Every slider stays editable afterwards.")
                }

                Section {
                    // The guide used to live here, as seven numbered
                    // paragraphs inside a Settings section. It is a screen,
                    // not a setting.
                    NavigationLink {
                        GuideView()
                    } label: {
                        Label("How Luma Works", systemImage: "book")
                    }
                    .accessibilityIdentifier("settingsGuide")
                }

                // Miller Suite: status when entitled, otherwise the themed paywall.
                Section {
                    NavigationLink {
                        LumaSuiteSettingsPage()
                    } label: {
                        Label {
                            Text(String(localized: "Miller Suite"))
                        } icon: {
                            Image(systemName: suiteGate.isPro ? "checkmark.seal.fill" : "sparkles")
                        }
                    }
                    .accessibilityIdentifier("settingsMillerSuite")
                }

                SupportSection(app: .lumaEditor)
                LoveThisAppSection(app: .lumaEditor)
                // Luma had no version or privacy row anywhere. AboutSection reads
                // the version from the app bundle and links the one policy URL.
                AboutSection(app: .lumaEditor)
            }
            .navigationTitle(Text("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { isConfigurationPresented = false }
                        .accessibilityIdentifier("settingsDone")
                }
            }
            .alert(isPresented: $showAlert) {
                Alert(title: Text(
                    alertMessage ?? "Could not determine Photo Library Access"
                ), dismissButton: .default(Text("OK"))
                )
            }
        }
    }
}

#Preview {
    ConfigurationView(updateOriginals: .constant(true), defaultIntensity: .constant(50.0), isConfigurationPresented: .constant(false), isRefsPickerPresented: .constant(false))
}
