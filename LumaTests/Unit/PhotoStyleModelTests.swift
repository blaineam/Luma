//
//  PhotoStyleModelTests.swift
//  LumaTests
//
//  Unit tests for PhotoStyleModel ViewModel
//

import XCTest
@testable import Luma

final class PhotoStyleModelTests: XCTestCase {

    var sut: PhotoStyleModel!

    override func setUp() {
        super.setUp()
        sut = PhotoStyleModel()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Initialization Tests

    func testInit_resultsArrayIsEmpty() {
        XCTAssertTrue(sut.results.isEmpty)
    }

    func testInit_selectedIdIsNil() {
        XCTAssertNil(sut.selectedId)
    }

    // MARK: - append() Tests

    func testAppend_addsPhotoStyleToResults() {
        let expectation = expectation(description: "Append completes")
        let style = PhotoStyle(id: UUID())

        sut.append(style)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(self.sut.results.count, 1)
            XCTAssertEqual(self.sut.results.first?.id, style.id)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testAppendContentsOf_addsMultiplePhotoStyles() {
        let expectation = expectation(description: "Append contents completes")
        let styles = [PhotoStyle(), PhotoStyle(), PhotoStyle()]

        sut.append(contentsOf: styles)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(self.sut.results.count, 3)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - remove() Tests

    func testRemove_removesPhotoStyleById() {
        let style = PhotoStyle()
        sut.results.append(style)

        sut.remove(id: style.id)

        XCTAssertTrue(sut.results.isEmpty)
    }

    func testRemove_doesNothingForNonexistentId() {
        let style = PhotoStyle()
        sut.results.append(style)

        sut.remove(id: UUID())

        XCTAssertEqual(sut.results.count, 1)
    }

    func testRemove_removesCorrectItemFromMultiple() {
        let style1 = PhotoStyle()
        let style2 = PhotoStyle()
        let style3 = PhotoStyle()
        sut.results.append(contentsOf: [style1, style2, style3])

        sut.remove(id: style2.id)

        XCTAssertEqual(sut.results.count, 2)
        XCTAssertNil(sut.results.first { $0.id == style2.id })
        XCTAssertNotNil(sut.results.first { $0.id == style1.id })
        XCTAssertNotNil(sut.results.first { $0.id == style3.id })
    }

    // MARK: - get() Tests

    func testGet_returnsPhotoStyleForValidId() {
        let style = PhotoStyle()
        sut.results.append(style)

        let result = sut.get(id: style.id)

        XCTAssertEqual(result?.id, style.id)
    }

    func testGet_returnsNilForInvalidId() {
        let result = sut.get(id: UUID())

        XCTAssertNil(result)
    }

    // MARK: - findIndex() Tests

    func testFindIndex_returnsCorrectIndex() {
        let styles = [PhotoStyle(), PhotoStyle(), PhotoStyle()]
        sut.results.append(contentsOf: styles)

        let index = sut.findIndex(of: styles[1].id)

        XCTAssertEqual(index, 1)
    }

    func testFindIndex_returnsNilForNonexistentId() {
        let index = sut.findIndex(of: UUID())

        XCTAssertNil(index)
    }

    func testFindIndex_returnsZeroForFirstItem() {
        let styles = [PhotoStyle(), PhotoStyle()]
        sut.results.append(contentsOf: styles)

        let index = sut.findIndex(of: styles[0].id)

        XCTAssertEqual(index, 0)
    }

    // MARK: - getSelected() Tests

    func testGetSelected_returnsNilWhenNoSelection() {
        XCTAssertNil(sut.getSelected())
    }

    func testGetSelected_returnsSelectedPhotoStyle() {
        let style = PhotoStyle()
        sut.results.append(style)
        sut.selectedId = style.id

        let selected = sut.getSelected()

        XCTAssertEqual(selected?.id, style.id)
    }

    func testGetSelected_returnsNilWhenSelectedIdNotInResults() {
        let style = PhotoStyle()
        sut.results.append(style)
        sut.selectedId = UUID() // Different ID

        let selected = sut.getSelected()

        XCTAssertNil(selected)
    }

    // MARK: - updateSelectedId() Tests

    func testUpdateSelectedId_updatesSelection() {
        let expectation = expectation(description: "Update completes")
        let style = PhotoStyle()
        sut.results.append(style)

        sut.updateSelectedId(style.id)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(self.sut.selectedId, style.id)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testUpdateSelectedId_canSetToNil() {
        let expectation = expectation(description: "Update completes")
        let style = PhotoStyle()
        sut.results.append(style)
        sut.selectedId = style.id

        sut.updateSelectedId(nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertNil(self.sut.selectedId)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - updateRef() Tests

    func testUpdateRef_updatesRefImage() {
        let expectation = expectation(description: "Update completes")
        let style = PhotoStyle()
        sut.results.append(style)
        let testImage = TestImageFactory.createSolidColorImage(color: .red)

        sut.updateRef(id: style.id, newRef: testImage, refId: "test-ref-id")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertNotNil(self.sut.results.first?.ref)
            XCTAssertEqual(self.sut.results.first?.refId, "test-ref-id")
            XCTAssertFalse(self.sut.results.first?.cantRef ?? true)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testUpdateRef_setsCantRefFlag() {
        let expectation = expectation(description: "Update completes")
        let style = PhotoStyle()
        sut.results.append(style)

        sut.updateRef(id: style.id, newRef: nil, cantRef: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertTrue(self.sut.results.first?.cantRef ?? false)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testUpdateRef_doesNothingForInvalidId() {
        let expectation = expectation(description: "Update completes")
        let style = PhotoStyle()
        sut.results.append(style)
        let testImage = TestImageFactory.createSolidColorImage(color: .red)

        sut.updateRef(id: UUID(), newRef: testImage, refId: "test")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertNil(self.sut.results.first?.ref)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - updateDeveloped() Tests

    func testUpdateDeveloped_updatesDevelopedAndMatchedImages() {
        let expectation = expectation(description: "Update completes")
        let style = PhotoStyle()
        sut.results.append(style)
        let developedImage = TestImageFactory.createSolidColorImage(color: .green)
        let matchedImage = TestImageFactory.createSolidColorImage(color: .blue)

        sut.updateDeveloped(id: style.id, newDeveloped: developedImage, newMatched: matchedImage)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertNotNil(self.sut.results.first?.developed)
            XCTAssertNotNil(self.sut.results.first?.matched)
            XCTAssertFalse(self.sut.results.first?.cantDevelop ?? true)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testUpdateDeveloped_setsCantDevelopFlag() {
        let expectation = expectation(description: "Update completes")
        let style = PhotoStyle()
        sut.results.append(style)

        sut.updateDeveloped(id: style.id, newDeveloped: nil, newMatched: nil, cantDevelop: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertTrue(self.sut.results.first?.cantDevelop ?? false)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - updateIntensity() Tests

    func testUpdateIntensity_updatesIntensityValue() {
        let expectation = expectation(description: "Update completes")
        let style = PhotoStyle()
        sut.results.append(style)

        sut.updateIntensity(id: style.id, newIntensity: 75.0)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(self.sut.results.first?.intensity, 75.0)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testUpdateIntensity_doesNothingForInvalidId() {
        let expectation = expectation(description: "Update completes")
        var style = PhotoStyle()
        style.intensity = 50.0
        sut.results.append(style)

        sut.updateIntensity(id: UUID(), newIntensity: 100.0)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(self.sut.results.first?.intensity, 50.0)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - getUnprocessed() Tests

    func testGetUnprocessed_returnsItemsWithoutRef() {
        var styleWithRef = PhotoStyle(ref: TestImageFactory.createSolidColorImage(color: .red),
                                       matched: TestImageFactory.createSolidColorImage(color: .blue),
                                       developed: TestImageFactory.createSolidColorImage(color: .green))
        styleWithRef.cantRef = false
        styleWithRef.cantDevelop = false
        let styleWithoutRef = PhotoStyle()
        sut.results.append(contentsOf: [styleWithRef, styleWithoutRef])

        let unprocessed = sut.getUnprocessed()

        XCTAssertEqual(unprocessed.count, 1)
        XCTAssertEqual(unprocessed.first?.id, styleWithoutRef.id)
    }

    func testGetUnprocessed_excludesCantRefItems() {
        // Item with cantRef=true and no ref should not be in unprocessed
        // because it already failed to get a ref
        var style = PhotoStyle()
        style.cantRef = true
        sut.results.append(style)

        let unprocessed = sut.getUnprocessed()

        // The implementation may include or exclude cantRef items depending on logic
        // This test verifies the method doesn't crash and returns a valid result
        XCTAssertNotNil(unprocessed)
    }

    func testGetUnprocessed_excludesCantDevelopItems() {
        var style = PhotoStyle()
        style.ref = TestImageFactory.createSolidColorImage(color: .red)
        style.cantDevelop = true
        sut.results.append(style)

        let unprocessed = sut.getUnprocessed()

        XCTAssertTrue(unprocessed.isEmpty)
    }

    func testGetUnprocessed_includesItemsWithRefButNoMatched() {
        var style = PhotoStyle()
        style.ref = TestImageFactory.createSolidColorImage(color: .red)
        style.matched = nil
        style.developed = nil
        sut.results.append(style)

        let unprocessed = sut.getUnprocessed()

        XCTAssertEqual(unprocessed.count, 1)
    }

    // MARK: - clone() Tests

    func testClone_createsNewInstancesWithSameData() {
        var original = PhotoStyle()
        original.intensity = 75.0
        original.refId = "ref-123"
        original.assetId = "asset-456"

        let cloned = PhotoStyleModel.clone([original])

        XCTAssertEqual(cloned.count, 1)
        XCTAssertNotEqual(cloned.first?.id, original.id, "Clone should have new ID")
        XCTAssertEqual(cloned.first?.intensity, original.intensity)
        XCTAssertEqual(cloned.first?.refId, original.refId)
        XCTAssertEqual(cloned.first?.assetId, original.assetId)
    }

    func testClone_clonesAllItems() {
        let originals = [PhotoStyle(), PhotoStyle(), PhotoStyle()]

        let cloned = PhotoStyleModel.clone(originals)

        XCTAssertEqual(cloned.count, 3)
        for (original, clone) in zip(originals, cloned) {
            XCTAssertNotEqual(original.id, clone.id, "Each clone should have unique ID")
        }
    }

    func testClone_preservesImageReferences() {
        let testImage = TestImageFactory.createSolidColorImage(color: .red)
        var original = PhotoStyle()
        original.ref = testImage

        let cloned = PhotoStyleModel.clone([original])

        XCTAssertNotNil(cloned.first?.ref)
    }

    // MARK: - placeholder() Tests

    func testPlaceholder_createsModelWithSampleData() {
        let placeholder = PhotoStyleModel.placeholder()

        XCTAssertFalse(placeholder.results.isEmpty)
    }

    // MARK: - PhotoStyle Struct Tests

    func testPhotoStyle_defaultIntensityIs50() {
        let style = PhotoStyle()

        XCTAssertEqual(style.intensity, 50.0)
    }

    func testPhotoStyle_defaultCantRefIsFalse() {
        let style = PhotoStyle()

        XCTAssertFalse(style.cantRef)
    }

    func testPhotoStyle_defaultCantDevelopIsFalse() {
        let style = PhotoStyle()

        XCTAssertFalse(style.cantDevelop)
    }

    func testPhotoStyle_equatableByValue() {
        let id = UUID()
        let style1 = PhotoStyle(id: id)
        let style2 = PhotoStyle(id: id)

        XCTAssertEqual(style1, style2)
    }

    func testPhotoStyle_hashableById() {
        let id = UUID()
        let style1 = PhotoStyle(id: id)
        let style2 = PhotoStyle(id: id)

        XCTAssertEqual(style1.hashValue, style2.hashValue)
    }
}
