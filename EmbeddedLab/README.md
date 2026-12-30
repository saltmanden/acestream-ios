# RelayWave 2.0.1 Outpace Lab

**Experimental iPhone native-engine port, not a proven build.** This is a separate application with bundle identifier `app.relaywave.experimental`. Existing RelayWave files and its main-branch workflow are not overwritten. The new app uses SwiftUI, AVPlayer and a Rust static-library adapter targeting the public runtime API of Outpace v1.6.0. It does not launch a separate daemon process. The workflow compiles and links the engine into a physical iPhone app and produces an unsigned IPA only if compilation and linking succeed.

## Test your existing RelayWave today, from Windows

1. Download Outpace for your PC from https://github.com/outpace-stream/outpace-engine/releases/tag/v1.6.0 (usually the x86_64-pc-windows-msvc ZIP, or the aarch64 PC version for ARM Windows).
2. Extract it and open PowerShell in the folder containing outpace.exe.
3. Run `ipconfig` and note your active Wi-Fi/Ethernet adapter's IPv4 address. The phone and PC must share a trusted home network.
4. Replace the example address with your PC's IPv4 address, then run:

       $env:OUTPACE_BIND="192.168.1.50:6878"
       $env:OUTPACE_ENABLE_SEEDING="0"
       $env:OUTPACE_ENABLE_INBOUND="0"
       $env:OUTPACE_ENABLE_PORT_MAPPING="0"
       .\outpace.exe serve

   Keep PowerShell open. Allow inbound TCP 6878 on your trusted private/local network only. Do not select Public networks or forward the port from your router. Outpace's HTTP API is unauthenticated.
5. On Safari on the iPhone, visit `http://192.168.1.50:6878/healthz` (replace the address). Expect `ok`. If not reachable, check the address, private firewall and whether Wi-Fi isolates clients.
6. In the original RelayWave, open Settings and enter `http://192.168.1.50:6878` as the Ace Stream engine address. Paste a valid authorized 40-hex content ID or `acestream://...` link and press Play.
7. For a direct native HLS test, paste `http://192.168.1.50:6878/streams/ace/YOUR_CONTENT_ID.m3u8` (replace YOUR_CONTENT_ID with a real ID). First tune-in can take a minute or longer; peer availability, format and content authorization matter. Outpace supports public, unencrypted streams.
8. With a stream playing, try the existing AirPlay or Chromecast player controls. TV devices also need access to the PC's local address. Press Ctrl+C in PowerShell when finished.

## Install the experimental changes using GitHub Desktop (Windows)

1. Open your existing saltmanden/acestream-ios repository in GitHub Desktop, fetch the latest changes, and create a new branch named **outpace-ios** based on main.
2. Extract the supplied ZIP. Copy the two items from the archive root (`.github` and `EmbeddedLab`) into your cloned repository root. Merge the .github directory; do not delete the existing workflow or app source.
3. Commit the additions, publish/push the branch, then open the repository's Actions tab. Find "Build RelayWave 2.0 Outpace Lab". If it does not start automatically, check the branch and file locations.
4. If the run succeeds, download the **RelayWave-2.0-Outpace-Lab** artifact. It contains an unsigned IPA and matching engine/source archive. Extract the IPA, then use Sideloadly or your normal personal signing workflow to sign and install it. Do not delete the working RelayWave app.
5. If the run fails, download **RelayWave-2.0-build-diagnostics** or send the failing job's log. We need the actual Rust or Xcode error to continue; an iOS source port is not guaranteed to build on the first attempt.

The workflow checks out upstream v1.6.0, records its commit SHA, uses its lockfile as a dependency-version baseline, compiles Rust for `aarch64-apple-ios` with the iOS SDK, captures native linker flags, builds the Swift app, and saves logs even on failure. The archive is unsigned; GitHub Actions is not able to sideload it to your iPhone.

## Device test if compiling succeeds

- Use RelayWave Lab while the iPhone is unlocked, connected to Wi-Fi, and the app stays in the foreground.
- Tap Start engine. Check that the state reaches Running. If Failed, copy the exact error text.
- Paste an authorized 40-hex Ace ID or Ace link and tap Play. Allow time for discovery and buffering. Test known streams with public unencrypted content and compatible HLS codecs.
- Stop playback and stop the engine. Restart it and confirm a second stream plays.
- For video AirPlay, stop any current playback, enable AirPlay video mode, press Play, and use the video player’s AirPlay control. The optional temporary Wi-Fi relay avoids handing the receiver a loopback URL. See the 2.0.1 notes below.
- Close or backgrounding the app requests engine shutdown. This lab intentionally does not promise screen-lock/background playback, continuous peer service, or casting after backgrounding.

## Scope, safety, and source licensing

The lab binds the engine HTTP server to localhost, disables inbound peers, outbound seeding and port mapping, caps session count to one, and prefers disk cache. In 2.0.1, the optional AirPlay media-only relay binds a private Wi-Fi IPv4 address and ephemeral port. The engine control API remains loopback-only. These are intended settings; device testing is needed to evaluate memory, battery, connectivity and shutdown. It includes no Chromecast SDK. Chromecast normally requires a media URL the receiver can reach, so loopback will not work; an authenticated or narrowly scoped LAN media relay and iOS lifecycle research are a later stage.

Outpace is an independent AGPL-3.0-or-later project, not the official proprietary Ace Stream engine. The experiment is limited to streams it actually supports. Source: https://github.com/outpace-stream/outpace-engine/tree/v1.6.0 . New adapter/lab source is offered under AGPL-3.0-or-later, with source-file SPDX notices; the workflow packages the matching upstream source, its license, our adapter/app, build recipe and resolved dependency lockfile alongside the IPA. Upstream and third-party dependencies retain their respective licenses. This is not a determination that combining the engine with the proprietary Cast SDK or publicly distributing a signed IPA would be compliant. Review applicable licenses before redistribution or proprietary integration. Use only content you have permission to access.

## What has not been verified

The authoring environment is Linux without Xcode, the iOS SDK or Rust installed. The wrapper, project and workflow have been prepared from the upstream public API but have not been compiled, linked, signed or run on any iPhone. GitHub Actions is the first compile test. A successful build alone does not establish a functioning on-device P2P stream.


## 2.0.1: Experimental direct video AirPlay

This update changes only the EmbeddedLab source/config; preserve the working
GitHub Actions workflow, including the iOS upstream shutdown API patch from the
previous build. The bundle identifier, display name and signing workflow remain
unchanged. The marketing version is 2.0.1.

To install: merge the updated EmbeddedLab folder into the existing repository,
replacing the six updated files and this README. Do not delete the other files
(for example Assets.xcassets). Commit and push, then manually start **Build
RelayWave 2.0 Outpace Lab** on main. Download the IPA from the new successful run.
Sign with Sideloadly as before. Use the same Apple ID/bundle ID setting as the
existing installation to update it.

Device test:
1. Connect the iPhone and AirPlay video receiver to the same trusted Wi-Fi.
2. Open RelayWave Lab, allow local network access if requested, and start the engine.
3. Stop any existing playback, enable **AirPlay video mode**, then paste an
   authorized Ace content ID and press Play.
4. When video is playing on the phone, tap the video player's AirPlay button and
   select your TV. Do not choose the Control Center audio route or screen mirroring.
5. The status shows whether AVPlayer reports external video active and the number
   of successful HLS requests from another local IP. These values are diagnostic;
   a receiver may use another AirPlay transport, so zero requests is not conclusive.
6. Stop playback to revoke the temporary URL. Switch AirPlay video mode off to
   return to the original loopback player. Keep the app in the foreground.

The native Rust adapter serves only a selected native live HLS playlist and its
advertised TS segments, with a session-specific UUID capability, same-subnet
private Wi-Fi restriction, fixed loopback origin, no redirects/proxies,
bounded response sizes and limited concurrent upstream requests. It does not expose
Outpace's management APIs, accept a client-selected upstream URL, or open a router
port. HTTP on a local network is not encrypted; use it only on a trusted network
and stop sharing when finished. AirPlay receivers must be reachable on the same
IPv4 subnet. IPv6-only networks, isolated guest networks and routed VLANs are
intentionally unsupported. The relay rejects encrypted, origin-redirect, master
and non-native live playlists. Video and audio are not transcoded; both devices
must support the stream's codecs. If it is still audio-only, report the TV model,
external video status, receiver request count, whether video plays locally, and
any error message. There is no Chromecast or background/lock-screen service.

Local validation: the authoring environment does not have Rust, Swift or Xcode,
so this update has not been compiled or run on a device. Native bridge symbol
consistency and configuration syntax were checked; unit tests for relay URL scope
and byte ranges are included as source but have not been executed. The next GitHub
Actions build is the compile test. A successful build alone does not establish
AirPlay playback compatibility.
