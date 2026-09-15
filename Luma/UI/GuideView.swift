//
//  GuideView.swift
//  Luma
//
//  How Luma works, as the workflow it actually is.
//
//  This used to be seven numbered paragraphs inside a Settings section,
//  iterated with `ForEach(0..<7)` over a seven-element array — and it
//  described an app that no longer exists: an "Edits button" that would
//  "become available", three thumbnails in a row, and nothing at all about
//  crop, masks, retouch, culling or video.
//

import SwiftUI

struct GuideView: View {

    /// One stage of the workflow.
    private struct Stage: Identifiable {
        let id = UUID()
        let symbol: String
        let title: String
        let detail: String
    }

    private var stages: [Stage] {
        [
            Stage(symbol: "photo.artframe",
                  title: String(localized: "Build a shelf of styles"),
                  detail: String(localized: "Pick photos whose look you love — your own past work, or someone else's. Luma names each one for you, and they become the looks it can fit to anything else.")),
            Stage(symbol: "square.stack.3d.down.right",
                  title: String(localized: "Cull the shoot"),
                  detail: String(localized: "Hand Luma a burst or a whole day. It groups what looks like the same moment and suggests a keeper, weighing focus on the subject, whether eyes are open, motion blur and composition. Look through any set full size and change the pick. Nothing is ever deleted.")),
            Stage(symbol: "wand.and.stars",
                  title: String(localized: "Develop"),
                  detail: String(localized: "Add photos and Luma matches each to the closest style, then solves for the adjustments that get it there. What comes back is a recipe, not a finished picture.")),
            Stage(symbol: "slider.horizontal.3",
                  title: String(localized: "Refine"),
                  detail: String(localized: "Tap Adjust for the whole editor: crop, straighten and perspective; lens distortion and fringing; light and colour; tone curves, an eight-band colour mixer and split toning; retouching; and masks that limit any adjustment to part of the photo. Undo and redo step through one change at a time.")),
            Stage(symbol: "square.and.arrow.down",
                  title: String(localized: "Save, and come back later"),
                  detail: String(localized: "Edits are non-destructive: your original is untouched, Revert to Original works from Photos, and reopening a photo in Luma brings every slider back exactly where you left it.")),
        ]
    }

    private var elsewhere: [Stage] {
        [
            Stage(symbol: "photo.on.rectangle.angled",
                  title: String(localized: "Inside the Photos app"),
                  detail: String(localized: "Tap Edit, then the extensions button, then Luma — the whole editor, your styles and your presets, on that photo. Videos too: framing, tone, colour, curves and the gradient and range masks all apply to every frame.")),
            Stage(symbol: "square.and.arrow.up",
                  title: String(localized: "Take a look elsewhere"),
                  detail: String(localized: "Export any look as Camera Raw settings for Lightroom or as a 3D LUT. Neither format can carry masks or retouching, and Luma says so rather than quietly handing over a different picture.")),
            Stage(symbol: "sparkles",
                  title: String(localized: "Shortcuts and Siri"),
                  detail: String(localized: "Apply a style from the Shortcuts app, rank your styles against a photo, or let Luma auto-match. Your styles show up in Spotlight.")),
        ]
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: LumaDesign.Space.tight) {
                    Text("A photographer's toolkit")
                        .font(LumaDesign.Face.title)
                    Text("Luma turns a look you like into adjustments you own — then gives you the tools to finish the picture yourself.")
                        .font(LumaDesign.Face.control)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, LumaDesign.Space.tight)
            }

            Section(String(localized: "The workflow")) {
                ForEach(Array(stages.enumerated()), id: \.element.id) { index, stage in
                    stageRow(stage, number: index + 1)
                }
            }

            Section(String(localized: "Beyond the app")) {
                ForEach(elsewhere) { stage in
                    stageRow(stage, number: nil)
                }
            }
        }
        .navigationTitle(Text("How Luma Works"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stageRow(_ stage: Stage, number: Int?) -> some View {
        HStack(alignment: .top, spacing: LumaDesign.Space.snug) {
            // A symbol reads faster than a number and does not need the
            // list's order to stay meaningful.
            Image(systemName: stage.symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, alignment: .center)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: LumaDesign.Space.hairline) {
                HStack(spacing: LumaDesign.Space.hairline) {
                    if let number {
                        Text(verbatim: "\(number).")
                            .font(LumaDesign.Face.section)
                            .foregroundStyle(.secondary)
                    }
                    Text(stage.title)
                        .font(LumaDesign.Face.section)
                }
                Text(stage.detail)
                    .font(LumaDesign.Face.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, LumaDesign.Space.hairline)
    }
}

#Preview {
    NavigationStack { GuideView() }
}
