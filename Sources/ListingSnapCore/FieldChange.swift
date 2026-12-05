import Foundation

/// One field that differs between two versions of a listing.
public struct FieldChange: Equatable {
    /// Dotted path into the fields, e.g. `price` or `specs.Superficie total`.
    public let field: String
    public let old: String?
    public let new: String?

    public static func between(_ old: Data, _ new: Data) -> [FieldChange] {
        let before = flatten(old), after = flatten(new)
        return Set(before.keys).union(after.keys).sorted().compactMap { field in
            before[field] == after[field]
                ? nil
                : FieldChange(field: field, old: before[field], new: after[field])
        }
    }

    private static func flatten(_ json: Data) -> [String: String] {
        var result: [String: String] = [:]
        func visit(_ value: Any, _ path: String) {
            switch value {
            case let object as [String: Any]:
                for (key, child) in object { visit(child, path.isEmpty ? key : "\(path).\(key)") }
            case let list as [Any] where list.contains { $0 is [String: Any] }:
                for (index, child) in list.enumerated() { visit(child, "\(path).\(index + 1)") }
            case let list as [Any]:
                result[path] = list.map { "\($0)" }.joined(separator: ", ")
            case is NSNull:
                break
            default:
                result[path] = "\(value)"
            }
        }
        if let object = try? JSONSerialization.jsonObject(with: json) { visit(object, "") }
        return result
    }
}
