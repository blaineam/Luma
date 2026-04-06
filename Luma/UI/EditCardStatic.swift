//
//  EditCard 2.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//


//
//  EditCard.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//

import SwiftUI

struct EditCardStatic: View {
    var selectedPhotoStyle: PhotoStyle
    var delayMultiplier: CGFloat
    @State private var isVisible = false
    @State private var animationTask: Task<Void, Never>? = nil
    var body: some View {
        Button {
        } label: {
            GeometryReader { geometry in
                VStack {
                    HStack(spacing: 12) {
                        VStack(spacing: 12) {
                            Image(uiImage: selectedPhotoStyle.edit ?? UIImage()).resizable()
                                .scaledToFill()
                                .frame(width: geometry.size.width * 1 / 3 - 20, height: 138)
                                .clipped()
                                .cornerRadius(8)
                                .opacity(isVisible ? 1 : 0)
                            if selectedPhotoStyle.cantRef == false && selectedPhotoStyle.ref == nil {
                                Image(systemName: "magnifyingglass").imageScale(.large).symbolEffect(.breathe, options: .speed(2).repeat(.continuous))
                                    .symbolEffect(.breathe.plain.byLayer, options: .repeat(.continuous))
                                    .frame(width: geometry.size.width * 1 / 3 - 20, height: 138)
                                    .clipped()
                                    .cornerRadius(8)
                                
                            } else if selectedPhotoStyle.cantRef == true {
                                Image(systemName: "x.square.fill").imageScale(.large).symbolEffect(.wiggle.left, options: .nonRepeating)
                                    .frame(width: geometry.size.width * 1 / 3 - 20, height: 138)
                                    .clipped()
                                    .cornerRadius(8)
                            } else {
                                Image(uiImage: selectedPhotoStyle.ref ?? UIImage())
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: geometry.size.width * 1 / 3 - 20, height: 138)
                                    .clipped()
                                    .cornerRadius(8)
                                    .opacity(isVisible ? 1 : 0)
                            }
                        }
                        if selectedPhotoStyle.cantDevelop == false && selectedPhotoStyle.developed == nil {
                            Image(systemName:"gearshape.fill").imageScale(.large).symbolEffect(.rotate.clockwise.wholeSymbol, options: .repeat(.continuous))
                                .frame(width: geometry.size.width * 2 / 3 - 16, height: 288)
                                .clipped()
                                .cornerRadius(8)
                        } else if selectedPhotoStyle.cantDevelop == true {
                            Image(systemName: "x.square.fill").imageScale(.large).symbolEffect(.wiggle.left, options: .nonRepeating)
                                .frame(width: geometry.size.width * 2 / 3 - 16, height: 288)
                                .clipped()
                                .cornerRadius(8)
                        } else {
                            Image(uiImage: selectedPhotoStyle.developed ?? UIImage())
                                .resizable()
                                .scaledToFill()
                                .frame(width: geometry.size.width * 2 / 3 - 16, height: 288)
                                .clipped()
                                .cornerRadius(8)
                                .opacity(isVisible ? 1 : 0)
                        }
                    }
                    .frame(width: geometry.size.width, height: 300)
                }
            }
        }
        .cornerRadius(12)
        .frame(height: 300)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
        .onAppear {
            animationTask?.cancel()
            animationTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(delayMultiplier * 300_000_000))
                withAnimation(.easeIn(duration: 0.3)) {
                    isVisible = true
                }
            }
        }
        .onDisappear {
            animationTask?.cancel()
            isVisible = false
        }
    }
}

#Preview {
    List {
        EditCardStatic(selectedPhotoStyle: PhotoStyle(ref: UIImage(named: "refs-1"), edit: UIImage(named: "edit-1"), developed: UIImage(named: "developed-1")), delayMultiplier: 0.5)
        EditCardStatic(selectedPhotoStyle: PhotoStyle(ref: UIImage(named: "refs-2"), edit: UIImage(named: "edit-2"), developed: UIImage(named: "developed-2")), delayMultiplier: 0.5)
        EditCardStatic(selectedPhotoStyle: PhotoStyle(ref: UIImage(named: "refs-3"), edit: UIImage(named: "edit-3"), developed: UIImage(named: "developed-3")), delayMultiplier: 0.5)
        EditCardStatic(selectedPhotoStyle: PhotoStyle(ref: UIImage(named: "refs-4"), edit: UIImage(named: "edit-4"), developed: UIImage(named: "developed-4")), delayMultiplier: 0.5)
        EditCardStatic(selectedPhotoStyle: PhotoStyle(ref: UIImage(named: "refs-5"), edit: UIImage(named: "edit-5")), delayMultiplier: 0.5)
        EditCardStatic(selectedPhotoStyle: PhotoStyle(edit: UIImage(named: "edit-6")), delayMultiplier: 0.5)
    }.listStyle(.plain).listRowSpacing(0).listSectionSpacing(0).padding(0)
}
