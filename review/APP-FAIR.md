# App Fair and private TestFlight submission

Status: draft. Publisher approval and device validation are pending.

- Proposed catalog token: `GShockSleepBridge`. Bundle ID: `org.appfair.app.GShockSleepBridge`.
- Free iOS utility. No account, advertising, tracking, paid features, hosted API or data collection by the developer.
- Catalog target: `ios-uikit`, channel: `apple-app-store`. Use a reviewed release tag and its full SHA. Use `submit: false` for the upload-only lane. Do not select automatic release.
- Keep the vendor name out of the publisher identity and graphics. Explain compatibility and independent status in the listing.
- Before signing, enable HealthKit on the publisher’s App ID and issue a new distribution profile. Configure `profile-secret` with that profile on the publisher side.
- **Before uploading to App Store Connect**, run `python3 scripts/verify-ipa.py <signed.ipa> --signed` against the exact IPA to be uploaded. Arrange this hook between signing and upload with the App Fair maintainer. The publisher’s existing upload-only lane is not evidence that the extra validation has run.
- Request a private external TestFlight group with a single email invitation. Apple reviews the first external beta. Do not distribute public links. A TestFlight build is valid for up to 90 days. App Fair’s participation in administering this beta is pending.
- Select Russia in App Store Connect for the eventual free release. Prepare publisher contact, support URL and hosted privacy URL. Keep both App Fair and Apple reviews separate from the public release decision.

Attach: [App Review notes](APP-REVIEW.md), [privacy policy](PRIVACY.md), [device test](GM-H5600-test.md), screenshots of the synthetic demo and setup, actual GM-H5600 acceptance evidence once available. Never attach raw personal sleep captures. Use source license, notices, verified lockfile and the exact release commit.
