//
//  ListStylesIntent.swift
//  Luma
//
//  Returns the user's saved Luma styles for use in Shortcuts
//  (e.g. to pick one and chain into Apply Style).
//

import AppIntents

struct ListStylesIntent: AppIntent {
    static let title: LocalizedStringResource = "List Styles"
    static let description = IntentDescription(
        "Returns all of your saved Luma styles.",
        categoryName: "Editing",
        resultValueName: "Styles"
    )

    func perform() async throws -> some IntentResult & ReturnsValue<[StyleEntity]> {
        .result(value: StyleEntity.allStyles())
    }
}
