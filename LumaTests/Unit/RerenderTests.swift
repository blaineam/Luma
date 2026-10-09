//
//  RerenderTests.swift
//  LumaTests
//
//  A card being rendered again from its own recipe — after an editor Done,
//  an intensity change, a picture back from Ari — has no developed image for
//  a moment. The processing loop used to take that for a new card and
//  re-match it, replacing the person's edits with a fresh style solve.
//

import XCTest
import UIKit
@testable import Luma

final class RerenderTests: XCTestCase {

    private func drain() {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    private func image(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
    }

    func testACardBeingRerenderedIsNotUnprocessed() {
        let model = PhotoStyleModel()
        var edited = LumaAdjustments()
        edited.exposure = 0
        edited.contrast = 0.4
        let card = PhotoStyle(ref: image(.red), edit: image(.blue), developed: image(.blue),
                              recipe: LumaRecipe(base: edited))
        model.results = [card]

        model.markRerendering(id: card.id)
        drain()
        XCTAssertNil(model.results[0].developed, "the old result is cleared while it renders")
        XCTAssertTrue(model.results[0].isRerendering)
        XCTAssertTrue(model.getUnprocessed().isEmpty, "but the card is not waiting for a match")

        // The loop leaves it alone: its recipe is the person's.
        var solved = false
        model.originalProvider = { _ in solved = true; return nil }
        model.processItems()
        drain()
        XCTAssertFalse(solved, "nothing was fetched to re-solve")
        XCTAssertEqual(model.results[0].recipe.base.contrast, 0.4)

        // Finishing the render clears the flag.
        model.updateDeveloped(id: card.id, newDeveloped: image(.green))
        drain()
        XCTAssertFalse(model.results[0].isRerendering)
        XCTAssertNotNil(model.results[0].developed)
        XCTAssertEqual(model.results[0].recipe.base.contrast, 0.4)
    }

    func testANewCardIsStillUnprocessed() {
        let model = PhotoStyleModel()
        let card = PhotoStyle(edit: image(.blue))
        model.results = [card]
        XCTAssertEqual(model.getUnprocessed().map(\.id), [card.id])
        model.markRerendering(id: UUID())   // unknown id: nothing happens
        drain()
        XCTAssertFalse(model.results[0].isRerendering)
    }

    func testClonesKeepTheFlag() {
        var card = PhotoStyle(edit: image(.blue))
        card.isRerendering = true
        XCTAssertTrue(PhotoStyleModel.clone([card])[0].isRerendering)
    }
}
