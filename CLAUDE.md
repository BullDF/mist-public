# CLAUDE.md

Johnny's product decisions on Mist's features live in Drifter memory `mist-product-decisions`; rarer subsystem gotchas (engine probing, agent captures, Slack, Mail, Markdown, upstream merges) in `mist-internals`.

## What this repo is

- **Mist** is Johnny's personal macOS browser, a fork of Phi Browser (`phibrowser/phibrowser-mac`, Apache 2.0) with Phi's AI replaced by his own. Nothing is upstreamed.
- Only `main` lives on `origin` (`BullDF/mist`, private). Commit straight to it, no PRs, one summary line per message with no body.
- After an upstream sync rewrites `main`, push with `git push --force-with-lease`.
- The tree is published publicly, so never commit personal identifiers (emails, account and workspace names, Slack IDs, absolute home paths, machine names, employer details) in code, tests, docs, skills or messages. Agents get them from Drifter memory `mist-private-ids`; fixtures use `example.com`.
- Publish to `BullDF/mist-public` only when Johnny asks, as one squashed commit. First `git grep` the tree for every identifier in `mist-private-ids`, then:

```sh
git fetch git@github.com:BullDF/mist-public.git main
c=$(GIT_AUTHOR_NAME='Johnny Meng' GIT_AUTHOR_EMAIL=106421874+BullDF@users.noreply.github.com GIT_COMMITTER_NAME='Johnny Meng' GIT_COMMITTER_EMAIL=106421874+BullDF@users.noreply.github.com git commit-tree 'HEAD^{tree}' -p FETCH_HEAD -m "Update Mist to <date>")
git push git@github.com:BullDF/mist-public.git "${c}:refs/heads/main"  # braced: zsh reads $c:r as a modifier
```

- Removing a feature deletes its code, state, UI, strings, project entries and the tests that only covered it: never a flag or dead code.
- Found-but-deferred work goes into a GitHub issue on `BullDF/mist` (no `gh auth switch` needed).
- Never open anything against upstream, and never write `phibrowser/phibrowser-mac#N`: it posts a backlink on upstream's issue.
- Upstream owns `docs/`; fork guidance goes here.

## The closed framework

- Chromium is a closed prebuilt, `Frameworks/Phi Framework.framework` (gitignored). Mist can use only what `Sources/ChromiumBridge/PhiChromiumBridgeHeader.h` exports.
- What a framework ObjC method does: `otool -arch arm64 -oV` gives its class, selrefs (section `addr` + 8 × index) and imp; disassemble with `xcrun llvm-objdump --arch=arm64 -d --start-address=…`.
- The keychain item `Phi Safe Storage` encrypts cookies and site data for main, Dev and tests alike. Never delete it.
- Crash evidence: `.ips` in `~/Library/Logs/DiagnosticReports` and its `Retired/` (about a week), minidumps in the data folder's `Crashpad/pending`, logs in `Phi/PhiLogs/` (rotates within days).
- Framework frames are unsymbolicated: match crashes by frame offsets. An uncaught ObjC exception's `.ips` lacks its reason and backtrace; `/usr/bin/log show --predicate 'processID == <pid>'` has both.

## Build and install

```sh
./scripts/download_phi_framework.sh --version v2.20.1  # framework into Frameworks/
mist/scripts/install.sh --dev                    # build, replace and relaunch /Applications/Mist Dev.app
mist/scripts/install.sh --dev --seed --no-launch # copy main's settings and data into Dev
mist/scripts/install.sh                          # main /Applications/Mist.app, only when Johnny asks
```

- Preview every change in Mist Dev; agents verify live only in Dev, never main. When a task forbids launching browsers, use `--dev --no-launch` and verify statically.
- Bundle IDs, also naming the defaults domain and `~/Library/Application Support/<id>`: main `com.bulldf.mist`, Dev `com.bulldf.mist.dev`, tests `com.bulldf.mist.tests`.
- The product stays `Phi.app` with executable `Phi` (`TEST_HOST` and `Phi-Swift.h` depend on it); `install.sh` renames the installed copy.
- App code stays in `Phi.debug.dylib` behind Xcode's stub executable: keychain and privacy grants trust the stub's cdhash, so a changing executable prompts for the keychain after every install.
- Never downgrade the framework below a version Mist has run: Chromium won't open a newer profile.
- SwiftPM dependencies live only in `PackageCollection/Package.swift`.
- Main Mist's Drifter chats are its child processes, so plain `install.sh` kills them. If your `ps -o ppid=` chain reaches `/Applications/Mist.app`, leave the main install to Johnny.

## Tests

```sh
mist/scripts/test.sh -only-testing:PhiBrowserTests/SomeTestClass  # or …/testMethod; --keep-state keeps data
xcodebuild build-for-testing -project Phi.xcodeproj -scheme PhiBrowser-OpenSource -destination platform=macOS -derivedDataPath build/DerivedData-Tests MIST_BUNDLE_ID=com.bulldf.mist.tests  # compile only
```

- Run hosted XCTest only through `test.sh` (tests bundle ID, fresh data), never raw `xcodebuild test`.
- Hosted tests pop windows onto Johnny's screen: run only the classes covering the change, never the full suite unless he asks. After a full-suite run, append a row to `mist/full-suite-runs.md`.
- `PhiBrowserUITests` can't run on this Mac (macOS kills the ad-hoc runner); only compile them.
- Prefer a hostless check for pure logic: `build-scripts/test-*.sh` compile only listed files with `swiftc` (`docs/testing.md`). `*-live.sh` need `MIST_LIVE_CLAUDE=1` or `MIST_LIVE_CODEX=1`.
- Hostless scripts slice sources at `// MARK: - …` markers and build `Tests/<Name>/` harnesses that Xcode and Periphery never see. After deleting or moving code, run the non-live scripts too (`test-sidebar-media-ui.sh` needs a fixture server and the app).
- A test's `NSWindow`/`NSPanel` sets `isReleasedWhenClosed = false` before closing, or a later test crashes. Setting `contentViewController` shrinks it to the view's frame: set the content size after.
- Get UserDefaults suites from `makeTestDefaults()`: a named suite leaks its plist.
- Offscreen SwiftUI hosts have no accessibility tree: assert on model values or measured sizes.
- The test host is never active, so its windows never become key: call a view's `mouseDown(with:)` directly.
- Hosted classes run alphabetically in one process: an order-dependent failure comes from a class sorting earlier.
- `leaks` can't attach to the test host: find what outlives a test with weak-reference probes in `class func tearDown()`.
- No linter or formatter: run `git diff --check` before committing.

## What `PHI_OSS_BUILD` changes

- Mist's sources have no `PHI_OSS_BUILD` conditionals; don't add any. It stays defined so upstream code under `#if !PHI_OSS_BUILD` stays dead after a sync.
- It gates `scripts/prune_open_source_build.sh`, which strips Sparkle, Sentry, PostHog and Sentinel and fails the build if any remain. Exclude other components there.
- Mist defines neither `DEBUG` nor `NIGHTLY_BUILD`; don't reintroduce them. Upstream code under them is plain code here, in the branch Mist wants (Developer tools, previews, test hooks, `.all` logging, canary persisted names like `vault-session-canary`).
- Chromium runs sandboxed: never pass `--no-sandbox`. `ChromiumLauncher.m` passes `--phi-no-embed-extensions`.

## Mist branding

- `mist/scripts/rebrand_app.sh` (end of the prune phase) rebrands only the built app: bundle name, `Phi` → `Mist` in strings and the framework's paks, the blanked Sentry upload URL. Sources, `Frameworks/` and compatibility values (keys, identifiers, paths) stay `Phi`.
- `rebrand_app.py` compiles English catalog values into `en.lproj` and fails the build when a Swift fallback saying `Phi` has no catalog entry.
- After a framework update, `mist/scripts/rebrand_framework.py` fails on a moved or changed resource. Find it with `mist/scripts/pak.py <pak> list --find '<marker>'` (`<ntp-app>`, `phi-games-js`, `id="phi-product"`), raster logos in the scale-pack PNGs, the Crashpad URL with `strings -a`; update its ID or hash constant.
- `pak.py` needs Python's `brotli`, which no Python here has: put a shim `brotli.py` on `PYTHONPATH` whose `decompress` pipes to `/opt/homebrew/bin/brotli -d -c` and `compress` to `brotli -c`.

## Framework behavior

- `BrowserState.focusTabWithTabId`/`focuseTab` only mirror Chromium's active tab. To switch tabs, call `webContentWrapper?.setAsActiveTab()`.
- `Tab.close()` on a tab Mist still marks active sends `IDC_CLOSE_TAB`, closing Chromium's active tab: close a tab before switching away from it, never right after `setAsActiveTab()` on another.
- The wrapper's `reload`, `reloadBypassingCache` and `stopLoading` act on the window's active page whatever tab they're called on; target a tab with `Tab.reloadPage`/`Tab.stopLoadingPage`.
- `openTabWithUrl:windowId:` reuses an open tab with that URL. A new foreground tab at a chosen window's end is `routeURLIfSpaceRuleMatches`, then `openTabBypassingSpaceRouting…`.
- `addTabsToGroup` puts earlier tabs at a group's start; Mist always appends through `BrowserState.addTabsToGroupEnd`.
- A tab pinned while open keeps its strip slot but leaves `normalTabOrder`: anchor moves into a group on its members (`groupEndSyncMoves`), or Chromium ungroups the tab.
- Session restore gives tab groups new tokens but keeps titles: Drifter's folders end theirs with U+2060 (`BrowserAgentFolderState.titleMarker`).
- A tab's `custom_value` (`guidInLocalDB`) rides session restore, which skips a duplicate. A non-empty one also bounces cross-domain loads into new tabs and blocks grouping (except `phi-peek`), so it can't key an ordinary tab.
- Chromium reads unforced keys in the app's defaults domain as recommended policies (`MistChromiumAutofillPolicy`).
- Read Chromium's `History` only through a temporary copy (`BrowsingHistoryProvider`).
- `dispatchCommand:window:` gets Chromium's hosted window (`hostedChromiumWindow`), not the shell window: compare a native view's window with the window controller's `window`.
- A command the hook misses runs on the hidden page under a native page, and Chromium validates `commandDispatch:` menu items against that page: a native page answers them itself (`CommandDispatcher.nativePageZoomEnabled`).
- Chromium takes ⌘V before the responder chain on a native page: a page that pastes handles it in `performKeyEquivalent` and keeps a `paste(_:)` for Edit ▸ Paste.
- Edit ▸ Undo/Redo send `undo:`/`redo:` up the responder chain and also arrive as `commandDispatch:`. A page controller answering them hands a focused text view's to its `undoManager` (Mail's `performHistory`).
- Web views draw on the window's content surface, below every tab view: a native fill above hides the page. Only CDP device emulation scales a page; AppKit bounds scaling is ignored.

## Features

- **Sync relay:** the Cloudflare Worker `mist-sync` in `mist/sync-server/` (account in `mist-private-ids`); redeploy with `npx wrangler deploy` there.
- A new sync data kind only adds a source (like `MistBrowserDataSyncSource.swift`). A Mac whose Mist predates a kind stops syncing at its first record (`unknownKind`) until updated.
- Remote changes apply through the state layer (`SpaceManager`, `ProfileManager`, LocalStore bookmark APIs), and changes they cause are never reported back.
- The relay caps a blob at 64 KiB and a push at 500 records, Cloudflare a message at 32 MiB: larger payloads go as chunk records (the shared clipboard).
- **Apps:** Mail, Drifter and Clipboard (`Sources/MistApps/`) are native pages over placeholder `file://` pages in ordinary tabs. `Core/` stays Foundation-only for the hostless scripts.
- App URLs: `file://<app data>/MistApps/<Name>/index.html`, a chat `…/MistApps/Drifter/<UUID>.html`. `MistAppRoute.resolve` keeps recognizing legacy `MistMail/Mail.html` and `MistAgents/Chats/<UUID>.html` forever.
- Ask whether a tab shows an app with `MistApps.address(url)` or `Tab.appAddress`, never by matching paths. `isMistApp` in `mist-browser-mcp.mjs` mirrors the layout.
- Adding an app: a provider in `Apps/`, an entry in `MistApps.all`, an `openCommand` (its Apps menu tag, listed in `Shortcuts.Group.apps` with title and description cases, no default key) and its name in `test-mist-apps.sh`'s catalog guard. App names are English literals, never catalog strings.
- **Mail:** the engine is `MistMailCore` (SwiftPM, over SwiftMail pinned by revision, hence macOS 15); test it with `build-scripts/test-mist-mail.sh` (`swift test` plus GreenMail in Docker).
- Mail's page (`Sources/UserInterface/WebContent/Mail/`) and the agents' `MailAgentTools` run on `MailPageDataSource`, which has a fixture. Live probe: `LiveMailTests` with `MIST_LIVE_MAIL=1`, credentials per the live-check reference.
- Failed Mail server operations log `[MistMail] <user> on <host>: <error>` to `Phi/PhiLogs/`; SwiftMail's own logging goes to stderr, `/dev/null` when installed.
- `prune_open_source_build.sh` re-signs only the stub executable, ad hoc, with the bundle ID: `usernotificationsd` refuses the linker's `Phi` identity. Never sign the bundle: sealed resources change the signature every build.
- **Slack:** Settings ▸ Slack keeps the "Drifter" Slack app's user `xoxp`, bot `xoxb` and app `xapp` tokens in one keychain item, `Mist Slack` in main and `Mist Slack (<bundle ID>)` elsewhere.
- `mistbrowser` proxies Slack's MCP server (`https://mcp.slack.com/mcp`) unchanged as `slack_*` tools, through `SlackMCPClient` with the user token, which never reaches an engine. Never hand-build Slack tools or wire the server into each engine.
- Test Slack with `build-scripts/test-mist-slack.sh` (fakes only), never the real workspace.
- Slack splits Socket Mode events across connections: "Answer in Slack" is on by default only in main; turn it off in other builds when checking one.

## Design kit

- `Sources/MistApps/Design/` is the apps' one design language: tokens in `MistKit.swift`, SwiftUI components with AppKit counterparts. Apps draw every piece from it: a missing piece is added to the kit, never styled in an app.
- Kit components stay even while no app uses them. An app-local piece stays only while it matches the kit's tokens and states.
- The theme color is the only accent: primary action, focus, selection and progress. The rest is themed grayscale: hover `mistHoverFill`, pressed and selected `mistSelectedFill`, highlighted list rows included.
- Outlined surfaces draw `MistKit.borderWidth` (1 pt) in `mistHairline`, never a pixel hairline; pane dividers stay hairlines.
- SwiftUI pages host in `MistKitHostingView`. Animated lists publish through `MistMotion.changeList`, with rows in `.transition(.mistListRow)` and `.mistListPosition(index)`; a row updating in place never animates.
- Apps never show the macOS accent: kit fields claim the field editor through `MistFieldEditors`, and an app's own `NSTextView` calls `applyMistSelection()`. Links stay `NSColor.linkColor`.

## Drifter

- Drifter (`Sources/MistAgents/`, `UserInterface/WebContent/AgentChat/`) runs chats on Claude (`claude -p` stream-json), Codex (`codex app-server`) or Gemini (`gemini --acp`), picked by model. Pass Claude aliases (`--model opus`), never resolved IDs.
- A Mist feature reaches agents once, as `mistbrowser` tools (plus a Drifter skill if needed) for every engine: never per engine, and never by driving the native menu.
- Engine features that duplicate a Drifter mechanism stay off: subagents, peer messaging, skills, plugins, memories, hooks, schedules, cloud routines, product tools, browsers bypassing `mistbrowser`.
- Claude runs on a `--tools` allowlist (`DrifterLaunchRequest.claudeTools`), so a tool a new CLI adds stays off until listed.
- Verify a tool switch from the engine's live tool list, never the flag, which some models ignore: Claude's session JSONL (`api-request-shape` tools plus `deferred_tools_delta`), Codex's `ALL_TOOLS` from one code-mode `exec`.
- The model picker follows the engines' catalogs, never a hand-kept version list.
- Gemini runs only on an API key: never its Google login, Vertex or Antigravity (`agy`), whose terms bar third-party apps.
- A chat's cwd is Drifter's home (`DrifterHome`): `~/Personal/drifter` in main, `<app data>/MistAgents/Drifter` in Dev and tests, which never touch the real one.
- Claude gets the memory index through `autoMemoryDirectory`, Codex inside its instructions: never both. `--setting-sources ""` drops CLAUDE.md files, so Claude gets them injected (`DrifterInstructionIncludes`); Codex reads its own `AGENTS.md`.
- Background tasks: Claude keeps its native `run_in_background`, Monitor and TaskStop; Codex and Gemini get `mistbrowser`'s (`DrifterBackgroundTasks`). Every task dies with its chat.
- Chats persist in `Chats/<uuid>/chat.json`. Mist deletes a chat's files only once an empty chat is no longer shown (`AgentChatRoute.deleteEmptyChat`); never add other cleanup.
- A chat's tab and Chat panel share one draft: every composer change goes through `publishDraft`.

Transcript performance: per update, work scales with what changed.
- The transcript renders only rows within half a screen (`AgentChatTranscriptScroll`) and gets a new root only when `AgentChatTranscriptSlice` changes.
- Row heights are lazy: never measure every row synchronously in production. `finishMeasuring()` is for tests, and a test asserting an exact height calls it first.
- Row IDs can repeat: never build a row dictionary with `uniqueKeysWithValues`.
- A row's height depends only on its row value, spacing, open flag, marker and `AgentChatTranscriptViewState`: new view state joins the height key, and anything a row reads is in the slice.
- Overlays that never size a row stay out of the measurer's tree (`agentChatMeasuring`).
- A child chat's preview card is a throttled bitmap (`AgentChatMiniatureView`), never a live transcript.
- `AgentConversation.update` republishes on every streamed chunk: subscribers that do work take `removeDuplicates()`, and nothing writes a store-level published property per update.
- No `UserDefaults` write on a per-update path or in a getter: each posts `didChangeNotification` to about 25 observers.
- Composer work must not scale with the draft: scan through `MistPromptEditor.text` (`scanText`) and the cached `slashTokens`/`codeBlocks`, never `textView.string`, and write back only changed runs and spans.
- Never force a row text view's layout before it has a width (`updateCodeControls` waits); `AgentChatTextContainer.lineFragmentRect` stays bounded per call.
- `AgentChatRichText` edits only the changed tail of its storage (`NSTextStorage.apply(_:over:)`).

## Conventions

- Search with `rg` or `git grep` for identifiers, never `grep -r`: it crawls ~18 GB of `build/` and `Frameworks/`.
- UI owns presentation and never touches Chromium internals; `ChromiumBridge/` adapts the framework with no presentation logic.
- `BrowserState` is one per window and owns tabs and lifecycle; no global state container.
- Remote API calls go through `Networking/APIClient.swift`, except `MistSyncClient` and Mail's IMAP/SMTP.
- `IDC_*` IDs are hand-copied from Chromium; `scripts/check_command_ids.py` checks them. The app menu's About/Hide/Quit come from Chromium's resources.
- A dropped default shortcut goes in `Shortcuts.disabledShortcutCommands` (off Settings' list, never an unbound row), a released native key in `releasedNativeShortcutActions`, a Mist default unlike Chromium's in `productDefaultCommands`.
- A pinned row's `title` is the page title at pin time; a user's name lives only in `overrideTitle`. Writing a name into `title` freezes the live tab's title.
- New Settings panes copy General (`GeneralSectionView`, `SettingsDetailCard`).
- `phi` theme bindings key by key path, which includes the receiver's static type: binding a property through `NSButton` and a subclass makes two bindings.
- A build warning that a method "nearly matches" a protocol requirement is a bug: AppKit never calls that method.
- A block observer stays registered until `removeObserver(token)`, and leaked ones slow every later removal. Prefer a Combine sink.
- In an async function, never hand an awaited call a closure with `[weak …]` captures of locals: release builds stack-promote them. Capture strongly.
- A GCD loop that never returns wraps each iteration in `autoreleasepool` (`readAgentPipe`).
- Never start a nested modal run loop from a main-actor task or `DispatchQueue.main.async`: use `RunLoop.main.perform(inModes:)`.
- Never call `super` in a key-binding action override (`cancelOperation`, `insertNewline`) on a view, view controller or window controller: pass it on with `nextResponder?.tryToPerform(_:with:)`.
- An `NSMenuItem` subclass overrides `init(title:action:keyEquivalent:)` and doesn't trap in `init(coder:)`: `ShortcutMenuPresentation` copies menu items.
- Native tooltips never show in browser windows: use `setCustomTooltip`/`.customTooltip`.
- Pointer cursors in browser windows: set them from the hosting view itself (`.cursorUpdate` tracking areas, the arrow on exit and hide, `MistAppsWidgetHostingView`). AppKit controls in `MistKitHostingView` adopt `MistPointingHandControl`.
- A borderless `NSButton` in SwiftUI overrides `alignmentRectInsets` to zero.
- More AppKit traps (popovers, safe areas, selectable text, button state, `cursorUpdate`): `mist-internals`.

Strings:
- Follow `docs/i18n/localization-guidelines.md`: explicit key, English `value`, translator comment, and `"extractionState": "extracted_with_value"`, never `manual` (Xcode compiles a `manual` entry with a format specifier into other languages as its raw key).
- Every new or reworded string ships with all 5 languages (`de`, `fr`, `ja`, `zh-Hans`, `zh-Hant`) in `Resources/Localizable.xcstrings`, reusing existing terms.
- Reuse Chromium's translations from the framework's `Resources/<locale>.lproj/locale.pak` (`zh_CN`, `zh_TW`) via `pak.py <pak> list --find '<text>'`; where its terms differ from the catalog's, keep the catalog's.
- Add entries as text beside their siblings (a JSON re-dump breaks the formatting) and review with `git diff --diff-algorithm=patience`.
- A plural string with several arguments takes its count as `%1$d`.
- Write English as upstream would, with `Phi`; the build makes it `Mist`.
- Dropping a catalog language leaves emptied `<lang>.lproj` folders in incremental builds: delete them before installing.

## Driving the running app

- External agents connect over the agent CDP socket (`ChromiumBridge/AgentCDP/`) with `tools/phi-browser-skill/`, once Settings ▸ Advanced "Allow agents to control Mist" is on. They work in their own agent Space.
- The skill drives `PHI_BUNDLE_ID` if set, else the app it's linked into, else main Mist: set `PHI_BUNDLE_ID=com.bulldf.mist.dev` for Dev.
- Change bookmarks, pins, Spaces and URL rules through the skill's management helpers. Never edit `LocalStore.sqlite` while the app runs, nor Chromium's `Default/Bookmarks` (a mirror).
- Techniques and traps: `.claude/skills/live-check/reference.md`.

## Syncing with upstream

- Take upstream only for Chromium or security updates, a feature Johnny likes, or a fix.
- Mist takes frameworks alone, through the `framework-update` skill (last client merge: 2.14.0). A merge happens only for upstream features Johnny wants, preferably as cherry-picks; conflict rules are in `mist-internals`.
- Keep every framework zip in use as `Phi.Framework-vX.Y.Z.zip` in Johnny's Google Drive folder `Mist Frameworks`: Phi's releases could disappear, and the framework repo grants no license.
