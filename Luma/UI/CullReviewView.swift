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
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsDetail.toggle()
                    } label: {
                        Image(systemName: showsDetail ? "info.circle.fill" : "info.circle")
                    }
                    .accessibilityLabel(Text("Show what Luma measured"))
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
                QualityBreakdown(candidate: ordered[index])
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            actionBar(for: ordered)
        }
        .animation(.easeOut(duration: 0.18), value: showsDetail)
    }

    private func frame(_ candidate: CullCandidate, rank: Int, of total: Int) -> some View {
        ZStack(alignment: .topLeading) {
            Color(UIColor.systemBackground)
            if let image = model.thumbnails[candidate.id] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(candidate.quality.subjectDescription)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(candidate.quality.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(candidate.quality.factors, id: \.name) { factor in
                HStack(spacing: 10) {
                    Text(factor.name)
                        .font(.caption)
                        .frame(width: 120, alignment: .leading)
                    ProgressView(value: Double(factor.value))
                        .tint(tint(for: factor.value))
                    Text(verbatim: "\(Int((factor.value * 100).rounded()))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(UIColor.secondarySystemBackground))
    }

    private func tint(for value: Float) -> Color {
        switch value {
        case ..<0.35: return .red
        case 0.35..<0.6: return .orange
        default: return .green
        }
    }
}
