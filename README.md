# RelayWave — personal iPhone streaming player

Version 0.1.0 • Native SwiftUI • iOS 16 or newer

## Start here: what is and is not included

RelayWave is an original iPhone player designed for your own or authorized streams. The project includes a native AVPlayer interface, AirPlay output selection, Google Cast device discovery and remote loading, and a way to paste Ace Stream content IDs or ordinary HLS/MP4 URLs.

**Important:** this is source code, not an already-signed iPhone app. It has not yet been compiled in Xcode or tested on an iPhone or TV. The included GitHub Actions workflow is intended to compile and package an unsigned IPA on a hosted Mac; the first successful workflow run is still required.

**Ace Stream limitation:** Ace Stream's published products and developer documentation do not provide an official iOS P2P engine. This project does not implement, bundle, or pretend to implement that engine. Direct HLS/MP4 links play without an engine; Ace Stream IDs need a compatible Ace Stream engine on another reachable device. Neither an AirPlay receiver nor Chromecast can simply decode a raw Ace Stream ID for you.

If your requirement is absolutely no other device or service for Ace Stream, this version cannot meet that requirement. If you have an authorized direct HLS/MP4 URL instead, no Ace Stream engine is needed.

## Build without owning a Mac

You need a GitHub account and access to a Windows computer (or a suitable signing/build service for iOS). GitHub Actions usage may consume billed minutes depending on your account and repository settings. Check your account limits before running a private-repository macOS job.

### 1. Put the project in a private GitHub repository

1. Extract the ZIP. Open the **RelayWave-iOS** directory; you should see `project.yml`, `App`, `Core`, and the hidden `.github` directory.
2. Create a GitHub repository named `RelayWave`. Private visibility is recommended for personal use.
3. Upload the contents of the extracted directory to its repository root, including the hidden `.github/workflows/build-ios.yml`. GitHub Desktop or Git works reliably for including hidden files.

For Git users, run the commands below from the extracted directory, replacing the account name with your own. Create the empty repository first.

```sh
git init -b main
git add .
git commit -m "Initial RelayWave iOS project"
git remote add origin https://github.com/YOUR-USERNAME/RelayWave.git
git push -u origin main
```

If Git says you have no configured identity, configure your own Git name and email and retry the commit. Do not add Apple credentials to the repository or workflow.

### 2. Build the IPA online

1. In GitHub, open the repository's **Actions** tab.
2. Select **Build RelayWave for iPhone**.
3. Choose **Run workflow** (the workflow also runs on pushes to main).
4. Wait for the macOS compilation to finish. The build downloads the official Google Cast SDK, runs the core unit tests, generates the Xcode project, compiles for a physical iPhone, and packages an unsigned IPA.
5. On a successful run, download the **RelayWave-iPhone** artifact and extract it. It should contain `RelayWave-unsigned.ipa`.
6. If it fails, download **RelayWave-build-log** if available and share the first error so we can fix it.

No Apple certificates, signing keys, or passwords are requested by the workflow. The IPA is intentionally unsigned. It cannot be installed on a stock iPhone until it is signed for your device.

### 3. Install on iPhone using Windows

One option for personal sideloading is **AltStore Classic** with AltServer (Windows). Follow the official instructions: https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows

1. Install AltServer and its Apple software prerequisites according to the official guide.
2. Connect your iPhone by USB, trust the computer, and install AltStore via AltServer.
3. Enable Developer Mode if prompted (iOS 16+).
4. Transfer `RelayWave-unsigned.ipa` to the Files app.
5. In AltStore, open **My Apps**, tap **+**, and select the IPA. Sign in through AltStore with your own Apple account when required.
6. Launch **RelayWave**.

The signing and installation step depends on the sideloading tool correctly signing the app and its embedded frameworks; this exact project has not yet been tested with AltStore. A free Apple signing account normally requires refreshing sideloaded apps every seven days. AltServer/AltStore can assist with refresh, subject to Apple limits.

Official AltStore help: https://faq.altstore.io/altstore-classic/your-altstore

If you don't have a Windows computer either, you would need a separate compliant iOS build/signing/distribution option, such as a hosted Mac and a suitable Apple developer setup. Merely opening the ZIP in Safari will not install a native iOS app.

## Using the app

### Direct media

1. Paste your authorized HLS (`.m3u8`) or MP4 HTTP(S) URL into the stream field.
2. Auto recognizes `.mp4`; otherwise it treats the source as HLS for Cast metadata. If the URL has no extension, choose HLS or MP4 explicitly.
3. For HLS on-demand video, switch **Live stream** off.
4. Tap **Play on iPhone**.

The native Apple player's controls support pause, seeking when the media allows it, fullscreen and compatible Picture in Picture. Actual compatibility depends on media format and codecs.

### AirPlay

Start playback, tap the AirPlay route icon, then choose your Apple TV or AirPlay-compatible TV. Your phone and TV typically need to be on the same network. Use the system picker or native player controls to return the output to the phone.

### Chromecast / Google Cast

1. Connect the phone and Cast receiver to the same Wi-Fi network. Allow Local Network access when iOS asks.
2. Tap the Chromecast device icon and select a receiver.
3. Paste or select a stream, then tap **Send to Chromecast**. There is no need to start it on the phone first.
4. RelayWave uses Google's Default Media Receiver and sends the stream URL directly to that receiver. The app reports whether the load request was accepted; the TV screen is the final confirmation of playback.
5. Open the Cast dialog for device controls or tap **Stop TV** in RelayWave.

The receiver must be able to access the actual URL and all playlist/segment URLs independently, and adaptive HLS must meet the receiver's CORS and codec requirements. An address such as `127.0.0.1` or `localhost` does not refer to your phone when used from the Chromecast. Even a working iPhone stream may fail on Cast if the receiving device cannot retrieve it.

### Ace Stream IDs (optional engine required)

The app accepts a 40-character hexadecimal content ID or `acestream://<content_id>`. It resolves it into the documented HTTP HLS endpoint of your own engine:

```text
http://ENGINE-HOST:6878/ace/manifest.m3u8?content_id=CONTENT-ID
```

1. Install a supported Ace Stream engine on another compatible device from the official product page: https://docs.acestream.net/products/
2. Configure the engine to permit access from your trusted local network. The documented `--bind-all` option allows HTTP API access beyond localhost, including potentially outside the LAN, so do not enable it without firewall restrictions. Do not port-forward its API or expose it to the public internet.
3. On your iPhone, open RelayWave **Settings** and enter its reachable engine base URL, e.g. `http://192.168.1.50:6878` (an example only; change it to your engine's real address).
4. Save, paste an authorized Ace Stream ID, and play locally or send it to a connected Chromecast.

This starter supports the documented HLS endpoint but does not transcode video, rewrite remote manifests, add CORS headers, or manage the engine's P2P lifecycle. If the engine returns inaccessible playlist/segment addresses, incompatible codecs, or missing CORS headers, the Cast receiver may not work until the engine or a private media gateway is configured appropriately. For live streams, availability depends on the upstream source and peers.

Ace Stream documentation:
- https://docs.acestream.net/developers/start-playback/
- https://docs.acestream.net/developers/engine-command-line-options/

## Privacy and troubleshooting

- Stream history and favorites are stored locally in iPhone UserDefaults. History can be disabled or cleared in Settings. Do not save URLs containing secrets unless you are comfortable storing them locally. Favorites can be individually removed.
- The player does not include any channel listings or stream IDs. Use content you have permission to access.
- When casting, the URL is necessarily shared with your chosen Cast receiver. Third-party Google Cast components are subject to Google's terms and privacy policies.
- Test direct media first. If it works on iPhone but not on Chromecast, verify receiver reachability, CORS on every manifest/segment, redirects, and codecs.
- If an Ace link fails, verify that the engine is running, the address is correct, the firewall allows your phone, and the stream is available.
- If no Cast devices appear, allow RelayWave Local Network access and check Wi-Fi isolation and receiver settings.
- HTTP media is supported by opting out of ATS for media loads; prefer HTTPS when possible and use plain HTTP only for trusted local media sources.

## Project map and validation

- `App/ContentView.swift`: SwiftUI interface and settings.
- `App/PlayerModel.swift`: AVPlayer playback, status, local storage.
- `App/NativeViews.swift`: native video, AirPlay and Cast widgets.
- `App/CastController.swift`: Cast connection, media load, request results.
- `Core/Sources/StreamCore/StreamLink.swift`: validation and Ace ID-to-HLS conversion.
- `Core/Tests/StreamCoreTests/StreamLinkTests.swift`: automated URL/ID, missing-engine, media type, and history serialization tests.
- `project.yml`: XcodeGen project definition.
- `.github/workflows/build-ios.yml`: macOS cloud build and unsigned IPA packaging.

If you later have access to a Mac:
```sh
swift test --package-path Core
brew install xcodegen
xcodegen generate
open RelayWave.xcodeproj
```

Choose your own signing team in Xcode and run on your phone. The Google Cast SDK is pinned to official version 4.8.6 (dynamic Swift Package Manager product). It is resolved at build time, not redistributed in this ZIP.

Technical references:
- Google Cast iOS setup: https://developers.google.com/cast/docs/ios_sender
- Cast integration: https://developers.google.com/cast/docs/ios_sender/integrate
- Google Cast media support: https://developers.google.com/cast/docs/media
- XcodeGen: https://github.com/yonaskolb/XcodeGen

### Physical device acceptance checklist

- Install and open the signed app on an iPhone running iOS 16+.
- Play a known authorized MP4 and HLS stream; pause/resume and reopen.
- Check empty input, malformed ID, missing engine, unreachable URL, and retry.
- Save a favorite; reopen app, check favorite is retained; clear history.
- AirPlay to a compatible receiver, then route back to iPhone.
- Grant local-network access, connect to Chromecast, send a reachable HLS/MP4 link, confirm TV output and stop.
- With a compatible engine you control, open a real authorized Ace Stream ID; verify local playback and AirPlay/Cast separately.
- Verify app signing/refresh on the chosen sideloading method.

This is a first development version. A successful cloud compile and these device tests are required before calling the app ready for regular use.
