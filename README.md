# Open Headunit for the Carlinkit CPC200-CCPA

Unofficial test build of [Open Headunit](https://github.com/andreknieriem/open-headunit) 4.2.3 that asks the CPC200-CCPA dongle to offer wireless Android Auto.

**[Download the APK](../../releases/latest/download/open-headunit-ccpa.apk)**

Not yet tried on a real dongle or head unit.

## Install
1. Uninstall any other Open Headunit first (this one is signed differently).
2. Install the APK, for example from a USB drive.
3. Force stop AutoKit.
4. Set Platform to **Both** and turn on **CarPlay > USB CarPlay Box**.
5. Pair the phone again.

## If it closes by itself
Copy `Android/data/com.andrerinas.headunitrevived/files/crash-log.txt` off the unit with a file manager. It records starts, screens, free memory and crashes, plus the app's own recent log lines, so read it before sharing.

This build is for 32-bit ARM units (armeabi-v7a) only.

## Source
Upstream commit `dd8e61c35234540858d68d0801ea8a129007ff7c` plus the patch at the end of `build-ccpa-android-auto.sh`. Running that script fetches the source, applies the patch and builds the APK (Java 17+ and the Android SDK needed).

Licensed under AGPL-3.0, like upstream. See `LICENSE`.
