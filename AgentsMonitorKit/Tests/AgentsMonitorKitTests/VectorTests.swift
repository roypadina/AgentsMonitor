import CoreFoundation
import Foundation
import XCTest
@testable import AgentsMonitorKit

typealias VectorJSON = [String: Any]

struct Vectors {
    var cases: [VectorJSON] = []

    static let now = Date(timeIntervalSince1970: 1_786_363_200)
    static let work = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
    static let personal = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000002")!

    mutating func add(_ name: String, _ input: VectorJSON, _ output: Any) {
        cases.append(["name": name, "in": input, "out": output])
    }

    mutating func capture(_ name: String, _ input: VectorJSON, _ run: () throws -> Any) {
        do {
            add(name, input, try run())
        } catch UsageError.http(let status) {
            add(name, input, ["error": "http:\(status)"])
        } catch {
            add(name, input, ["error": name])
        }
    }

    static func json(_ data: Data) throws -> Any {
        try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    }

    static func data(_ value: Any, pretty: Bool = false) throws -> Data {
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        if pretty { options.insert(.prettyPrinted) }
        return try JSONSerialization.data(withJSONObject: value, options: options)
    }

    static func encoded<T: Encodable>(_ value: T) throws -> Any {
        try json(JSONEncoder().encode(value))
    }

    private static func equal(_ left: Any, _ right: Any) -> Bool {
        switch (left, right) {
        case (let a as VectorJSON, let b as VectorJSON):
            return a.count == b.count && a.allSatisfy { key, value in
                b[key].map { equal(value, $0) } ?? false
            }
        case (let a as [Any], let b as [Any]):
            return a.count == b.count && zip(a, b).allSatisfy { equal($0, $1) }
        case (let a as NSNumber, let b as NSNumber):
            let boolean = CFBooleanGetTypeID()
            return (CFGetTypeID(a) == boolean) == (CFGetTypeID(b) == boolean) && a.compare(b) == .orderedSame
        case (let a as String, let b as String): return a.utf8.elementsEqual(b.utf8)
        case (_ as NSNull, _ as NSNull): return true
        default: return false
        }
    }

    static func text(_ value: Any) throws -> String {
        String(decoding: try data(value), as: UTF8.self)
    }

    static func fixture(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    func finish(_ file: String, about: String, source: StaticString = #filePath) throws {
        var root = URL(fileURLWithPath: "\(source)").deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent("AgentsMonitorKit/Package.swift").path) {
            let parent = root.deletingLastPathComponent()
            guard parent.path != root.path else { throw CocoaError(.fileNoSuchFile) }
            root = parent
        }
        let directory = root.appendingPathComponent("vectors", isDirectory: true)
        let url = directory.appendingPathComponent(file + ".json")
        let current: VectorJSON = ["about": about, "cases": cases]
        let names = cases.compactMap { $0["name"] as? String }
        XCTAssertEqual(names.count, cases.count, file)
        XCTAssertEqual(Set(names).count, names.count, file)
        if ProcessInfo.processInfo.environment["WRITE_VECTORS"] == "1" {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var bytes = try Self.data(current, pretty: true)
            bytes.append(0x0A)
            try bytes.write(to: url, options: .atomic)
            return
        }

        let stored = try XCTUnwrap(try Self.json(Data(contentsOf: url)) as? VectorJSON, file)
        XCTAssertEqual(stored["about"] as? String, about, file)
        let expected = try XCTUnwrap(stored["cases"] as? [VectorJSON], file)
        let actual = try XCTUnwrap((try Self.json(Self.data(current)) as? VectorJSON)?["cases"] as? [VectorJSON], file)
        for index in 0..<max(expected.count, actual.count) {
            let old = index < expected.count ? expected[index] : nil
            let new = index < actual.count ? actual[index] : nil
            if !Self.equal(old ?? NSNull(), new ?? NSNull()) {
                XCTFail("\(file): first different case at \(index): \(old?["name"] ?? "(missing)") / \(new?["name"] ?? "(missing)")")
                return
            }
        }
    }
}

func vectorDate(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

func vectorObject(_ fields: [String: Any?]) -> VectorJSON { fields.compactMapValues { $0 } }

func vectorLimit(_ limit: LimitInfo) -> VectorJSON {
    vectorObject(["kind": limit.kind, "group": limit.group, "percent": limit.percent, "severity": limit.severity.rawValue,
                  "resetsAt": limit.resetsAt?.timeIntervalSince1970, "model": limit.modelDisplayName, "isActive": limit.isActive,
                  "label": limit.label, "windowLength": limit.windowLength, "shortTag": limit.shortTag, "id": limit.id])
}

func vectorSpend(_ spend: SpendInfo) -> VectorJSON {
    vectorObject(["usedMinor": spend.usedMinor, "limitMinor": spend.limitMinor, "exponent": spend.exponent,
                  "currency": spend.currency, "percent": spend.percent, "severity": spend.severity.rawValue,
                  "enabled": spend.enabled, "disabledReason": spend.disabledReason, "usedFormatted": spend.usedFormatted,
                  "limitFormatted": spend.limitFormatted, "statusLabel": spend.statusLabel,
                  "usedCompact": spend.usedCompactFormatted])
}

func vectorSnapshot(_ snapshot: UsageSnapshot) -> VectorJSON {
    vectorObject(["limits": snapshot.limits.map(vectorLimit), "spend": snapshot.spend.map(vectorSpend),
                  "worstPercent": snapshot.worstPercent, "worstSeverity": snapshot.worstSeverity.rawValue,
                  "blockingPercent": snapshot.blockingPercent, "compact": snapshot.compactLimits.map(\.id),
                  "resets": snapshot.resets.map { reset in
                      vectorObject(["id": reset.id, "label": reset.label, "left": reset.left,
                                    "expiresAt": reset.expiresAt?.timeIntervalSince1970, "usableNow": reset.usableNow])
                  },
                  "plan": snapshot.plan, "creditsLeft": snapshot.creditsLeft,
                  "roomOutsideLimits": snapshot.roomOutsideLimits, "notes": snapshot.notes])
}
