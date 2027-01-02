import Foundation
import Testing

@testable import CloudCore

struct VariableTests {
    @Test func stringOperationsHaveDistinctReferences() throws {
        let context = makeContext()
        try Context.$current.withValue(context) {
            let split = Strings.split("foo-bar", pattern: "0")
            let selected = Strings.select(["foo", "bar"], index: 0)
            let joined = Strings.joined(["foo", "bar"], separator: "0")
            let selectedOutput = Strings.select(split, index: 0)
            let joinedOutput = Strings.joined(split, separator: "0")
            let variables = try context.store.pulumiVariables()
            #expect(variables.count == 5)
            let data = try JSONEncoder().encode(variables)
            let definitions = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: [Any]]])
            #expect(definitions[split.root]?["fn::split"] as? [String] == ["0", "foo-bar"])
            #expect(definitions[selected.root]?["fn::select"]?.last as? [String] == ["foo", "bar"])
            #expect(definitions[joined.root]?["fn::join"]?.first as? String == "0")
            #expect(definitions[selectedOutput.root]?["fn::select"]?.last as? String == split.description)
            #expect(definitions[joinedOutput.root]?["fn::join"]?.last as? String == split.description)
        }
    }

    @Test func joinSeparatorsSurviveNormalization() throws {
        let context = makeContext()
        try Context.$current.withValue(context) {
            let dash = Strings.joined(["foo", "bar"], separator: "-")
            let space = Strings.joined(["foo", "bar"], separator: " ")
            #expect(dash.root != space.root)
            #expect(dash.root == Strings.joined(["foo", "bar"], separator: "-").root)
            let left = Strings.select(["a-b", "c"], index: 0)
            let right = Strings.select(["a", "b-c"], index: 0)
            #expect(left.root != right.root)
            let variables = try context.store.pulumiVariables()
            #expect(variables.count == 4)
        }
    }

    @Test func stringInvokesPreservePunctuationAndExplicitNames() throws {
        let context = makeContext()
        try Context.$current.withValue(context) {
            let replacement = Strings.replace("a.b", pattern: ".", with: "-")
            let space = Strings.replace("a.b", pattern: ".", with: " ")
            let regex = Strings.regexReplace("a.b", pattern: ".", with: "-")
            let prefix = Strings.trimPrefix(".value.", prefix: ".")
            let suffix = Strings.trimSuffix(".value.", suffix: ".")
            let explicit = Strings.trimSuffix(".value.", suffix: ".", name: "canonical-name")
            #expect(explicit.root == "testing-canonical-name")
            let data = try JSONEncoder().encode(context.store.pulumiVariables())
            let values = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: [String: Any]]])
            #expect(values.count == 6)
            for (key, function, expected) in [
                (replacement.root, "str:replace", ["string": "a.b", "old": ".", "new": "-"]),
                (space.root, "str:replace", ["string": "a.b", "old": ".", "new": " "]),
                (regex.root, "str:regexp:replace", ["string": "a.b", "old": ".", "new": "-"]),
                (prefix.root, "str:trimPrefix", ["string": ".value.", "prefix": "."]),
                (suffix.root, "str:trimSuffix", ["string": ".value.", "suffix": "."]),
            ] {
                let invoke = try #require(values[key]?["fn::invoke"])
                #expect(invoke["function"] as? String == function)
                #expect(invoke["arguments"] as? [String: String] == expected)
            }
        }
    }

    @Test func identicalLookupsCoalesceAndConflictsReportBothNames() throws {
        let context = makeContext()
        for args in [["x": "1", "y": "2"], ["y": "2", "x": "1"]] {
            _ = Variable<String>.invoke(name: "my-zone", function: "demo:getZone", arguments: args, context: context)
        }
        #expect(try context.store.pulumiVariables().count == 1)
        _ = Variable<String>.invoke(
            name: "my_zone", function: "demo:getZone", arguments: ["x": "changed"], context: context)
        let conflict = Store.VariableError.conflictingDefinitions(
            name: "testing-my-zone", first: "my-zone", second: "my_zone")
        #expect(throws: conflict) { try context.store.pulumiVariables() }
    }
}
