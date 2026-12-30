# gchat-native

Native macOS wrapper for Google Chat

> Unofficial app. Not affiliated with or endorsed by Google. Google Chat is a
> trademark of Google LLC.

## Status

Early version. Expect rough edges.

- Google Chat runs in its own window, and you stay signed in between launches.
- Messages appear as macOS notifications while the app is running, even when
  its window is closed. Clicking a notification opens the
  conversation.
- You can choose to be notified only about important notices, see below.
- The Dock icon shows a dot when Google Chat shows one on its page icon. Google
  Chat does not do that for every unread message.
- When Google ends the session, a notification and a dot on the Dock icon tell
  you to sign in again. It can take a few minutes until the app notices.
- The app can open when you log in to your Mac, see below.
- Without a connection, the app keeps trying to load Google Chat.
- After you send a message, the app keeps it in view. Google Chat can hide it in WebKit.
- The app uses one Google account at a time.

The app shows Google Chat in the system web view and identifies itself as
Safari, because Google can refuse sign-in from embedded web views. Google may
change this at any time. Signing in with a passkey or security key is not
supported.

## Install

Download the DMG from the
[latest release](https://github.com/jpansy/gchat-native/releases/latest), open it
and drag gchat-native to the Applications folder. It needs macOS 14 or later and
runs on Apple Silicon and Intel. The app can update itself.

## Choose what to be notified about

**gchat-native > Notify About** has two choices:

- **All Messages**: every message that Google Chat reports, and notices from the app.
- **Important Notices Only**: only notices from the app, such as when Google has signed you
  out. The dot on the Dock icon still shows unread messages.

Google Chat plays the sound for a message itself, so you still hear it with **Important
Notices Only**. To turn it off, use the notification settings of Google Chat.

Leave banners for gchat-native turned on in System Settings under **Notifications**.
Otherwise macOS hides the important notices too.

## Open at login

Choose **gchat-native > Open at Login** to get notifications without opening the app
yourself. After a login, the app loads Google Chat but keeps its window closed. Click
the Dock icon or a notification to open it. If macOS asks for your approval, the app
opens the right page in System Settings.

If you are no longer signed in to Google at that point, a notification tells you,
unless you signed out in the app. The app looks for updates only after you have
opened its window.

## Build

You need Xcode 16 or later.

Open `gchat-native.xcodeproj` in Xcode and run the `gchat-native` scheme, or use
the command line:

```bash
xcodebuild -project gchat-native.xcodeproj -scheme gchat-native -configuration Release -derivedDataPath build build
```

The app is then at `build/Build/Products/Release/gchat-native.app`. Local builds
are signed ad hoc, so no Apple developer account is needed.

Run the tests:

```bash
xcodebuild -project gchat-native.xcodeproj -scheme gchat-native -derivedDataPath build test
```

Some tests start the whole app with a simulated Google Chat page from `SimulatedChat`. They
need no network connection and no account, and open windows for a moment. They cannot
notice when Google changes the real page. Then `SimulatedChat` has to be adapted too.

On a Mac, one more command checks what these tests cannot: whether macOS really lists the
notifications, shows the dot on the Dock icon, keeps the sign-in after a restart, and
starts the app without a window at login.

```bash
scripts/check-on-mac.sh
```

It builds a separate app, `gchat-native Check`, with its own data, so it does not touch an
installed gchat-native. It takes about a minute, opens windows for a moment and loads
Google's sign-in page without typing anything. Allow its notifications the first time.
Every check ends as passed, failed or not run, and the command fails unless all passed.

GitHub runs the tests, an unsigned release build and a search for secrets on every pull
request. The release build also fails if it contains any code of the simulated page or
the check version. All three must pass before a change is merged.

The app icon is drawn by a script. To change it, edit the script and run:

```bash
swift scripts/generate-app-icon.swift
```

## Release

`scripts/release.sh` builds a universal DMG in `build/dist`, signs it with a
Developer ID certificate and has Apple notarize it. The comment at the top of the
script lists what it needs. To try it without an Apple developer account:

```bash
scripts/release.sh --unsigned
```

Updates are delivered through [Sparkle](https://sparkle-project.org). For each
release, raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the project,
because Sparkle compares the latter. After `scripts/release.sh`, run
`scripts/appcast.sh` to add the DMG to the signed update list. Neither script
uploads anything.

The updates are signed with a private key that stays in the maintainer's
keychain, under the account `gchat-native`. Its public key is `SUPublicEDKey` in
`Config/Info.plist`. Forks need their own key and feed address.

## Links

Links to other websites, Google Docs, Meet and attachments open in the default
browser, and email addresses in the default mail app. Links to Google Chat
conversations and all sign-in pages stay in the app. Other link types are ignored.

## Things

Select text in a message and choose **Edit > Add Selection to Things** (⇧⌘T) or the
same command in the context menu. The Quick Entry window of
[Things](https://culturedcode.com/things/) opens with the space, the sender and the
start of the text as the title. The notes contain the text and a link to the
message. Nothing is saved until you confirm it there.

## Troubleshooting notifications

Choose **Help > Send Test Notification**. If nothing appears, allow
notifications for gchat-native in System Settings and choose an alert style other than
**None** there. If the test works but
messages do not, check that **gchat-native > Notify About** is set to **All Messages**.
Then click **Settings** at the top right of Google Chat and turn on
**Allow chat notifications**. The chat window also shows a hint about both, until
you dismiss it.

The app logs when Google Chat uses the notification APIs, without any content:

```bash
log stream --level debug --predicate 'subsystem == "io.github.jpansy.gchat-native"'
```

## Counts for testing

To judge a version by its real use, the app can count per day how many messages it passed
to macOS, how its sign-in checks ended, how often it reported a lost session, how it
started at login, and how often Google Chat showed an icon that the app does not know.
This is off unless you turn it on for your Mac:

```bash
defaults write io.github.jpansy.gchat-native KeepsUsageCounts -bool true
```

The counts contain only numbers, dates and the version of the app. They stay on your Mac,
and the app deletes them after 60 days. This command prints them from a day on. What did
not occur appears as "not seen". If starts at login are "not seen" although the app opens
at login, it did not recognize them as such.

```bash
scripts/usage-report.sh 2026-12-31
```

To turn the counts off, delete the setting. The app removes what it has counted at its
next start.

```bash
defaults delete io.github.jpansy.gchat-native KeepsUsageCounts
```

## License

[MIT](LICENSE). The app includes Sparkle, see
[its license](GChatNative/Licenses/Sparkle.txt).
