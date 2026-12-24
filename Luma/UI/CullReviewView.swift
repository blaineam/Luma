//
//  CullReviewView.swift
//  Luma
//
//  Looking at a group properly before anything is written to Photos.
//
//  A 120-point thumbnail is not enough to tell a sharp frame from a nearly
//  sharp one, which is exactly the judgement culling asks you to confirm.
//  This is the full-size view: page through the frames of a group, see what
//  Luma measured and why it picked what it picked, and overrule it.
//

import SwiftUI

struct CullReviewView: View {
    @ObservedObject var model: CullingModel
    /// The group being reviewed.
    let groupID: Int
    @Environment(\.dismiss) private var dismiss
    /// Opens the frame currently on screen in the editor.
    var onEdit: ((String) -> Void)?

    @State private var index: Int = 0
    @State private var showsDetail = true

    private var group: CullGroup? {
        model.groups.first { $0.id == groupID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let group, !group.candidates.isEmpty {
                    content(for: group)
                } else {
                    ContentUnavailableView(String(localized: "Nothing to Review"),
                                           systemImage: "photo.on.rectangle")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("cullReviewDone")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsDetail.toggle()
                    } label: {
                        Image(systemName: showsDetail ? "info.circle.fill" : "info.circle")
                    }
                    .accessibilityLabel(Text("Show what Luma measured"))
                    .accessibilityIdentifier("cullReviewDetail")
                }
            }
        }
        .task(id: index) {
            // Load what is on screen and its neighbours, so paging does not
            // wait on a fetch each time.
            guard let group else { return }
            let ordered = group.ranked
            for offset in -1...1 {
                let position = index + offset
                if ordered.indices.contains(position) {
                    model.loadFullFrame(ordered[position].id)
                }
            }
        }
        .onAppear {
            // Open on the pick — the frame you are here to agree or disagree
            // with, rather than whichever happened to be shot first.
            if let group, let keeper = group.candidates.firstIndex(where: \.isKeeper) {
                index = keeper
            }
        }
    }

    private var title: String {
        guard let group else { return String(localized: "Review") }
        let position = min(index + 1, group.candidates.count)
        return String(localized: "\(position) of \(group.candidates.count)")
    }

    @ViewBuilder
    private func content(for group: CullGroup) -> some View {
        let ordered = group.ranked
        VStack(spacing: 0) {
            TabView(selection: $index) {
                ForEach(Array(ordered.enumerated()), id: \.element.id) { position, candidate in
                    frame(candidate, rank: position, of: ordered.count)
                        .tag(position)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))

            if showsDetail, ordered.indices.contains(index) {
                QualityBreakdown(candidate: ordered[index], group: group)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            actionBar(for: ordered)
        }
        .animation(.easeOut(duration: 0.18), value: showsDetail)
    }

    private func frame(_ candidate: CullCandidate, rank: Int, of total: Int) -> some View {
        ZStack(alignment: .topLeading) {
            Color(UIColor.systemBackground)
            // Full size where it exists, the grid thumbnail as a stand-in
            // while it loads — so the frame appears immediately and then
            // sharpens, rather than showing a spinner over nothing.
            if let image = model.fullFrames[candidate.id] ?? model.thumbnails[candidate.id] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay(alignment: .bottom) {
                        if model.fullFrames[candidate.id] == nil {
                            Text("Loading full size…")
                                .font(.caption2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(8)
                        }
                    }
                    // Centred: the stack is top-leading for the badges.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
            }
            HStack(spacing: 6) {
                if candidate.isKeeper {
                    Label(candidate.isManualPick
                          ? String(localized: "Your pick")
                          : String(localized: "Luma's pick"),
                          systemImage: "star.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
                Text(String(localized: "#\(rank + 1)"))
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(12)
        }
    }

    private func actionBar(for ordered: [CullCandidate]) -> some View {
        let current = ordered.indices.contains(index) ? ordered[index] : nil
        return HStack(spacing: 12) {
            #if targetEnvironment(macCatalyst)
            // A mouse cannot swipe between the frames and the page dots do
            // not take clicks on the Mac, so it gets buttons and arrow keys.
            Button {
                withAnimation { index -= 1 }
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.bordered)
            .disabled(index <= 0)
            .keyboardShortcut(.leftArrow, modifiers: [])
            .accessibilityLabel(Text("Previous Photo"))
            .accessibilityIdentifier("cullReviewPrevious")

            Button {
                withAnimation { index += 1 }
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.bordered)
            .disabled(index >= ordered.count - 1)
            .keyboardShortcut(.rightArrow, modifiers: [])
            .accessibilityLabel(Text("Next Photo"))
            .accessibilityIdentifier("cullReviewNext")
            #endif

            Button {
                if let current { model.setKeeper(current.id, inGroup: groupID) }
            } label: {
                Label(current?.isKeeper == true
                      ? String(localized: "Kept")
                      : String(localized: "Keep This One"),
                      systemImage: current?.isKeeper == true ? "star.fill" : "star")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(current?.isKeeper == true)
            .accessibilityIdentifier("cullReviewKeep")

            if let onEdit {
                Button {
                    if let current {
                        onEdit(current.id)
                        dismiss()
                    }
                } label: {
                    Label("Edit", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("cullReviewEdit")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }
}

/// What Luma measured, and how much each part counted.
///
/// Shown rather than hidden because a suggestion you cannot interrogate is
/// one you either follow blindly or ignore entirely — and the whole reason
/// this screen exists is so the pick can be argued with.
struct QualityBreakdown: View {
    let candidate: CullCandidate
    let group: CullGroup

    var body: some View {
        VStack(alignment: .leading, spacing: LumaDesign.Space.tight) {
            HStack {
                Text(candidate.quality.subjectDescription)
                    .font(LumaDesign.Face.section)
                Spacer()
                Text(candidate.quality.summary)
                    .font(LumaDesign.Face.caption)
                    .foregroundStyle(.secondary)
            }

            if group.candidates.count > 1 {
                Text("Compared with the other \(group.candidates.count - 1) in this set")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ForEach(group.comparativeFactors(for: candidate), id: \.factor.name) { entry in
                HStack(spacing: LumaDesign.Space.snug) {
                    Text(entry.factor.name)
                        .font(LumaDesign.Face.caption)
                        .frame(width: 118, alignment: .leading)

                    if let relative = entry.relative {
                        ProgressView(value: Double(relative))
                            .tint(tint(for: relative))
                        Text(label(for: relative))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)
                    } else {
                        // Every frame in the set measured the same here, so
                        // there is nothing to choose between them.
                        ProgressView(value: 1)
                            .tint(Color.secondary.opacity(0.4))
                        Text("tied")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)
                    }
                }
            }
        }
        .padding(.horizontal, LumaDesign.Space.regular)
        .padding(.vertical, LumaDesign.Space.snug)
        .background(Color(UIColor.secondarySystemBackground))
    }

    /// Words rather than a number: the value is a position within this set,
    /// and "82" would read as a score out of a hundred.
    private func label(for relative: Float) -> String {
        switch relative {
        case ..<0.15:  return String(localized: "weakest")
        case ..<0.45:  return String(localized: "below")
        case ..<0.75:  return String(localized: "middling")
        case ..<0.999: return String(localized: "near best")
        default:       return String(localized: "best")
        }
    }

    private func tint(for value: Float) -> Color {
        switch value {
        case ..<0.15: return .red
        case ..<0.45: return .orange
        default: return .green
        }
    }
}
