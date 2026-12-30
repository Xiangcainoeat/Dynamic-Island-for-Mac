<div align="center">

# Dynamic Island for Mac

**灵动岛 for Mac** · [简体中文](README.md) · [Install](#install) · [Build locally](#build-locally) · [Credits](#credits)

Look up a word, listen to its pronunciation, revisit your clipboard or start a screen recording from the top of your Mac display.

**[Download DMG · v1.3.17 · Apple silicon](https://github.com/Xiangcainoeat/Dynamic-Island-for-Mac/releases/download/v1.3.17/Dynamic-Island-for-Mac-1.3.17-arm64.dmg)** · [Release notes and checksum](https://github.com/Xiangcainoeat/Dynamic-Island-for-Mac/releases/tag/v1.3.17)

![Clicking “know” reveals a definition and two pronunciation buttons in the blossom theme](docs/screenshots/translation.png)

</div>

An independent derivative of **Atoll Local 1.3.17**, built on [Atoll-Labs/Atoll](https://github.com/Atoll-Labs/Atoll) with SwiftUI and AppKit. The app interface is in Simplified Chinese. It targets Apple silicon Macs running macOS 15 or later.

## Install

1. Open the DMG and drag **Dynamic Island for Mac** to Applications. The package includes its runtime resources. No prior Atoll installation is required.
2. Save your work and quit any running copy of Atoll or Atoll Local to avoid shortcut conflicts. Open the new app from Applications.

This release requires Apple silicon and macOS 15 or later. It uses macOS sound effects. The app is ad hoc signed and has no Apple notarization. macOS may block the first launch.

## Menu bar groups

Open **Settings → Menu Bar Groups → General** to enable groups in the system menu bar. Click a group to launch or switch apps.

- Set the hover delay from instant to one second. The default is 80 ms. Clicks still work when hover is off.
- Pin a group to keep it visible. Unpinned app groups hide when the last member quits and return when a member launches. Closing a window can leave an app running.
- Enable folding, then Command-drag icons to the left of the arrow. On macOS 27 the layout updates after you drop an icon. On earlier versions, place items to the left of the divider.
- Choose from 11 transparent symbols, including Browser, Chat and Media, or upload your own. Optional controls include unread badges, running indicators and custom colors.

### Two-level folding on macOS 27

Click the arrow to show favorite icons. Click the divider to show everything, then Command-drag favorites between the divider and the arrow. Icons to the left of the divider belong to the second level. Icons to the right of the arrow stay visible. Click the arrow again to collapse both levels.

Favorites collapse after 10 seconds by default. Set the delay to 1–600 seconds in Settings → Menu Bar Groups → General. Folding waits for an icon drag or the Classic context menu to finish. Choosing Show All keeps both levels open.

If macOS hides a favorite or pinned ChatGPT Classic icon, a temporary entry uses the icon from the installed copy of Classic. Click to open the native chat bar or right-click for Classic’s own menu. Other icons may briefly appear while macOS handles the click. The previous grouping returns afterward.

### Fine-tune an icon

Open the ⓘ next to a group and upload an image. Adjust its scale and vertical offset against the neighboring symbols in the preview. Reset restores this icon’s placement. Built-in symbols have individual optical adjustments and retain their aspect ratios.

![Browser, game controller, robot, chat and work icons before and after alignment](docs/screenshots/menu-icons.png)

On macOS 27, Command-drag the input menu to the left of the arrow to fold it or to the right to keep it visible. Folding leaves the current input source unchanged.

![Menu bar settings with sample groups, the hover delay and the folding switch](docs/screenshots/menu-groups.png)

Dock badges and menu bar position detection on macOS 27 require Accessibility access. Folding on macOS 27 uses an optional private system interface that may change in later releases. System items and multiple native icons belonging to one app may be inseparable. Turning off folding ends the temporary session and leaves each app’s own preferences intact.

## Click an English word

Click or select one English word in either text pane. A floating card appears next to the pointer with a one-line definition and British and American pronunciation controls. Move from the word to the card to play a sample. Move away from both to dismiss it. The editors keep their size.

- Press **⌘ + Return** to translate between Chinese and English. Swap languages, copy either pane or read a complete passage aloud.
- Open the standalone window to continue with the same draft. Word lookup works there too.
- Definitions and phonetic transcriptions come from the Mac’s active dictionaries. If no entry is available, an installed translation pair can supply a separately labeled translation. Phonetics depend on the entry.

## Choose what to record

Switch between screenshots and screen recordings. Pick a region, display or window, then choose system audio, microphone, both or neither. Stop recording from the menu bar.

<p align="center">
  <img src="docs/screenshots/recording.png" alt="Three capture targets and four audio options" width="680">
</p>

Recording uses ScreenCaptureKit. Region selection crops the picture. The macOS sharing selection determines the scope of system audio.

## Keep the clipboard in the island

Search recent text, images and files, mark favorites and copy several items in succession. Copying an item keeps the panel open. This panel keeps its history and favorites in memory for the current session.

![Integrated clipboard with sample text, a file and a favorite](docs/screenshots/clipboard.png)

## Switch between saved cities

Search when adding a place, then select it from the city menu. Switch between hourly and five-day forecasts, or open the macOS Weather app.

| Day · Hourly | Night · Five days |
| --- | --- |
| ![Sample hourly forecast for Hangzhou](docs/screenshots/weather-day.png) | ![Sample five-day forecast for Hangzhou](docs/screenshots/weather-night.png) |

Place search uses Apple Maps and geocoding with an Open-Meteo fallback. The ad hoc build uses Open-Meteo forecasts. Screenshots show the actual SwiftUI views with example translation text, clipboard items and weather data.

## More changes

| Feature | What changed |
| --- | --- |
| QQ Music | Player and lyrics views retain shuffle, repeat one and repeat all. Adjust lyric timing in the card. Character timing is approximate when the provider supplies line timestamps only. Import an enhanced LRC or plain-text QRC file with word timestamps to follow the current track word by word. The import lasts for the current session. |
| Usage | Opening the card or switching providers checks usage at most once every 10 minutes per provider. The card keeps the same height across providers. |
| Calendar | Select a day to see events. The calendar refreshes after authorization and when events change. |
| Layout | Compact panels for music, weather, calendar, monitoring, model usage and capture. Translation and Terminal share a taller layout. Choose which tools are visible. |
| Themes | Start with the blossom artwork, choose a preset, pick a color or load an image. Adjust dimming and opacity separately. |
| Dismissal | Clicking outside always closes the island. Optionally collapse on pointer exit with per-tool exceptions. |
| Localization | Simplified Chinese menus, settings, search, permission explanations and tooltips. |

## Build locally

To build from source, prepare an Apple silicon Mac with macOS 15 or later, Xcode Command Line Tools, Swift 6.1, the macOS 15 SDK and Python 3.9 or later. The build also needs an installed copy of [Atoll](https://github.com/Atoll-Labs/Atoll/releases). The tested resource version is **2.3.3**. The script reads compiled assets, Chinese localization data and media helpers from that installation without modifying it.

```bash
git clone https://github.com/Xiangcainoeat/Dynamic-Island-for-Mac.git
cd Dynamic-Island-for-Mac
bash LocalBuild/build.sh
```

The default resource path is `/Applications/Atoll.app`. To supply a different location, use the following command.

```bash
ATOLL_APP="/path/to/Atoll.app" bash LocalBuild/build.sh
```

The script downloads dependencies from GitHub, builds in a temporary directory and prints the path to `Dynamic Island for Mac.app`. Move the app to Applications if desired. The build is ad hoc signed and has no notarization. Quit other copies of Atoll before launching to avoid duplicate shortcuts.

Translation may require a language pack on first use. Calendar, screen recording and microphone access require macOS permissions. Dictionary lookups run locally. Weather and online lyric matching use the network.

## Credits

- [Upstream Atoll snapshot](https://github.com/Atoll-Labs/Atoll/tree/fecd2dcb3d7a2447dd5a02a0ffd4d1783704050e) · [boring.notch](https://github.com/TheBoredTeam/boring.notch) · [Acknowledgments](CREDITS.md)
- [GPL v3](LICENSE) · [Changes and attribution](NOTICE) · [Asset copyright](COPYRIGHT_ASSETS) · [Trademarks](TRADEMARKS)

This independent community project is unaffiliated with Apple and Atoll Labs.
