//
//  PresetControls.swift
//  Luma
//
//  Looks you have already decided on: auto enhance, the clipboard, and
//  saved presets.
//

import SwiftUI

struct PresetsSection: View {
    @ObservedObject var session: EditSession
    /// Miller Suite: saving and applying saved presets are gated; Auto Enhance, Copy and Paste stay free.
    @ObservedObject private var gate = LumaGate.shared
    @State private var showingPaywall = false

    @State private var presets: [LumaPreset] = []
    @State private var isNaming = false
    @State private var newName = ""
    @State private var renaming: LumaPreset?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                session.autoEnhance()
            } label: {
                if session.isEnhancing {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Enhancing…")
                    }
                } else {
                    Label("Auto Enhance", systemImage: "wand.and.stars")
                }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("presetAutoEnhance")
            .disabled(session.isEnhancing)

            Text("Places the blacks, midtones and highlights where a well-printed photo has them, neutralises a colour cast, and lifts flat colour a little. Curves, the colour mixer and any masks are left alone.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            HStack(spacing: 10) {
                Button {
                    session.copyRecipe()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("presetCopy")
                .disabled(session.recipe.base.isIdentity && session.recipe.layers.isEmpty)

                Button {
                    session.pasteRecipe()
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .accessibilityIdentifier("presetPaste")
                .disabled(!session.canPaste)

                Spacer()

                Button {
                    if gate.isPro {
                        newName = session.styleTitle ?? ""
                        isNaming = true
                    } else if gate.canPurchase {
                        showingPaywall = true
                    }
                } label: {
                    Label("Save Preset", systemImage: gate.isPro ? "square.and.arrow.down" : "lock.fill")
                }
                .accessibilityIdentifier("presetSave")
                .disabled(gate.isPro && session.recipe.isIdentity)
            }
            .buttonStyle(.bordered)
            .font(.footnote)

            Text("Copying takes the look but not the crop — a crop belongs to the photo it was drawn on.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !gate.isPro {
                Divider()
                LumaLockedPanel(feature: .presets)
            } else if !presets.isEmpty {
                Divider()
                Text("Presets").font(.headline)
                ForEach(presets) { preset in
                    Button {
                        session.applyPreset(preset)
                    } label: {
                        HStack {
                            Image(systemName: "camera.filters").frame(width: 22)
                            Text(preset.name).font(.subheadline)
                            Spacer()
                            if preset.recipe.base.blackAndWhite {
                                Image(systemName: "circle.lefthalf.filled")
                                    .foregroundStyle(.secondary)
                            }
                            Text(verbatim: "\(preset.recipe.base.changedSliderCount)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 7)
                        .padding(.horizontal, 10)
                        .background(Color(UIColor.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("presetRow")
                    .contextMenu {
                        Button {
                            newName = preset.name
                            renaming = preset
                        } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            PresetStore.delete(preset.id)
                            presets = PresetStore.all()
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .task { presets = PresetStore.all() }
        .sheet(isPresented: $showingPaywall) { gate.makePaywall?() }
        .alert("Name This Preset", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                session.saveAsPreset(named: newName)
                presets = PresetStore.all()
            }
        }
        .alert("Rename Preset", isPresented: Binding(get: { renaming != nil },
                                                     set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                if let renaming { PresetStore.rename(renaming.id, to: newName) }
                renaming = nil
                presets = PresetStore.all()
            }
        }
    }
}
