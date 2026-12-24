//
//  WelcomeView.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//

import SwiftUI
import UIKit
import Combine

struct WelcomeView: View {
    @ObservedObject var previousEditsModel: PhotoStyleModel
    @State private var wallStart = Date()
    var cardHeight: CGFloat = 300
    var multiplier: CGFloat = 4
    /// Start developing. The wall behind is decoration; this is the screen's
    /// actual purpose, and it used to be an invisible tap gesture on the
    /// whole view — an affordance nobody finds.
    var onAddPhotos: (() -> Void)?
    /// Reopen something already saved.
    var onOpenPrevious: (() -> Void)?

    /// Something on the wall to scroll — the person's own edits, or finished
    /// samples standing in for them.
    private var hasWall: Bool { !previousEditsModel.results.isEmpty }
    /// Something of the person's own to reopen. Samples fill the wall but
    /// are not previous work, so they must not offer to reopen it.
    private var hasPreviousWork: Bool { previousEditsModel.hasRealWork }

    public var body: some View {
        VStack(spacing: 0) {
            header
            wall
            actions
        }
        .onAppear { previousEditsModel.reloadWallIfLibraryBecameReadable() }
    }

    private var header: some View {
        VStack(spacing: LumaDesign.Space.tight) {
            Text("A photographer's toolkit")
                .font(LumaDesign.Face.title)
            Text("Match a look you love, then keep every slider — crop, curves, masks, retouch and all.")
                .font(LumaDesign.Face.control)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, LumaDesign.Space.wide)
        .padding(.vertical, LumaDesign.Space.regular)
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: LumaDesign.Space.snug) {
            Button {
                onAddPhotos?()
            } label: {
                Label("Add Photos", systemImage: "plus")
            }
            .buttonStyle(StudioPrimaryButtonStyle())
            .accessibilityIdentifier("welcomeAddPhotos")

            if hasPreviousWork {
                Button {
                    onOpenPrevious?()
                } label: {
                    Text("Reopen a Previous Edit")
                }
                .buttonStyle(.plain)
                .font(LumaDesign.Face.control)
                .foregroundStyle(Color.accentColor)
                .frame(height: LumaDesign.minimumTarget)
                .accessibilityIdentifier("welcomeReopenPrevious")
            }
        }
        .padding(.horizontal, LumaDesign.Space.wide)
        .padding(.bottom, LumaDesign.Space.regular)
    }

    @ViewBuilder
    private var wall: some View {
        if hasWall {
            scrollingWall
        } else if previousEditsModel.isLoading {
            // Still reading previous edits. Saying "nothing developed yet"
            // for the second it takes would be wrong for anyone who has.
            Color.clear.frame(maxHeight: .infinity)
        } else {
            // Nothing to show yet. The wall is previous work, and on a first
            // launch there is none — an empty scroller reads as a bug.
            ContentUnavailableView {
                Label("Nothing developed yet", systemImage: "photo.stack")
            } description: {
                Text("Pick photos whose look you love to use as styles, then add the photos you want to develop.")
            }
            .frame(maxHeight: .infinity)
            .accessibilityIdentifier("welcomeEmptyState")
        }
    }

    private var scrollingWall: some View {
        GeometryReader { geometry in
            ZStack {
                // Background color
                Color(UIColor.systemBackground).edgesIgnoringSafeArea(.all).zIndex(0)
                // The wall is moved frame by frame, not with one long animation: while a 20-second
                // animation is in flight, Mac Catalyst (seen on macOS 27.2) ignores clicks on the
                // buttons of an alert shown over it.
                // The cards are built once here, outside the timeline, so a frame only moves them.
                let cards = VStack(spacing: 0) {
                    ForEach(previousEditsModel.results, id: \.id) { result in
                        EditCardStatic(selectedPhotoStyle: result, delayMultiplier: CGFloat(previousEditsModel.findIndex(of: result.id) ?? 0) * multiplier)
                            .accessibilityIdentifier("welcomeWallCard")
                            .selectionDisabled()
                            .listRowBackground(Color.clear)
                    }
                }
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
                    ScrollView {
                        cards.offset(y: Self.wallOffset(at: timeline.date.timeIntervalSince(wallStart),
                                                        travel: determineCardScrollShift(geometry)))
                    }
                    .disabled(true)
                    .clipped()
                }
                .onAppear { wallStart = Date() }
                .zIndex(1)
                // Top fade
                LinearGradient(gradient: Gradient(colors: [.clear, Color(UIColor.systemBackground)]), startPoint: .bottom, endPoint: .top)
                    .frame(height: 50)
                    .edgesIgnoringSafeArea(.top)
                    .offset(y: -(geometry.size.height / 2) + 25).zIndex(2)
                
                // Bottom fade
                LinearGradient(gradient: Gradient(colors: [.clear, Color(UIColor.systemBackground)]), startPoint: .top, endPoint: .bottom)
                    .frame(height: 50)
                    .edgesIgnoringSafeArea(.bottom)
                    .offset(y: (geometry.size.height / 2) - 25).zIndex(2)// Position at the bottom of the screen
            }
        }
    }
    
    func determineCardScrollShift(_ geometry: GeometryProxy) -> CGFloat {
        return -((cardHeight * 6) - geometry.size.height) - geometry.size.height
    }
    
    /// Where the wall sits `elapsed` seconds after it appeared: it travels `travel` points in
    /// `wallPeriod` seconds at a steady rate, then starts again from the top.
    static func wallOffset(at elapsed: TimeInterval, travel: CGFloat) -> CGFloat {
        let period = wallPeriod
        let phase = max(0, elapsed).truncatingRemainder(dividingBy: period) / period
        return travel * CGFloat(phase)
    }

    static let wallPeriod: TimeInterval = 20
}

#Preview {
    WelcomeView(previousEditsModel: PhotoStyleModel.placeholder())
}
