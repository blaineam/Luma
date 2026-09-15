//
//  StylePickerItem.swift
//  Luma
//
//  One saved style as the pickers display it. Shared by the app's full
//  style manager and the editor's own compact grid.
//

import UIKit

struct StylePickerItem: Identifiable {
    /// Style id (Photos local identifier).
    let id: String
    let image: UIImage
    /// Similarity score vs the selected input photo; -1 when no photo is selected.
    let score: Float
    /// Descriptive title (user or generated), falling back to "Style n".
    let title: String

    init(id: String, image: UIImage, score: Float, title: String) {
        self.id = id
        self.image = image
        self.score = score
        self.title = title
    }
}
