# Open Headunit for the Carlinkit CPC200-CCPA

Unofficial test build of [Open Headunit](https://github.com/andreknieriem/open-headunit) 4.2.3 that asks the CPC200-CCPA dongle to offer wireless Android Auto.

**[Download the APK](../../releases/latest/download/open-headunit-ccpa.apk)**

The dongle messages were checked against a real CPC200-CCPA (firmware 2025.02.25.1521CAY) from a PC: Android Auto video and audio arrived from a Samsung phone. Not yet confirmed on a head unit.

## Install
1. Install the APK, for example from a USB drive. It shows up as **OHU CCPA** and installs next to the official Open Headunit.
2. Force stop AutoKit and any other Open Headunit: only one app can use the dongle.
3. Open OHU CCPA once with the dongle unplugged.
4. In Settings, under **Dongle and phone**, set **Phone type** to Android Auto & Apple CarPlay. **Use the wireless dongle** must be on; it is by default. Under **USB and Wi-Fi**, set **Connection mode** to USB.
5. Plug in the dongle, then pair the phone with its **AutoKit** Bluetooth name. The phone needs Wireless Android Auto on.

The app sets the dongle's Wi-Fi to channel 36 (5 GHz). On 2.4 GHz the phone paired but Android Auto never started.

If the phone does not connect, the waiting screen lists each step the dongle reports. The last line shows where it stopped.

To change phones without unplugging the dongle, tap **Choose phone** on the home screen or the waiting screen. It lists the phones the dongle knows. Switching has been tried in a car. The same list has **Pair a new phone** and **Forget a phone**, which have not.

**Disconnect**, in that list, sends the phone away and leaves the dongle plugged in. The phone stays off, even if it tries to come back by itself, until you tap **Connect again**, pick or pair a phone, or the dongle has been without power for more than 30 seconds. Not yet tried in a car.

The home screen shows the connected phone's name and the logo of what it runs, Android Auto or CarPlay. The name is the phone's own Bluetooth name, which can be its owner's; it stays on the screen and is not written to the app's logs.

On the home screen, one quick swipe down opens the notifications. As the home app, its side bar holds up to three of your own apps: tap **Add app**, and press and hold one to change or remove it.

In Settings > Appearance, **"Add app" buttons on the home screen** hides the empty buttons and keeps your apps, and **Boxes behind the home screen apps** makes the boxes around your apps see-through or removes them. **Panel opacity**, under Customization, does the same for the whole home screen.

Keep **Head unit microphone** on in Settings > Sound > Microphone Settings: with the dongle, Android Auto does not appear to use the phone's own microphone. If the assistant does not hear you, **Last recording** on that page shows how loud the unit's microphone heard you and for how long. A few percent means it barely hears you; set **Microphone boost** to 4 times and **Microphone Input Source** to Default.

In calls, the microphone is sent at the rate the dongle asks for (8 kHz with Android Auto). If callers do not hear you, check that the phone does not route calls to the unit's own Bluetooth.

If you drive on the right-hand side of the car, turn on **Right-hand drive** in Settings, then replug the dongle.

**Check for updates** in Settings downloads the newest build from this page and opens Android's installer.

If the phone is quieter than the radio, raise **Media** in Settings > Sound > **Loudness of phone sound**.

## If it closes by itself
Copy `Android/data/com.andrerinas.headunitrevived.ccpa/files/crash-log.txt` off the unit with a file manager. It records starts, screens, free memory and crashes, plus the app's own recent log lines, so read it before sharing.

## Report a problem
**Report a problem**, in Settings under Info, shows a code to scan with your phone. It opens a filled-in issue here for you to complete and send. Issues are public. The report holds the app version, the unit's model and where the app last crashed, but no logs or phone names.

This build is for 32-bit ARM units (armeabi-v7a) only.

## Source
Upstream commit `dd8e61c35234540858d68d0801ea8a129007ff7c` plus the patch at the end of `build-ccpa-android-auto.sh`. Running that script fetches the source, applies the patch and builds the APK (Java 17+ and the Android SDK needed).

Licensed under AGPL-3.0, like upstream. See `LICENSE`.
