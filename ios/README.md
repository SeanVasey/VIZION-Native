# VIZION for iPhone

Open [VIZION.xcodeproj](VIZION.xcodeproj) and run the **VIZION** scheme. The app
uses Swift 6, UIKit, SwiftUI and WebKit. It targets iPhone in portrait on iOS
26 or later. Xcode 27.3 built this version. The iOS project has no package
dependencies and requires no Node server on your Mac to run.

## Using it

- Launch the installed app and sign in with your existing VIZION account.
  The app has its own session. The website and Home Screen PWA keep theirs.
  The server library follows the account. Device-local drafts stay where they
  were written.
- Press and hold the native app icon and choose **Quick Draft** to write
  offline. The editor keeps one draft on this iPhone until you clear it.
  It uses iOS complete file protection and excludes the draft from backup.
  This scratchpad is separate from the account, so signing out leaves it in
  place. Clear it before handing the phone to someone else.
- To move a draft into the studio, open **Enhance** with an empty prompt,
  reopen Quick Draft and tap **Insert into Enhance**. Check the text and tap
  **Enhance** when ready. This keeps a separate local copy. The regular
  studio and model requests require a connection.
- In a result, use **More** for sharing and exports. Choose **Save to Files**
  in the iOS share sheet to keep a Markdown, text or JSON file.
- The App Switcher shows the current screen, including visible prompt text.
  Close sensitive content before switching apps if the preview will be visible
  to other people. The centered launch mark appears only during startup or recovery.
- Open a magic link on the same phone that requested it. If your mail client
  doesn't offer to open VIZION, copy the unused link and choose **Paste
  sign-in link** on the confirmation screen. Never send the link to anyone.

## What lives where

The reference checkout and production deployment matched
[SeanVasey/VIZION at 094db67](https://github.com/SeanVasey/VIZION/commit/094db67d6281cfa4627d2e0e5ba9228e638e1ff7)
when this target was created. On December 24, 2026 the checkout moved to
[21cc6e1](https://github.com/SeanVasey/VIZION/commit/21cc6e1cf7231ee816ed17e75e1b3a6eb71f28da),
the merge of pull request #138 (ADR-0023). Production served the same roster:
23 models from 12 developers, with Gemini 4 Carbon, Gemini 4 Neon and Gemini
Helium for Google, and MiniMax M4, Hydra 1 Flash, Sonar and GLM-5.4 added.
The Swift target needed no code change for it. This is a hybrid iOS app. The persistent web view
loads [the production studio](https://vizion-io.vercel.app/enhance) so the
screens, typography, model choices, library, settings and server actions follow
the live deployment. Later web releases can change the interface without
rebuilding the app. The Swift app owns the launch and recovery views, Quick
Draft, lifecycle, haptics, exports and browser authentication.
The web view handles its own safe areas and keyboard. No provider keys or
Supabase admin credentials belong in the iOS target.

Google and GitHub use ASWebAuthenticationSession. The app passes the existing
Supabase PKCE challenge to the system session, validates the returned URL and
sends only the authorization code back to the normal HTTPS callback in the
originating WebKit store. The same native return address is requested for
email links. The Supabase allowlist contains the exact entry
`ai.vasey.vizion://auth/callback`. Keep the existing web callbacks and Site URL.
Test sign-in again if Supabase changes its authorization query or email
template. The app strips an empty trailing hash or an empty Supabase fragment
marker before validating the code. Duplicate codes, credentials in a fragment
and untrusted endpoints are rejected. Never record sign-in URLs in logs.

## Building and signing

1. For a simulator, choose an iPhone destination and Run. The default target
   opens the real sign-in screen.
2. For a device, sign in under **Xcode → Settings → Apple Accounts**. Select
   the development team under **Signing & Capabilities**, or put
   `DEVELOPMENT_TEAM = YOUR_TEAM_ID` in the ignored file `ios/Local.xcconfig`.
   The bundle ID is `ai.vasey.vizion`. Keep automatic signing enabled.
3. Select the paired iPhone with Developer Mode enabled. Unlock it and Run.
   Development installs require renewed signing when their provisioning
   profile expires. This is a local build. No TestFlight or App Store upload
   is part of these steps.

To regenerate the native icon and launch images from the original repository,
run `node scripts/generate-icons.mjs --ios-only` at its root after `npm ci`.
The included catalog is sufficient for Xcode. Light uses a solid charcoal mark
on Laser. Dark uses the same geometry in Laser with a transparent background
so iOS supplies its own dark surface. Neither asset has a stroke or corner mask.

## Reproducing the checks

**Product → Test** runs the native unit suite without a production sign-in.
The two extra integration tests are opt-in and use ephemeral simulator web
views. They require the parent checkout with the updated local auth stub.
Use a fresh local test checkout without
production environment variables. Install the lockfile with Node 22 and
`npm ci`. Start these processes from the repository root in separate terminals.

```sh
node tests/e2e/support/supabase-stub.mjs
```

```sh
export NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:54321
export NEXT_PUBLIC_SUPABASE_ANON_KEY=e2e-stub-anon-key
export VIZION_HTTP_ORIGIN=1
npm run build && npm run start -- -H 127.0.0.1 -p 3100
```

Then run the simulator suite. Substitute the name or ID of an installed
simulator if necessary.

```sh
xcodebuild -project ios/VIZION.xcodeproj -scheme VIZION -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max,OS=27.0' \
  -parallel-testing-enabled NO 'OTHER_SWIFT_FLAGS=$(inherited) -DVIZION_FIXTURE' test
```

The Google test drives the real sign-in button. A local browser stand-in receives
a 302 from the stub with an empty trailing hash. The Next.js route exchanges
the single-use code with the original WebKit verifier. This leaves the real
Google consent screen and iOS authentication session for a phone test.

The studio test checks the local Supabase origin before using the fixture. It exercises
password login, safe areas, all six modes, draft insertion and conflict handling,
an example streamed response, Original and Edit, the library, settings and a
Markdown handoff to the system share sheet. It checks the background and
foreground scene callbacks with a prompt visible and records WebKit screenshots.
It never chooses a recipient. The simulator may report a missing default share
target for Markdown. Verify a completed Save to Files on the phone.

On hardware, check sign-in and reopening, canceling provider sign-in, theme
and keyboard changes, the slider at both edges, attaching media, an enhancement,
saving and reopening a library version, sharing, and offline Quick Draft.
Keep a distinction between test fixture results and real provider calls.

## Local build 5 verification

On December 29, 2026 build 5 was installed over build 4 on the paired iPhone 18
Pro Max (iOS 27.4 beta). The assets are unchanged. Reinstalling build 4 over
itself had left the Dark icon as a blank placeholder; the new build number
cleared it, and the owner confirmed Light and Dark. Raise
`CURRENT_PROJECT_VERSION` before each device install.

## Local build 4 verification

On December 23, 2026 the paired iPhone 18 Pro Max reported 0.3.0 build 4
installed. The development signature verified and CoreDevice launched it.
The App Switcher uses the normal iOS preview in both appearances. Reopen
VIZION and switch away again to refresh a snapshot captured by an earlier build.

The owner confirmed magic-link sign-in on build 1 and the solid Laser glyph
over the native Dark background on build 3. Both icon renditions in the
compiled build 4 catalog have the same digests as build 3. The simulator
passed 23 tests, including the local Google handoff and the scene lifecycle
check. The two earlier Google attempts reached the provider callback without
a session exchange. The production logs do not establish the exact URL the
phone received. Confirm Google sign-in on the phone at the next login.

The local web checks passed lint, type checking, formatting, 1,408 unit
tests, 97 Playwright tests across Chromium and WebKit (7 skipped), and a
production build. No deployment was made.

## Local build 1 verification

On December 23, 2026, Xcode 27.3 signed the Release target. The signature
verified and the paired iPhone 18 Pro Max on iOS 27.4 reported VIZION 0.3.0
build 1 installed. CoreDevice launched the process and a subsequent process
check found it running. Plan to rebuild before October 14, 2027, the development
certificate expiry. The profile expires December 24, 2027 UTC.

The iOS 27.0 simulator passed 21 Swift tests including the local integration
test. The parent web checkout passed lint, type checking, 1,406 unit tests,
97 browser checks across Chromium and WebKit (7 skipped), and a production
build. The simulator also displayed the live sign-in gate. Production account
access, live model requests, media capture, real library writes, completed file
sharing and the physical screen appearance were outside that simulator run.
