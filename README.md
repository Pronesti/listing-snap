# ListingSnap

A macOS menu-bar app that tracks property listings on Zonaprop and MercadoLibre (Argentina). Once a day it opens each listing in a hidden web view and records the date. When the listing's details change, it also saves a full-page screenshot and shows what changed. A listing that ends counts as a change.

## Requirements

- macOS 14 or later
- Xcode, with its license accepted: open Xcode once and click **Agree**, or run `sudo xcodebuild -license`

## Build and install

```sh
./install.sh
```

This builds a Release copy and installs it as `~/Applications/ListingSnap.app`, quitting any copy that is running. Run it again to update after pulling changes. Your listings and screenshots are kept.

The app is signed for this Mac only, without a developer certificate, so it isn't meant to be copied to other Macs.

## First run

1. Open ListingSnap from `~/Applications` or Spotlight. A house icon appears in the menu bar; the app has no Dock icon.
2. Click **+** and paste listing URLs, one per line. Each new listing is checked right away. Or copy a listing's URL in your browser and choose **Add Listing from Clipboard** in the menu-bar menu; a notification says whether it was added.
3. In the menu-bar menu, turn on **Start at Login**, so daily checks continue after a restart.
4. Allow notifications when macOS asks, so you hear about changes. If you missed the prompt, the menu shows **Notifications Are Off…**, which opens System Settings.

Closing the window doesn't stop the checks. To quit, use **Quit ListingSnap** in the menu.

## Browsing listings

The window shows a card per listing with its photo, price, price per m², the latest price change, key facts (rooms, bedrooms, area, parking) and address. Click a card for its photo gallery and check history.

### Filters

The row of buttons above the listings narrows what's shown:

- **Type, Neighborhood, Rooms, Bedrooms, Site, Status, Price Change:** pick one or more values. Only values that occur in your listings are offered, each with how many listings have it.
- **Price, Area:** set a minimum, a maximum or both. Listings that don't state the value are hidden while a range is set.
- **Search** (in the toolbar) matches the address or title, ignoring accents.

A count such as "8 of 12" shows how many listings match; **Clear** removes every filter. Filters reset when the app restarts, so a forgotten filter can't hide listings.

### Grouping and sorting

- **Group by…** splits the listings into sections by neighborhood, type, rooms, site or status, with a count for each.
- **Sorted by…** orders them by date added, price, price per m², area or price change, in either direction. Listings missing the value go last. With grouping on, listings are sorted within each group.

Both choices are remembered.

The facts come from what each site states, read the same way for both: MercadoLibre's characteristics table and Zonaprop's feature list. Price per m² uses the covered area; listings that state no covered area show none.

## How checking works

- Choose when listings are checked under **Check Listings** in the menu-bar menu: every day at 6 AM, every day at 9 AM (the default), twice a day at 9 AM and 9 PM, or only when you check manually. The menu shows when the next check is.
- A check missed while the Mac was asleep or the app was closed runs soon after it wakes or opens.
- To check now, use **Check All Now** in the menu, or the refresh button in the window's toolbar, which checks the listings currently shown (only the ones matching your filters, if any are set).
- Page loads are spaced 20–60 seconds apart.
- A listing counts as changed when its details (price, description, features, photos and so on) differ from the last recorded version. View counts and "published N days ago" are ignored.
- If a site asks you to prove you're human, a window appears so you can complete the check. If you don't, that site's other listings are skipped for that run.
- A failed check is retried after 4 hours.

## Where data is kept

`~/Library/Application Support/ListingSnap/`:

- `listings.sqlite`: listings and their check history
- `Screenshots/<listing>/`: full-page screenshots, plus a `Photos/` folder with the listing's photos

Removing a listing in the app deletes its photos and history, and moves its screenshots to the Trash.

## MCP for Claude and Codex

Build and install the local MCP executable from the repository root:

```sh
swift build -c release --product ListingSnapMCP
mkdir -p "$HOME/.local/bin"
install -m 755 "$(swift build -c release --show-bin-path)/ListingSnapMCP" "$HOME/.local/bin/ListingSnapMCP"
```

Register the stdio server with either client:

```sh
claude mcp add --scope user --transport stdio listing-snap -- "$HOME/.local/bin/ListingSnapMCP"
codex mcp add listing-snap -- "$HOME/.local/bin/ListingSnapMCP"
```

In Claude Desktop, add this entry under `mcpServers` in its developer configuration and restart Claude. Replace the path with the full path to the installed executable.

```json
{
  "listing-snap": {
    "command": "/Users/your-name/.local/bin/ListingSnapMCP"
  }
}
```

- `list_properties` returns tracked properties and their IDs.
- `get_property` takes an ID and returns the latest saved details, status, and check history. For ended properties, it includes the last recorded details when available.
- `add_property` takes a Zonaprop or MercadoLibre Argentina listing URL. Adding the same property again returns the existing record.

The server uses the same local data as the app by default. Pass `--data /absolute/path/to/test-data` after the executable to use a separate store. The app picks up MCP additions within about a minute while running. It captures details through its regular checker. In manual mode, use **Check All Now** to capture them.

## Development

| Task | Command |
|---|---|
| Edit and run the app | Open `App/ListingSnap.xcodeproj` in Xcode and press ⌘R |
| Run the tests | `swift test` |
| Check listings from the terminal | `swift run ListingSnapCLI <listing url> ...` (history goes to `./output/data`) |

To run the app on separate data, so testing doesn't touch your real history:

```sh
open path/to/ListingSnap.app --args -dataFolder /path/to/test-data
```

### Layout

- `Sources/ListingSnapCore/`: capture, change detection and storage, shared by the app and the command-line tool.
  - `Extractors.swift`: the JavaScript that reads each site's page. Update the selectors here when a site changes its markup.
  - `Site.swift`: per-site URL rules, ended-listing and bot-check detection.
  - `Checker.swift`: the check queue and what counts as a change.
  - `ListingFacts.swift`: reads type, neighborhood, rooms and areas from either site, for filters, grouping and sorting.
- `App/ListingSnap/`: the SwiftUI app.
- `Sources/ListingSnapCLI/`: the command-line tool.
- `Tests/`: tests for the core.

## Known limits

- For ordinary MercadoLibre listings, the full photo gallery is saved and shown, but a change is only flagged when one of the 5 photos on the listing's main page changes. Loading the gallery takes one extra request per check.
- Detecting paused MercadoLibre listings, checks while the screen is locked, and daily runs of many listings haven't been tested.
- Automated access may be against the sites' terms of service. The app is meant for low-volume personal use.
