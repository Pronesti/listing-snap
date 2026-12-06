import Foundation
import ListingSnapCore

@main
@MainActor
struct ListingSnapMCP {
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    private static let tools: [[String: Any]] = [
        tool("list_properties", "List tracked properties and their IDs.", readOnly: true),
        tool("get_property", "Get saved details, status and check history for a tracked property.",
             argument: ("id", "Property ID returned by list_properties."), readOnly: true),
        tool("add_property", "Track a Zonaprop or MercadoLibre Argentina listing by URL.",
             argument: ("url", "URL of the property's listing page."), readOnly: false),
    ]

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.isEmpty || (args.count == 2 && args[0] == "--data" && !args[1].isEmpty) else {
            FileHandle.standardError.write(Data("Usage: ListingSnapMCP [--data <directory>]\n".utf8))
            exit(64)
        }

        do {
            let store = try Store(folder: args.isEmpty ? Store.defaultFolder : URL(filePath: args[1]))
            while let line = readLine() {
                let response = handle(Data(line.utf8), store: store)
                if let response {
                    var data = try JSONSerialization.data(withJSONObject: response, options: [.sortedKeys])
                    data.append(0x0A)
                    FileHandle.standardOutput.write(data)
                }
            }
        } catch {
            FileHandle.standardError.write(Data("ListingSnapMCP: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func handle(_ data: Data, store: Store) -> [String: Any]? {
        let decoded: Any
        do {
            decoded = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            return rpcError(-32700, "Parse error")
        }
        guard let request = decoded as? [String: Any],
              request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String else {
            return rpcError(-32600, "Invalid request")
        }
        guard let id = request["id"] else { return nil }
        let params = request["params"] as? [String: Any] ?? [:]

        let result: [String: Any]
        switch method {
        case "initialize":
            guard let requested = params["protocolVersion"] as? String else {
                return rpcError(-32602, "Expected protocolVersion", id: id)
            }
            result = [
                "protocolVersion": versions.contains(requested) ? requested : versions[0],
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "listing-snap", "version": "1.0.0"],
            ]
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": tools]
        case "tools/call":
            do {
                let payload = try call(params, store: store)
                let json = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
                result = ["content": [["type": "text", "text": String(decoding: json, as: UTF8.self)]]]
            } catch {
                result = ["isError": true, "content": [["type": "text", "text": error.localizedDescription]]]
            }
        default:
            return rpcError(-32601, "Method not found", id: id)
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func call(_ params: [String: Any], store: Store) throws -> [String: Any] {
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        switch params["name"] as? String {
        case "list_properties":
            return ["properties": try store.listings().map(property)]
        case "get_property":
            guard let id = arguments["id"] as? String, !id.isEmpty else {
                throw ToolError("Provide a property ID from list_properties.")
            }
            guard let listing = try store.listings().first(where: { $0.address.key == id }) else {
                throw ToolError("No tracked property has ID \(id).")
            }
            return try details(of: listing, store: store)
        case "add_property":
            guard let url = arguments["url"] as? String, let address = ListingAddress(url),
                  address.url.user == nil, address.url.password == nil else {
                throw ToolError("Provide a valid Zonaprop or MercadoLibre Argentina listing URL.")
            }
            return ["property": property(try store.add(address))]
        default:
            throw ToolError("Unknown tool.")
        }
    }

    private static func property(_ listing: Listing) -> [String: Any] {
        [
            "id": listing.address.key,
            "url": listing.address.url.absoluteString,
            "site": listing.address.site.name,
            "title": listing.title as Any? ?? NSNull(),
            "addedAt": listing.addedAt.ISO8601Format(),
        ]
    }

    private static func details(of listing: Listing, store: Store) throws -> [String: Any] {
        let checks = try store.checks(of: listing)
        let version = checks.first { $0.fingerprint != nil }
        let lastDetails = checks.first { $0.fields != nil }
        let fields = try lastDetails?.fields.map { try JSONSerialization.jsonObject(with: $0) }
        let status: String
        if let version {
            status = version.isEnded ? "ended" : "active"
        } else {
            status = checks.isEmpty ? "pending" : "check_failed"
        }
        return [
            "property": property(listing),
            "status": status,
            "details": fields ?? NSNull(),
            "detailsRecordedAt": lastDetails?.date.ISO8601Format() as Any? ?? NSNull(),
            "checks": checks.map { check -> [String: Any] in
                [
                    "checkedAt": check.date.ISO8601Format(),
                    "outcome": check.outcome.rawValue,
                    "ended": check.isEnded,
                    "note": check.note as Any? ?? NSNull(),
                ]
            },
        ]
    }

    private static func rpcError(_ code: Int, _ message: String, id: Any = NSNull()) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private static func tool(
        _ name: String, _ description: String, argument: (name: String, description: String)? = nil, readOnly: Bool
    ) -> [String: Any] {
        var properties: [String: Any] = [:]
        var required: [String] = []
        if let argument {
            properties[argument.name] = ["type": "string", "description": argument.description]
            required.append(argument.name)
        }
        return [
            "name": name,
            "description": description,
            "inputSchema": ["type": "object", "properties": properties, "required": required],
            "annotations": [
                "readOnlyHint": readOnly, "destructiveHint": false,
                "idempotentHint": true, "openWorldHint": false,
            ],
        ]
    }

    private struct ToolError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
