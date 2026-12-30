# Sources and acknowledgments

Dynamic Island for Mac is based on Atoll Local 1.3.17, derived from [Atoll-Labs/Atoll at fecd2dc](https://github.com/Atoll-Labs/Atoll/tree/fecd2dcb3d7a2447dd5a02a0ffd4d1783704050e).

The folding interaction and optional macOS 27 approach were informed by [Hidden Bar](https://github.com/consolelabs/hidden). The implementation here uses its own status items and visibility controller.

The following credits are preserved from the [upstream README](https://github.com/Atoll-Labs/Atoll/blob/fecd2dcb3d7a2447dd5a02a0ffd4d1783704050e/ReadMe.md). See [NOTICE](NOTICE), [LICENSE](LICENSE), [COPYRIGHT_ASSETS](COPYRIGHT_ASSETS) and [TRADEMARKS](TRADEMARKS).

## Packaged components

The macOS package includes compiled resources, Chinese localization and media helpers from [Atoll 2.3.3](https://github.com/Atoll-Labs/Atoll/releases). Playback integration uses [MediaRemote Adapter](https://github.com/ungive/mediaremote-adapter) under the BSD 3-Clause license.

The app includes [Lottie 4.5.2](https://github.com/airbnb/lottie-ios/tree/4.5.2), [Sparkle 2.7.0](https://github.com/sparkle-project/Sparkle/tree/2.7.0) and the Swift dependencies pinned in [Package.resolved](LocalBuild/Package.resolved). The packaged application contains the license notices in `Contents/Resources/ThirdPartyNotices`.

## Acknowledgments

Atoll builds upon the work of several open-source projects and draws inspiration from innovative macOS applications:

- [**Boring.Notch**](https://github.com/TheBoredTeam/boring.notch) - foundational codebase that provided the initial media player integration, AirDrop surface implementation, file dock functionality, and calendar event display. Major architectural patterns and notch interaction models were adapted from this project.

- [**Alcove**](https://tryalcove.com) - primary inspiration for the Minimalistic Mode interface design and the conceptual framework for lock screen widget integration that informed Atoll's compact layout strategy.

- [**Stats**](https://github.com/exelban/stats) - source implementation for CPU temperature monitoring via SMC (System Management Controller) access, frequency sampling through IOReport bindings, and per-core CPU utilisation tracking. The system metrics collection architecture derives from Stats project readers.

- [**Open Meteo**](https://open-meteo.com) - weather apis for the lock screen widgets

- [**SkyLightWindow**](https://github.com/Lakr233/SkyLightWindow) - window rendering for Lock Screen Widgets

- [**rtaudio**](https://github.com/ZephyrCodesStuff/rtaudio) - Live music visualizer using C++ was adapted from this project

- [**SwiftTerm**](https://github.com/migueldeicaza/SwiftTerm) - Terminal tab implementation in the standard mode was adapted from this project

- [**DynamicNotch**](https://github.com/jackson-storm/DynamicNotch) - thanks DynamicNotch for letting us use their battery huds

- Wick - Thanks Nate for allowing us to replicate the iOS like Timer design for the Lock Screen Widget

- [**OpenUsage**](https://github.com/robinebers/openusage) - LLM Usage Tracking features

- [**OpenRouter**](https://openrouter.ai) - API for getting automated model pricing
