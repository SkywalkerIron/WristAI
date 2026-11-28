import Foundation
import XCTest

final class ModelIdentifierTests: XCTestCase {
    func testCreatesIdentifier() {
        let id = ModelIdentifier(providerID: UUID(), modelID: "gpt-4o-mini")
        XCTAssertEqual(id.modelID, "gpt-4o-mini")
    }

    func testCreatesKey() {
        let providerID = UUID()
        let id = ModelIdentifier(providerID: providerID, modelID: "gpt-4o-mini")
        XCTAssertEqual(id.key, "\(providerID.uuidString)::gpt-4o-mini")
    }

    func testParsesKey() {
        let providerID = UUID()
        let key = "\(providerID.uuidString)::gpt-4o-mini"
        let id = ModelIdentifier(key: key)
        XCTAssertEqual(id?.providerID, providerID)
        XCTAssertEqual(id?.modelID, "gpt-4o-mini")
    }

    func testRejectsInvalidKey() {
        XCTAssertNil(ModelIdentifier(key: "invalid"))
        XCTAssertNil(ModelIdentifier(key: "uuid::model::extra"))
        XCTAssertNil(ModelIdentifier(key: "uuid::"))
    }
}
