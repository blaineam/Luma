//
//  ImagePicker.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//
import UIKit
import SwiftUI

struct ImagePicker: View {
    @Binding var isPresented: Bool
    @Binding var isRefsPickerPresented: Bool
    let images: [(String, UIImage, Float)]
    let onImageSelected: (String, UIImage) -> Void
    
    var body: some View {
        NavigationView {
            GeometryReader { geometry in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(images, id: \.0) { tup in
                            ZStack(alignment: .bottom) {
                                Image(uiImage: tup.1)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: geometry.size.width / 3 - 10, height: geometry.size.width / 3 - 10)
                                        .cornerRadius(8)
                                        .clipped()
                                        .onTapGesture {
                                            self.isPresented = false
                                            self.onImageSelected(tup.0,tup.1)
                                        }
                                if tup.2 >= 0.0 {
                                        Text(String(Int(round(tup.2))) + "%")
                                            .font(.caption)
                                            .padding(.vertical, 4)
                                            .padding(.horizontal, 8)
                                            .background(Color(UIColor.systemBackground).opacity(0.70))
                                            .foregroundColor(Color(UIColor.label))
                                            .cornerRadius(8)
                                            .clipped()
                                            .padding(8)
                                    
                                }
                            }
                        }
                    }
                    .padding(8)
                }
                .navigationTitle("Select Style")
                .navigationBarItems(leading: Button("Update Styles") {
                    self.isPresented = false
                    self.isRefsPickerPresented = true
                }, trailing: Button("Cancel") {
                    self.isPresented = false
                })
            }
        }
    }
}
