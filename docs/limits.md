# Apple limits

- **No health data in iCloud.** App Review guideline 5.1.3 does not allow an app to store personal health information in iCloud. In a notes folder inside iCloud Drive the app copies nothing from Health into notes, and the Mac link refuses the folder. Calendar, reminders and saving a weight from a note to Apple Health still work there.
- **Other synced folders are not detected.** The app recognises iCloud Drive only. A folder synced by another service looks like a local folder.
- **No sync while the phone is locked.** The Health store and the app's own files are protected when the device locks. An automation that runs on a locked phone syncs nothing and says so.
- **No continuous background sync.** iOS does not let an app sync all the time. A sync runs in the app or from a Shortcuts action.
- **A refused permission looks like no data.** HealthKit does not tell an app that reading was denied. The app says so on the screen, and the first write from a note to Health always needs manual approval.
- **The permission sheet is shown once per type.** An answer already given is changed in the Health app, under Sharing > Apps.
- **Limited history.** Recent iOS versions let a person share only recent data. Days before that limit are skipped, not treated as empty.
- **Some values need hardware.** Sleep, resting heart rate and HRV stay empty without a watch or another device that records them.
- **A note that is not downloaded is unavailable.** The app reports it and does not treat it as empty.
- **The Mac tool is unsigned.** The macOS firewall blocks incoming connections to it until you allow it, again after each rebuild.
- HealthKit needs a paid Apple developer team to run on a real device.
