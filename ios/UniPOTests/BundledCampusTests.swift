import XCTest
import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

/// Use the application bundle so a missing Copy Bundle Resources entry fails even if
/// the JSON source and the separate Swift package tests are healthy.
final class BundledCampusTests: XCTestCase {
    private func read<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let file = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "json"))
        return try JSONDecoder().decode(type, from: Data(contentsOf: file))
    }

    func testEveryBundledTopicHasAReviewSheetAndTheOfflineCatalogIsUsable() throws {
        let guides = try read("StudyGuides", as: PathwayMap.self)
        let catalog = try read("StudyTracks", as: StudyCatalog.self)
        let sheets = try XCTUnwrap(GuideChecklist.load())
        let ids = Set(guides.topics.map(\.id))
        XCTAssertEqual(ids.count, guides.topics.count)
        XCTAssertTrue(ids.isSuperset(of: ["arrival", "cet4"]))
        XCTAssertEqual(Set(sheets.topics.keys), ids)
        XCTAssertTrue(sheets.topics.values.allSatisfy { $0.steps.count == 3 })
        XCTAssertFalse(catalog.tracks.isEmpty)
        XCTAssertTrue(catalog.tracks.allSatisfy { !$0.steps.isEmpty })
    }

    @MainActor
    func testCampusArtworkAndBothBrandMarksExist() {
        for name in ["service_market", "service_circle", "service_events", "service_notices", "service_growth",
                     "service_tools", "publish_letter", "service_guide", "growth_land", "BrandMark", "BrandMarkOnDark",
                     "ballot_pick", "ballot_prize", "guide_year1", "guide_year2", "guide_year3", "guide_year4"] {
            XCTAssertNotNil(UIImage(named: name, in: .main, compatibleWith: nil), name)
        }
    }

    @MainActor
    func testReadingPaletteFollowsTraitsWhilePrintedArtworkStaysFixed() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        for color in [UniColor.ink, UniColor.surface, UniColor.paper, UniColor.link, UniColor.jade] {
            let ui = UIColor(color)
            XCTAssertNotEqual(ui.resolvedColor(with: light), ui.resolvedColor(with: dark))
        }
        for color in [UniColor.artInk, UniColor.artNavy] {
            let ui = UIColor(color)
            XCTAssertEqual(ui.resolvedColor(with: light), ui.resolvedColor(with: dark))
        }
    }
}
