import AppKit

setvbuf(stdout, nil, _IONBF, 0)

let usage = """
    Usage: ListingSnap [options] <url> [<url> ...]

      --out <dir>          Output folder (default: ./output)
      --width <px>         Viewport width (default: 1280)
      --load-timeout <s>   Max seconds to wait for a page load (default: 45)
      --challenge-wait <s> Seconds to let a bot challenge clear by itself (default: 25)
      --manual-wait <s>    Extra seconds to leave the window open so you can
                           solve a challenge by hand (default: 120, 0 disables)
    """

func parseOptions() -> Options {
    var options = Options()
    var args = Array(CommandLine.arguments.dropFirst())

    func number(_ flag: String) -> Double {
        guard let raw = args.first, let value = Double(raw) else {
            print("\(flag) needs a number\n\n\(usage)")
            exit(64)
        }
        args.removeFirst()
        return value
    }

    while let arg = args.first {
        args.removeFirst()
        switch arg {
        case "--out":
            guard let dir = args.first else { print(usage); exit(64) }
            args.removeFirst()
            options.outDir = URL(fileURLWithPath: dir)
        case "--width": options.width = CGFloat(number(arg))
        case "--load-timeout": options.loadTimeout = number(arg)
        case "--challenge-wait": options.challengeWait = number(arg)
        case "--manual-wait": options.manualWait = number(arg)
        case "-h", "--help":
            print(usage)
            exit(0)
        default:
            guard let url = URL(string: arg), url.scheme == "http" || url.scheme == "https" else {
                print("Not an http(s) URL: \(arg)\n\n\(usage)")
                exit(64)
            }
            options.urls.append(url)
        }
    }

    if options.urls.isEmpty {
        print(usage)
        exit(64)
    }
    return options
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let options: Options

    init(options: Options) {
        self.options = options
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Safety net: a stuck page must never leave the process hanging.
        let perURL = options.loadTimeout + options.challengeWait + options.manualWait + 90
        let hardLimit = perURL * Double(options.urls.count)
        DispatchQueue.main.asyncAfter(deadline: .now() + hardLimit) {
            print("Hard timeout after \(Int(hardLimit))s, giving up.")
            exit(2)
        }

        Task { @MainActor in
            let snapper = Snapper(options: options)
            let allCaptured = await snapper.run()
            exit(allCaptured ? 0 : 1)
        }
    }
}

let options = parseOptions()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(options: options)
app.delegate = delegate
app.run()
