# App Installer

An iPhone app that shows your own appdb personal library and installs apps from it. Not made by or connected with appdb.

- `Kit/` talks to appdb and works out what is new. Plain Swift, tested with `swift test`.
- `App/` is the iPhone app. iOS 16 or later.

Your login is kept in the iPhone's Keychain. Nothing personal is in this repo.

Every push to `main` builds an unsigned `AppInstaller.ipa` and puts it under Releases. Sign it with your own certificate to install it.
