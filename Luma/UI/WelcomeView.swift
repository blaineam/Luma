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
    @State private var scrollOffset: CGFloat = 0
    @State private var animationTask: Task<Void, Never>? = nil
    var cardHeight: CGFloat = 300
    var multiplier: CGFloat = 4
    
    public var body: some View {
        VStack {
            Text("Welcome to Luma!").font(.title)
            Text("An image editing app that automatically edits your photos in your own style")
        }.padding(10)
        GeometryReader { geometry in
            ZStack {
                // Background color
                Color(UIColor.systemBackground).edgesIgnoringSafeArea(.all).zIndex(0)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(previousEditsModel.results, id: \.id) { result in
                            EditCardStatic(selectedPhotoStyle: result, delayMultiplier: CGFloat(previousEditsModel.findIndex(of: result.id) ?? 0) * multiplier)
                                .selectionDisabled()
                                .listRowBackground(Color.clear)
                        }
                    }
                    .offset(y: scrollOffset)
                }.zIndex(1)
                .disabled(true)
                .clipped()
                .onAppear {
                    startScrollAnimation(geometry: geometry)
                }
                .onDisappear {
                    animationTask?.cancel()
                }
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
    
    func startScrollAnimation(geometry: GeometryProxy) {
        animationTask?.cancel()
        animationTask = Task { @MainActor in
            while !Task.isCancelled {
                withAnimation(.linear(duration: 20)) {
                    scrollOffset = determineCardScrollShift(geometry)
                }
                try? await Task.sleep(nanoseconds: 20_000_000_000) // 20 seconds
                scrollOffset = 0
            }
        }
    }
}

#Preview {
    WelcomeView(previousEditsModel: PhotoStyleModel.placeholder())
}
