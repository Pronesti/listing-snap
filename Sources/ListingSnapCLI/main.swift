import AppKit
import ListingSnapCore

setvbuf(stdout, nil, _IONBF, 0)

let usage = """
    Usage: ListingSnapCLI [--data <dir>] [--user-wait <s>] <listing url> [...]

    Checks each listing and records the result.

      --data <dir>      Where to keep the history (default: ./output/data)
      --user-wait <s>   Seconds to let you complete a site's bot check (default: 300, 0 never asks)
    """

func fail(_ message: String) -> Never {
    print("\(message)\n\n\(usage)")
    exit(64)
}

var folder = URL(filePath: "output/data")
var userWait = 300.0
var addresses: [ListingAddress] = []
var args = CommandLine.arguments.dropFirst()
while let arg = args.popFirst() {
    switch arg {
    case "--data":
        guard let path = args.popFirst() else { fail("--data needs a folder") }
        folder = URL(filePath: path)
    case "--user-wait":
        guard let seconds = args.popFirst().flatMap(Double.init) else { fail("--user-wait needs a number") }
        userWait = seconds
    default:
        guard let address = ListingAddress(arg) else { fail("Not a listing URL: \(arg)") }
        addresses.append(address)
    }
}
if addresses.isEmpty { fail("No listing URLs given") }

// Web views need a running app, even without any interface.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    do {
        let store = try Store(folder: folder)
        let listings = try addresses.map { try store.add($0) }
        var allChecked = true
        let checker = Checker(store: store, userWait: userWait)
        checker.enqueue(listings)
        try await checker.run { listing, check in
            let detail = check.note ?? store.imageURL(of: check)?.path ?? ""
            print("\(listing.address.key): \(check.isEnded ? "ended" : check.outcome.rawValue) \(detail)")
            if check.outcome == .failed { allChecked = false }
        }
        exit(allChecked ? 0 : 1)
    } catch {
        print("Error: \(error.localizedDescription)")
        exit(2)
    }
}
app.run()
