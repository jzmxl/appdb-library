# App Shelf: design

**Why:** see your own appdb personal library in one place and install from it on the iPhone, without going through the website.

**Must do:** sign in once with an appdb link code; list the whole library; show what is new since it was installed; install with live progress; show appdb's real reason when it refuses.
**Not now:** appdb's public catalogue, uploading, deleting, installation tweaks.
**Must never:** put a login, certificate or library detail in this public repo, in a web address, or in a log.

**Constraints:** iOS 16 or later. Unsigned .ipa from GitHub Actions. appdb API v1.7 only (v1.6 is switched off). iOS always shows its own Install prompt, once per app. iOS does not let an app see what else is installed.

**Look (chosen: a mix of all three concepts):** midnight background. Progress card and "New since you installed" on top (C), then the whole library as a shelf (A) or a detailed list (B), switched by a button and remembered. Tapping an app opens a details sheet with a large Install button.

**Approaches**
- Native app talking straight to appdb (picked): nothing to host, login stays on the phone.
- Web page: cannot keep the login safely, and browsers may block the calls.
- Reuse the open-source n3d1117/appdb client: it targets v1.6, which appdb has turned off, and is far larger than needed.

**How an install works** (same steps as appdb.to itself): `install` with type `universal`, the IPA id and its ticket -> `get_status` with `since_uuid` until `ok` with `params.manifest_uri`, or `failed` -> open `itms-services://` -> keep asking until `params.is_installation_finished`.

**"Installed" rule:** the newest of (this app's own record, appdb's installation history). An app can be marked as removed by hand.

## Version 2 (29 December 2026)

Asked for: install .ipa files from the phone's Files, and as many useful features as fit.

- **Files:** pick or "Open in App Shelf" -> read name, icon, version and iOS needed on the phone -> `add_ipa` with a made-up 40-letter job -> `get_ipa_analyze_jobs` until finished -> normal install.
- **Links:** appdb fetches the .ipa. **GitHub:** the phone downloads the release, then sends it like a file. App Shelf updates itself this way.
- **Library:** update all, select, pin, hide, note, delete, older uploads, storage, activity, install options.
- **App:** Face ID, notifications, colours, backup, Home Screen icon actions.
- **Left out on purpose:** appdb's public catalogue, its game cheat option and its option to hide sideloading from apps. Widgets need a second signed part, which often breaks when appdb re-signs.

## Version 2.1 (29 December 2026)

- **Order:** real libraries come without dates, but newest first. `Build.place` keeps appdb's order, and "Newest" uses only that. An older or unknown build is never offered as an update.
- **File picker:** on a re-signed app, Open did nothing. `Signing.fixPicker` gives the picker the ID the app was really signed with, and the picker is asked for a copy. `PickerTest` goes through the real picker.
- **Without the picker:** App Shelf's own folder in Files, and pasting a copied .ipa.

## Version 3 (29 December 2026)

Renamed App Installer with an original progress ring icon. The app ID and this repo keep their old names, so it updates in place.

- **Progress:** `Track` times each step (download, upload, check, sign, install). Percentages are weighted by how long each step usually takes (`Guess`, learned from this phone's own log). iOS gives no progress for the last step, so that part is an estimate and says so.
- **Statistics:** appdb's history plus this phone's log, matched by appdb's history id so nothing counts twice.
- **Zips:** `Zip.extract` streams big files to disk and checks each checksum. Only the last part of a name is used.
- **Clean-up:** off by default, never deletes the build that is installed.
