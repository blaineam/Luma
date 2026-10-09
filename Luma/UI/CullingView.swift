//
//  CullingView.swift
//  Luma
//
//  Picking the keepers out of a burst.
//
//  Nothing here deletes anything. Luma marks its picks as Favourites and
//  files the rest in an album for you to look through — the decision to
//  throw a photo away stays with the person who took it, and a culling
//  tool that is wrong once is a tool nobody trusts again.
//

import SwiftUI
import Photos
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

@MainActor
final class CullingModel: ObservableObject {

    @Published private(set) var groups: [CullGroup] = []
    @Published private(set) var thumbnails: [String: UIImage] = [:]
    @Published private(set) var isAnalyzing = false
    @Published private(set) var isApplying = false
    @Published private(set) var progress: Double = 0
    @Published var message: String?

    var decisions: [CullGroup] { groups.filter(\.isDecision) }
    var keeperCount: Int { groups.compactMap(\.keeper).count }
    var rejectCount: Int { decisions.reduce(0) { $0 + $1.rejects.count } }

    /// Everything the analysis pass produces.
    struct Outcome: @unchecked Sendable {
        var groups: [CullGroup]
        var previews: [String: UIImage]
    }

    func analyze(assets: [PHAsset]) {
        guard !isAnalyzing, !assets.isEmpty else { return }
        isAnalyzing = true
        progress = 0
        groups = []
        thumbnails = [:]

        // Built once, outside the task: a closure that re-captures `self`
        // from inside a concurrent closure is exactly what the compiler
        // objects to, and rightly.
        let report: @Sendable (Double) -> Void = { [weak self] done in
            Task { @MainActor in self?.progress = done }
        }

        // `Task` here inherits the main actor, so everything after the
        // `await` is already back on it — no second closure to re-capture
        // `self` inside, which is what the compiler kept objecting to. The
        // work itself is detached, and the loop lives in a static function
        // so nothing mutable crosses the boundary.
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                CullingModel.measure(assets: assets, progress: report)
            }.value
            self?.thumbnails = outcome.previews
            self?.groups = outcome.groups
            self?.isAnalyzing = false
        }
    }

    nonisolated static func measure(assets: [PHAsset],
                                    progress: @escaping @Sendable (Double) -> Void) -> Outcome {
        var candidates: [CullCandidate] = []
        var prints: [VNFeaturePrintObservation?] = []
        var previews: [String: UIImage] = [:]

        for (index, asset) in assets.enumerated() {
            autoreleasepool {
                // One fetch per photo, reused for the measurements and the
                // thumbnail — the analysis is already the expensive part and
                // a second decode would double it.
                guard let image = PhotoLibraryManager.shared.fetchCurrent(
                    for: asset, targetSize: CGSize(width: 1024, height: 1024)) else { return }
                guard let quality = CullingAnalyzer.quality(of: image) else { return }
                candidates.append(CullCandidate(id: asset.localIdentifier,
                                                quality: quality,
                                                captureDate: asset.creationDate))
                prints.append(CullingAnalyzer.featurePrint(of: image))
                previews[asset.localIdentifier] = image.scaleImage(toLongEdge: 320)
            }
            progress(Double(index + 1) / Double(assets.count))
        }

        return Outcome(groups: CullingAnalyzer.cull(candidates, prints: prints), previews: previews)
    }

    /// App Store screenshots: a burst to cull, without the photo library.
    ///
    /// Culling has nothing to say about six unrelated pictures — near
    /// duplicates are the whole subject — so a burst is made the way a burst
    /// happens: the same frame a few times, one of them sharp and the others
    /// softened and nudged the way a hand moves between shots. Everything
    /// after that is the shipping path: the same analyzer, the same grouping,
    /// the same pick. Nothing here decides which frame wins.
    func analyzeSampleBurst() {
        guard !isAnalyzing else { return }
        isAnalyzing = true
        progress = 0
        groups = []
        thumbnails = [:]

        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                CullingModel.measureSampleBurst()
            }.value
            self?.thumbnails = outcome.previews
            self?.groups = outcome.groups
            self?.isAnalyzing = false
        }
    }

    nonisolated static func measureSampleBurst() -> Outcome {
        var candidates: [CullCandidate] = []
        var assignments: [Int] = []
        var previews: [String: UIImage] = [:]
        // Two subjects, three frames each: enough for two decisions on screen.
        let sources = ["edit-6", "edit-5"]
        var taken = Date(timeIntervalSinceNow: -3600)

        for (subject, name) in sources.enumerated() {
            guard let base = UIImage(named: name) else { continue }
            for frame in 0..<3 {
                autoreleasepool {
                    // Drawn rather than filtered: the frames go to Vision, and
                    // Vision wants an ordinary sRGB bitmap — a Core Image
                    // render produced feature prints it simply would not
                    // return, and without prints nothing groups.
                    let image = frame == 0 ? base : Self.smeared(base, by: frame)
                    guard let quality = CullingAnalyzer.quality(of: image) else { return }
                    let id = "sample-\(subject)-\(frame)"
                    candidates.append(CullCandidate(id: id, quality: quality, captureDate: taken))
                    // Which frames belong together is given rather than
                    // measured: they are the same frame by construction, and
                    // the feature print Vision would normally group them with
                    // is not available off-device. Which one wins is still the
                    // analyzer's own answer, measured from the pixels.
                    assignments.append(subject)
                    previews[id] = image.scaleImage(toLongEdge: 320)
                    taken = taken.addingTimeInterval(1.2)
                }
            }
            taken = taken.addingTimeInterval(900)
        }

        return Outcome(groups: CullingAnalyzer.cull(candidates, assignments: assignments),
                       previews: previews)
    }

    /// The same frame, as a hand that moved would have taken it: the picture
    /// drawn over itself a few times, a pixel or two apart.
    nonisolated static func smeared(_ image: UIImage, by amount: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let size = image.size
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let steps = 4 + amount * 2
            let reach = CGFloat(amount) * 2.2
            for step in 0..<steps {
                let travel = reach * CGFloat(step) / CGFloat(steps - 1)
                image.draw(in: CGRect(x: travel, y: travel * -0.6,
                                      width: size.width, height: size.height),
                           blendMode: .normal,
                           alpha: step == 0 ? 1 : 1 / CGFloat(steps))
            }
        }
    }

    /// Moves the pick within a group.
    ///
    /// Marks it as chosen by hand, so a later re-analysis leaves it alone.
    func setKeeper(_ id: String, inGroup groupID: Int) {
        guard let groupIndex = groups.firstIndex(where: { $0.id == groupID }) else { return }
        for index in groups[groupIndex].candidates.indices {
            let isPick = groups[groupIndex].candidates[index].id == id
            groups[groupIndex].candidates[index].isKeeper = isPick
            groups[groupIndex].candidates[index].isManualPick = isPick
        }
    }

    /// Every keeper, best group first — what "open these in the editor"
    /// means.
    var keeperIDs: [String] {
        groups.filter(\.isDecision).compactMap(\.keeper).map(\.id)
    }

    /// Groups whose top two were nearly tied: the ones worth your eyes.
    var closeCalls: [CullGroup] { groups.filter(\.isCloseCall) }

    /// Full-size frames for the reviewer, loaded on demand.
    ///
    /// The grid's 320px thumbnails are fine at 120 points and useless blown
    /// up to the whole screen — which is exactly where the decision gets
    /// made. Judging sharpness from a pixelated preview is judging the
    /// preview.
    @Published private(set) var fullFrames: [String: UIImage] = [:]
    private var loadingFrames: Set<String> = []

    func loadFullFrame(_ id: String) {
        guard fullFrames[id] == nil, !loadingFrames.contains(id) else { return }
        loadingFrames.insert(id)
        let scale = UIScreen.main.scale
        let target = CGSize(width: UIScreen.main.bounds.width * scale,
                            height: UIScreen.main.bounds.height * scale)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let asset = PhotoLibraryManager.shared.asset(id: id),
                  let image = PhotoLibraryManager.shared.fetchCurrent(for: asset, targetSize: target)
            else {
                DispatchQueue.main.async { self?.loadingFrames.remove(id) }
                return
            }
            DispatchQueue.main.async {
                self?.fullFrames[id] = image
                self?.loadingFrames.remove(id)
            }
        }
    }

    /// Files the result where Photos can show it.
    ///
    /// Keepers go in best-first, so the album itself carries the ranking —
    /// which is the closest thing to a tag PhotoKit actually offers.
    func apply(_ options: CullTagOptions, completion: @escaping () -> Void) {
        let keepers = groups.filter(\.isDecision).compactMap(\.keeper).map(\.id)
        let rejects = decisions.flatMap { $0.rejects }.map(\.id)
        guard options.changesAnything, !keepers.isEmpty || !rejects.isEmpty else {
            message = CullTagResult().message
            return completion()
        }

        isApplying = true
        let library: CullFilingLibrary
        #if DEBUG
        // UI tests: file into nothing, report what would have been filed.
        library = UITestMode.isActive ? UITestFixtures.CullLibrary() : PhotoLibraryManager.shared
        #else
        library = PhotoLibraryManager.shared
        #endif
        CullFiler.file(keepers: keepers,
                       rejects: rejects,
                       options: options,
                       names: options.albumNames(),
                       library: library) { result in
            self.isApplying = false
            self.message = result.message
            completion()
        }
    }
}

struct CullingView: View {
    @StateObject private var model = CullingModel()
    @Binding var isPresented: Bool
    let assets: [PHAsset]
    /// Cull the bundled sample burst rather than `assets` — the screenshot
    /// scene does, and so do the UI tests.
    var usesSampleBurst = false

    @State private var options = CullTagOptions.load(from: LumaSettings.defaults)
    @State private var isShowingOptions = false
    /// The group open in the full-size reviewer.
    @State private var reviewingGroup: Int?
    /// Asset the user asked to open in the editor.
    var onEditAsset: ((String) -> Void)?
    /// Every keeper, opened in the editor at once.
    var onEditKeepers: (([String]) -> Void)?

    var body: some View {
        NavigationStack {
            Group {
                if model.isAnalyzing {
                    VStack(spacing: LumaDesign.Space.regular) {
                        ProgressView(value: model.progress)
                            .frame(maxWidth: 240)
                        Text("Looking at \(sampleBurst ? 6 : assets.count) photos…")
                            .font(LumaDesign.Face.control)
                        Text("Measuring focus on the subject, expression, motion and composition.")
                            .font(LumaDesign.Face.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, LumaDesign.Space.wide)
                    }
                } else if assets.isEmpty, !sampleBurst {
                    // Distinct from "no duplicates", and deliberately so.
                    // When the sheet was presented on a Bool it could open
                    // before the chosen photos arrived, and the honest
                    // "nothing was selected" came out as the confident and
                    // wrong "nothing to cull". If that ever happens again,
                    // this says which of the two it is.
                    ContentUnavailableView(String(localized: "No Photos Selected"),
                                           systemImage: "photo.stack",
                                           description: Text("Pick a burst, or several shots of the same thing, and Luma will suggest which to keep."))
                } else if model.groups.isEmpty {
                    ContentUnavailableView(String(localized: "Couldn't Read These Photos"),
                                           systemImage: "exclamationmark.triangle",
                                           description: Text("Luma couldn't measure any of the photos you picked. They may still be downloading from iCloud."))
                } else if model.decisions.isEmpty {
                    ContentUnavailableView(String(localized: "No Duplicates Found"),
                                           systemImage: "checkmark.circle",
                                           description: Text("None of these photos looked like near-duplicates of each other, so there is nothing to choose between."))
                } else {
                    list
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { isPresented = false }
                        .accessibilityIdentifier("cullClose")
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("Cull").font(LumaDesign.Face.title)
                        if let stage = stageDescription {
                            Text(stage)
                                .font(LumaDesign.Face.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            onEditKeepers?(model.keeperIDs)
                        } label: {
                            Label("Edit the Picks", systemImage: "slider.horizontal.3")
                        }
                        .disabled(model.keeperIDs.isEmpty)
                        .accessibilityIdentifier("cullEditPicks")
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .disabled(model.decisions.isEmpty || model.isAnalyzing)
                    .accessibilityLabel(Text("More"))
                    .accessibilityIdentifier("cullMore")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        options.save(to: LumaSettings.defaults)
                        model.apply(options) { }
                    }
                    .disabled(model.decisions.isEmpty || model.isAnalyzing || model.isApplying
                              || !options.changesAnything)
                    .accessibilityIdentifier("cullApply")
                }
            }
            .task {
                if sampleBurst {
                    model.analyzeSampleBurst()
                } else {
                    model.analyze(assets: assets)
                }
            }
            .alert("Culled", isPresented: Binding(get: { model.message != nil },
                                                set: { if !$0 { model.message = nil } })) {
                Button("OK") {
                    model.message = nil
                    isPresented = false
                }
            } message: {
                Text(model.message ?? "")
            }
            .sheet(item: Binding(get: { reviewingGroup.map(ReviewRequest.init) },
                                 set: { reviewingGroup = $0?.id })) { request in
                CullReviewView(model: model, groupID: request.id, onEdit: onEditAsset)
            }
        }
    }

    private var sampleBurst: Bool { usesSampleBurst || ScreenshotMode.isCullingScene }

    /// Where you are, in a phrase — the same contract as the main toolbar.
    private var stageDescription: String? {
        if model.isAnalyzing { return String(localized: "Analysing…") }
        if model.isApplying { return String(localized: "Filing results…") }
        let sets = model.decisions.count
        guard sets > 0 else { return nil }
        return sets == 1
            ? String(localized: "1 set to review")
            : String(localized: "\(sets) sets to review")
    }

    /// Identifiable wrapper so the sheet binds to the value rather than to a
    /// separate Bool — a `.sheet(isPresented:)` reading different state
    /// races it and builds its body once with nothing selected.
    private struct ReviewRequest: Identifiable { let id: Int }

    private var list: some View {
        List {
            Section {
                Text("Luma groups what looks like the same moment and suggests one keeper for each. Tap a set to look through it full size and change the pick.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if !model.closeCalls.isEmpty {
                    // The groups whose top two were nearly tied are the ones
                    // where the score is least entitled to the last word.
                    Label(model.closeCalls.count == 1
                          ? String(localized: "1 set was a close call — worth a look")
                          : String(localized: "\(model.closeCalls.count) sets were close calls — worth a look"),
                          systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                DisclosureGroup(isExpanded: $isShowingOptions) {
                    Toggle(isOn: $options.tagKeepers) {
                        Text("Album of picks")
                        Text("Best first, so the album reads like the ranking.")
                    }
                    .accessibilityIdentifier("cullOption-tagKeepers")
                    Toggle(isOn: $options.tagRejects) {
                        Text("Album of the rest")
                        Text("For a review pass before you decide what to remove.")
                    }
                    .accessibilityIdentifier("cullOption-tagRejects")
                    Toggle(isOn: $options.favouriteKeepers) {
                        Text("Also favourite the picks")
                        Text("Off by default — Favourites is your own signal, not Luma's to spend.")
                    }
                    .accessibilityIdentifier("cullOption-favouriteKeepers")
                    Toggle(isOn: $options.separateAlbumPerSession) {
                        Text("Separate albums each time")
                        Text("Off by default — one album per cull is tidy for a week and unusable by the end of a month.")
                    }
                    .accessibilityIdentifier("cullOption-separateAlbumPerSession")
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Where results go").font(.subheadline)
                        Text(options.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("cullOptionsSummary")
                    }
                }
                .tint(.accentColor)
            }
            ForEach(model.decisions) { group in
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(group.ranked) { candidate in
                                candidateTile(candidate, groupID: group.id)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "\(group.candidates.count) similar photos"))
                            if group.isCloseCall {
                                Text("Close call")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        Button {
                            reviewingGroup = group.id
                        } label: {
                            Label("Review", systemImage: "rectangle.and.text.magnifyingglass")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("cullReview")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func candidateTile(_ candidate: CullCandidate, groupID: Int) -> some View {
        // Tapping opens the full-size reviewer rather than silently moving
        // the pick: at 120 points you cannot see what you would be deciding,
        // and a mis-tap that reassigns the keeper is worse than one that
        // opens a screen you can close.
        Button {
            reviewingGroup = groupID
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: model.thumbnails[candidate.id] ?? UIImage())
                        .resizable()
                        .scaledToFill()
                        .frame(width: 120, height: 120)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(candidate.isKeeper ? Color.accentColor : Color.clear, lineWidth: 3)
                        )
                    if candidate.isKeeper {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(Color.accentColor, in: Circle())
                            .padding(5)
                    }
                }
                Text(candidate.quality.summary)
                    .font(.caption2)
                    .foregroundStyle(candidate.isKeeper ? Color.accentColor : .secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(candidate.isKeeper ? "cullKeeper" : "cullCandidate")
    }
}

