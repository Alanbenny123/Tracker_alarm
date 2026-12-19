# All in One Destination Alarm privacy policy

Last updated: 20 December 2026

All in One Destination Alarm uses your location to show your position, find nearby destinations, and ring alarms when you approach a destination. With an alarm active, the app accesses location while it is in the background or your screen is locked. It runs an Android foreground service and displays a persistent monitoring notification. You can stop an alarm in the app or from its notification, and you can revoke location access in Android settings.

## Information kept on your device

The app stores active destination alarms, selected destinations, saved places, settings, up to 100 recent trip records, and any offline map regions you download on your device. This includes destination names and coordinates, alert radii, repeat days, and alarm status. The app has no account or developer-operated server. Android cloud backup and device-transfer extraction are disabled for this app. You can delete saved places, trip history, and damaged recovery copies in Settings, and downloaded regions in Offline maps; ending an alarm removes it from active monitoring. Uninstalling the app removes its local data, subject to copies made by your device or by an older app version.

## Google services

The standard 2D map uses Google Maps SDK for Android. Place-name searches and nearby bus, metro, and railway searches use Google Places SDK for Android. Google receives map requests, search text, and the searched area's coordinates; Google may also receive technical information such as your IP address and device data needed to provide these services. Maps and search require an internet connection. An alarm already set for a destination checks its saved coordinates using Android location and can work without map tiles or internet access. Google processes data under the [Google Privacy Policy](https://policies.google.com/privacy) and [Google Terms of Service](https://policies.google.com/terms).

If you share a Google Maps link to the app, it connects to Google to resolve a shortened link. If the normal connection fails, Google Public DNS over HTTPS may receive the short-link hostname to help resolve it. The app does not send your saved alarm list or trip history to a developer-operated server.

## Offline maps

You can download offline map regions. The app then connects to the offline map catalog and the pack files, which are currently hosted on GitHub (`raw.githubusercontent.com` and GitHub release downloads). GitHub receives your IP address and the details of each request, including the region you choose, and processes them under the [GitHub General Privacy Statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement). If you add a pack from a link you type yourself, the app connects to the site that link names instead. Packs contain OpenStreetMap data. The app compares each download with a SHA-256 checksum from the catalog and deletes it if it does not match. Searches made against an installed region use only the files on your device. You can delete a region in Offline maps at any time.

## Notifications and sound

The app uses notifications, vibration, alarm audio, and lock-screen alarm access to alert you. Android may restrict any of these permissions or background activity. You can change them in Android settings.

## Ads and changes

This version does not display ads or use an advertising SDK. If ads or analytics are added, this policy and the Google Play Data safety declaration must be updated before that version is released.

## Contact

For privacy questions or deletion help, open an issue at [the All in One Destination Alarm project](https://github.com/Alanbenny123/Tracker_alarm/issues). You can also delete the app's local data through Settings or Android's app storage controls.
