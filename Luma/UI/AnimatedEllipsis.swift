//
//  AnimatedEllipsis.swift
//  Luma
//
//  Created by Blaine Miller on 1/27/25.
//


import SwiftUI
import Combine

struct AnimatedEllipsis: View {
    @State private var dotCount = 1
    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
    
    var body: some View {
        Text(String(repeating: ".", count: dotCount))
            .font(.largeTitle)
            .animation(.easeInOut(duration: 0.5), value: dotCount)
            .onReceive(timer) { _ in
                dotCount = dotCount == 3 ? 1 : dotCount + 1
            }
    }
}