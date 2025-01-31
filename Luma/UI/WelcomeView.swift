//
//  WelcomeView.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//

import SwiftUI
import UIKit

struct WelcomeView: View {
    @ObservedObject var previousEditsModel: PhotoStyleModel
    @State private var scrollOffset: CGFloat = 0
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
                Color(UIColor.systemBackground).edgesIgnoringSafeArea(.all)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(previousEditsModel.results, id: \.id) { result in
                            EditCardStatic(selectedPhotoStyle: result, delayMultiplier: CGFloat(previousEditsModel.findIndex(of: result.id) ?? 0) * multiplier)
                                .selectionDisabled()
                                .listRowBackground(Color.clear)
                        }
                    }.offset(y: self.scrollOffset)
                }
                .disabled(true)
                .clipped()
                .onAppear {
                    withAnimation(Animation.linear(duration: 20).repeatForever(autoreverses: false)) {
                        self.scrollOffset = determineCardScrollShift(geometry)
                    }
                }
                .onChange(of: scrollOffset) { oldOffset, newOffset in
                    if newOffset >= -determineCardScrollShift(geometry) {                        // Reset the scroll to the start when we've scrolled past the end
                        self.scrollOffset = 0
                    }
                }
                // Top fade
                LinearGradient(gradient: Gradient(colors: [.clear, Color(UIColor.systemBackground)]), startPoint: .bottom, endPoint: .top)
                    .frame(height: 50)
                    .edgesIgnoringSafeArea(.top)
                    .offset(y: -(geometry.size.height / 2) + 25)
                
                // Bottom fade
                LinearGradient(gradient: Gradient(colors: [.clear, Color(UIColor.systemBackground)]), startPoint: .top, endPoint: .bottom)
                    .frame(height: 50)
                    .edgesIgnoringSafeArea(.bottom)
                    .offset(y: (geometry.size.height / 2) - 25)// Position at the bottom of the screen
            }
        }
        
    }
    
    func determineCardScrollShift(_ geometry: GeometryProxy) -> CGFloat {
        return -((cardHeight * 6) - geometry.size.height) - geometry.size.height
    }
}


#Preview {
    WelcomeView(previousEditsModel: PhotoStyleModel.placeholder())
}
