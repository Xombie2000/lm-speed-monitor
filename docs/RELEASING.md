# Release process

The default build is ad-hoc signed and suitable for local source builds. Public downloadable releases should be signed with a Developer ID Application certificate and notarized by Apple.

## Prepare

1. Update `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`.
2. Update `CHANGELOG.md`.
3. Run `make check`.
4. Launch the app and verify live statistics, the menu bar, the floating window, copy/reset controls, reconnect, and clean shutdown.

## Developer ID signing

Replace the ad-hoc signing step in `build.sh` for the release artifact with a valid Developer ID Application identity:

```sh
codesign --force --deep --options runtime --timestamp \
  --sign "Developer ID Application: YOUR NAME (TEAMID)" \
  ".build/LM Speed Monitor.app"
```

Verify the signature before submission:

```sh
codesign --verify --deep --strict --verbose=2 ".build/LM Speed Monitor.app"
spctl --assess --type execute --verbose=2 ".build/LM Speed Monitor.app"
```

## Notarization

Create an archive, submit it using a Keychain profile configured for `notarytool`, and staple the accepted ticket:

```sh
ditto -c -k --keepParent ".build/LM Speed Monitor.app" ".build/LM-Speed-Monitor.zip"
xcrun notarytool submit ".build/LM-Speed-Monitor.zip" \
  --keychain-profile "NOTARY_PROFILE" --wait
xcrun stapler staple ".build/LM Speed Monitor.app"
```

Run the signature and Gatekeeper checks again after stapling. Never commit signing certificates, API keys, Keychain profiles, or notarization credentials.
