# Gallery Hours

Gallery Hours turns an Apple TV into a quiet digital art frame: it presents landscape public-domain artwork from The Metropolitan Museum of Art fullscreen, rotates pieces on a configurable timer, and can add digital mattes, picture-frame overlays, Center Zoom cropping, and subtle anti-burn-in pixel jitter. The app downloads its published catalog from <https://frameart.codekind.net/images.json>, validates it against a bundled JSON Schema, streams artwork from The Met image CDN, and includes a Top Shelf extension that links featured artwork on the Apple TV Home screen back into the gallery.

## Requirements

- Apple TV running tvOS 18 or later, or the tvOS Simulator.
- Xcode 26 or later.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen):

  ```sh
  brew install xcodegen
  ```

## Build and run

`project.yml` is the source of truth for the Xcode project. Regenerate the committed project whenever the project definition changes:

```sh
xcodegen generate
```

Then open `FrameArt.xcodeproj` in Xcode and build/run the `Gallery Hours` scheme on an Apple TV or tvOS simulator.

### Code signing

No Apple Developer Team ID is committed. The tvOS Simulator needs none, so you
can build, run, and test without an Apple Developer account.

For device builds, put a file named `DeveloperSettings.xcconfig` containing your
own team in the repository root or any directory above it:

```
DEVELOPMENT_TEAM = ABCDE12345
```

Both locations are git-ignored; above the checkout is better, since one file
then covers every clone and `git worktree`.

## Testing

The Swift Testing unit suite lives in `FrameArtTests` and runs under the `Gallery Hours` scheme. CI also runs a release UI smoke test through the `FrameArtReleaseUITests` scheme.

The `ENABLE_USER_SCRIPT_SANDBOXING=NO` and `OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'` overrides shown below are a local workaround for restrictive sandbox policies on some machines; omit them in a normal environment or on CI.

Use an available tvOS simulator destination, for example:

```sh
DESTINATION='platform=tvOS Simulator,name=Apple TV,OS=latest'

xcodebuild test \
  -project FrameArt.xcodeproj \
  -scheme "Gallery Hours" \
  -only-testing:FrameArtTests \
  -destination "$DESTINATION" \
  -enableCodeCoverage YES \
  -skipMacroValidation \
  -skipPackagePluginValidation \
  ENABLE_USER_SCRIPT_SANDBOXING=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'

xcodebuild test \
  -project FrameArt.xcodeproj \
  -scheme FrameArtReleaseUITests \
  -configuration Release \
  -only-testing:FrameArtUITests/FrameArtUITests/testAppLaunchesAndOpensSettings \
  -destination "$DESTINATION" \
  -skipMacroValidation \
  -skipPackagePluginValidation \
  ENABLE_USER_SCRIPT_SANDBOXING=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'
```

## Project layout

| Path | Purpose |
| --- | --- |
| `FrameArt/` | Thin tvOS app shell: app entry point, assets, entitlements, Info.plist, and privacy manifest. |
| `FrameArtKit/` | Swift package and framework sources. `FrameArtKit` contains views, state, view models, and services; `FrameArtCore` contains shared models, catalog download and schema validation, and Top Shelf helpers. |
| `TopShelfExtension/` | tvOS Top Shelf provider that displays featured artwork and emits `frameart://artwork?id=...` deep links. |
| `FrameArtTests/` | Swift Testing unit tests for catalog, state, ambient, gallery, and Top Shelf behavior. |
| `FrameArtUITests/` | XCTest UI smoke tests for launch and settings navigation. |
| `external/` | Published artwork catalog (`images.json`) and its JSON Schema (`images.schema.json`). |
| `Config/` | Build configuration. `Signing.xcconfig` keeps developer signing identity out of the repository. |
| `Tools/` | Utility scripts, including the icon generator. |

## HomeKit and ambient modes

HomeKit support is optional. Gallery Hours works without any HomeKit accessories in Ambient Mode `Off` or with the built-in time-of-day behavior. `Basic` mode can read selected HomeKit lights to react to room lighting, while `Sensor` mode needs a HomeKit room with an ambient light sensor and/or occupancy sensor to adapt brightness and eco behavior from live lux and presence readings. Eco Mode can dim or blank the frame when the selected room is confirmed empty.

## Artwork catalog

Artwork membership is defined by the versioned catalog in `external/images.json`, served publicly from <https://frameart.codekind.net/images.json> and validated against the bundled JSON Schema from `external/images.schema.json`. The current catalog contains 149 landscape records sourced from The Metropolitan Museum of Art's Open Access program. The app downloads catalog metadata at runtime, then streams full-size images and thumbnails from The Met CDN. A device with no network and no cached catalog shows an empty gallery.

## TV picture settings

For recommended TV picture modes, Apple TV HDMI settings, and OLED burn-in precautions, see [TVSettings.md](TVSettings.md).

## Contributing

Bug reports and pull requests are welcome. Build and test steps are above;
everything else follows the [KindStack contributing guide](https://github.com/kindstack/.github/blob/main/CONTRIBUTING.md).
Report vulnerabilities privately via the repository's Security tab, per the
[KindStack security policy](https://github.com/kindstack/.github/blob/main/SECURITY.md).

## License

Copyright (C) 2026 CodeKind

The source code is licensed under the GNU Affero General Public License v3.0 or later (AGPL-3.0-or-later). See [LICENSE](LICENSE) for the full license text.

The artworks are not licensed by this repository. Artwork metadata and images are sourced from The Metropolitan Museum of Art's Open Access program and are public-domain / CC0 materials credited to The Metropolitan Museum of Art.
