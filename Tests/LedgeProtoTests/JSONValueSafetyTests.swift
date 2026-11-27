import Foundation
import Testing
@testable import LedgeProto

struct JSONValueSafetyTests {
    @Test func intValueOfHugeDoubleIsNilNotATrap() {
        #expect(JSONValue.double(1e30).intValue == nil)
        #expect(JSONValue.double(-1e30).intValue == nil)
        #expect(JSONValue.double(Double.infinity).intValue == nil)
        #expect(JSONValue.double(Double.nan).intValue == nil)
    }

    @Test func intValueOfWholeDoubleStillWorks() {
        #expect(JSONValue.double(42).intValue == 42)
        #expect(JSONValue.int(7).intValue == 7)
        #expect(JSONValue.double(1.5).intValue == nil)
    }
}
