import Foundation
import Testing
@testable import LedgeProto

struct CanonicalJSONTests {
    private func canon(_ s: String) throws -> String { try canonicalJSON(Data(s.utf8)) }

    @Test func testKeyOrderDoesNotMatter() throws {
        #expect(try canon(#"{"b":1,"a":{"d":2,"c":3}}"#) == canon(#"{"a":{"c":3,"d":2},"b":1}"#))
    }

    @Test func testIntegerAndWholeDoubleAreEqual() throws {
        #expect(try canon(#"{"n":12}"#) == canon(#"{"n":12.0}"#))
    }

    @Test func testFractionsSurvive() throws {
        #expect(try canon(#"{"a":42.5,"b":0.1}"#) != canon(#"{"a":42.6,"b":0.1}"#))
        #expect(try canon(#"{"a":42.5,"b":0.1}"#) == canon(#"{"b":0.1,"a":42.5}"#))
    }

    @Test func testDifferentValuesDiffer() throws {
        #expect(try canon(#"{"a":[1,2]}"#) != canon(#"{"a":[2,1]}"#))
        #expect(try canon(#"{"a":true}"#) != canon(#"{"a":1}"#))
    }

    @Test func testJSONValueKeepsBoolIntDoubleNull() throws {
        let src = #"{"b":true,"f":false,"i":7,"d":42.5,"s":"x","n":null,"a":[1,true,null,2.5],"o":{"k":"v"}}"#
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(src.utf8))
        guard case .object(let o) = v else { Issue.record("not an object"); return }
        #expect(o["b"] == .bool(true))
        #expect(o["f"] == .bool(false))
        #expect(o["i"] == .int(7))
        #expect(o["d"] == .double(42.5))
        #expect(o["n"] == .null)
        let out = try JSONEncoder().encode(v)
        #expect(try canonicalJSON(out) == canon(src))
    }

    @Test func testJSONValueSubscriptsAndAccessors() throws {
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"a":{"b":"c"},"n":3}"#.utf8))
        #expect(v["a"]?["b"]?.stringValue == "c")
        #expect(v["n"]?.intValue == 3)
        #expect(v["zzz"] == nil)
    }
}
