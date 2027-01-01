#!/usr/bin/env bash
# Builds Open Headunit with wireless Android Auto support for the Carlinkit CPC200-CCPA.
# Source: https://github.com/andreknieriem/open-headunit (AGPL-3.0), commit dd8e61c35234540858d68d0801ea8a129007ff7c
set -euo pipefail
SHA=dd8e61c35234540858d68d0801ea8a129007ff7c
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
DIR="${1:-$PWD/open-headunit-ccpa-4.2.3}"

for t in git java; do command -v $t >/dev/null || { echo "Missing: $t. On Ubuntu: sudo apt install git openjdk-17-jdk"; exit 1; }; done
JV=$(java -version 2>&1 | sed -n 's/.*version "\([0-9]*\).*/\1/p' | head -1)
[ "${JV:-0}" -ge 17 ] || { echo "Java 17 or newer is needed, found ${JV:-none}. On Ubuntu: sudo apt install openjdk-17-jdk"; exit 1; }

if [ ! -d "$DIR/.git" ]; then
  git init -q "$DIR"
  git -C "$DIR" remote add origin https://github.com/andreknieriem/open-headunit
fi
cd "$DIR"
if [ ! -f .git/ccpa-applied ]; then
  echo "Getting the source..."
  git fetch -q --depth 1 origin "$SHA"
  git checkout -q "$SHA"
  sed '1,/^__PATCH__$/d' "$SELF" > .git/ccpa.patch
  git apply --check .git/ccpa.patch
  git apply .git/ccpa.patch
  touch .git/ccpa-applied
  echo "Change applied."
fi

SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
for d in "$HOME/Android/Sdk" /usr/lib/android-sdk; do [ -n "$SDK" ] || { [ -d "$d" ] && SDK="$d"; }; done
if [ -z "$SDK" ] || [ ! -d "$SDK" ]; then
  echo "Android SDK not found. Install Android Studio, open it once so it downloads the SDK, then run this again."
  exit 1
fi
export ANDROID_HOME="$SDK"
echo "Building with the SDK in $SDK. The first build downloads a lot and can take a while..."
chmod +x gradlew
./gradlew :app:assembleGithubRelease --no-daemon
echo
echo "Done. Copy this file to the head unit:"
find "$PWD/app/build/outputs/apk/github/release" -name '*.apk'
exit 0
__PATCH__
diff --git a/app/build.gradle.kts b/app/build.gradle.kts
index 68a31d6..6fa7618 100644
--- a/app/build.gradle.kts
+++ b/app/build.gradle.kts
@@ -93,11 +93,11 @@ android {
         // installs, testers) and existing users just get a normal update. Only the display name
         // changed to Open Headunit. The code package and namespace stay openheadunit, so the
         // applicationId deliberately differs from the namespace, like com.google.talk for Hangouts.
-        applicationId = "com.andrerinas.headunitrevived"
+        applicationId = "com.andrerinas.headunitrevived.ccpa"
         minSdk = 16
         targetSdk = 36
-        versionCode = 134
-        versionName = "4.2.3"
+        versionCode = 156
+        versionName = "4.2.3-ccpa23"
         setProperty("archivesBaseName", "${applicationId}_${versionName}")
         testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
         multiDexEnabled = true
@@ -190,7 +190,11 @@ android {
             val relConfig = signingConfigs.getByName("release")
             if (relConfig.storeFile != null && relConfig.storeFile!!.exists()) {
                 signingConfig = relConfig
+            } else {
+                // Same key as the debug build, so it installs over it.
+                signingConfig = signingConfigs.getByName("debug")
             }
+            ndk { abiFilters += (project.findProperty("abi") as? String ?: "armeabi-v7a") }
         }
 
         getByName("debug") {
diff --git a/app/proguard-project.txt b/app/proguard-project.txt
index ea1aac7..d79ef73 100644
--- a/app/proguard-project.txt
+++ b/app/proguard-project.txt
@@ -55,3 +55,6 @@
 
 # Instantiated by Shizuku in a separate process using its class name and public constructor.
 -keep class com.andrerinas.openheadunit.connection.wifi.scan.WifiScanUserService { *; }
+
+# Readable stacks in crash-log.txt; there is no mapping file on the unit.
+-dontobfuscate
diff --git a/app/src/github/AndroidManifest.xml b/app/src/github/AndroidManifest.xml
index 5663810..d638515 100644
--- a/app/src/github/AndroidManifest.xml
+++ b/app/src/github/AndroidManifest.xml
@@ -6,6 +6,9 @@
          ask for it: the user picks "Allow all the time" under the app's location permission. -->
     <uses-permission android:name="android.permission.ACCESS_BACKGROUND_LOCATION" />
 
+    <!-- "Check for updates" downloads the new APK and opens Android's installer, which still asks. -->
+    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />
+
     <application>
         <service
             android:name=".aap.DummyVpnService"
diff --git a/app/src/main/AndroidManifest.xml b/app/src/main/AndroidManifest.xml
index 759e4de..7102a96 100644
--- a/app/src/main/AndroidManifest.xml
+++ b/app/src/main/AndroidManifest.xml
@@ -61,10 +61,12 @@
         android:required="false" />
 
     <permission
-        android:name="com.andrerinas.headunitrevived.permission.NAVIGATION_UPDATE"
+        android:name="com.andrerinas.headunitrevived.ccpa.permission.NAVIGATION_UPDATE"
         android:protectionLevel="signature" />
 
     <uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />
+    <!-- One swipe down on the home screen opens the notifications (HomeShadeSwipe). -->
+    <uses-permission android:name="android.permission.EXPAND_STATUS_BAR" />
     <uses-permission android:name="android.permission.CHANGE_WIFI_STATE" />
     <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
     <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
diff --git a/app/src/main/java/com/andrerinas/openheadunit/App.kt b/app/src/main/java/com/andrerinas/openheadunit/App.kt
index 86e3635..8e4ea1d 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/App.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/App.kt
@@ -41,6 +41,7 @@ class App : Application(), Application.ActivityLifecycleCallbacks {
     override fun attachBaseContext(base: Context?) {
         super.attachBaseContext(base)
         MultiDex.install(this)
+        com.andrerinas.openheadunit.utils.CrashLog.install(this)
     }
 
     override fun onCreate() {
@@ -194,7 +195,14 @@ class App : Application(), Application.ActivityLifecycleCallbacks {
         }
     }
 
-    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
+    override fun onTrimMemory(level: Int) {
+        super.onTrimMemory(level)
+        com.andrerinas.openheadunit.utils.CrashLog.note(this, "TRIM $level")
+    }
+
+    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
+        com.andrerinas.openheadunit.utils.CrashLog.note(this, "SCREEN ${activity.javaClass.simpleName}")
+    }
     override fun onActivityStarted(activity: Activity) {
         startedActivityCount++
         if (startedActivityCount == 1) {
diff --git a/app/src/main/java/com/andrerinas/openheadunit/aap/AapService.kt b/app/src/main/java/com/andrerinas/openheadunit/aap/AapService.kt
index 1fd5a00..8096539 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/aap/AapService.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/aap/AapService.kt
@@ -117,6 +117,7 @@ import com.andrerinas.openheadunit.location.GpsLocationService
 import com.andrerinas.openheadunit.utils.LocaleHelper
 import com.andrerinas.openheadunit.utils.LogExporter
 import com.andrerinas.openheadunit.utils.NightModeManager
+import kotlinx.coroutines.delay
 import kotlinx.coroutines.*
 import kotlinx.coroutines.flow.MutableStateFlow
 import kotlinx.coroutines.flow.combine
@@ -234,7 +235,7 @@ class AapService : Service() {
             serviceScope,
             VideoDecoderBoxSink(app.videoDecoder),
             AudioDecoderBoxSink(app.audioDecoder, app.settings, com.andrerinas.openheadunit.connection.carplaybox.AndroidBoxAudioFocus(this)),
-            MicRecorderBoxMic(MicRecorder(this)),
+            MicRecorderBoxMic(MicRecorder(this, readBytes = com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxMessages.MIC_PACKET_BYTES)),
             aaSessionLive = {
                 commManager.isConnected || commManager.connectionState.value is CommManager.ConnectionState.Connecting
             },
@@ -250,9 +251,19 @@ class AapService : Service() {
                     preset = com.andrerinas.openheadunit.utils.CarPlayScreenSize.preset(this@AapService, app.settings),
                 )
             },
+            androidAuto = { app.settings.showsAndroidAuto() },
+            pickedBtName = { app.settings.carPlayBoxBtName },
+            useOwnMic = { app.settings.useHeadUnitMicrophone },
+            rightHandDrive = { app.settings.rightHandDrive },
         ).also {
             watchCarModeSource(it.state)
             watchCarPlayBoxRaises(it)
+            serviceScope.launch {
+                it.shownPhone.collect { phone -> boxPhone.value = phone }
+            }
+            serviceScope.launch {
+                it.state.combine(it.phoneOff, CarPlayBoxPolicy::homeStatus).collect { status -> boxHomeStatus.value = status }
+            }
             commManager.boxKeys = it
         }
     }
@@ -265,12 +276,26 @@ class AapService : Service() {
             box.screenRaises.collect { raises ->
                 if (raises != raisedAt) {
                     raisedAt = raises
-                    if (box.isLive) raiseCarPlayBox()
+                    if (box.isLive) raiseCarPlayBoxAfterPrompt()
                 }
             }
         }
     }
 
+    /**
+     * [raiseCarPlayBox], but first lets a system prompt over our screen (USB access, Bluetooth
+     * pairing) be answered. It waits a while, never refuses: the box ends a session that gets no
+     * screen in 16 s, and the prompt that let the box in may still be closing.
+     */
+    fun raiseCarPlayBoxAfterPrompt() {
+        serviceScope.launch(Dispatchers.Main) {
+            val until = SystemClock.elapsedRealtime() + PROMPT_WAIT_MS
+            if (ProjectionRaiseGate.covered) AppLog.i("CarPlayBox: a prompt is open, its screen waits")
+            while (ProjectionRaiseGate.covered && SystemClock.elapsedRealtime() < until) delay(250)
+            if (carPlayBoxManagerIfMade?.isLive == true) raiseCarPlayBox()
+        }
+    }
+
     /** Brings the box screen up the way the AA raise does: directly, over other apps, or by notification. */
     fun raiseCarPlayBox() = raiseCarPlayScreen(CarPlayBoxActivity.intent(this), "CarPlay box")
 
@@ -454,6 +479,7 @@ class AapService : Service() {
             if (key == Settings.KEY_MEDIA_VOLUME_OFFSET || key == Settings.KEY_ASSISTANT_VOLUME_OFFSET || key == Settings.KEY_NAVIGATION_VOLUME_OFFSET) {
                 serviceScope.launch(Dispatchers.Main) {
                     commManager.updateAudioGains()
+                    carPlayBoxManagerIfMade?.updateAudioGains()
                 }
             }
 
@@ -3962,6 +3988,8 @@ class AapService : Service() {
         if (carPlayBoxLazy.isInitialized()) {
             carPlayBoxLazy.value.stop("service ending")
             if (commManager.boxKeys === carPlayBoxLazy.value) commManager.boxKeys = null
+            // The collector dies with this service, so it may never see the stop.
+            boxHomeStatus.value = CarPlayBoxPolicy.HomeStatus.NONE
         }
         if (carPlayNativeLazy.isInitialized()) carPlayNativeLazy.value?.stop("service ending")
         if (carPlayWirelessLazy.isInitialized()) carPlayWirelessLazy.value?.stopAll()
@@ -5007,6 +5035,7 @@ class AapService : Service() {
     // -------------------------------------------------------------------------
 
     companion object {
+        private const val PROMPT_WAIT_MS = 10_000L
         private const val CAR_MODE_OWNER_PREFS = "car_mode_owner"
         private const val CAR_MODE_HELD_KEY = "car-mode-held"
 
@@ -5054,6 +5083,11 @@ class AapService : Service() {
          */
         val scanningState = MutableStateFlow(false)
 
+        /** Whether the CarPlay box looks for the phone or has it, for the home screen's card. */
+        val boxHomeStatus = MutableStateFlow(CarPlayBoxPolicy.HomeStatus.NONE)
+        /** The phone the home names on the box's card. */
+        val boxPhone = MutableStateFlow<com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxPhoneInfo.Shown?>(null)
+
         private const val BOOT_START_NOTIFICATION_ID = 42
         private const val BOOT_LAUNCH_SOURCE = "Boot auto-start"
         private const val BOOT_LOOP_NOTIFICATION_ID = 43
diff --git a/app/src/main/java/com/andrerinas/openheadunit/app/ProjectionRaiseGate.kt b/app/src/main/java/com/andrerinas/openheadunit/app/ProjectionRaiseGate.kt
index 4f2441c..0889f03 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/app/ProjectionRaiseGate.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/app/ProjectionRaiseGate.kt
@@ -21,6 +21,8 @@ object ProjectionRaiseGate {
 
     @Volatile private var coveredBy: String? = null
 
+    val covered: Boolean get() = coveredBy != null
+
     /** Called from each activity's onPause. Sets the cover fact when nothing explains the pause. */
     fun onPaused(activity: Activity, owner: String, userLeft: Boolean) {
         val covered = isCoverPause(activity, userLeft)
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/CarPlayScreenActivity.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/CarPlayScreenActivity.kt
index dec4a87..3c8a61c 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/CarPlayScreenActivity.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/CarPlayScreenActivity.kt
@@ -136,9 +136,12 @@ abstract class CarPlayScreenActivity : SurfaceActivity(), IProjectionView.Callba
         if (hasFocus && ::container.isInitialized) applySystemUi()
     }
 
+    /** What leaving the picture from the phone's side does. */
+    protected open fun exitAction(): Settings.ExitAction = settings.aaExitAction
+
     protected fun handleOemReturn() {
         val name = javaClass.simpleName
-        when (settings.aaExitAction) {
+        when (exitAction()) {
             Settings.ExitAction.OEM_LAUNCHER -> {
                 AppLog.i("$name: OEM return -> OEM launcher (keeping CarPlay alive)")
                 try {
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxActivity.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxActivity.kt
index 1fc4061..6028d6a 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxActivity.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxActivity.kt
@@ -1,5 +1,6 @@
 package com.andrerinas.openheadunit.connection.carplaybox
 
+import android.app.Dialog
 import android.content.Context
 import android.content.Intent
 import android.os.Bundle
@@ -10,17 +11,22 @@ import android.widget.TextView
 import androidx.activity.OnBackPressedCallback
 import androidx.lifecycle.lifecycleScope
 import com.andrerinas.openheadunit.App
+import com.andrerinas.openheadunit.BuildConfig
 import com.andrerinas.openheadunit.R
 import com.andrerinas.openheadunit.aap.AapService
 import com.andrerinas.openheadunit.connection.CarPlayScreenActivity
 import com.andrerinas.openheadunit.input.TouchCoordinateMapper
+import com.andrerinas.openheadunit.main.HomeThemePolicy
 import com.andrerinas.openheadunit.utils.AppLog
+import com.andrerinas.openheadunit.utils.HomeUiHelper
 import kotlinx.coroutines.flow.combine
 import kotlinx.coroutines.launch
 
 /** Shows a CarPlay box session full screen. It follows the box session, never the Android Auto state. */
 class CarPlayBoxActivity : CarPlayScreenActivity() {
 
+    private var phonesDialog: Dialog? = null
+
     private val manager: CarPlayBoxManager? get() = AapService.instance?.carPlayBoxManager
 
     override fun onCreate(savedInstanceState: Bundle?) {
@@ -36,6 +42,12 @@ class CarPlayBoxActivity : CarPlayScreenActivity() {
 
         onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
             override fun handleOnBackPressed() {
+                // With a phone on, Back only leaves the picture; on the wait screen it still cancels.
+                if ((manager?.state?.value as? CarPlayBoxLinkSession.Phase.Linked)?.phoneConnected == true) {
+                    manager?.onPictureLeft()
+                    handleOemReturn()
+                    return
+                }
                 manager?.stop("user exit")
                 finish()
             }
@@ -64,30 +76,48 @@ class CarPlayBoxActivity : CarPlayScreenActivity() {
         val waitOverlay = findViewById<View>(R.id.carplay_loading_overlay)
         val waitText = findViewById<TextView>(R.id.carplay_loading_text)
         val waitBtName = findViewById<TextView>(R.id.carplay_loading_bt_name)
+        val steps = findViewById<TextView>(R.id.carplay_loading_steps)
+        val header = "OHU ${BuildConfig.VERSION_NAME}   Platform: ${App.provide(this).settings.projectionPlatform.key}"
+        steps.visibility = View.VISIBLE
+        lifecycleScope.launch {
+            box.steps.collect { steps.text = (listOf(header) + it).joinToString("\n") }
+        }
         findViewById<View>(R.id.carplay_loading_cancel).setOnClickListener {
             manager?.stop("user exit")
             finish()
         }
+        findViewById<View>(R.id.carplay_loading_choose_phone).setOnClickListener {
+            phonesDialog?.dismiss()
+            CarPlayBoxPhonesDialog(this, box, HomeUiHelper.palette(this, HomeThemePolicy.Mode.DARK)) { phonesDialog = it }.show()
+        }
         lifecycleScope.launch {
-            combine(box.state, box.videoSize, box.boxBtName) { phase, size, name ->
-                val panel = CarPlayBoxLinkSession.waitPanel(phase, size != null)
+            combine(box.state, box.videoSize, box.boxBtName, box.phoneOff) { phase, size, name, off ->
+                val panel = CarPlayBoxLinkSession.waitPanel(phase, size != null, off)
                 panel to CarPlayBoxLinkSession.waitBtName(panel, name)
             }.collect { (panel, btName) ->
                 waitBtName.visibility = if (btName == null) View.GONE else View.VISIBLE
                 if (btName != null) waitBtName.text = getString(R.string.carplay_box_bt_name, btName)
                 waitOverlay.visibility = if (panel == CarPlayBoxLinkSession.WaitPanel.NONE) View.GONE else View.VISIBLE
                 if (panel == CarPlayBoxLinkSession.WaitPanel.PLUG_PHONE) waitText.setText(R.string.carplay_box_plug_phone)
+                if (panel == CarPlayBoxLinkSession.WaitPanel.OFF) waitText.setText(R.string.carplay_box_off)
                 if (panel == CarPlayBoxLinkSession.WaitPanel.CONNECTING) waitText.setText(R.string.carplay_connecting)
             }
         }
     }
 
+    override fun onDestroy() {
+        phonesDialog?.dismiss()
+        super.onDestroy()
+    }
+
     override fun currentVideoSize(): Pair<Int, Int>? = manager?.videoSize?.value
 
     override fun onSurfaceReady(width: Int, height: Int) {
         manager?.onSurfaceReady(width, height)
     }
 
+    override fun exitAction() = CarPlayBoxPolicy.exitAction(settings.aaExitAction)
+
     override fun endSession() {
         manager?.stop("oem exit")
     }
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt
index e93b834..572ab5f 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt
@@ -10,10 +10,38 @@ object CarPlayBoxLinkSession {
     const val HEARTBEAT_MS = 2000L
     const val OPEN_RETRY_MS = 1000L
     const val KEYFRAME_MIN_MS = 1000L
+    /** Each ask can redraw the whole Android Auto screen on the phone, so a slow unit must not repeat it. */
+    const val KEYFRAME_MIN_ANDROID_AUTO_MS = 5000L
     const val NO_SCREEN_MS = 16000L
+    /** A box that never echoes Open still gets the Android Auto setup after this long. */
+    const val ANDROID_AUTO_FALLBACK_MS = 3000L
+    /** The box needs a moment after its setup before it can look for a phone. */
+    const val WIFI_CONNECT_DELAY_MS = 1000L
+    /** After a phone drops, one more look for it, once its own Wi-Fi has let go. */
+    const val WIFI_RECONNECT_DELAY_MS = 3000L
 
+    /** The box gives up after one round of its known phones, so it is asked again until one connects. */
+    const val WIFI_CONNECT_REPEAT_MS = 45000L
+    /** The box answers a look for the phone within a tenth of a second; nothing by now means its reads are dead. */
+    const val ANSWER_LIMIT_MS = 5000L
+    const val MAX_REOPENS = 3
+    /** After a round that reached no phone; the gap leaves room to connect from the phone by hand. */
+    const val WIFI_CONNECT_AGAIN_MS = 10000L
+    /** How long a phone the user picked is asked for before the box looks for any phone again. */
+    const val CHOSEN_PHONE_MS = 60000L
+    /** The picked phone is called even when the box never reports that the one before it left. */
+    const val SWITCH_LIMIT_MS = 8000L
+    /** The box is left alone this long, so that a new phone can pair with it. */
+    const val PAIR_QUIET_MS = 120000L
+    /** A phone that is still on this long after it was sent away is sent away again. */
+    const val SEND_AWAY_AGAIN_MS = 5000L
+    const val BOX_CMD_SEARCH_FOUND = 1004
+    const val BOX_CMD_SEARCH_FAILED = 1005
     const val BOX_CMD_REQUEST_HOST_UI = 3
     const val BOX_CMD_LINK_UP = 4
+    /** The box's own start and stop of a recording, for the assistant and for calls. */
+    const val BOX_CMD_RECORD_START = 1
+    const val BOX_CMD_RECORD_STOP = 2
     const val BOX_CMD_MIC_ON = 7
     const val BOX_CMD_MIC_OFF = 8
 
@@ -43,13 +71,34 @@ object CarPlayBoxLinkSession {
         val micHeld: Boolean = false,
         /** When a background session asked for its screen; the no-screen limit counts from here. */
         val raisedAt: Long = NEVER,
-    )
+        /** The user's platform includes Android Auto, so the box is set up to offer it. */
+        val androidAuto: Boolean = false,
+        /** The phone on the box runs Android Auto, not CarPlay. */
+        val androidAutoPhone: Boolean = false,
+        /** When a box that has not echoed Open gets the setup anyway; [NEVER] once it is sent. */
+        val androidAutoSetupAt: Long = NEVER,
+        /** When to ask the box to look for the phone; [NEVER] when nothing is due. */
+        val wifiConnectAt: Long = NEVER,
+        /** The phone the user picked, called instead of any other until [chosenUntil]. */
+        val chosenPhone: String? = null,
+        val chosenUntil: Long = NEVER,
+        /** No search before this: a new phone is being paired. */
+        val quietUntil: Long = NEVER,
+        /** The user disconnected: no phone is called, and one that comes by itself is sent away. */
+        val phoneOff: Boolean = false,
+        /** When to send the phone away again, unless the box says first that it left. */
+        val sendAwayAt: Long = NEVER,
+    ) {
+        val hasPhone: Boolean get() = (phase as? Phase.Linked)?.phoneConnected == true
+    }
 
     sealed class Event {
         object Started : Event()
         object Tick : Event()
         object OpenEchoed : Event()
         data class VersionSeen(val version: String) : Event()
+        /** Comes right before [PhoneConnected]. */
+        data class PhoneKind(val androidAuto: Boolean) : Event()
         object PhoneConnected : Event()
         object PhoneGone : Event()
         object FrameSeen : Event()
@@ -57,6 +106,11 @@ object CarPlayBoxLinkSession {
         object DecoderAskedKeyframe : Event()
         data class BoxCommand(val n: Int) : Event()
         data class StreamEnded(val reason: String) : Event()
+        data class ChoosePhone(val address: String) : Event()
+        object PairNewPhone : Event()
+        object Disconnect : Event()
+        object ConnectAgain : Event()
+        data class ForgetPhone(val address: String, val isConnected: Boolean) : Event()
         object UserExit : Event()
     }
 
@@ -66,6 +120,12 @@ object CarPlayBoxLinkSession {
         object SendInit : Action()
         object SendOpen : Action()
         object SendKeyframeRequest : Action()
+        /** SendFile for the Android work mode, then Command 1000. */
+        object SendAndroidAutoSetup : Action()
+        object SendWifiConnect : Action()
+        data class ConnectPhone(val address: String) : Action()
+        object DisconnectPhone : Action()
+        data class ForgetPhone(val address: String) : Action()
         object MicOn : Action()
         object MicOff : Action()
         object RequestHostUi : Action()
@@ -90,10 +150,15 @@ object CarPlayBoxLinkSession {
         else -> false
     }
 
-    enum class WaitPanel { PLUG_PHONE, CONNECTING, NONE }
+    /** Whether an ask sent at [askedAt] was never answered, so the link must be opened again. */
+    fun wentDeaf(askedAt: Long, heardAt: Long, reopens: Int, nowMs: Long): Boolean =
+        askedAt != 0L && heardAt < askedAt && nowMs - askedAt >= ANSWER_LIMIT_MS && reopens < MAX_REOPENS
+
+    enum class WaitPanel { PLUG_PHONE, CONNECTING, OFF, NONE }
 
     /** What covers the box screen until the phone's first picture, so the screen is never blank. */
-    fun waitPanel(phase: Phase, videoSeen: Boolean): WaitPanel = when {
+    fun waitPanel(phase: Phase, videoSeen: Boolean, phoneOff: Boolean = false): WaitPanel = when {
+        phoneOff -> WaitPanel.OFF
         videoSeen -> WaitPanel.NONE
         (phase as? Phase.Linked)?.phoneConnected == true -> WaitPanel.CONNECTING
         else -> WaitPanel.PLUG_PHONE
@@ -112,19 +177,32 @@ object CarPlayBoxLinkSession {
                     phase = Phase.Opening,
                     nextHeartbeatAt = nowMs + HEARTBEAT_MS,
                     nextOpenAt = nowMs + OPEN_RETRY_MS,
+                    androidAutoSetupAt = if (state.androidAuto) nowMs + ANDROID_AUTO_FALLBACK_MS else NEVER,
                 ),
                 listOf(Action.SendHeartBeat, Action.SendInit, Action.SendOpen),
             )
             Event.Tick -> tick(state, nowMs)
             Event.OpenEchoed -> {
                 if (state.echoedAt != NEVER) Result(state, emptyList())
-                else Result(
-                    state.copy(phase = Phase.Linked(false), echoedAt = nowMs),
-                    listOf(Action.Log("open echoed by the box")),
-                )
+                else {
+                    val due = state.androidAutoSetupAt != NEVER
+                    val linked = state.copy(phase = Phase.Linked(false), echoedAt = nowMs)
+                    Result(
+                        if (due) androidAutoSent(linked, nowMs) else linked,
+                        listOfNotNull(
+                            Action.Log("open echoed by the box"),
+                            Action.SendAndroidAutoSetup.takeIf { due },
+                        ),
+                    )
+                }
             }
             is Event.VersionSeen -> Result(state, listOf(Action.Log("box version ${event.version}")))
-            Event.PhoneConnected -> Result(
+            is Event.PhoneKind -> Result(state.copy(androidAutoPhone = event.androidAuto), emptyList())
+            // It came by itself, from the phone or the box. The screen, the sound and the phase stay as they are.
+            Event.PhoneConnected -> if (state.phoneOff) Result(
+                if (state.hasPhone) state else state.copy(sendAwayAt = nowMs + SEND_AWAY_AGAIN_MS),
+                listOfNotNull(Action.DisconnectPhone.takeIf { !state.hasPhone }),
+            ) else Result(
                 state.copy(
                     phase = Phase.Linked(true),
                     echoedAt = if (state.echoedAt == NEVER) nowMs else state.echoedAt,
@@ -133,6 +211,11 @@ object CarPlayBoxLinkSession {
                     raiseOnPhone = false,
                     micHeld = false,
                     raisedAt = if (state.raiseOnPhone) nowMs else state.raisedAt,
+                    androidAutoSetupAt = NEVER,
+                    // The box may name the old phone once more while it is being sent away.
+                    wifiConnectAt = if (state.hasPhone) state.wifiConnectAt else NEVER,
+                    chosenPhone = state.chosenPhone.takeIf { state.hasPhone },
+                    quietUntil = if (state.hasPhone) state.quietUntil else NEVER,
                 ),
                 listOfNotNull(
                     Action.Log("phone connected"),
@@ -142,10 +225,19 @@ object CarPlayBoxLinkSession {
             )
             Event.PhoneGone -> {
                 val linked = state.phase as? Phase.Linked
-                if (linked == null || !linked.phoneConnected) Result(state, emptyList())
+                if (linked == null || !linked.phoneConnected) Result(state.copy(sendAwayAt = NEVER), emptyList())
                 else Result(
-                    state.copy(phase = Phase.Linked(false), phoneWasGone = true, awaitingLink = false),
-                    listOf(Action.Log("phone gone"), Action.ClearPicture),
+                    state.copy(
+                        phase = Phase.Linked(false), phoneWasGone = true, awaitingLink = false,
+                        sendAwayAt = NEVER,
+                        wifiConnectAt = when {
+                            state.phoneOff -> NEVER
+                            nowMs < state.quietUntil -> state.quietUntil
+                            state.androidAuto || state.chosenPhone != null -> nowMs + WIFI_RECONNECT_DELAY_MS
+                            else -> NEVER
+                        },
+                    ),
+                    listOf(Action.Log("phone gone"), Action.MicOff, Action.ClearPicture),
                 )
             }
             Event.FrameSeen -> Result(state.copy(awaitingLink = false), emptyList())
@@ -154,12 +246,49 @@ object CarPlayBoxLinkSession {
             is Event.BoxCommand -> when (event.n) {
                 BOX_CMD_LINK_UP -> Result(state.copy(awaitingLink = false), emptyList())
                 BOX_CMD_REQUEST_HOST_UI -> Result(state, listOf(Action.RequestHostUi))
-                BOX_CMD_MIC_ON ->
-                    if (state.raiseOnPhone) Result(state.copy(micHeld = true), listOf(Action.Log("microphone held until a phone connects")))
+                BOX_CMD_MIC_ON, BOX_CMD_RECORD_START ->
+                    if (state.phoneOff) Result(state, emptyList())
+                    else if (state.raiseOnPhone) Result(state.copy(micHeld = true), listOf(Action.Log("microphone held until a phone connects")))
                     else Result(state, listOf(Action.MicOn))
-                BOX_CMD_MIC_OFF -> Result(state.copy(micHeld = false), listOf(Action.MicOff))
+                // The box also reports the end of a round whose phone did connect; nothing is due then.
+                BOX_CMD_SEARCH_FOUND, BOX_CMD_SEARCH_FAILED -> Result(
+                    if (state.wifiConnectAt == NEVER || nowMs < state.quietUntil) state
+                    else state.copy(wifiConnectAt = minOf(state.wifiConnectAt, nowMs + WIFI_CONNECT_AGAIN_MS)),
+                    emptyList(),
+                )
+                BOX_CMD_MIC_OFF, BOX_CMD_RECORD_STOP -> Result(state.copy(micHeld = false), listOf(Action.MicOff))
                 else -> Result(state, emptyList())
             }
+            is Event.ChoosePhone -> Result(
+                state.copy(
+                    chosenPhone = event.address, chosenUntil = nowMs + CHOSEN_PHONE_MS, quietUntil = NEVER,
+                    phoneOff = false, sendAwayAt = NEVER,
+                    wifiConnectAt = nowMs + if (state.hasPhone) SWITCH_LIMIT_MS else WIFI_CONNECT_REPEAT_MS,
+                ),
+                listOf(if (state.hasPhone) Action.DisconnectPhone else Action.ConnectPhone(event.address)),
+            )
+            Event.PairNewPhone -> Result(
+                state.copy(
+                    chosenPhone = null, quietUntil = nowMs + PAIR_QUIET_MS, wifiConnectAt = nowMs + PAIR_QUIET_MS,
+                    phoneOff = false, sendAwayAt = NEVER,
+                ),
+                listOfNotNull(Action.DisconnectPhone.takeIf { state.hasPhone }),
+            )
+            Event.Disconnect -> Result(
+                state.copy(
+                    phoneOff = true, chosenPhone = null, quietUntil = NEVER, wifiConnectAt = NEVER, micHeld = false,
+                    sendAwayAt = nowMs + SEND_AWAY_AGAIN_MS,
+                ),
+                listOf(Action.DisconnectPhone, Action.MicOff),
+            )
+            Event.ConnectAgain -> Result(
+                state.copy(phoneOff = false, sendAwayAt = NEVER, wifiConnectAt = nowMs),
+                emptyList(),
+            )
+            is Event.ForgetPhone -> Result(
+                state.copy(chosenPhone = state.chosenPhone.takeIf { it != event.address }),
+                listOfNotNull(Action.DisconnectPhone.takeIf { event.isConnected }, Action.ForgetPhone(event.address)),
+            )
             is Event.StreamEnded -> end(state, event.reason)
             Event.UserExit -> end(state, "user exit")
         }
@@ -182,12 +311,37 @@ object CarPlayBoxLinkSession {
             actions.add(Action.SendOpen)
             next = next.copy(nextOpenAt = nowMs + OPEN_RETRY_MS)
         }
+        if (next.androidAutoSetupAt != NEVER && nowMs >= next.androidAutoSetupAt) {
+            actions.add(Action.SendAndroidAutoSetup)
+            next = androidAutoSent(next, nowMs)
+        }
+        if (next.sendAwayAt != NEVER && nowMs >= next.sendAwayAt) {
+            actions.add(Action.DisconnectPhone)
+            next = next.copy(sendAwayAt = nowMs + SEND_AWAY_AGAIN_MS)
+        }
+        if (next.wifiConnectAt != NEVER && nowMs >= next.wifiConnectAt) {
+            val chosen = next.chosenPhone?.takeIf { nowMs < next.chosenUntil }
+            next = next.copy(chosenPhone = chosen, wifiConnectAt = nowMs + WIFI_CONNECT_REPEAT_MS)
+            when {
+                chosen != null -> {
+                    actions.add(Action.ConnectPhone(chosen))
+                    // Called once here: the phone that is on may already be the picked one.
+                    if (next.hasPhone) next = next.copy(wifiConnectAt = NEVER)
+                }
+                next.androidAuto && !next.hasPhone -> actions.add(Action.SendWifiConnect)
+                else -> next = next.copy(wifiConnectAt = NEVER)
+            }
+        }
         return Result(next, actions)
     }
 
+    private fun androidAutoSent(state: State, nowMs: Long): State =
+        state.copy(androidAutoSetupAt = NEVER, wifiConnectAt = if (state.phoneOff) NEVER else nowMs + WIFI_CONNECT_DELAY_MS)
+
     private fun keyframe(state: State, nowMs: Long): Result {
         if (state.awaitingLink) return Result(state, listOf(Action.Log("keyframe ask held until the phone link is up")))
-        if (nowMs - state.lastKeyframeAt < KEYFRAME_MIN_MS) return Result(state, emptyList())
+        val gap = if (state.androidAutoPhone) KEYFRAME_MIN_ANDROID_AUTO_MS else KEYFRAME_MIN_MS
+        if (nowMs - state.lastKeyframeAt < gap) return Result(state, emptyList())
         return Result(state.copy(lastKeyframeAt = nowMs), listOf(Action.SendKeyframeRequest))
     }
 
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt
index 668c10a..063b19b 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt
@@ -8,6 +8,7 @@ import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxLinkSession.A
 import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxLinkSession.Event
 import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxLinkSession.Phase
 import com.andrerinas.openheadunit.connection.projection.ProjectionConnection
+import com.andrerinas.openheadunit.decoder.audio.MicPcmDecimator
 import com.andrerinas.openheadunit.utils.AppLog
 import com.andrerinas.openheadunit.utils.CarPlayDpiPolicy
 import kotlinx.coroutines.CoroutineScope
@@ -33,6 +34,14 @@ class CarPlayBoxManager(
     private val densityDpi: () -> Int,
     private val clock: () -> Long = { SystemClock.elapsedRealtime() },
     private val tickMs: Long = 250L,
+    /** Whether the user's platform includes Android Auto. Read at each start. */
+    private val androidAuto: () -> Boolean = { false },
+    /** The Bluetooth name the user picked for the box; empty keeps its own. */
+    private val pickedBtName: () -> String = { "" },
+    /** False leaves the recording to the phone. Read at each start. */
+    private val useOwnMic: () -> Boolean = { true },
+    /** Whether the driver sits on the right. Read at each start. */
+    private val rightHandDrive: () -> Boolean = { false },
 ) : CommManager.BoxKeyTarget {
 
     private val lifecycleLock = Any()
@@ -42,16 +51,29 @@ class CarPlayBoxManager(
     @Volatile private var connection: ProjectionConnection? = null
     @Volatile private var live = false
     private var tickJob: Job? = null
+    @Volatile private var offersAndroidAuto = false
+    @Volatile private var ownMic = true
     private var linkState = CarPlayBoxLinkSession.State()
     private var decoder = CarPlayBoxFrameCodec.Decoder()
     private val commandCounts = HashMap<Int, Int>()
     private val audioDecodeTypes = HashMap<Int, Int>()
     private var micOn = false
+    /** Both are the reader's; the microphone thread only reads the rate. */
+    private var callActive = false
+    @Volatile private var micDecodeType = CarPlayBoxMessages.DECODE_TYPE_MIC
     private var encryptedLogged = false
     private var lastVideoSize: Pair<Int, Int>? = null
     @Volatile private var touchFlags = 2
     @Volatile private var keyframeReason = "requested"
     private var readerThread: Thread? = null
+    /** Goes up with every reader, so one left over from before a reopen stops by itself. */
+    @Volatile private var readerId = 0
+    @Volatile private var askedAt = 0L
+    @Volatile private var heardAt = 0L
+    @Volatile private var reopens = 0
+    @Volatile private var reopening = false
+    @Volatile private var pictureLeft = false
+    @Volatile private var btNameSent = false
 
     private val phaseFlow = MutableStateFlow<Phase>(Phase.Idle)
     val state: StateFlow<Phase> get() = phaseFlow
@@ -60,6 +82,83 @@ class CarPlayBoxManager(
     private val boxBtNameFlow = MutableStateFlow<String?>(null)
     /** The name a wireless box shows to phones over Bluetooth, once the box has sent it. */
     val boxBtName: StateFlow<String?> get() = boxBtNameFlow
+    /** The phones the box knows, once it has sent them. */
+    @Volatile var phones: List<CarPlayBoxMessages.Phone> = emptyList()
+        private set
+    @Volatile private var phoneAddress: String? = null
+    /** The address of the phone that is connected now, if the box said which one it is. */
+    val connectedPhone: String? get() = phoneAddress.takeIf { connectedPhoneOn() }
+
+    /** Sends the phone that is on now away and calls [address] instead. */
+    fun choosePhone(address: String) {
+        if (!live || (address == connectedPhone && !phoneOff.value)) return
+        step("app: phone ${address.takeLast(5)} picked")
+        scope.launch(Dispatchers.IO) { feed(Event.ChoosePhone(address)) }
+    }
+
+    fun forgetPhone(address: String) {
+        if (!live) return
+        step("app: phone ${address.takeLast(5)} to be forgotten")
+        val isConnected = address == connectedPhone
+        phones = phones.filter { it.address != address }
+        scope.launch(Dispatchers.IO) { feed(Event.ForgetPhone(address, isConnected)) }
+    }
+
+    /** Stops calling the known phones for a while, so that the box is free for a new one. */
+    fun pairNewPhone() {
+        if (!live) return
+        step("app: waiting ${CarPlayBoxLinkSession.PAIR_QUIET_MS / 1000}s for a new phone to pair")
+        scope.launch(Dispatchers.IO) { feed(Event.PairNewPhone) }
+    }
+
+    private val shownPhoneFlow = MutableStateFlow<CarPlayBoxPhoneInfo.Shown?>(null)
+    /** The phone that is on, and after it left still the last one. */
+    val shownPhone: StateFlow<CarPlayBoxPhoneInfo.Shown?> get() = shownPhoneFlow
+    /** What the known phones ran, by address in capitals. Written by the reader only. */
+    @Volatile private var phoneKinds: Map<String, CarPlayBoxPhoneInfo.Kind> = emptyMap()
+    private var phoneReport: CarPlayBoxPhoneInfo.Report? = null
+    private var phoneKind: CarPlayBoxPhoneInfo.Kind? = null
+
+    fun kindOf(phone: CarPlayBoxMessages.Phone): CarPlayBoxPhoneInfo.Kind? = phoneKinds[phone.address.uppercase()]
+
+    private fun showPhone() {
+        if (connectedPhoneOn()) shownPhoneFlow.value = phones.find { it.address.equals(phoneAddress, ignoreCase = true) }
+            .let { CarPlayBoxPhoneInfo.shown(phoneKind, it, it?.let(::kindOf), phoneReport) }
+    }
+
+    private fun connectedPhoneOn() = (state.value as? Phase.Linked)?.phoneConnected == true
+
+    private val phoneOffFlow = MutableStateFlow(false)
+    /** The user disconnected the phone; it stays off until they pick one, pair one or connect again. */
+    val phoneOff: StateFlow<Boolean> get() = phoneOffFlow
+    @Volatile private var endedAt = 0L
+
+    fun disconnectPhone() {
+        if (!live) return
+        step("app: disconnected by you")
+        scope.launch(Dispatchers.IO) { feed(Event.Disconnect) }
+    }
+
+    fun connectAgain() {
+        if (!live) return
+        step("app: connecting again")
+        scope.launch(Dispatchers.IO) { feed(Event.ConnectAgain) }
+    }
+
+    /** Whether a session started now keeps the user's Disconnect. */
+    fun staysOff(userRequested: Boolean): Boolean =
+        CarPlayBoxPolicy.staysOff(phoneOffFlow.value, clock() - endedAt, userRequested)
+
+    private val stepsFlow = MutableStateFlow<List<String>>(emptyList())
+    /** What happened on the link so far, newest last, for the wait screen. */
+    val steps: StateFlow<List<String>> get() = stepsFlow
+    private var startedAt = 0L
+
+    private fun step(line: String) = synchronized(stepsFlow) {
+        AppLog.i("CarPlayBox: step $line")
+        stepsFlow.value = (stepsFlow.value + "${(clock() - startedAt) / 1000}s  $line").takeLast(CarPlayBoxSteps.KEEP)
+    }
+
     private val hostUiRequestsFlow = MutableStateFlow(0)
     /** Incremented when the user taps the OEM "Return to Car" icon inside CarPlay on the dongle. */
     val hostUiRequests: StateFlow<Int> get() = hostUiRequestsFlow
@@ -78,7 +177,7 @@ class CarPlayBoxManager(
      * False, with nothing written, while a session is live or the arbiter refuses. [raiseOnPhone]
      * starts with no screen; the first phone connect asks for one.
      */
-    fun start(label: String, connection: ProjectionConnection, raiseOnPhone: Boolean = false): Boolean {
+    fun start(label: String, connection: ProjectionConnection, raiseOnPhone: Boolean = false, phoneOff: Boolean = false): Boolean {
         synchronized(lifecycleLock) {
             if (live) {
                 AppLog.i("CarPlayBoxManager: start refused, a session is live")
@@ -88,20 +187,45 @@ class CarPlayBoxManager(
             live = true
             exitedWithNoPhoneAt = null
             this.connection = connection
-            synchronized(reducerLock) { linkState = CarPlayBoxLinkSession.State(raiseOnPhone = raiseOnPhone) }
+            offersAndroidAuto = androidAuto()
+            ownMic = useOwnMic()
+            synchronized(reducerLock) {
+                linkState = CarPlayBoxLinkSession.State(raiseOnPhone = raiseOnPhone, androidAuto = offersAndroidAuto, phoneOff = phoneOff)
+            }
+            phoneOffFlow.value = phoneOff
             decoder = CarPlayBoxFrameCodec.Decoder()
             commandCounts.clear()
             audioDecodeTypes.clear()
             micOn = false
+            callActive = false
+            micDecodeType = CarPlayBoxMessages.DECODE_TYPE_MIC
             encryptedLogged = false
             lastVideoSize = null
             videoSizeFlow.value = null
             boxBtNameFlow.value = null
+            stepsFlow.value = emptyList()
+            phones = emptyList()
+            phoneAddress = null
+            shownPhoneFlow.value = null
+            phoneKinds = emptyMap()
+            phoneReport = null
+            phoneKind = null
+            startedAt = clock()
+            askedAt = 0L
+            heardAt = 0L
+            reopens = 0
+            reopening = false
+            pictureLeft = false
+            btNameSent = false
             touchFlags = 2
             phaseFlow.value = Phase.Idle
         }
         AppLog.i("CarPlayBox: session start on $label")
         videoSink.hookKeyframeRequests { reason -> requestKeyframe(reason) }
+        audioSink.onMusicTakenOver {
+            AppLog.i("CarPlayBox: another player took the sound, pausing the phone")
+            scope.launch(Dispatchers.IO) { if (live) send(CarPlayBoxMessages.command(CarPlayBoxKeyPolicy.CMD_PAUSE)) }
+        }
         audioSink.open()
         scope.launch(Dispatchers.IO) {
             val opened = try { connection.connect() } catch (e: Exception) { false }
@@ -111,7 +235,12 @@ class CarPlayBoxManager(
             }
             if (!live) return@launch
             startReader(connection)
-            tickJob = scope.launch { while (isActive) { delay(tickMs); feed(Event.Tick) } }
+            tickJob = scope.launch { while (isActive) {
+                    delay(tickMs)
+                    if (reopening) continue
+                    feed(Event.Tick)
+                    if (CarPlayBoxLinkSession.wentDeaf(askedAt, heardAt, reopens, clock())) reopen(connection)
+                } }
             if (!live) tickJob?.cancel()
             feed(Event.Started)
         }
@@ -124,6 +253,7 @@ class CarPlayBoxManager(
         synchronized(lifecycleLock) {
             if (!live) return
             live = false
+            endedAt = clock()
             closing = connection
             connection = null
             if (reason == "user exit") {
@@ -161,7 +291,17 @@ class CarPlayBoxManager(
         boxUserExited = false
     }
 
+    fun updateAudioGains() = audioSink.updateGains()
+
+    /** The user left the picture with the phone still on. */
+    fun onPictureLeft() { pictureLeft = true }
+
     fun onSurfaceReady(width: Int, height: Int) {
+        // After an Exit the phone may hold its picture back until it is asked for again.
+        if (pictureLeft) {
+            pictureLeft = false
+            scope.launch(Dispatchers.IO) { if (live) send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_REQUEST_VIDEO_FOCUS)) }
+        }
         AppLog.i("CarPlayBox: surface ready ${width}x$height")
         keyframeReason = "surface ready"
         feed(Event.SurfaceReady)
@@ -185,19 +325,57 @@ class CarPlayBoxManager(
         feed(Event.DecoderAskedKeyframe)
     }
 
+    /** The box stopped answering while its writes still go through: open the USB link again and start over. */
+    private fun reopen(conn: ProjectionConnection) {
+        reopening = true
+        reopens++
+        askedAt = 0L
+        step("app: dongle went silent, reopening it ($reopens)")
+        scope.launch(Dispatchers.IO) {
+            readerId++
+            conn.disconnect()
+            // A read stuck in the kernel ends only when the interface is claimed again, so do not wait for long.
+            readerThread?.join(REOPEN_JOIN_MS)
+            if (!live || connection !== conn) return@launch
+            val opened = try { conn.connect() } catch (e: Exception) { false }
+            if (!live || connection !== conn) {
+                conn.disconnect()
+                return@launch
+            }
+            if (!opened) {
+                feed(Event.StreamEnded("reopen failed"))
+                return@launch
+            }
+            synchronized(reducerLock) {
+                linkState = CarPlayBoxLinkSession.State(
+                    raiseOnPhone = linkState.raiseOnPhone, androidAuto = offersAndroidAuto,
+                    surfaceReady = linkState.surfaceReady, phoneOff = linkState.phoneOff,
+                )
+            }
+            decoder = CarPlayBoxFrameCodec.Decoder()
+            startReader(conn)
+            feed(Event.Started)
+            reopening = false
+        }
+    }
+
     private fun startReader(conn: ProjectionConnection) {
-        val thread = Thread({ readLoop(conn) }, "carplay_box_reader")
+        val id = ++readerId
+        val thread = Thread({ readLoop(conn, id) }, "carplay_box_reader")
         thread.isDaemon = true
+        // It carries the music, and a unit that has just booted is busy with everything else.
+        thread.priority = Thread.MAX_PRIORITY
         readerThread = thread
         thread.start()
     }
 
-    private fun readLoop(conn: ProjectionConnection) {
+    private fun readLoop(conn: ProjectionConnection, id: Int) {
         val buf = ByteArray(CarPlayBoxFrameCodec.WRITE_CHUNK)
         try {
-            while (live && connection === conn) {
+            while (live && connection === conn && id == readerId) {
                 // Timeout 0: a silent box is not an error, and a timed read would count as one.
                 val n = conn.recvBlocking(buf, buf.size, 0, false)
+                if (id != readerId) return
                 if (n < 0) {
                     if (!conn.isConnected) break
                     try { Thread.sleep(20) } catch (_: InterruptedException) { break }
@@ -224,22 +402,65 @@ class CarPlayBoxManager(
         } catch (e: Exception) {
             if (connection === conn) AppLog.e("CarPlayBox: read failed: ${e.message}")
         }
-        if (live && connection === conn) feed(Event.StreamEnded("read error"))
+        if (live && connection === conn && id == readerId) feed(Event.StreamEnded("read error"))
     }
 
     private fun handle(frame: CarPlayBoxFrameCodec.Frame) {
+        heardAt = clock()
+        CarPlayBoxSteps.describe(frame.type, frame.payload)?.let { step(it) }
+        // A phone on its way out is neither seen nor heard.
+        if (phoneOff.value && (frame.type == CarPlayBoxMessages.TYPE_VIDEO || frame.type == CarPlayBoxMessages.TYPE_AUDIO)) return
         when (frame.type) {
             CarPlayBoxMessages.TYPE_VIDEO -> handleVideo(frame.payload)
             CarPlayBoxMessages.TYPE_AUDIO -> handleAudio(frame.payload)
             CarPlayBoxMessages.TYPE_OPEN -> feed(Event.OpenEchoed)
-            CarPlayBoxMessages.TYPE_PLUGGED -> feed(Event.PhoneConnected)
-            CarPlayBoxMessages.TYPE_UNPLUGGED -> feed(Event.PhoneGone)
+            CarPlayBoxMessages.TYPE_PLUGGED -> {
+                val type = CarPlayBoxMessages.parsePluggedPhoneType(frame.payload)
+                val kind = when (type) {
+                    CarPlayBoxMessages.PHONE_TYPE_CARPLAY -> "CarPlay"
+                    CarPlayBoxMessages.PHONE_TYPE_ANDROID_AUTO -> "Android Auto"
+                    else -> "type $type"
+                }
+                AppLog.i("CarPlayBox: phone is $kind")
+                feed(Event.PhoneKind(type == CarPlayBoxMessages.PHONE_TYPE_ANDROID_AUTO))
+                phoneKind = CarPlayBoxPhoneInfo.kindOf(type)
+                feed(Event.PhoneConnected)
+                showPhone()
+            }
+            CarPlayBoxMessages.TYPE_UNPLUGGED -> {
+                callActive = false
+                phoneReport = null
+                feed(Event.PhoneGone)
+            }
+            CarPlayBoxMessages.TYPE_PHONE_LIST -> {
+                phones = CarPlayBoxMessages.parsePhones(frame.payload)
+                showPhone()
+            }
+            CarPlayBoxMessages.TYPE_BT_CONNECTED -> {
+                phoneAddress = CarPlayBoxMessages.parseAddress(frame.payload)
+                showPhone()
+            }
+            CarPlayBoxMessages.TYPE_BOX_SETTINGS -> {
+                val report = CarPlayBoxPhoneInfo.parse(frame.payload) ?: return
+                phoneKinds = phoneKinds + report.kinds
+                if (report.isPhone) {
+                    phoneReport = report
+                    report.address?.let { phoneAddress = it }
+                }
+                showPhone()
+            }
             CarPlayBoxMessages.TYPE_SOFTWARE_VERSION ->
                 feed(Event.VersionSeen(CarPlayBoxMessages.parseSoftwareVersion(frame.payload)))
             CarPlayBoxMessages.TYPE_BOX_BT_NAME -> {
                 val name = CarPlayBoxMessages.parseBoxName(frame.payload) ?: return
                 AppLog.i("CarPlayBox: box Bluetooth name $name")
                 boxBtNameFlow.value = name
+                val picked = if (btNameSent) null else CarPlayBoxName.toSend(pickedBtName(), name)
+                if (picked != null) {
+                    btNameSent = true
+                    step("app: new Bluetooth name $picked, plug the dongle in again to use it")
+                    send(CarPlayBoxMessages.boxSettingsBtName(picked))
+                }
             }
             CarPlayBoxMessages.TYPE_COMMAND -> {
                 val n = CarPlayBoxMessages.parseCommand(frame.payload) ?: return
@@ -269,7 +490,23 @@ class CarPlayBoxManager(
 
     private fun handleAudio(payload: ByteArray) {
         val header = CarPlayBoxMessages.parseAudio(payload) ?: return
-        if (header.command != null) return
+        if (header.command != null) {
+            audioSink.command(header.command)
+            followMicState(header.command, header.decodeType)
+            // The box announces the assistant and calls here; commands 1 and 2 do not always come.
+            when (header.command) {
+                CarPlayBoxMessages.AUDIO_CMD_CALL_START, CarPlayBoxMessages.AUDIO_CMD_ASSISTANT_START ->
+                    feed(Event.BoxCommand(CarPlayBoxLinkSession.BOX_CMD_RECORD_START))
+                CarPlayBoxMessages.AUDIO_CMD_INPUT_CONFIG ->
+                    if (callActive) feed(Event.BoxCommand(CarPlayBoxLinkSession.BOX_CMD_RECORD_START))
+                CarPlayBoxMessages.AUDIO_CMD_CALL_STOP ->
+                    feed(Event.BoxCommand(CarPlayBoxLinkSession.BOX_CMD_RECORD_STOP))
+                // A call placed through the assistant starts before the assistant ends.
+                CarPlayBoxMessages.AUDIO_CMD_ASSISTANT_STOP ->
+                    if (!callActive) feed(Event.BoxCommand(CarPlayBoxLinkSession.BOX_CMD_RECORD_STOP))
+            }
+            return
+        }
         val channel = CarPlayBoxAudioRouting.channelFor(header.decodeType, header.audioType) ?: return
         val format = CarPlayBoxAudioFormat.forDecodeType(header.decodeType) ?: return
         if (audioDecodeTypes[channel] != header.decodeType) {
@@ -282,12 +519,48 @@ class CarPlayBoxManager(
         if (len > 0) audioSink.write(channel, payload, CarPlayBoxMessages.AUDIO_HEADER_SIZE, len)
     }
 
+    /** Keeps whether a call is up and the microphone rate the box wants. The input config decides the rate. */
+    private fun followMicState(command: Int, decodeType: Int) {
+        val narrow = decodeType == CarPlayBoxMessages.DECODE_TYPE_MIC_CALL
+        when (command) {
+            CarPlayBoxMessages.AUDIO_CMD_INPUT_CONFIG ->
+                micDecodeType = if (narrow) decodeType else CarPlayBoxMessages.DECODE_TYPE_MIC
+            CarPlayBoxMessages.AUDIO_CMD_CALL_START -> {
+                callActive = true
+                if (narrow) micDecodeType = decodeType
+            }
+            CarPlayBoxMessages.AUDIO_CMD_CALL_STOP -> {
+                callActive = false
+                micDecodeType = CarPlayBoxMessages.DECODE_TYPE_MIC
+            }
+            CarPlayBoxMessages.AUDIO_CMD_ASSISTANT_START ->
+                if (!callActive) micDecodeType = CarPlayBoxMessages.DECODE_TYPE_MIC
+            else -> return
+        }
+        AppLog.i("CarPlayBox: audio command $command, decode type $decodeType, microphone at type $micDecodeType")
+    }
+
+    /** One recording, always 16 kHz from the unit, halved while the box wants a call's 8 kHz. */
+    private fun micSender(): (ByteArray, Int) -> Unit {
+        val halver = MicPcmDecimator(2)
+        return { buf, len ->
+            if (micDecodeType == CarPlayBoxMessages.DECODE_TYPE_MIC_CALL) {
+                val half = ByteArray(halver.outputCapacity(len))
+                val n = halver.decimate(buf, len, half)
+                if (n > 0) send(CarPlayBoxMessages.micAudio(half, n, CarPlayBoxMessages.DECODE_TYPE_MIC_CALL))
+            } else {
+                send(CarPlayBoxMessages.micAudio(buf, len))
+            }
+        }
+    }
+
     private fun feed(event: Event) {
         val actions: List<Action>
         synchronized(reducerLock) {
             val result = CarPlayBoxLinkSession.reduce(linkState, event, clock())
             linkState = result.state
             actions = result.actions
+            phoneOffFlow.value = result.state.phoneOff
             if (result.state.phase !is Phase.Ended) phaseFlow.value = result.state.phase
         }
         for (action in actions) run(action)
@@ -304,8 +577,17 @@ class CarPlayBoxManager(
                 val wMm = CarPlayDpiPolicy.physicalMm(w, dpi)
                 val hMm = CarPlayDpiPolicy.physicalMm(h, dpi)
                 AppLog.i("CarPlayBox: screen size ${w}x$h at $dpi dpi, sending ${wMm}x$hMm mm")
-                send(CarPlayBoxMessages.boxSettingsPhysicalSize(wMm, hMm))
-                send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_MIC_CAR))
+                if (offersAndroidAuto) {
+                    val (aaW, aaH) = CarPlayBoxMessages.androidAutoSize(w, h)
+                    AppLog.i("CarPlayBox: Android Auto picture ${aaW}x$aaH")
+                    val right = rightHandDrive()
+                    send(CarPlayBoxMessages.boxSettingsWithAndroidAuto(wMm, hMm, aaW, aaH, right))
+                    send(CarPlayBoxMessages.sendFileInt(CarPlayBoxMessages.FILE_HAND_DRIVE_MODE, if (right) 1 else 0))
+                } else {
+                    send(CarPlayBoxMessages.boxSettingsPhysicalSize(wMm, hMm))
+                }
+                AppLog.i("CarPlayBox: the ${if (ownMic) "head unit" else "phone"} records")
+                send(CarPlayBoxMessages.command(if (ownMic) CarPlayBoxMessages.CMD_MIC_CAR else CarPlayBoxMessages.CMD_MIC_PHONE))
                 send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_AUDIO_OVER_USB))
             }
             Action.SendOpen -> {
@@ -316,10 +598,31 @@ class CarPlayBoxManager(
                 AppLog.i("CarPlayBox: keyframe requested ($keyframeReason)")
                 send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_KEYFRAME))
             }
-            Action.MicOn -> if (!micOn) {
+            Action.SendAndroidAutoSetup -> {
+                AppLog.i("CarPlayBox: Android Auto mode on")
+                step("app: Android Auto mode on")
+                send(CarPlayBoxMessages.sendFileInt(CarPlayBoxMessages.FILE_ANDROID_WORK_MODE, 1))
+                send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_WIFI_ENABLE))
+            }
+            Action.SendWifiConnect -> {
+                AppLog.i("CarPlayBox: asking the box to look for the phone")
+                step("app: look for the phone")
+                askedAt = clock()
+                send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_WIFI_CONNECT))
+            }
+            is Action.ConnectPhone -> {
+                step("app: calling phone ${action.address.takeLast(5)}")
+                send(CarPlayBoxMessages.connectPhone(action.address))
+            }
+            is Action.ForgetPhone -> send(CarPlayBoxMessages.forgetPhone(action.address))
+            Action.DisconnectPhone -> {
+                step("app: sending the connected phone away")
+                send(CarPlayBoxMessages.disconnectPhone())
+            }
+            Action.MicOn -> if (!micOn && ownMic) {
                 micOn = true
                 AppLog.i("CarPlayBox: microphone on")
-                mic.start { buf, len -> send(CarPlayBoxMessages.micAudio(buf, len)) }
+                mic.start(micSender())
             }
             Action.MicOff -> if (micOn) {
                 micOn = false
@@ -328,6 +631,7 @@ class CarPlayBoxManager(
             }
             Action.RequestHostUi -> {
                 AppLog.i("CarPlayBox: box requested host UI (OEM icon tapped)")
+                onPictureLeft()
                 hostUiRequestsFlow.value = hostUiRequestsFlow.value + 1
             }
             Action.RaiseScreen -> screenRaisesFlow.value = screenRaisesFlow.value + 1
@@ -346,6 +650,7 @@ class CarPlayBoxManager(
             for (chunk in CarPlayBoxFrameCodec.chunks(frame)) {
                 if (conn.sendBlocking(chunk, chunk.size, WRITE_TIMEOUT_MS) < 0) {
                     AppLog.w("CarPlayBox: write failed")
+                    step("app: SENDING FAILED")
                     return
                 }
             }
@@ -354,5 +659,6 @@ class CarPlayBoxManager(
 
     private companion object {
         const val WRITE_TIMEOUT_MS = 2000
+        const val REOPEN_JOIN_MS = 500L
     }
 }
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt
index ba96b04..ca4d42e 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt
@@ -16,19 +16,56 @@ object CarPlayBoxMessages {
     const val TYPE_COMMAND = 0x08
     /** The box's Bluetooth name, sent once after it starts: UTF-8, NUL-ended, 16 bytes at most. */
     const val TYPE_BOX_BT_NAME = 0x0D
+    const val TYPE_DISCONNECT_PHONE = 0x0F
+    /** To the box: connect this one phone, by its Bluetooth address. */
+    const val TYPE_CONNECT_PHONE = 0x11
+    /** The phones the box knows, one "address, name" per line, with nothing between the two. */
+    const val TYPE_PHONE_LIST = 0x12
     const val TYPE_MULTI_TOUCH = 0x17
+    /** To the box: drop this phone from the ones it knows, by its Bluetooth address. */
+    const val TYPE_FORGET_PHONE = 0x22
+    const val TYPE_BT_CONNECTED = 0x24
     const val TYPE_BOX_SETTINGS = 0x19
     const val TYPE_SEND_FILE = 0x99
     const val TYPE_HEARTBEAT = 0xAA
     const val TYPE_SOFTWARE_VERSION = 0xCC
 
     const val CMD_MIC_CAR = 7
+    /** The phone records for itself; the box then takes no microphone from this unit. */
+    const val CMD_MIC_PHONE = 21
     const val CMD_KEYFRAME = 12
     /** Audio over USB. Command 22 stays unsent: with it AutoKit's reader drops every audio frame. */
     const val CMD_AUDIO_OVER_USB = 23
 
+    /** Turns the box's Wi-Fi on, then asks it to look for the last phone it knew. */
+    const val CMD_WIFI_ENABLE = 1000
+    const val CMD_WIFI_CONNECT = 1002
+    const val CMD_REQUEST_VIDEO_FOCUS = 500
+
+    /** 1 for a driver on the right. AutoKit writes it at every start. */
+    const val FILE_HAND_DRIVE_MODE = "/tmp/hand_drive_mode"
+
+    /** Written as 1, the box offers Android Auto. It falls back to 0 when the box leaves the bus. */
+    const val FILE_ANDROID_WORK_MODE = "/etc/android_work_mode"
+
+    /** 5 GHz. On the box's own default, 6 (2.4 GHz), a Galaxy phone linked over Bluetooth but never joined the Wi-Fi. */
+    const val ANDROID_AUTO_WIFI_CHANNEL = 36
+    const val PHONE_TYPE_CARPLAY = 3
+    const val PHONE_TYPE_ANDROID_AUTO = 5
+
+    /** The rate the microphone must have, as the decode type of the same frame. */
+    const val AUDIO_CMD_INPUT_CONFIG = 3
+    const val AUDIO_CMD_CALL_START = 4
+    const val AUDIO_CMD_CALL_STOP = 5
+    const val AUDIO_CMD_ASSISTANT_START = 8
+    const val AUDIO_CMD_ASSISTANT_STOP = 9
+
     const val AUDIO_TYPE_MIC = 3
     const val DECODE_TYPE_MIC = 5
+    /** 8 kHz mono: Android Auto calls. The box drops a call microphone at any other rate. */
+    const val DECODE_TYPE_MIC_CALL = 3
+    /** 20 ms at 16 kHz mono, the size the apps known to work with Android Auto on this box send. */
+    const val MIC_PACKET_BYTES = 640
     const val PHONE_WORK_MODE_CARPLAY = 2
     const val VIDEO_HEADER_SIZE = 20
     const val AUDIO_HEADER_SIZE = 12
@@ -49,6 +86,61 @@ object CarPlayBoxMessages {
             """{"screenPhysicalW":$widthMm,"screenPhysicalH":$heightMm}""".toByteArray(Charsets.UTF_8),
         )
 
+    /** [boxSettingsPhysicalSize] plus the box's Wi-Fi channel and the picture size it asks an Android Auto phone for. */
+    fun boxSettingsWithAndroidAuto(widthMm: Int, heightMm: Int, aaWidth: Int, aaHeight: Int, rightHandDrive: Boolean): ByteArray =
+        CarPlayBoxFrameCodec.encode(
+            TYPE_BOX_SETTINGS,
+            ("""{"screenPhysicalW":$widthMm,"screenPhysicalH":$heightMm,""" +
+                """"WiFiChannel":$ANDROID_AUTO_WIFI_CHANNEL,"drivePosition":${if (rightHandDrive) 1 else 0},""" +
+                """"androidAutoSizeW":$aaWidth,"androidAutoSizeH":$aaHeight}""").toByteArray(Charsets.UTF_8),
+        )
+
+    /** The box stores the name and uses it from its next start. [name] must pass [CarPlayBoxName.isSafe]. */
+    fun boxSettingsBtName(name: String): ByteArray {
+        require(CarPlayBoxName.isSafe(name))
+        return CarPlayBoxFrameCodec.encode(TYPE_BOX_SETTINGS, """{"btName":"$name"}""".toByteArray(Charsets.UTF_8))
+    }
+
+    /**
+     * The largest fixed Android Auto picture that fits the display width. The whole picture is asked
+     * for, so the phone adds no bars inside it and touch maps onto the full frame.
+     */
+    fun androidAutoSize(displayW: Int, displayH: Int): Pair<Int, Int> {
+        val portrait = displayH > displayW
+        // Landscape is judged by its width, portrait by its width too: 480, 720 and 1080 are the short edges.
+        val shortEdge = if (portrait) displayW else displayW * 9 / 16
+        val (long, short) = when {
+            shortEdge >= 1080 -> 1920 to 1080
+            shortEdge >= 720 -> 1280 to 720
+            else -> 800 to 480
+        }
+        return if (portrait) short to long else long to short
+    }
+
+    data class Phone(val address: String, val name: String)
+
+    private val ADDRESS = Regex("(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}")
+
+    fun parsePhones(payload: ByteArray): List<Phone> =
+        String(payload, Charsets.UTF_8).trimEnd('\u0000').lines().mapNotNull { line ->
+            val address = ADDRESS.matchAt(line, 0)?.value ?: return@mapNotNull null
+            Phone(address, line.substring(address.length).trim().ifEmpty { address })
+        }
+
+    fun parseAddress(payload: ByteArray): String? =
+        String(payload, Charsets.UTF_8).trimEnd('\u0000').trim().takeIf { ADDRESS.matches(it) }
+
+    fun connectPhone(address: String): ByteArray = addressed(TYPE_CONNECT_PHONE, address)
+
+    fun forgetPhone(address: String): ByteArray = addressed(TYPE_FORGET_PHONE, address)
+
+    private fun addressed(type: Int, address: String): ByteArray {
+        require(ADDRESS.matches(address))
+        return CarPlayBoxFrameCodec.encode(type, address.toByteArray(Charsets.US_ASCII))
+    }
+
+    fun disconnectPhone(): ByteArray = CarPlayBoxFrameCodec.encode(TYPE_DISCONNECT_PHONE)
+
     fun heartbeat(): ByteArray = CarPlayBoxFrameCodec.encode(TYPE_HEARTBEAT)
 
     fun command(n: Int): ByteArray =
@@ -66,9 +158,9 @@ object CarPlayBoxMessages {
     fun touch(action: Int, x: Int, y: Int, flags: Int): ByteArray =
         CarPlayBoxFrameCodec.encode(TYPE_TOUCH, le(16).putInt(action).putInt(x).putInt(y).putInt(flags).array())
 
-    fun micAudio(pcm: ByteArray, length: Int = pcm.size): ByteArray {
+    fun micAudio(pcm: ByteArray, length: Int = pcm.size, decodeType: Int = DECODE_TYPE_MIC): ByteArray {
         val b = le(AUDIO_HEADER_SIZE + length)
-        b.putInt(DECODE_TYPE_MIC).putFloat(0.0f).putInt(AUDIO_TYPE_MIC).put(pcm, 0, length)
+        b.putInt(decodeType).putFloat(0.0f).putInt(AUDIO_TYPE_MIC).put(pcm, 0, length)
         return CarPlayBoxFrameCodec.encode(TYPE_AUDIO, b.array())
     }
 
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxName.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxName.kt
new file mode 100644
index 0000000..ae9e25e
--- /dev/null
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxName.kt
@@ -0,0 +1,17 @@
+package com.andrerinas.openheadunit.connection.carplaybox
+
+/**
+ * The Bluetooth name the user picks for the box. The box pastes it into a root shell command
+ * unescaped, so nothing but these characters may ever reach it, whatever the setting holds.
+ */
+object CarPlayBoxName {
+    /** The box keeps it in 16 bytes, the last one a NUL. */
+    const val MAX_LENGTH = 15
+    private val SAFE = Regex("[A-Za-z0-9]([A-Za-z0-9 -]{0,${MAX_LENGTH - 2}}[A-Za-z0-9])?")
+
+    fun isSafe(name: String): Boolean = SAFE.matches(name)
+
+    /** The name to send, or null when none is picked, it is unsafe, or the box has it already. */
+    fun toSend(picked: String, reported: String): String? =
+        picked.takeIf { isSafe(it) && reported != it && !reported.startsWith("$it-") }
+}
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhoneInfo.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhoneInfo.kt
new file mode 100644
index 0000000..5124860
--- /dev/null
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhoneInfo.kt
@@ -0,0 +1,85 @@
+package com.andrerinas.openheadunit.connection.carplaybox
+
+import androidx.annotation.DrawableRes
+import androidx.annotation.StringRes
+import com.andrerinas.openheadunit.R
+import org.json.JSONObject
+
+/**
+ * Which phone is on the box and what it runs. A name can be its owner's, so it goes to the screen
+ * only, never to a log line or a report.
+ */
+object CarPlayBoxPhoneInfo {
+
+    enum class Kind(@StringRes val label: Int, @DrawableRes val logo: Int, @StringRes val noName: Int) {
+        ANDROID_AUTO(R.string.projection_platform_android_auto, R.drawable.ic_launch_white, R.string.carplay_box_android_phone),
+        CARPLAY(R.string.carplay_box_kind_carplay, R.drawable.ic_carplay_white, R.string.carplay_box_iphone),
+    }
+
+    /** What the screens show. [name] is null until the box sends one, and may stay so. */
+    data class Shown(val kind: Kind?, val name: String?)
+
+    /** One BoxSettings report: about the connected phone ([address], [name], [model]), or the kinds of the known ones. */
+    data class Report(
+        val address: String?, val name: String?, val model: String?, val isPhone: Boolean, val kinds: Map<String, Kind>,
+    )
+
+    fun kindOf(phoneType: Int?): Kind? = when (phoneType) {
+        CarPlayBoxMessages.PHONE_TYPE_ANDROID_AUTO -> Kind.ANDROID_AUTO
+        CarPlayBoxMessages.PHONE_TYPE_CARPLAY -> Kind.CARPLAY
+        else -> null
+    }
+
+    private fun kindOf(text: String): Kind? = when {
+        text.startsWith("AndroidAuto") -> Kind.ANDROID_AUTO
+        text.startsWith("CarPlay") -> Kind.CARPLAY
+        else -> null
+    }
+
+    fun parse(payload: ByteArray): Report? {
+        val json = try {
+            JSONObject(String(payload, Charsets.UTF_8).trimEnd('\u0000'))
+        } catch (e: Exception) {
+            return null
+        }
+        fun text(key: String) = json.optString(key).trim().ifEmpty { null }
+        val kinds = HashMap<String, Kind>()
+        json.optJSONArray("DevList")?.let { list ->
+            for (i in 0 until list.length()) {
+                val device = list.optJSONObject(i) ?: continue
+                kindOf(device.optString("type"))?.let { kinds[device.optString("id").uppercase()] = it }
+            }
+        }
+        return Report(
+            address = text("btMacAddr")?.let { CarPlayBoxMessages.parseAddress(it.toByteArray()) },
+            // In the box's own report this is the name of the box.
+            name = text("btName"), model = text("MDModel"), isPhone = json.has("MDModel"), kinds = kinds,
+        )
+    }
+
+    /**
+     * The Bluetooth name first, then the model. [listed] is left out when its phone is known to run
+     * the other kind: it is then still the phone before this one.
+     */
+    fun shown(kind: Kind?, listed: CarPlayBoxMessages.Phone?, listedKind: Kind?, report: Report?): Shown {
+        val fromList = listed?.takeIf { it.name != it.address && (kind == null || listedKind == null || listedKind == kind) }?.name
+        return Shown(kind, fromList ?: report?.name ?: report?.model?.let { readableModel(it) })
+    }
+
+    /** Null for a model code that says nothing to a driver. */
+    fun readableModel(model: String): String? = when {
+        model.startsWith("iPhone") && ',' in model -> IPHONES[model.removePrefix("iPhone")]?.let { "iPhone $it" }
+        model.contains("SM-", ignoreCase = true) -> null
+        else -> model
+    }
+
+    private val IPHONES = mapOf(
+        "12,1" to "11", "12,3" to "11 Pro", "12,5" to "11 Pro Max", "12,8" to "SE",
+        "13,1" to "12 mini", "13,2" to "12", "13,3" to "12 Pro", "13,4" to "12 Pro Max",
+        "14,4" to "13 mini", "14,5" to "13", "14,2" to "13 Pro", "14,3" to "13 Pro Max", "14,6" to "SE",
+        "14,7" to "14", "14,8" to "14 Plus", "15,2" to "14 Pro", "15,3" to "14 Pro Max",
+        "15,4" to "15", "15,5" to "15 Plus", "16,1" to "15 Pro", "16,2" to "15 Pro Max",
+        "17,3" to "16", "17,4" to "16 Plus", "17,1" to "16 Pro", "17,2" to "16 Pro Max", "17,5" to "16e",
+        "18,3" to "17", "18,1" to "17 Pro", "18,2" to "17 Pro Max", "18,4" to "Air",
+    )
+}
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhonesDialog.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhonesDialog.kt
new file mode 100644
index 0000000..75a6877
--- /dev/null
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhonesDialog.kt
@@ -0,0 +1,73 @@
+package com.andrerinas.openheadunit.connection.carplaybox
+
+import android.app.Dialog
+import android.content.Context
+import com.andrerinas.openheadunit.R
+import com.andrerinas.openheadunit.main.HomeActionDialog
+import com.andrerinas.openheadunit.main.HomeActionDialog.Action
+import com.andrerinas.openheadunit.utils.HomeUiHelper
+
+/**
+ * The phones the dongle knows, with what they run, to switch to one, and ways to disconnect, pair another or forget one.
+ * [onShown] gets each dialog as it opens, so the screen under it can close the one that is up.
+ */
+class CarPlayBoxPhonesDialog(
+    private val context: Context,
+    private val box: CarPlayBoxManager,
+    private val palette: HomeUiHelper.Palette,
+    private val onShown: (Dialog) -> Unit,
+) {
+    fun show() {
+        val rows = phoneRows(destructive = false) { box.choosePhone(it.address) }
+        val pair = Action(
+            context.getString(R.string.carplay_box_pair_new),
+            context.getString(R.string.carplay_box_pair_new_detail, box.boxBtName.value ?: "AutoKit"),
+            R.drawable.ic_add_white, destructive = false,
+        ) { box.pairNewPhone() }
+        val link = when {
+            box.phoneOff.value -> Action(
+                context.getString(R.string.carplay_box_connect_again), null, R.drawable.ic_link_white, destructive = false,
+            ) { box.connectAgain() }
+            (box.state.value as? CarPlayBoxLinkSession.Phase.Linked)?.phoneConnected == true -> Action(
+                context.getString(R.string.carplay_box_disconnect),
+                context.getString(R.string.carplay_box_disconnect_detail),
+                R.drawable.ic_close_white, destructive = false,
+            ) { box.disconnectPhone() }
+            else -> null
+        }
+        val forget = Action(
+            context.getString(R.string.carplay_box_forget), null, R.drawable.ic_home_delete, destructive = true,
+        ) { showForget() }
+        open(context.getString(R.string.carplay_box_choose_phone), (if (box.phoneOff.value) listOfNotNull(link) + rows else rows + listOfNotNull(link)) + pair + listOfNotNull(forget.takeIf { rows.isNotEmpty() }))
+    }
+
+    private fun showForget() =
+        open(context.getString(R.string.carplay_box_forget), phoneRows(destructive = true) { confirmForget(it) })
+
+    private fun confirmForget(phone: CarPlayBoxMessages.Phone) {
+        val confirm = Action(
+            context.getString(R.string.carplay_box_forget_confirm),
+            context.getString(R.string.carplay_box_forget_detail),
+            R.drawable.ic_home_delete, destructive = true,
+        ) { box.forgetPhone(phone.address) }
+        open(context.getString(R.string.carplay_box_forget_question, phone.name), listOf(confirm))
+    }
+
+    private fun phoneRows(destructive: Boolean, run: (CarPlayBoxMessages.Phone) -> Unit): List<Action> {
+        val connected = box.connectedPhone
+        return box.phones.map { phone ->
+            val kind = box.kindOf(phone)
+            val isOn = phone.address.equals(connected, ignoreCase = true)
+            Action(
+                phone.name,
+                listOfNotNull(
+                    kind?.let { context.getString(it.label) },
+                    if (isOn) context.getString(R.string.carplay_box_phone_connected) else null,
+                ).joinToString(", ").ifEmpty { null },
+                kind?.logo ?: R.drawable.ic_phone, destructive, checked = isOn,
+            ) { run(phone) }
+        }
+    }
+
+    private fun open(title: String, rows: List<Action>) = onShown(HomeActionDialog.show(context, title, rows, palette))
+}
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicy.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicy.kt
index 87fb16e..9d2a052 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicy.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicy.kt
@@ -1,6 +1,7 @@
 package com.andrerinas.openheadunit.connection.carplaybox
 
 import com.andrerinas.openheadunit.connection.usb.UsbDeviceIdentityPolicy.Device
+import com.andrerinas.openheadunit.utils.Settings
 import java.util.Locale
 
 /** Which USB devices are a CarPlay box, and whether an attach may open one. */
@@ -94,6 +95,30 @@ object CarPlayBoxPolicy {
         !userRequested &&
             (handedOff == deviceName || (userExitAgeMs != null && userExitAgeMs <= REATTACH_AFTER_EXIT_MS))
 
+    /**
+     * Leaving a box session never ends it: its phone would not be let back in until the box is plugged
+     * in again, and the setting that chooses this is hidden while this app is the launcher.
+     */
+    fun exitAction(chosen: Settings.ExitAction): Settings.ExitAction =
+        if (chosen == Settings.ExitAction.DISCONNECT) Settings.ExitAction.APP_HOME else chosen
+
+    /** What the home screen says about the box: nothing, that it looks for the phone, that the phone is on, or that the user disconnected it. */
+    enum class HomeStatus { NONE, WAITING, CONNECTED, OFF }
+
+    fun homeStatus(phase: CarPlayBoxLinkSession.Phase, phoneOff: Boolean = false): HomeStatus = when (phase) {
+        is CarPlayBoxLinkSession.Phase.Linked -> when {
+            phoneOff -> HomeStatus.OFF
+            phase.phoneConnected -> HomeStatus.CONNECTED
+            else -> HomeStatus.WAITING
+        }
+        CarPlayBoxLinkSession.Phase.Opening -> if (phoneOff) HomeStatus.OFF else HomeStatus.WAITING
+        else -> HomeStatus.NONE
+    }
+
+    /** A Disconnect outlives the box's own reset, but not a box that was away longer, as when the car was off. */
+    fun staysOff(phoneOff: Boolean, endedAgeMs: Long, userRequested: Boolean): Boolean =
+        phoneOff && !userRequested && endedAgeMs <= REATTACH_AFTER_EXIT_MS
+
     enum class RowTap { RaiseScreen, Start, SettingOff }
 
     /** What a tap on a box row in the USB list does. It never asks for the Android Auto switch. */
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxSinks.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxSinks.kt
index 7defb7d..774a484 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxSinks.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxSinks.kt
@@ -5,6 +5,7 @@ import android.media.AudioAttributes
 import android.media.AudioFocusRequest
 import android.media.AudioManager
 import android.os.Build
+import android.os.SystemClock
 import com.andrerinas.openheadunit.aap.protocol.AudioConfigs
 import com.andrerinas.openheadunit.aap.protocol.Channel
 import com.andrerinas.openheadunit.decoder.audio.AudioDecoder
@@ -28,6 +29,12 @@ interface BoxAudioSink {
     fun open()
     fun configure(channel: Int, format: CarPlayBoxAudioFormat.Format)
     fun write(channel: Int, buf: ByteArray, off: Int, len: Int)
+    /** The box's own word that a kind of sound starts or stops. */
+    fun command(n: Int) = Unit
+    /** Called when another player on the unit takes the sound for good while the phone's music plays. */
+    fun onMusicTakenOver(callback: () -> Unit) = Unit
+    /** Applies the saved loudness to what is playing now. */
+    fun updateGains() = Unit
     fun close()
 }
 
@@ -74,6 +81,7 @@ interface BoxAudioFocus {
     /** [carUsage] non-null asks with that usage instead of the one [stream] maps to. */
     fun request(stream: Int, focusGain: Int, carUsage: AudioRoutingPolicy.CarUsage? = null)
     fun abandon()
+    fun onLost(callback: () -> Unit) = Unit
 }
 
 object NoOpBoxAudioFocus : BoxAudioFocus {
@@ -91,7 +99,19 @@ class AndroidBoxAudioFocus(context: Context) : BoxAudioFocus {
     private val lock = Any()
     private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
         AppLog.i("CarPlayAudioFocus: focus change=$change")
+        if (change == AudioManager.AUDIOFOCUS_LOSS) {
+            synchronized(lock) {
+                activeRequest = null
+                activeStream = null
+                activeGain = null
+            }
+            lost?.invoke()
+        }
     }
+    @Volatile private var lost: (() -> Unit)? = null
+
+    override fun onLost(callback: () -> Unit) { lost = callback }
+
     private var activeRequest: Any? = null // AudioFocusRequest on API 26+
     private var activeStream: Int? = null
     private var activeGain: Int? = null
@@ -155,34 +175,102 @@ class AudioDecoderBoxSink(
     private val audioDecoder: AudioDecoder,
     private val settings: Settings,
     private val focus: BoxAudioFocus = NoOpBoxAudioFocus,
+    private val clock: () -> Long = { SystemClock.elapsedRealtime() },
 ) : BoxAudioSink {
 
     private var session: AudioDecoder.PlaybackSession? = null
 
+    // What is sounding now, so the unit's radio is paused for each start and not only for the first.
+    private val soundLock = Any()
+    private val outputs = HashMap<Int, Pair<Int, AudioRoutingPolicy.CarUsage?>>()
+    private val sounding = HashSet<Int>()
+    private val lastWriteAt = HashMap<Int, Long>()
+    private var focusFor: Int? = null
+    @Volatile private var takenOver: (() -> Unit)? = null
+
+    init { focus.onLost { focusLost() } }
+
+    override fun onMusicTakenOver(callback: () -> Unit) { takenOver = callback }
+
+    override fun command(n: Int) {
+        val (channel, starts) = when (n) {
+            CarPlayBoxMessages.AUDIO_CMD_CALL_START, CarPlayBoxMessages.AUDIO_CMD_ASSISTANT_START -> Channel.ID_AU2 to true
+            CarPlayBoxMessages.AUDIO_CMD_CALL_STOP, CarPlayBoxMessages.AUDIO_CMD_ASSISTANT_STOP -> Channel.ID_AU2 to false
+            CMD_NAVIGATION_START -> Channel.ID_AU1 to true
+            CMD_NAVIGATION_STOP -> Channel.ID_AU1 to false
+            CMD_MUSIC_START -> Channel.ID_AUD to true
+            CMD_MUSIC_STOP -> Channel.ID_AUD to false
+            else -> return
+        }
+        synchronized(soundLock) {
+            val stopped = !starts && sounding.remove(channel)
+            // The next write then counts as a start, however soon it comes. Not after a stop that only
+            // follows the radio taking over: the last of the music would take the sound straight back.
+            if (starts || stopped) lastWriteAt.remove(channel)
+            if (stopped) updateFocus()
+        }
+    }
+
+    private fun startSounding(channel: Int) {
+        if (sounding.add(channel)) updateFocus()
+    }
+
+    /** Music outranks the rest: a prompt or a call over it must not trade its lasting focus for a short one. */
+    private fun updateFocus() {
+        val top = listOf(Channel.ID_AUD, Channel.ID_AU2, Channel.ID_AU1).firstOrNull { it in sounding }
+        if (top == focusFor) return
+        focusFor = top
+        val output = outputs[top]
+        if (top == null || output == null) focus.abandon()
+        else focus.request(output.first, focusGainFor(top), output.second)
+    }
+
+    private fun focusLost() {
+        val music = synchronized(soundLock) {
+            val last = lastWriteAt[Channel.ID_AUD]
+            val playing = Channel.ID_AUD in sounding && last != null && clock() - last < RESUME_GAP_MS
+            sounding.clear()
+            focusFor = null
+            playing
+        }
+        if (music) takenOver?.invoke()
+    }
+
     override fun open() {
         if (!settings.enableAudioSink) return
         session = audioDecoder.openSession(AudioDecoder.PlaybackCallbacks())
     }
 
+    private fun gainFor(channel: Int): Float {
+        val offset = when (channel) {
+            Channel.ID_AUD -> settings.mediaVolumeOffset
+            Channel.ID_AU1 -> settings.guidanceVolumeOffset
+            Channel.ID_AU2 -> settings.systemVolumeOffset
+            else -> 0
+        }
+        return (1.0f + (offset / 100.0f)).coerceIn(0.0f, 2.5f)
+    }
+
+    override fun updateGains() {
+        val s = session ?: return
+        for (channel in listOf(Channel.ID_AUD, Channel.ID_AU1, Channel.ID_AU2)) audioDecoder.setGain(channel, gainFor(channel), s)
+    }
+
     override fun configure(channel: Int, format: CarPlayBoxAudioFormat.Format) {
         if (!settings.enableAudioSink) return
         val s = session ?: return
         // Car usages replace the stream choices; see AudioRoutingPolicy. Null keeps the streams.
         val carUsage = if (settings.usesCarAudioUsages) AudioRoutingPolicy.carOutput(channel) else null
         val stream = carUsage?.legacyStream ?: AudioConfigs.stream(channel, settings)
-        focus.request(stream, focusGainFor(channel), carUsage)
-        val offset = when (channel) {
-            Channel.ID_AUD -> settings.mediaVolumeOffset
-            Channel.ID_AU1 -> settings.guidanceVolumeOffset
-            Channel.ID_AU2 -> settings.systemVolumeOffset
-            else -> 0
+        synchronized(soundLock) {
+            outputs[channel] = stream to carUsage
+            startSounding(channel)
         }
-        val gain = (1.0f + (offset / 100.0f)).coerceIn(0.0f, 2.5f)
         audioDecoder.stop(channel, s)
         audioDecoder.start(
             channel, stream, format.sampleRate, 16, format.channels,
             isAac = format.isAac,
-            gain = gain,
+            gain = gainFor(channel),
             audioLatencyMultiplier = settings.audioLatencyMultiplier,
             audioQueueCapacity = settings.audioQueueCapacity,
             attachHwDspEqualizer = settings.attachHwDspEqualizer,
@@ -190,25 +278,44 @@ class AudioDecoderBoxSink(
             isAdts = false,
             session = s,
             carUsage = carUsage,
+            slowStart = channel == Channel.ID_AUD,
         )
     }
 
     override fun write(channel: Int, buf: ByteArray, off: Int, len: Int) {
         if (!settings.enableAudioSink) return
         val s = session ?: return
+        synchronized(soundLock) {
+            val now = clock()
+            val last = lastWriteAt.put(channel, now)
+            // Sound still in flight after the radio took over must not take it straight back.
+            if (last == null || now - last >= RESUME_GAP_MS) startSounding(channel)
+        }
         audioDecoder.decode(channel, buf, off, len, s)
     }
 
     override fun close() {
         session?.let { audioDecoder.closeSession(it) }
         session = null
-        focus.abandon()
+        synchronized(soundLock) {
+            outputs.clear()
+            sounding.clear()
+            lastWriteAt.clear()
+            focusFor = null
+            focus.abandon()
+        }
     }
 
     companion object {
+        const val RESUME_GAP_MS = 1000L
+        private const val CMD_NAVIGATION_START = 6
+        private const val CMD_NAVIGATION_STOP = 7
+        private const val CMD_MUSIC_START = 10
+        private const val CMD_MUSIC_STOP = 11
+
+        /** Short sounds pause the radio too: many units ignore a request to only lower it. */
         internal fun focusGainFor(channel: Int): Int = when (channel) {
-            Channel.ID_AU1 -> AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
-            Channel.ID_AU2 -> AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
+            Channel.ID_AU1, Channel.ID_AU2 -> AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
             else -> AudioManager.AUDIOFOCUS_GAIN
         }
     }
@@ -221,7 +328,13 @@ class MicRecorderBoxMic(private val micRecorder: MicRecorder) : BoxMic {
             override fun onMicDataAvailable(mic_buf: ByteArray, mic_audio_len: Int, peak: Int) =
                 onData(mic_buf, mic_audio_len)
         }
-        MicRecorder.postLifecycle { micRecorder.start() }
+        MicRecorder.postLifecycle {
+            val error = micRecorder.start()
+            if (error != 0) {
+                AppLog.w("CarPlayBox: microphone did not start ($error)")
+                MicRecorder.lastResult = error
+            }
+        }
     }
 
     override fun stop() {
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxSteps.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxSteps.kt
new file mode 100644
index 0000000..68e535d
--- /dev/null
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxSteps.kt
@@ -0,0 +1,41 @@
+package com.andrerinas.openheadunit.connection.carplaybox
+
+/** Turns the box's own reports into short lines for the wait screen, so one photo shows where it stops. */
+object CarPlayBoxSteps {
+    const val KEEP = 12
+    private const val TYPE_PHASE = CarPlayBoxMessages.TYPE_PHASE
+    private const val TYPE_BT_CONNECTING = 0x23
+    private const val TYPE_BT_CONNECTED = 0x24
+    private const val TYPE_BT_DISCONNECTED = 0x25
+    private val WIFI_CHANNEL = Regex("\"WiFiChannel\":\\s*(\\d+)")
+
+    /** Null for frames that say nothing about the connection. Phones are named by their address's end only. */
+    fun describe(type: Int, payload: ByteArray): String? = when (type) {
+        CarPlayBoxMessages.TYPE_OPEN -> "dongle answered"
+        CarPlayBoxMessages.TYPE_SOFTWARE_VERSION -> "firmware ${CarPlayBoxMessages.parseSoftwareVersion(payload)}"
+        CarPlayBoxMessages.TYPE_BOX_SETTINGS ->
+            WIFI_CHANNEL.find(String(payload, Charsets.UTF_8))?.let { "dongle Wi-Fi channel ${it.groupValues[1]}" }
+        TYPE_BT_CONNECTING -> "Bluetooth: calling phone ${phone(payload)}"
+        TYPE_BT_CONNECTED -> "Bluetooth: phone ${phone(payload)} CONNECTED"
+        TYPE_BT_DISCONNECTED -> "Bluetooth: phone link closed"
+        CarPlayBoxMessages.TYPE_PLUGGED -> when (val t = CarPlayBoxMessages.parsePluggedPhoneType(payload)) {
+            CarPlayBoxMessages.PHONE_TYPE_ANDROID_AUTO -> "phone ready: Android Auto"
+            CarPlayBoxMessages.PHONE_TYPE_CARPLAY -> "phone ready: CarPlay"
+            else -> "phone ready: type $t"
+        }
+        CarPlayBoxMessages.TYPE_UNPLUGGED -> "phone left"
+        TYPE_PHASE -> CarPlayBoxMessages.parseCommand(payload)?.let { "phase $it" }
+        CarPlayBoxMessages.TYPE_COMMAND -> when (val n = CarPlayBoxMessages.parseCommand(payload)) {
+            3 -> "phone: Exit pressed"
+            1003 -> "dongle is looking for phones"
+            1004 -> "search ended, a phone was found"
+            1005 -> "search ended, no phone answered"
+            1009 -> "phone JOINED the dongle's Wi-Fi"
+            1010 -> "Wi-Fi link closed"
+            else -> n?.takeIf { it > 1005 }?.let { "report $it" }
+        }
+        else -> null
+    }
+
+    private fun phone(payload: ByteArray): String = String(payload, Charsets.UTF_8).trimEnd('\u0000').takeLast(5)
+}
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/projection/StandardUsbProjectionConnection.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/projection/StandardUsbProjectionConnection.kt
index 57013ac..690e097 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/projection/StandardUsbProjectionConnection.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/projection/StandardUsbProjectionConnection.kt
@@ -17,6 +17,8 @@ class StandardUsbProjectionConnection(
     // Debug only: a one-shot fault armed through the automation receiver, never a visible setting.
     private val readFaultArmed: () -> Boolean = { false },
     private val disarmReadFault: () -> Unit = {},
+    /** Set the configuration again before the claim, so both ends start their endpoints from zero. */
+    private val resetConfiguration: Boolean = false,
 ) :
     AbstractUsbProjectionConnection(usbMgr, device) {
 
@@ -115,6 +117,9 @@ class StandardUsbProjectionConnection(
                 throw UsbOpenException("No usb interfaces")
             }
             AppLog.i("interfaceCount: $interfaceCount")
+            if (resetConfiguration && device.configurationCount > 0) {
+                AppLog.i("USB configuration set again: ${usbDeviceConnection!!.setConfiguration(device.getConfiguration(0))}")
+            }
             usbInterface = device.getInterface(0)
 
             if (!usbDeviceConnection!!.claimInterface(usbInterface, true)) {
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/usb/UsbLauncherManager.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/usb/UsbLauncherManager.kt
index 554777e..3c86bb8 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/usb/UsbLauncherManager.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/usb/UsbLauncherManager.kt
@@ -737,12 +737,22 @@ class UsbLauncherManager(val service: AapService) {
      *                [UsbPlugInPolicy] allows it; an accessory identity is always connected.
      *                The connection type selection is asked first, for every trigger.
      */
+    /** Says on screen what became of the dongle, since a refusal otherwise looks like nothing happened. */
+    private fun sayDongle(what: String) =
+        ToastUtils.showToast(service, "Dongle found: $what", Toast.LENGTH_LONG, force = true)
+
     /**
      * Opens, asks for or refuses a CarPlay box. False when [device] is not a box, or the setting
      * is off and the device falls through to the Android Auto rules.
      */
     internal fun handleCarPlayBox(device: UsbDevice, userRequested: Boolean = false): Boolean {
-        if (!CarPlayBoxPolicy.isBox(UsbDeviceCompat.describe(device))) return false
+        if (!CarPlayBoxPolicy.isBox(UsbDeviceCompat.describe(device))) {
+            if (device.vendorId == CARLINKIT_VID) {
+                AppLog.w("CarPlayBox: ${CarPlayBoxPolicy.label(device.vendorId, device.productId)} is not a box: ${UsbDeviceCompat.describe(device)}")
+                sayDongle("not recognised (${CarPlayBoxPolicy.label(device.vendorId, device.productId)})")
+            }
+            return false
+        }
         val settings = App.provide(service).settings
         val id = CarPlayBoxPolicy.label(device.vendorId, device.productId)
         AppLog.i("CarPlayBox: box $id attached; setting ${if (settings.carPlayBoxEnabled) "on" else "off"}")
@@ -759,6 +769,13 @@ class UsbLauncherManager(val service: AapService) {
             hasPermission = usbManager.hasPermission(device),
             userRequested = userRequested,
         )
+        when (verdict) {
+            CarPlayBoxPolicy.Attach.Disabled -> sayDongle("turn on \"CarPlay box\" in settings")
+            CarPlayBoxPolicy.Attach.AskPermission -> sayDongle("allow USB access")
+            CarPlayBoxPolicy.Attach.Open -> sayDongle("starting, keep the phone unlocked")
+            CarPlayBoxPolicy.Attach.UserExited -> sayDongle("closed by you, plug it in again")
+            else -> {}
+        }
         when (verdict) {
             CarPlayBoxPolicy.Attach.NotABox, CarPlayBoxPolicy.Attach.Disabled -> return false
             CarPlayBoxPolicy.Attach.AlreadyLive, CarPlayBoxPolicy.Attach.UserExited ->
@@ -767,13 +784,15 @@ class UsbLauncherManager(val service: AapService) {
                 AppLog.i("CarPlayBox: refused, an Android Auto session is live")
             CarPlayBoxPolicy.Attach.AskPermission -> askUsbPermission(device, "CarPlayBox")
             CarPlayBoxPolicy.Attach.Open -> {
-                val background = CarPlayBoxPolicy.startsInBackground(
+                val off = box.staysOff(userRequested)
+                val background = off || CarPlayBoxPolicy.startsInBackground(
                     backgroundBox, device.deviceName, userRequested, box.userExitAgeMs(),
                 )
-                if (box.start(id, StandardUsbProjectionConnection(usbManager, device), raiseOnPhone = background)) {
+                if (box.start(id, StandardUsbProjectionConnection(usbManager, device, resetConfiguration = true), raiseOnPhone = background, phoneOff = off)) {
                     backgroundBox = null
                     if (background) AppLog.i("CarPlayBox: box $id waits for a phone with no screen")
-                    else service.raiseCarPlayBox()
+                    else if (userRequested) service.raiseCarPlayBox()
+                    else service.raiseCarPlayBoxAfterPrompt()
                 }
             }
         }
@@ -1225,6 +1244,8 @@ class UsbLauncherManager(val service: AapService) {
          *  when UsbAttachedActivity doesn't fire (common on Chinese MediaTek headunits). */
         const val ATTACH_FALLBACK_DELAY_MS = 2000L
 
+        private const val CARLINKIT_VID = 0x1314
+
         /** The box the attach screen handed to a stopped service, until its session starts. */
         @Volatile var backgroundBox: String? = null
 
diff --git a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AdaptivePcmBuffer.kt b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AdaptivePcmBuffer.kt
index 3f35fe7..696e20a 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AdaptivePcmBuffer.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AdaptivePcmBuffer.kt
@@ -7,7 +7,9 @@ internal class AdaptivePcmBuffer(
     private val channels: Int = 2,
     latencyMultiplier: Int = AudioJitterBufferPolicy.DEFAULT_MULTIPLIER,
     private val isMediaSink: Boolean = false,
-    private val nativeTimeCorrection: Boolean = false
+    private val nativeTimeCorrection: Boolean = false,
+    /** Music from a source that starts while the unit is still busy booting: a deeper, longer opening reserve. */
+    private val slowStart: Boolean = false
 ) {
     private val mediaPrerollDeadlineMs = 1500L
     private val cycleFrames = sampleRate / 100
@@ -15,7 +17,9 @@ internal class AdaptivePcmBuffer(
     // Guidance can receive catch-up bursts too, even while its consumer is running.
     // Every sink needs room for a 1s burst plus its <=400ms reserve. Capacity is not
     // preroll: the playback target/deadline stay independent of this storage bound.
-    private val capacityFrames = sampleRate * 3 / 2
+    private val openingMs = if (slowStart) 900L else 120L
+    private val openingHoldSeconds = if (slowStart) 60L else 10L
+    private val capacityFrames = sampleRate * 3 / 2 + if (slowStart) (sampleRate * openingMs / 1000).toInt() else 0
     private val ring = ShortArray(capacityFrames * channels)
     private val lastGood = ShortArray(cycleSamples)
     private val previousOutput = ShortArray(cycleSamples)
@@ -490,11 +494,11 @@ internal class AdaptivePcmBuffer(
     }
 
     private fun playbackTargetFrames(): Int {
-        // Hold 120ms for the first ten seconds of music, then release 5ms per played second.
+        // Hold the opening reserve (120ms for ten seconds by default) of music, then release 5ms per played second.
         // LatencyRecoveryPolicy repays each small reduction with its existing 1ms overlaps;
         // removing the whole reserve at once would trigger a stale-PCM trim and an audible skip.
-        val releaseSteps = (startupFramesPlayed / sampleRate - 10).coerceAtLeast(0)
-        val startupMs = if (isMediaSink) (120L - releaseSteps * 5).coerceAtLeast(0) else 0L
+        val releaseSteps = (startupFramesPlayed / sampleRate - openingHoldSeconds).coerceAtLeast(0)
+        val startupMs = if (isMediaSink) (openingMs - releaseSteps * 5).coerceAtLeast(0) else 0L
         return maxOf(policy.targetFrames, (startupMs * sampleRate / 1000).toInt())
     }
 
diff --git a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioDecoder.kt b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioDecoder.kt
index 79ed3ca..824cd70 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioDecoder.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioDecoder.kt
@@ -166,7 +166,8 @@ class AudioDecoder {
         isAdts: Boolean = false,
         session: PlaybackSession = activeSession,
         matchingMode: AudioTimeCorrectionMode = AudioTimeCorrectionMode.OHU,
-        carUsage: AudioRoutingPolicy.CarUsage? = null
+        carUsage: AudioRoutingPolicy.CarUsage? = null,
+        slowStart: Boolean = false
     ) {
         if (!accepts(session)) return
         // This decoder is reused across connections. Retiring owners must keep their session's
@@ -211,6 +212,7 @@ class AudioDecoder {
                 channelId = channel,
                 // Music waits longer than a prompt before starting short. See AdaptivePcmBuffer.
                 isMediaSink = channel == com.andrerinas.openheadunit.aap.protocol.Channel.ID_AUD,
+                slowStart = slowStart,
                 ownsMixer = !staticAudioFocus,
                 onPcmActivity = { callbacks.activity(channel, owner) },
                 playbackOwner = owner,
diff --git a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioMixer.kt b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioMixer.kt
index c2fe97c..c71870a 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioMixer.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioMixer.kt
@@ -49,10 +49,10 @@ class AudioMixer(
 
     internal class Channel(val rate: Int, val channels: Int, multiplier: Int, val isMediaSink: Boolean,
                            val onOutputStopped: () -> Unit, matchingMode: AudioTimeCorrectionMode = AudioTimeCorrectionMode.OHU,
-                           onReady: () -> Unit = {},
+                           onReady: () -> Unit = {}, slowStart: Boolean = false,
                            createEngine: () -> TimeStretchEngine = { NativeTimeStretchEngine(matchingMode) }) {
         val buffer = AdaptivePcmBuffer(latencyMultiplier = multiplier, isMediaSink = isMediaSink,
-            nativeTimeCorrection = matchingMode != AudioTimeCorrectionMode.OHU)
+            nativeTimeCorrection = matchingMode != AudioTimeCorrectionMode.OHU, slowStart = slowStart)
         val timeStretch = if (matchingMode == AudioTimeCorrectionMode.OHU) null else
             TimeStretchWorker(matchingMode, buffer, SystemClock::elapsedRealtime, onReady,
                 { AppLog.w("Audio time correction: $it") }, createEngine)
@@ -172,14 +172,15 @@ class AudioMixer(
 
     @Synchronized internal fun registerChannel(channel: Int, sampleRate: Int, channelCount: Int,
                         latencyMultiplier: Int = audioLatencyMultiplier, isMediaSink: Boolean = false,
-                        onOutputStopped: () -> Unit = {}, allowNativeTimeCorrection: Boolean = true): Channel {
+                        onOutputStopped: () -> Unit = {}, allowNativeTimeCorrection: Boolean = true,
+                        slowStart: Boolean = false): Channel {
         val effectiveMode = matchingMode.forSink(isMediaSink, allowNativeTimeCorrection) {
             NativeTimeStretch.supported
         }
         if (effectiveMode != matchingMode)
             AppLog.i("Audio time correction: selected=${matchingMode.preferenceValue}, effective=ohu (non-media, AAC or unavailable native engine)")
         return Channel(sampleRate, channelCount, latencyMultiplier, isMediaSink, onOutputStopped, effectiveMode,
-            { if (feedSignal.availablePermits() == 0) feedSignal.release() }).also {
+            { if (feedSignal.availablePermits() == 0) feedSignal.release() }, slowStart).also {
             channels[channel] = it
             channelSnapshot = channels.values.toTypedArray()
         }
diff --git a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioTrackWrapper.kt b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioTrackWrapper.kt
index 27c1473..500fc87 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioTrackWrapper.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/AudioTrackWrapper.kt
@@ -29,7 +29,8 @@ class AudioTrackWrapper(
     private val onPcmActivity: () -> Unit = {},
     internal val playbackOwner: Any = Any(),
     private val onOwnerRetired: () -> Unit = {},
-    private val isAdts: Boolean = false
+    private val isAdts: Boolean = false,
+    slowStart: Boolean = false
 ) {
     init {
         require(bitDepth == 16) { "The advertised audio sinks require PCM16" }
@@ -50,7 +51,8 @@ class AudioTrackWrapper(
     private val trackChannelCount = channelCount
     private val bytesPerFrame = channelCount * 2
     private val mixerChannel = mixer.registerChannel(channelId, sampleRate, channelCount,
-        audioLatencyMultiplier, isMediaSink, onOwnerRetired, allowNativeTimeCorrection = !isAac).also { it.gain = gain }
+        audioLatencyMultiplier, isMediaSink, onOwnerRetired, allowNativeTimeCorrection = !isAac,
+        slowStart = slowStart).also { it.gain = gain }
     private var ownerRetired = false
     @Volatile private var isRunning = true
     @Volatile private var decoder: MediaCodec? = null
diff --git a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/MicRecorder.kt b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/MicRecorder.kt
index 5c4dff5..97da493 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/MicRecorder.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/decoder/audio/MicRecorder.kt
@@ -25,6 +25,8 @@ import com.andrerinas.openheadunit.utils.Settings
 
 class MicRecorder(
     private val context: Context,
+    /** Bytes handed on at a time, at the announced rate. Null hands on the whole hardware buffer. */
+    private val readBytes: Int? = null,
     private val enqueueLifecycle: (() -> Unit) -> Unit = ::postLifecycle
 ) {
 
@@ -86,6 +88,7 @@ class MicRecorder(
         var bytes = 0L
         var emptyReads = 0
         var peak = 0
+        var boost = 1
     }
     @Volatile private var activeCapture: CaptureRun? = null
     var listener: Listener? = null
@@ -102,6 +105,17 @@ class MicRecorder(
         private val lifecycle = java.util.concurrent.Executors.newSingleThreadExecutor { job ->
             Thread(job, "mic_lifecycle").apply { isDaemon = true }
         }
+        /** Makes 16-bit little-endian samples [times] louder in place, holding at the limit instead of wrapping. */
+        internal fun boostPcm16(buf: ByteArray, len: Int, times: Int) {
+            if (times == 1) return
+            for (i in 0 until len - 1 step 2) {
+                val sample = ((buf[i + 1].toInt() shl 8) or (buf[i].toInt() and 0xFF)) * times
+                val held = sample.coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
+                buf[i] = held.toByte()
+                buf[i + 1] = (held shr 8).toByte()
+            }
+        }
+
         internal fun postLifecycle(job: () -> Unit) { lifecycle.execute(job) }
 
         // Sentinel value stored in settings to indicate Bluetooth SCO mode
@@ -117,6 +131,14 @@ class MicRecorder(
         var holdsCommunicationMode = false
             private set
 
+        /** The last recording's loudest sample, or the negative error that kept it from starting. Null before one. */
+        @Volatile
+        var lastResult: Int? = null
+
+        /** How long the last recording ran. */
+        @Volatile
+        var lastSeconds = 0
+
         /** RECORD_AUDIO is missing, or a ROM has revoked its app-op. */
         const val ERROR_NO_PERMISSION = -3
 
@@ -171,7 +193,11 @@ class MicRecorder(
         val run = activeCapture
         activeCapture = null
         run?.thread?.interrupt()
-        if (run != null) logCaptureSummary(run)
+        if (run != null) {
+            logCaptureSummary(run)
+            lastSeconds = ((SystemClock.elapsedRealtime() - run.startedMs + 500) / 1000).toInt()
+            lastResult = run.peak
+        }
         val record = audioRecord
         audioRecord = null
         if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && run != null) {
@@ -255,6 +281,7 @@ class MicRecorder(
         val bytes = if (converter == null) run.buffer else run.wireBuffer
         val wireLen = converter?.decimate(run.buffer, len, bytes) ?: len
         if (wireLen > 0) {
+            boostPcm16(bytes, wireLen, run.boost)
             val peak = peakAmplitude(bytes, wireLen)
             run.peak = maxOf(run.peak, peak)
             run.listener?.onMicDataAvailable(bytes, wireLen, peak)
@@ -538,7 +565,9 @@ class MicRecorder(
                 logRoutedDevice(audioRecord)
             }
 
-            val run = CaptureRun(audioRecord!!, source, micBufferSize, decimationFactor, listener)
+            val run = CaptureRun(audioRecord!!, source, readBytes?.times(decimationFactor) ?: micBufferSize,
+                decimationFactor, listener)
+            run.boost = settings.micBoost
             run.thread = Thread({
                 requestAudioThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
                 try {
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/AppDrawerFragment.kt b/app/src/main/java/com/andrerinas/openheadunit/main/AppDrawerFragment.kt
index 8e97638..4a8a42e 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/AppDrawerFragment.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/AppDrawerFragment.kt
@@ -418,7 +418,11 @@ class AppDrawerFragment : DialogFragment() {
         PopupMenu(requireContext(), anchor).apply {
             menu.add(R.string.home_add_to_favorites).setOnMenuItemClickListener {
                 val settings = App.provide(requireContext()).settings
-                val updated = FavoriteAppsPolicy.add(settings.homeFavoriteApps, item.favoriteTarget())
+                val slots = settings.homeFavoriteApps
+                val row = slots.take(FavoriteAppsPolicy.SLOT_COUNT)
+                val bar = slots.drop(FavoriteAppsPolicy.SLOT_COUNT)
+                val updated = if (item.favoriteTarget() in bar) slots
+                    else FavoriteAppsPolicy.add(row, item.favoriteTarget())?.plus(bar)
                 if (updated == null) {
                     ToastUtils.showToast(requireContext(), R.string.home_favorites_full, Toast.LENGTH_LONG)
                 } else {
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/FavoriteAppsPolicy.kt b/app/src/main/java/com/andrerinas/openheadunit/main/FavoriteAppsPolicy.kt
index 043c3c0..503ce65 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/FavoriteAppsPolicy.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/FavoriteAppsPolicy.kt
@@ -25,6 +25,9 @@ object FavoriteAppsPolicy {
 
     const val SLOT_COUNT = 4
 
+    /** The slots in the side bar. They follow the row's in Settings.homeFavoriteApps. */
+    const val BAR_SLOT_COUNT = 3
+
     private const val SEPARATOR = ","
     private const val SHORTCUT_SEPARATOR = "|"
     private const val ESCAPED_SEPARATOR = "%2C"
@@ -51,10 +54,25 @@ object FavoriteAppsPolicy {
         else -> SlotState.GONE
     }
 
-    /** Always [SLOT_COUNT] slots, whatever was stored, so a corrupt value never breaks the row. */
-    fun decode(stored: String): List<FavoriteTarget> =
-        stored.split(SEPARATOR).map { decodeEntry(it.trim()) }.take(SLOT_COUNT)
-            .let { it + List(SLOT_COUNT - it.size) { FavoriteTarget.Empty } }
+    /**
+     * Which bar slots show: the ones that hold an app and a single "+". Each connection tile in the
+     * bar takes the place of one, so the bar's tiles stay large enough to hit. Without [showAdd]
+     * there is no "+".
+     */
+    fun shownBarSlots(bar: List<FavoriteTarget>, connectionTiles: Int, showAdd: Boolean = true): Set<Int> {
+        val filled = bar.indices.filter { bar[it] != FavoriteTarget.Empty }
+        val free = if (showAdd) bar.indexOf(FavoriteTarget.Empty) else -1
+        return (filled + listOfNotNull(free.takeIf { it >= 0 })).take(maxOf(0, BAR_SLOT_COUNT - connectionTiles)).toSet()
+    }
+
+    /** Whether the row under the main button has anything to show. */
+    fun rowHasTiles(slots: List<FavoriteTarget>, showAdd: Boolean): Boolean =
+        showAdd || slots.take(SLOT_COUNT).any { it != FavoriteTarget.Empty }
+
+    /** Always [count] slots, whatever was stored, so a corrupt value never breaks the row. */
+    fun decode(stored: String, count: Int = SLOT_COUNT): List<FavoriteTarget> =
+        stored.split(SEPARATOR).map { decodeEntry(it.trim()) }.take(count)
+            .let { it + List(count - it.size) { FavoriteTarget.Empty } }
 
     private fun decodeEntry(entry: String): FavoriteTarget {
         if (entry.isEmpty()) return FavoriteTarget.Empty
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/HomeActionDialog.kt b/app/src/main/java/com/andrerinas/openheadunit/main/HomeActionDialog.kt
index 400133b..126145a 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/HomeActionDialog.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/HomeActionDialog.kt
@@ -36,6 +36,8 @@ object HomeActionDialog {
         @DrawableRes val icon: Int,
         /** Takes something away. Painted in the warning color, and kept after the other rows. */
         val destructive: Boolean,
+        /** The one in use now: a tick at the end of the row. */
+        val checked: Boolean = false,
         val run: () -> Unit
     )
 
@@ -65,6 +67,11 @@ object HomeActionDialog {
             row.findViewById<ImageView>(R.id.home_action_icon).setImageDrawable(tinted(context, action.icon, accent))
             row.findViewById<TextView>(R.id.home_action_title).apply {
                 text = action.title
+                if (action.checked) {
+                    val size = res.getDimensionPixelSize(R.dimen.home_action_icon)
+                    val tick = tinted(context, R.drawable.ic_sym_check, palette.usb)?.apply { setBounds(0, 0, size, size) }
+                    setCompoundDrawables(null, null, tick, null)
+                }
                 setTextColor(accent)
             }
             row.findViewById<TextView>(R.id.home_action_detail).apply {
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/HomeFragment.kt b/app/src/main/java/com/andrerinas/openheadunit/main/HomeFragment.kt
index adf35f3..8ff2677 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/HomeFragment.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/HomeFragment.kt
@@ -64,6 +64,7 @@ import kotlinx.coroutines.Job
 import kotlinx.coroutines.launch
 import com.andrerinas.openheadunit.utils.Settings
 import com.andrerinas.openheadunit.utils.ColorUtils
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxPhonesDialog
 import com.andrerinas.openheadunit.utils.HomeUiHelper
 import com.andrerinas.openheadunit.utils.ProjectionHealthPolicy
 import com.andrerinas.openheadunit.utils.ProjectionHealthStore
@@ -236,7 +237,7 @@ class HomeFragment : Fragment() {
         sidebarAppsButton = container.findViewById(R.id.sidebar_apps_button)
         primaryAction = container.findViewById(R.id.home_primary_action)
         primaryCancel = container.findViewById(R.id.home_primary_cancel)
-        favoriteSlots = HomeUiHelper.favoriteSlotIds.mapNotNull { container.findViewById(it) }
+        favoriteSlots = (HomeUiHelper.favoriteSlotIds + HomeUiHelper.barSlotIds).mapNotNull { container.findViewById(it) }
         pageCount = 1
         widgetRowOverflows = false
         // A fit still waiting on the previous view would never run, and block every later one.
@@ -306,6 +307,16 @@ class HomeFragment : Fragment() {
                 AapService.scanningState.collect { renderHome() }
             }
         }
+        viewLifecycleOwner.lifecycleScope.launch {
+            repeatOnLifecycle(Lifecycle.State.STARTED) {
+                AapService.boxHomeStatus.collect { renderHome() }
+            }
+        }
+        viewLifecycleOwner.lifecycleScope.launch {
+            repeatOnLifecycle(Lifecycle.State.STARTED) {
+                AapService.boxPhone.collect { renderHome() }
+            }
+        }
 
         // The card and the tiles tell the bring-up now, so they follow the tracker the pill reads.
         viewLifecycleOwner.lifecycleScope.launch {
@@ -560,9 +571,16 @@ class HomeFragment : Fragment() {
             decision, chosen, HomePagesPolicy.barCarriesEveryConnection(pageCount)
         )
         HomeUiHelper.applyBar(ctx, root, appSettings, barConnections, palette, decision.tiles)
+        HomeUiHelper.applyBarApps(root, if (appSettings.isCarLauncherActive && appSettings.showHomeFavoriteApps) {
+            FavoriteAppsPolicy.shownBarSlots(
+                appSettings.homeFavoriteApps.drop(FavoriteAppsPolicy.SLOT_COUNT), barConnections.size,
+                appSettings.showAddAppButtons
+            )
+        } else emptySet())
         HomeUiHelper.applyPrimaryCard(
             ctx, root, appSettings, decision, usbPhone?.let { phoneName(it) }, reconnectSecondsLeft, palette,
-            networkLine = ConnectionStageTracker.network.value?.let { networkText(it) }
+            networkLine = ConnectionStageTracker.network.value?.let { networkText(it) },
+            box = AapService.boxHomeStatus.value, boxPhone = AapService.boxPhone.value
         )
         HomeUiHelper.fitDriverBar(root, appSettings.homeButtonScalePercent)
         val waiting = homeWifiStatus?.isWaitingForHotspot == true
@@ -642,6 +660,13 @@ class HomeFragment : Fragment() {
     }
 
     private fun onPrimaryCancelClicked() {
+        val box = AapService.instance?.carPlayBoxManagerIfMade
+        if (box?.isLive == true) {
+            val ctx = context ?: return
+            actionDialog?.dismiss()
+            CarPlayBoxPhonesDialog(ctx, box, HomeUiHelper.palette(ctx, homePalette(ctx).mode)) { actionDialog = it }.show()
+            return
+        }
         // While the card waits for the phone's hotspot, Cancel ends that wait and nothing else:
         // the search the service may be running beside it is the upstream Cancel's to stop.
         if (homeWifiStatus?.isWaitingForHotspot == true) {
@@ -799,7 +824,8 @@ class HomeFragment : Fragment() {
         )
         exitButton.visibility = if (shouldShowExit) View.VISIBLE else View.GONE
         sidebarAppsButton?.visibility = if (!shouldShowExit && isLauncherActive) View.VISIBLE else View.GONE
-        HomeUiHelper.applyFavoritesVisibility(root, isLauncherActive, appSettings.showHomeFavoriteApps)
+        HomeUiHelper.applyFavoritesVisibility(root, isLauncherActive, appSettings.showHomeFavoriteApps &&
+            FavoriteAppsPolicy.rowHasTiles(appSettings.homeFavoriteApps, appSettings.showAddAppButtons))
         if (isLauncherActive) {
             AppDrawerFragment.preload(ctx)
             if (appSettings.showHomeFavoriteApps) loadFavorites()
@@ -1251,7 +1277,7 @@ class HomeFragment : Fragment() {
     /** [available] is false for a shortcut that is kept but cannot be read outside the home role. */
     private data class FavoriteApp(val label: CharSequence, val icon: Drawable, val available: Boolean = true)
 
-    /** Loads only the four favorites, off the main thread: the drawer's full list is not needed here. */
+    /** Loads only the favorites, off the main thread: the drawer's full list is not needed here. */
     private fun loadFavorites() {
         val ctx = requireContext().applicationContext
         val pm = ctx.packageManager
@@ -1259,13 +1285,20 @@ class HomeFragment : Fragment() {
         val targets = appSettings.homeFavoriteApps
         viewLifecycleOwner.lifecycleScope.launch {
             val apps = withContext(Dispatchers.IO) { targets.map { loadFavorite(ctx, pm, it) } }
-            apps.forEachIndexed { slot, app -> bindFavorite(favoriteSlots[slot], app) }
+            // The portrait bar has no slots of its own.
+            apps.forEachIndexed { slot, app -> favoriteSlots.getOrNull(slot)?.let { bindFavorite(it, app) } }
+            // The bar hides its own slots; an empty one in the row keeps its place, so the apps beside it keep their size.
+            favoriteSlots.take(FavoriteAppsPolicy.SLOT_COUNT).forEachIndexed { slot, view ->
+                view.visibility = if (apps[slot] == null && !appSettings.showAddAppButtons) View.INVISIBLE else View.VISIBLE
+            }
             // An uninstalled app, or a shortcut the app dropped, frees its slot so "Add to
             // favorites" fills the "+" the user sees.
             val gone = targets.indices.filter { targets[it] != FavoriteTarget.Empty && apps[it] == null }
             if (gone.isNotEmpty()) {
                 appSettings.homeFavoriteApps = gone.fold(targets) { slots, slot -> FavoriteAppsPolicy.remove(slots, slot) }
             }
+            // The bar shows only its filled slots and one "+", so a freed one changes it.
+            renderHome()
         }
     }
 
@@ -1955,6 +1988,7 @@ class HomeFragment : Fragment() {
     }
 
     private fun onPrimaryActionClicked() {
+        AapService.instance?.carPlayBoxManagerIfMade?.let { if (it.isLive && it.phoneOff.value) it.connectAgain() }
         if (isCarPlayLive()) {
             openCarPlayProjection()
             return
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/HomeShadeSwipe.kt b/app/src/main/java/com/andrerinas/openheadunit/main/HomeShadeSwipe.kt
new file mode 100644
index 0000000..9c4e603
--- /dev/null
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/HomeShadeSwipe.kt
@@ -0,0 +1,73 @@
+package com.andrerinas.openheadunit.main
+
+import android.annotation.SuppressLint
+import android.content.Context
+import android.os.Build
+import android.view.MotionEvent
+import android.view.View
+import android.view.ViewGroup
+import com.andrerinas.openheadunit.utils.AppLog
+import kotlin.math.abs
+
+/**
+ * One quick swipe down on the home screen opens the notifications. Full screen hides the status
+ * bar, so Android's own way takes two swipes from the very edge, which some units' panels miss.
+ */
+class HomeShadeSwipe(private val root: View, private val open: () -> Unit) {
+    private var downX = 0f
+    private var downY = 0f
+    private var armed = false
+    private var taken = false
+
+    enum class Verdict { PASS, OPENED, SWALLOW }
+
+    fun onTouch(ev: MotionEvent, onHome: Boolean): Verdict {
+        when (ev.actionMasked) {
+            MotionEvent.ACTION_DOWN -> {
+                downX = ev.x
+                downY = ev.y
+                taken = false
+                armed = onHome && !scrollsUnder(root, ev.rawX.toInt(), ev.rawY.toInt())
+            }
+            MotionEvent.ACTION_POINTER_DOWN -> armed = false
+            MotionEvent.ACTION_MOVE, MotionEvent.ACTION_UP ->
+                if (armed && isSwipeDown(ev.x - downX, ev.y - downY, ev.eventTime - ev.downTime, root.resources.displayMetrics.density)) {
+                    armed = false
+                    taken = true
+                    open()
+                    return Verdict.OPENED
+                }
+        }
+        return if (taken) Verdict.SWALLOW else Verdict.PASS
+    }
+
+    companion object {
+        const val MIN_DP = 64f
+        /** Slower than this is a press or a drag, not a swipe. */
+        const val MAX_MS = 500L
+
+        fun isSwipeDown(dx: Float, dy: Float, elapsedMs: Long, density: Float): Boolean =
+            elapsedMs <= MAX_MS && dy >= MIN_DP * density && dy > 2 * abs(dx)
+
+        /** Whether something under the finger scrolls up and down itself, like the button column or a list widget. */
+        fun scrollsUnder(view: View, x: Int, y: Int): Boolean {
+            if (view.visibility != View.VISIBLE) return false
+            val at = IntArray(2)
+            view.getLocationOnScreen(at)
+            if (x < at[0] || y < at[1] || x >= at[0] + view.width || y >= at[1] + view.height) return false
+            if (view.canScrollVertically(1) || view.canScrollVertically(-1)) return true
+            return view is ViewGroup && (0 until view.childCount).any { scrollsUnder(view.getChildAt(it), x, y) }
+        }
+
+        /** Android has no public call for this. A unit without it only loses the shortcut. */
+        @SuppressLint("WrongConstant", "PrivateApi")
+        fun openShade(context: Context) {
+            try {
+                val name = if (Build.VERSION.SDK_INT >= 17) "expandNotificationsPanel" else "expand"
+                Class.forName("android.app.StatusBarManager").getMethod(name).invoke(context.getSystemService("statusbar"))
+            } catch (e: Exception) {
+                AppLog.w("Home: the notifications could not be opened: $e")
+            }
+        }
+    }
+}
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/HomeSurfaceOpacityPolicy.kt b/app/src/main/java/com/andrerinas/openheadunit/main/HomeSurfaceOpacityPolicy.kt
index 015a324..205d3c9 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/HomeSurfaceOpacityPolicy.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/HomeSurfaceOpacityPolicy.kt
@@ -16,6 +16,13 @@ object HomeSurfaceOpacityPolicy {
     /** Below Android 5 a press or a D-pad focus shows only as the pressed fill, so it never fades past this. */
     const val PRESSED_MIN = 40
 
+    /** What a tap on the app box setting goes through: solid, see-through, no box. */
+    fun nextAppBox(percent: Int): Int = when {
+        percent > 50 -> 50
+        percent > MIN -> MIN
+        else -> MAX
+    }
+
     fun clamp(percent: Int): Int = percent.coerceIn(MIN, MAX)
 
     /** [color] with its own alpha scaled by [percent]; the RGB is unchanged. */
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/MainActivity.kt b/app/src/main/java/com/andrerinas/openheadunit/main/MainActivity.kt
index 1c8490f..a902c49 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/MainActivity.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/MainActivity.kt
@@ -15,6 +15,7 @@ import android.graphics.drawable.Drawable
 import android.os.Build
 import android.os.Bundle
 import android.view.KeyEvent
+import android.view.MotionEvent
 import android.view.View
 import android.widget.FrameLayout
 import android.widget.TextView
@@ -1714,6 +1715,28 @@ class MainActivity : BaseActivity() {
         }
     }
 
+    private val shadeSwipe by lazy { HomeShadeSwipe(window.decorView) { HomeShadeSwipe.openShade(this) } }
+
+    private fun onHomePage(): Boolean =
+        (supportFragmentManager.findFragmentById(R.id.main_content) as? androidx.navigation.fragment.NavHostFragment)
+            ?.navController?.currentDestination?.id == R.id.homeFragment
+
+    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
+        val onHome = ev.actionMasked == MotionEvent.ACTION_DOWN && onHomePage()
+        return when (shadeSwipe.onTouch(ev, onHome)) {
+            HomeShadeSwipe.Verdict.PASS -> super.dispatchTouchEvent(ev)
+            HomeShadeSwipe.Verdict.SWALLOW -> true
+            HomeShadeSwipe.Verdict.OPENED -> {
+                // Whatever the finger landed on must not count it as a tap.
+                val cancel = MotionEvent.obtain(ev)
+                cancel.action = MotionEvent.ACTION_CANCEL
+                super.dispatchTouchEvent(cancel)
+                cancel.recycle()
+                true
+            }
+        }
+    }
+
     override fun dispatchKeyEvent(event: KeyEvent): Boolean {
         AppLog.i("dispatchKeyEvent: keyCode=%d, action=%d", event.keyCode, event.action)
 
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/MicSettingsFragment.kt b/app/src/main/java/com/andrerinas/openheadunit/main/MicSettingsFragment.kt
index 79270e6..20729ce 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/MicSettingsFragment.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/MicSettingsFragment.kt
@@ -31,6 +31,7 @@ import android.media.audiofx.NoiseSuppressor
 import android.os.Build
 import androidx.annotation.RequiresApi
 import com.andrerinas.openheadunit.decoder.audio.MicInputDevicePolicy
+import com.andrerinas.openheadunit.decoder.audio.MicRecorder
 
 class MicSettingsFragment : Fragment() {
     private lateinit var settings: Settings
@@ -42,6 +43,7 @@ class MicSettingsFragment : Fragment() {
     // Pending states
     private var pendingUseHeadUnitMicrophone: Boolean? = null
     private var pendingMicSampleRate: Int? = null
+    private var pendingMicBoost: Int? = null
     private var pendingMicPreferredDevice: String? = null
     private var pendingMicInputSource: Int? = null
     private var pendingMicEchoCanceler: Boolean? = null
@@ -64,6 +66,7 @@ class MicSettingsFragment : Fragment() {
         // Initialize pending state
         pendingUseHeadUnitMicrophone = settings.useHeadUnitMicrophone
         pendingMicSampleRate = settings.micSampleRate
+        pendingMicBoost = settings.micBoost
         pendingMicPreferredDevice = settings.micPreferredDevice
         pendingMicInputSource = settings.micInputSource
         pendingMicEchoCanceler = settings.micEchoCanceler
@@ -126,6 +129,7 @@ class MicSettingsFragment : Fragment() {
 
     private fun saveSettings() {
         pendingUseHeadUnitMicrophone?.let { if (it != settings.useHeadUnitMicrophone) settings.useHeadUnitMicrophone = it }
+        pendingMicBoost?.let { if (it != settings.micBoost) settings.micBoost = it }
         pendingMicSampleRate?.let { if (it != settings.micSampleRate) settings.micSampleRate = it }
         pendingMicPreferredDevice?.let { if (it != settings.micPreferredDevice) settings.micPreferredDevice = it }
         pendingMicInputSource?.let { if (it != settings.micInputSource) settings.micInputSource = it }
@@ -152,6 +156,7 @@ class MicSettingsFragment : Fragment() {
     private fun checkChanges() {
         val anyChange = pendingUseHeadUnitMicrophone != settings.useHeadUnitMicrophone ||
                 pendingMicSampleRate != settings.micSampleRate ||
+                pendingMicBoost != settings.micBoost ||
                 pendingMicPreferredDevice != settings.micPreferredDevice ||
                 pendingMicInputSource != settings.micInputSource ||
                 pendingMicEchoCanceler != settings.micEchoCanceler ||
@@ -200,6 +205,31 @@ class MicSettingsFragment : Fragment() {
     private fun addMicDetailRows(items: MutableList<SettingItem>) {
         items.add(SettingItem.InfoBanner("micWireFormat", R.string.mic_wire_format_info))
 
+        val last = MicRecorder.lastResult
+        items.add(SettingItem.SettingEntry(
+            stableId = "micLastRecording",
+            nameResId = R.string.mic_last_recording,
+            value = when {
+                last == null -> getString(R.string.mic_last_recording_none)
+                last < 0 -> getString(R.string.mic_last_recording_failed, last)
+                last == 0 -> getString(R.string.mic_last_recording_silent)
+                else -> getString(R.string.mic_last_recording_heard, (last * 100 + 32766) / 32767, MicRecorder.lastSeconds)
+            },
+            onClick = { _ -> updateSettingsList() }
+        ))
+
+        items.add(SettingItem.SettingEntry(
+            stableId = "micBoost",
+            nameResId = R.string.mic_boost,
+            value = pendingMicBoost!!.let { if (it == 1) getString(R.string.mic_boost_off) else getString(R.string.mic_boost_times, it) },
+            onClick = { _ ->
+                val boosts = Settings.MicBoosts
+                pendingMicBoost = boosts[(boosts.indexOf(pendingMicBoost!!) + 1) % boosts.size]
+                checkChanges()
+                updateSettingsList()
+            }
+        ))
+
         // Mic capture rate. A compatibility control, not a quality one: reporters raised it hoping
         // for better audio and got a stream the phone could not understand.
         items.add(SettingItem.SettingEntry(
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/SettingsActivity.kt b/app/src/main/java/com/andrerinas/openheadunit/main/SettingsActivity.kt
index 3899b1b..3feae17 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/SettingsActivity.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/SettingsActivity.kt
@@ -127,7 +127,10 @@ class SettingsActivity : BaseActivity() {
         requestedOrientation = appSettings.screenOrientation.androidOrientation
 
         // A fresh open starts at the top; only a recreate carries the list position over.
-        if (savedInstanceState == null) SettingsFragment.carriedScroll = null
+        if (savedInstanceState == null) {
+            SettingsFragment.carriedScroll = null
+            SettingsFragment.carriedPage = null
+        }
 
         setContentView(R.layout.activity_settings)
 
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/SettingsFragment.kt b/app/src/main/java/com/andrerinas/openheadunit/main/SettingsFragment.kt
index f95df78..af88824 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/SettingsFragment.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/SettingsFragment.kt
@@ -78,6 +78,7 @@ import com.andrerinas.openheadunit.main.settings.requestScreenOffGrant
 import com.andrerinas.openheadunit.main.settings.SettingsCategory
 import com.andrerinas.openheadunit.main.settings.SettingsFilterPolicy
 import com.andrerinas.openheadunit.main.settings.SettingsHeaderController
+import com.andrerinas.openheadunit.main.settings.SettingsPagePolicy
 import com.andrerinas.openheadunit.main.settings.SettingsLayoutPolicy
 import com.andrerinas.openheadunit.utils.AppLog
 import com.andrerinas.openheadunit.utils.ScreenPower
@@ -144,6 +145,8 @@ class SettingsFragment : Fragment() {
 
     // Search state; the tab state is saved at once in settings.isAdvancedSettingsActive.
     private var searchQuery: String = ""
+    /** The page on show while nothing is searched; null for the first one. */
+    private var pageId: String? = null
     // The complete, unfiltered list built by updateSettingsList(); rendering filters this.
     private var fullSettingsList: List<SettingItem> = emptyList()
 
@@ -151,10 +154,9 @@ class SettingsFragment : Fragment() {
     // Wireless items here only appear in Basic when the user connects wirelessly (see filterSettings).
     private val basicSettingIds = setOf(
         // General
-        "autoOptimize", "projectionPlatform", "connectionMode", "appLanguage", "listenForUsbDevices", "autoRequestUsbPermission", "usbWirelessDongle",
-        // Apple CarPlay
-        "carPlayBoxEnabled", "carPlayNativeEnabled", "carPlayNativeStatus", "carPlayIdentityImport", "carPlayBluetoothAddress",
-        "carPlayWirelessLink", "carPlayNetworkSsid", "carPlayNetworkPassword",
+        "autoOptimize", "projectionPlatform", "connectionMode", "appLanguage", "driverSide", "check_for_updates", "addAppButtons", "appBoxes", "listenForUsbDevices", "autoRequestUsbPermission", "usbWirelessDongle",
+        // The dongle. Native CarPlay needs a certificate and a key, so it is left to Advanced.
+        "carPlayBoxEnabled", "carPlayBoxBtName",
         // Wireless (shown in Basic only when WiFi is among the selected connection modes).
         // The hotspot entries come along with the transport choice: they only render once Hotspot
         // is picked, and on a device that will not let an app read its hotspot configuration the
@@ -197,7 +199,7 @@ class SettingsFragment : Fragment() {
         // Audio
         "enableAudioSink", "audioStreamSettings", "audioMatchingMode", "audioMatchingModeHint", "useAAudioOutput", "micSettings", "audioVolumeOffsets",
         // Info
-        "version", "about", "support"
+        "version", "reportProblem", "about", "support", "resetSettings"
     )
 
     // Local state to hold changes before saving
@@ -251,6 +253,7 @@ class SettingsFragment : Fragment() {
     private var pendingAllowExternalConfiguration by pending::allowExternalConfiguration
     private var pendingKeepDummyVpnDuringSession by pending::keepDummyVpnDuringSession
     private var pendingCarPlayBoxEnabled by pending::carPlayBoxEnabled
+    private var pendingCarPlayBoxBtName by pending::carPlayBoxBtName
     private var pendingCarPlayNativeEnabled by pending::carPlayNativeEnabled
     private var pendingCarPlayWirelessLink by pending::carPlayWirelessLink
     private var pendingCarPlayNetworkSsid by pending::carPlayNetworkSsid
@@ -474,6 +477,8 @@ class SettingsFragment : Fragment() {
         // jumped back to the first group.
         restoredScroll = savedInstanceState?.getParcelable("recycler_scroll") ?: carriedScroll
         carriedScroll = null
+        pageId = savedInstanceState?.getString("settings_page") ?: carriedPage ?: pageId
+        carriedPage = null
 
         setupHeader(view)
 
@@ -510,6 +515,8 @@ class SettingsFragment : Fragment() {
             outState.putParcelable("recycler_scroll", it)
             carriedScroll = it
         }
+        outState.putString("settings_page", pageId)
+        carriedPage = pageId
     }
 
     private var lastScroll: android.os.Parcelable? = null
@@ -820,6 +827,7 @@ class SettingsFragment : Fragment() {
         pendingAllowExternalConfiguration?.let { if (it != settings.allowExternalConfiguration) settings.allowExternalConfiguration = it }
         pendingKeepDummyVpnDuringSession?.let { if (it != settings.keepDummyVpnDuringSession) settings.keepDummyVpnDuringSession = it }
         pendingCarPlayBoxEnabled?.let { if (it != settings.carPlayBoxEnabled) settings.carPlayBoxEnabled = it }
+        pendingCarPlayBoxBtName?.let { if (it != settings.carPlayBoxBtName) settings.carPlayBoxBtName = it }
         if (pending.saveCarPlayNativeTo(settings)) restartCarPlayWireless()
 
         val wirelessConfigBefore = wirelessRearmConfig()
@@ -1072,6 +1080,19 @@ class SettingsFragment : Fragment() {
             }
         ))
 
+        // Saved at once: Vehicle information edits the same setting with its own Save.
+        items.add(SettingItem.ToggleSettingEntry(
+            stableId = "driverSide",
+            nameResId = R.string.right_hand_drive,
+            descriptionResId = R.string.right_hand_drive_description,
+            helpResId = R.string.right_hand_drive_help,
+            isChecked = settings.rightHandDrive,
+            onCheckedChanged = { isChecked ->
+                settings.rightHandDrive = isChecked
+                updateSettingsList()
+            }
+        ))
+
         items.add(SettingItem.SettingEntry(
             stableId = "vehicleInfoSettings",
             nameResId = R.string.vehicle_info_settings,
@@ -1223,6 +1244,31 @@ class SettingsFragment : Fragment() {
             }
         ))
 
+        if (pendingCarPlayBoxEnabled == true) {
+            val boxName = pendingCarPlayBoxBtName.orEmpty()
+            items.add(SettingItem.SettingEntry(
+                stableId = "carPlayBoxBtName",
+                nameResId = R.string.carplay_box_name_title,
+                value = boxName.ifEmpty { getString(R.string.not_set) },
+                searchKeywords = "bluetooth name dongle box carlinkit autokit rename",
+                onClick = { _ ->
+                    DialogUtils.showTextInputDialogWithMessage(
+                        requireContext(), R.string.carplay_box_name_title, R.string.carplay_box_name_message, boxName,
+                        { newVal ->
+                            val name = newVal.trim()
+                            if (name.isEmpty() || com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxName.isSafe(name)) {
+                                pendingCarPlayBoxBtName = name
+                                checkChanges()
+                                updateSettingsList()
+                            } else {
+                                ToastUtils.showToast(requireContext(), R.string.carplay_box_name_invalid, Toast.LENGTH_LONG, force = true)
+                            }
+                        }
+                    )
+                }
+            ))
+        }
+
         items.add(SettingItem.SubHeader("carPlayNative", R.string.carplay_native_header))
         val nativeUnavailable = carPlayNativeUnavailable()
         items.add(SettingItem.ToggleSettingEntry(
@@ -2838,6 +2884,31 @@ class SettingsFragment : Fragment() {
             }
         ))
 
+        items.add(SettingItem.SettingEntry(
+            stableId = "appBoxes",
+            nameResId = R.string.home_app_boxes,
+            value = getString(when (settings.homeAppBoxOpacityPercent) {
+                HomeSurfaceOpacityPolicy.MAX -> R.string.home_app_boxes_solid
+                HomeSurfaceOpacityPolicy.MIN -> R.string.home_app_boxes_none
+                else -> R.string.home_app_boxes_half
+            }),
+            onClick = { _ ->
+                settings.homeAppBoxOpacityPercent = HomeSurfaceOpacityPolicy.nextAppBox(settings.homeAppBoxOpacityPercent)
+                updateSettingsList()
+            }
+        ))
+
+        // Saved at once, like the favorite apps switch in Customization.
+        items.add(SettingItem.SettingEntry(
+            stableId = "addAppButtons",
+            nameResId = R.string.home_show_add_app,
+            value = getString(if (settings.showAddAppButtons) R.string.enabled else R.string.disabled),
+            onClick = { _ ->
+                settings.showAddAppButtons = !settings.showAddAppButtons
+                updateSettingsList()
+            }
+        ))
+
         val appThemeTitles = resources.getStringArray(R.array.app_theme)
         val nightModeTitles = resources.getStringArray(R.array.night_mode)
         val darkModeValue = "${getString(R.string.app_theme_short)}: ${appThemeTitles[settings.appTheme.value]} · " +
@@ -3104,22 +3175,7 @@ class SettingsFragment : Fragment() {
             stableId = "resetSettings",
             nameResId = R.string.reset_settings,
             value = getString(R.string.reset_settings_description),
-            onClick = {
-                MaterialAlertDialogBuilder(requireContext(), R.style.DarkAlertDialog)
-                    .setTitle(R.string.reset_settings)
-                    .setMessage(R.string.reset_settings_confirm)
-                    .setPositiveButton(R.string.reset) { _, _ ->
-                        settings.reset()
-
-                        // Proper App Restart
-                        val intent = requireActivity().packageManager.getLaunchIntentForPackage(requireActivity().packageName)
-                        intent?.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
-                        requireActivity().startActivity(intent)
-                        requireActivity().finish()
-                    }
-                    .setNegativeButton(R.string.cancel, null)
-                    .show()
-            }
+            onClick = { startResetSettings() }
         ))
 
         // --- Debug Settings ---
@@ -3484,6 +3540,13 @@ class SettingsFragment : Fragment() {
             }
         ))
 
+        items.add(SettingItem.SettingEntry(
+            stableId = "reportProblem",
+            nameResId = R.string.report_problem,
+            value = getString(R.string.report_problem_description),
+            onClick = { com.andrerinas.openheadunit.utils.ProblemReportDialog.show(requireContext()) }
+        ))
+
         items.add(SettingItem.SettingEntry(
             stableId = "support",
             nameResId = R.string.support,
@@ -3510,15 +3573,6 @@ class SettingsFragment : Fragment() {
             }
         ))
 
-        // Add a dedicated Save button at the bottom if there are changes
-        if (hasChanges) {
-            items.add(SettingItem.ActionButton(
-                stableId = "bottomSaveButton",
-                textResId = if (requiresRestart) R.string.save_and_restart else R.string.save,
-                onClick = { saveSettings() }
-            ))
-        }
-
         fullSettingsList = items
         renderSettings(scrollState)
     }
@@ -3529,7 +3583,17 @@ class SettingsFragment : Fragment() {
             advanced = settings.isAdvancedSettingsActive,
             railCollapsed = settings.settingsRailCollapsed,
             onBack = { handleBackPress() },
-            onReset = { startResetSettings() },
+            onDiscard = {
+                reloadPendingStateFromSettings()
+                pendingEsp32RelayEnabled = null
+                checkChanges()
+                updateSettingsList()
+            },
+            onPagePicked = { page ->
+                pageId = page
+                renderSettings()
+                settingsRecyclerView.scrollToPosition(0)
+            },
             onSave = { saveSettings() },
             // The tier is a view choice and saves at once, so it never counts as an unsaved change.
             onTierChanged = { advanced ->
@@ -3581,12 +3645,18 @@ class SettingsFragment : Fragment() {
             textResId = R.string.settings_search_no_results,
             text = getString(R.string.settings_search_no_results, searchQuery.trim())
         )
-        val visible = SettingsFilterPolicy.withNoResultsNote(filterSettings(fullSettingsList), searchQuery, noResults)
+        val pages = SettingsPagePolicy.pages(filterSettings(fullSettingsList))
+        val page = if (searchQuery.isBlank()) SettingsPagePolicy.shown(pages, pageId) else null
+        val visible = if (page != null) pages.getValue(page) else
+            SettingsFilterPolicy.withNoResultsNote(SettingsPagePolicy.allPages(pages), searchQuery, noResults)
         settingsAdapter.submitList(visible) {
             val state = restoredScroll ?: scrollState
             restoredScroll = null
             state?.let { settingsRecyclerView.layoutManager?.onRestoreInstanceState(it) }
-            header?.submitCategories(categoriesOf(visible))
+            header?.submitCategories(
+                if (page != null) pages.keys.map { SettingsCategory(it.id, it.titleResId, 0) } else categoriesOf(visible),
+                page?.id
+            )
         }
     }
 
@@ -5964,6 +6034,10 @@ class SettingsFragment : Fragment() {
         @JvmStatic
         var carriedScroll: android.os.Parcelable? = null
 
+        /** The page on show, carried the same way and cleared in the same place. */
+        @JvmStatic
+        var carriedPage: String? = null
+
         /**
          * The external-Bluetooth probe runs here rather than on the fragment's scope, and its
          * verdict lives here rather than on the instance.
@@ -6126,6 +6200,38 @@ class SettingsFragment : Fragment() {
         alertDialog.show()
     }
 
+    /** Downloads the update and hands it to Android's installer. The browser stays as the way out. */
+    private fun downloadAndInstall(ctx: Context, apkUrl: String) {
+        val dialog = MaterialAlertDialogBuilder(ctx, R.style.DarkAlertDialog)
+            .setTitle(R.string.update_install)
+            .setMessage(getString(R.string.update_downloading, 0))
+            .setNegativeButton(R.string.cancel, null)
+            .setCancelable(false)
+            .create()
+        val job = viewLifecycleOwner.lifecycleScope.launch {
+            val done = try {
+                val file = UpdateChecker.download(ctx, apkUrl) { dialog.setMessage(getString(R.string.update_downloading, it)) }
+                UpdateChecker.install(ctx, file)
+                true
+            } catch (e: kotlinx.coroutines.CancellationException) {
+                throw e
+            } catch (e: Exception) {
+                AppLog.e("SettingsFragment: update download or install failed", e)
+                false
+            } finally {
+                dialog.dismiss()
+            }
+            if (!done) MaterialAlertDialogBuilder(ctx, R.style.DarkAlertDialog)
+                .setTitle(R.string.update_install)
+                .setMessage(R.string.update_install_failed)
+                .setNegativeButton(R.string.cancel, null)
+                .setPositiveButton(R.string.download_apk) { _, _ -> UpdateChecker.openGitHubReleases(ctx, apkUrl) }
+                .show()
+        }
+        dialog.setOnDismissListener { job.cancel() }
+        dialog.show()
+    }
+
     private fun handleCheckForUpdates() {
         val ctx = context ?: return
         ToastUtils.showToast(ctx, R.string.checking_for_updates, Toast.LENGTH_SHORT, force = true)
@@ -6155,13 +6261,13 @@ class SettingsFragment : Fragment() {
                         } else {
                             val (primary, secondary) = UpdateLinkPolicy.choices(info.apkUrl)
                             val open = { choice: UpdateLinkPolicy.Choice ->
-                                val apk = choice == UpdateLinkPolicy.Choice.APK
-                                val link = if (apk) info.apkUrl ?: info.releaseUrl else info.releaseUrl
-                                AppLog.i("SettingsFragment: opening update link (${if (apk) "apk" else "release page"}) $link")
-                                UpdateChecker.openGitHubReleases(ctx, link)
+                                val apkUrl = info.apkUrl.takeIf { choice == UpdateLinkPolicy.Choice.APK }
+                                AppLog.i("SettingsFragment: update: ${apkUrl ?: info.releaseUrl}")
+                                if (apkUrl != null) downloadAndInstall(ctx, apkUrl)
+                                else UpdateChecker.openGitHubReleases(ctx, info.releaseUrl)
                             }
                             val label = { choice: UpdateLinkPolicy.Choice ->
-                                if (choice == UpdateLinkPolicy.Choice.APK) R.string.download_apk else R.string.open_github_releases
+                                if (choice == UpdateLinkPolicy.Choice.APK) R.string.update_install else R.string.open_github_releases
                             }
                             builder.setPositiveButton(label(primary)) { _, _ -> open(primary) }
                             if (secondary != null) {
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/SettingsPendingCopy.kt b/app/src/main/java/com/andrerinas/openheadunit/main/SettingsPendingCopy.kt
index 5558eef..c30205b 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/SettingsPendingCopy.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/SettingsPendingCopy.kt
@@ -65,6 +65,7 @@ class SettingsPendingCopy {
     var allowExternalConfiguration: Boolean? = null
     var keepDummyVpnDuringSession: Boolean? = null
     var carPlayBoxEnabled: Boolean? = null
+    var carPlayBoxBtName: String? = null
     var carPlayNativeEnabled: Boolean? = null
     var carPlayWirelessLink: CarPlayWirelessLink? = null
     var carPlayNetworkSsid: String? = null
@@ -179,6 +180,7 @@ class SettingsPendingCopy {
         allowExternalConfiguration = settings.allowExternalConfiguration
         keepDummyVpnDuringSession = settings.keepDummyVpnDuringSession
         carPlayBoxEnabled = settings.carPlayBoxEnabled
+        carPlayBoxBtName = settings.carPlayBoxBtName
         carPlayNativeEnabled = settings.carPlayNativeEnabled
         carPlayWirelessLink = settings.carPlayWirelessLink
         carPlayNetworkSsid = settings.carPlayNetworkSsid
@@ -307,6 +309,7 @@ class SettingsPendingCopy {
         allowExternalConfiguration != settings.allowExternalConfiguration ||
         keepDummyVpnDuringSession != settings.keepDummyVpnDuringSession ||
         carPlayBoxEnabled != settings.carPlayBoxEnabled ||
+        carPlayBoxBtName != settings.carPlayBoxBtName ||
         carPlayNativeEnabled != settings.carPlayNativeEnabled ||
         carPlayWirelessLink != settings.carPlayWirelessLink ||
         carPlayNetworkSsid != settings.carPlayNetworkSsid ||
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsCategoryAdapter.kt b/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsCategoryAdapter.kt
index 750e490..ed0f2c6 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsCategoryAdapter.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsCategoryAdapter.kt
@@ -24,19 +24,15 @@ data class SettingsCategory(
 /** The Material Symbols Rounded icon of each settings section, filled and outline-only. */
 object SettingsCategoryIcons {
     private val icons: Map<String, Pair<Int, Int>> = mapOf(
-        "general" to (R.drawable.ic_sym_tune to R.drawable.ic_sym_tune_fill),
-        "wirelessConnection" to (R.drawable.ic_sym_wifi to R.drawable.ic_sym_wifi_fill),
-        "automation" to (R.drawable.ic_sym_bolt to R.drawable.ic_sym_bolt_fill),
-        "moreFeatures" to (R.drawable.ic_sym_extension to R.drawable.ic_sym_extension_fill),
-        "navigation" to (R.drawable.ic_sym_navigation to R.drawable.ic_sym_navigation_fill),
-        "graphic" to (R.drawable.ic_sym_display_settings to R.drawable.ic_sym_display_settings_fill),
-        "theming" to (R.drawable.ic_sym_palette to R.drawable.ic_sym_palette_fill),
-        "video" to (R.drawable.ic_sym_videocam to R.drawable.ic_sym_videocam_fill),
-        "input" to (R.drawable.ic_sym_keyboard to R.drawable.ic_sym_keyboard_fill),
-        "audio" to (R.drawable.ic_sym_volume_up to R.drawable.ic_sym_volume_up_fill),
-        "backup" to (R.drawable.ic_sym_settings_backup_restore to R.drawable.ic_sym_settings_backup_restore_fill),
-        "debug" to (R.drawable.ic_sym_bug_report to R.drawable.ic_sym_bug_report_fill),
-        "info" to (R.drawable.ic_sym_info to R.drawable.ic_sym_info_fill)
+        SettingsPagePolicy.Page.PHONE.id to (R.drawable.ic_sym_devices to R.drawable.ic_sym_devices_fill),
+        SettingsPagePolicy.Page.CONNECTION.id to (R.drawable.ic_sym_wifi to R.drawable.ic_sym_wifi_fill),
+        SettingsPagePolicy.Page.NATIVE_CARPLAY.id to (R.drawable.ic_sym_extension to R.drawable.ic_sym_extension_fill),
+        SettingsPagePolicy.Page.SCREEN.id to (R.drawable.ic_sym_display_settings to R.drawable.ic_sym_display_settings_fill),
+        SettingsPagePolicy.Page.AUDIO.id to (R.drawable.ic_sym_volume_up to R.drawable.ic_sym_volume_up_fill),
+        SettingsPagePolicy.Page.CONTROLS.id to (R.drawable.ic_sym_keyboard to R.drawable.ic_sym_keyboard_fill),
+        SettingsPagePolicy.Page.LOOK.id to (R.drawable.ic_sym_palette to R.drawable.ic_sym_palette_fill),
+        SettingsPagePolicy.Page.BEHAVIOUR.id to (R.drawable.ic_sym_bolt to R.drawable.ic_sym_bolt_fill),
+        SettingsPagePolicy.Page.SYSTEM.id to (R.drawable.ic_sym_info to R.drawable.ic_sym_info_fill),
     )
 
     @DrawableRes
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsHeaderController.kt b/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsHeaderController.kt
index 222e380..1827ce8 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsHeaderController.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsHeaderController.kt
@@ -11,6 +11,7 @@ import android.view.inputmethod.EditorInfo
 import android.view.inputmethod.InputMethodManager
 import android.widget.EditText
 import android.widget.ImageButton
+import android.widget.TextView
 import androidx.appcompat.widget.TooltipCompat
 import androidx.recyclerview.widget.LinearLayoutManager
 import androidx.recyclerview.widget.RecyclerView
@@ -31,8 +32,9 @@ class SettingsHeaderController(
     advanced: Boolean,
     railCollapsed: Boolean,
     private val onBack: () -> Unit,
-    private val onReset: () -> Unit,
+    private val onDiscard: () -> Unit,
     private val onSave: () -> Unit,
+    private val onPagePicked: (pageId: String) -> Unit,
     private val onTierChanged: (advanced: Boolean) -> Unit,
     private val onQueryChanged: (query: String) -> Unit,
     private val onRailCollapsedChanged: (collapsed: Boolean) -> Unit
@@ -50,7 +52,9 @@ class SettingsHeaderController(
     private val searchInput: EditText = root.findViewById(R.id.settingsSearch)
     private val searchClear: View = root.findViewById(R.id.settingsSearchClear)
     private val searchButton: View = root.findViewById(R.id.settingsSearchButton)
-    private val resetButton: View = root.findViewById(R.id.settingsReset)
+    private val saveBar: View = root.findViewById(R.id.settingsSaveBar)
+    private val saveNote: TextView = root.findViewById(R.id.settingsSaveNote)
+    private val discardButton: MaterialButton = root.findViewById(R.id.settingsDiscard)
     private val saveButton: MaterialButton = root.findViewById(R.id.settingsSave)
     private val categoryList: RecyclerView = root.findViewById(R.id.settingsCategories)
     private val contentList: RecyclerView = root.findViewById(R.id.settingsRecyclerView)
@@ -61,11 +65,12 @@ class SettingsHeaderController(
 
     private val res = context.resources
     private val searchInline = res.getBoolean(R.bool.settings_search_inline)
-    private val saveFullLabel = res.getBoolean(R.bool.settings_save_full_label)
     private val tabCheckIcon = res.getBoolean(R.bool.settings_tab_check_icon)
     private val showCategories = res.getBoolean(R.bool.settings_show_categories)
     /** Below 560dp the names leave no room for the list, so the rail stays icons only. */
     private val railFoldable = res.getBoolean(R.bool.settings_rail_foldable)
+    /** Wide panels keep the names: folding only cost them the row of the fold button. */
+    private val railAlwaysOpen = res.getBoolean(R.bool.settings_rail_always_open)
     private val categoriesAsRail = res.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
     /** In landscape the search field shares the header row; in portrait it is a row of its own. */
     private val searchInHeaderRow = searchBar.parent === header
@@ -74,6 +79,7 @@ class SettingsHeaderController(
     /** Set by a tap on a category so the scroll it starts does not move the highlight back. */
     private var categoryPinned = false
     private var headerPositions = IntArray(0)
+    private var paged = false
 
     private val categoryAdapter = SettingsCategoryAdapter(categoriesAsRail) { jumpTo(it) }
 
@@ -90,12 +96,10 @@ class SettingsHeaderController(
 
     // --- State the fragment pushes in ---
 
+    /** The save bar is there only while there is something to save. */
     fun setSaveState(enabled: Boolean, needsReconnect: Boolean) {
-        saveButton.isEnabled = enabled
-        val compact = needsReconnect && !saveFullLabel
-        saveButton.text = context.getString(if (needsReconnect && !compact) R.string.save_and_restart else R.string.save)
-        saveButton.icon = if (compact) SettingsDrawables.tinted(context, R.drawable.ic_sym_sync, palette.onPrimary) else null
-        saveButton.contentDescription = context.getString(if (needsReconnect) R.string.save_and_restart else R.string.save)
+        saveBar.visibility = if (enabled) View.VISIBLE else View.GONE
+        saveNote.setText(if (needsReconnect) R.string.settings_unsaved_reconnect else R.string.unsaved_changes)
     }
 
     /** The search spans both tiers, so the tabs grey out while a query is typed. */
@@ -118,10 +122,12 @@ class SettingsHeaderController(
         searchInput.clearFocus()
     }
 
-    fun submitCategories(categories: List<SettingsCategory>) {
+    /** [pageId] is the one page the list shows, or null while a search lists them all. */
+    fun submitCategories(categories: List<SettingsCategory>, pageId: String?) {
+        paged = pageId != null
         headerPositions = IntArray(categories.size) { categories[it].headerPosition }
         categoryAdapter.submit(categories)
-        syncActiveCategory()
+        if (pageId != null) categoryAdapter.setActive(pageId) else syncActiveCategory()
     }
 
     /** Back closes an opened search before it leaves the screen. Returns true if it did. */
@@ -151,6 +157,9 @@ class SettingsHeaderController(
             tab.cornerRadius = tabRadius
         }
         styleFilledButton(saveButton, palette)
+        saveBar.setBackgroundColor(palette.containerHigh)
+        saveNote.setTextColor(palette.onSurface)
+        discardButton.setTextColor(palette.primary)
         saveButton.cornerRadius = res.getDimensionPixelSize(R.dimen.settings_header_control_height) / 2
         val fieldRadius = res.getDimension(R.dimen.settings_header_control_height) / 2f
         searchBar.background = SettingsDrawables.searchField(context, palette, fieldRadius)
@@ -158,7 +167,7 @@ class SettingsHeaderController(
 
     private fun wireControls() {
         root.findViewById<View>(R.id.settingsBack).setOnClickListener { if (!handleBack()) onBack() }
-        resetButton.setOnClickListener { onReset() }
+        discardButton.setOnClickListener { onDiscard() }
         saveButton.setOnClickListener { onSave() }
         searchButton.setOnClickListener { expandSearch() }
         tabGroup.addOnButtonCheckedListener { _, checkedId, isChecked ->
@@ -191,7 +200,7 @@ class SettingsHeaderController(
 
     private fun setUpCategories() {
         (rail ?: categoryList).visibility = if (showCategories) View.VISIBLE else View.GONE
-        railToggle?.visibility = if (railFoldable) View.VISIBLE else View.GONE
+        railToggle?.visibility = if (railFoldable && !railAlwaysOpen) View.VISIBLE else View.GONE
         railToggle?.setOnClickListener {
             railCollapsed = !railCollapsed
             applyRailFold()
@@ -244,7 +253,6 @@ class SettingsHeaderController(
             // Landscape: the opened field takes over the header row.
             val keep = if (takeover) View.GONE else View.VISIBLE
             tabGroup.visibility = keep
-            resetButton.visibility = keep
             title.visibility = if (takeover || !res.getBoolean(R.bool.settings_show_title)) View.GONE else View.VISIBLE
         } else {
             // Portrait: the field is its own row; tabs and chips step aside while it is open.
@@ -268,6 +276,10 @@ class SettingsHeaderController(
     // --- Categories ---
 
     private fun jumpTo(category: SettingsCategory) {
+        if (paged) {
+            onPagePicked(category.id)
+            return
+        }
         categoryPinned = true
         categoryAdapter.setActive(category.id)
         (contentList.layoutManager as? LinearLayoutManager)?.scrollToPositionWithOffset(category.headerPosition, 0)
@@ -276,7 +288,7 @@ class SettingsHeaderController(
     private fun applyRailFold() {
         val rail = rail ?: return
         val toggle = railToggle ?: return
-        val folded = railCollapsed || !railFoldable
+        val folded = !railAlwaysOpen && (railCollapsed || !railFoldable)
         rail.layoutParams = rail.layoutParams.apply {
             width = res.getDimensionPixelSize(
                 if (folded) R.dimen.settings_rail_collapsed_width else R.dimen.settings_rail_width
@@ -291,6 +303,7 @@ class SettingsHeaderController(
     }
 
     private fun syncActiveCategory() {
+        if (paged) return
         val manager = contentList.layoutManager as? LinearLayoutManager ?: return
         val first = manager.findFirstVisibleItemPosition()
         if (first == RecyclerView.NO_POSITION) return
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsPagePolicy.kt b/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsPagePolicy.kt
new file mode 100644
index 0000000..4f03f79
--- /dev/null
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/settings/SettingsPagePolicy.kt
@@ -0,0 +1,97 @@
+package com.andrerinas.openheadunit.main.settings
+
+import com.andrerinas.openheadunit.R
+
+/**
+ * Sorts the filtered settings into the pages of the settings screen. It runs after
+ * [SettingsFilterPolicy], whose scope rules go by the original sections, and never drops a row.
+ */
+object SettingsPagePolicy {
+
+    enum class Page(val id: String, val titleResId: Int) {
+        PHONE("phone", R.string.settings_page_phone),
+        CONNECTION("connection", R.string.settings_page_connection),
+        NATIVE_CARPLAY("nativeCarPlay", R.string.settings_page_native_carplay),
+        SCREEN("screen", R.string.settings_page_screen),
+        AUDIO("audio", R.string.category_audio),
+        CONTROLS("controls", R.string.settings_page_controls),
+        LOOK("look", R.string.settings_page_look),
+        BEHAVIOUR("behaviour", R.string.category_automation),
+        SYSTEM("system", R.string.settings_page_system),
+    }
+
+    /** The everyday rows, in the order the first page shows them. */
+    private val PHONE_ROWS = listOf(
+        "carPlayBoxEnabled", "carPlayBoxBtName", "projectionPlatform",
+        "autoStartSettings", "enableCarLauncher", "setDefaultLauncher",
+    )
+
+    private val CONNECTION_ROWS = setOf(
+        "connectionMode", "listenForUsbDevices", "autoRequestUsbPermission", "usbWirelessDongle",
+        "useLibusb", "galCompatibilityMode", "bluetoothAddress", "autoConnectSettings",
+    )
+
+    private fun pageOf(row: SettingItem, section: String?): Page = when {
+        row.stableId in PHONE_ROWS -> Page.PHONE
+        row is SettingItem.ScopeNotice || row.stableId in CONNECTION_ROWS -> Page.CONNECTION
+        else -> when (section) {
+            "wirelessConnection" -> Page.CONNECTION
+            "carPlay" -> Page.NATIVE_CARPLAY
+            "graphic", "video" -> Page.SCREEN
+            "audio" -> Page.AUDIO
+            "input", "navigation" -> Page.CONTROLS
+            "theming" -> Page.LOOK
+            "automation", "moreFeatures" -> Page.BEHAVIOUR
+            else -> Page.SYSTEM
+        }
+    }
+
+    /** The rows of each page that has any. A page fed by several sections keeps their titles. */
+    fun pages(items: List<SettingItem>): Map<Page, List<SettingItem>> {
+        class Group(val header: SettingItem.CategoryHeader?, val rows: MutableList<SettingItem> = mutableListOf())
+        val groups = sortedMapOf<Page, MutableList<Group>>()
+        var header: SettingItem.CategoryHeader? = null
+        var subHeader: SettingItem.SubHeader? = null
+        for (item in items) {
+            if (item is SettingItem.CategoryHeader) {
+                header = item
+                subHeader = null
+                continue
+            }
+            if (item is SettingItem.SubHeader) {
+                subHeader = item
+                continue
+            }
+            val page = pageOf(item, header?.stableId)
+            val own = groups.getOrPut(page) { mutableListOf() }
+            val group = own.lastOrNull()?.takeIf { it.header == header } ?: Group(header).also { own.add(it) }
+            // A row that moved to the first page leaves its section's sub-title behind.
+            if (page != Page.PHONE) {
+                subHeader?.let { group.rows.add(it) }
+                subHeader = null
+            }
+            group.rows.add(item)
+        }
+        return groups.mapValues { (page, own) ->
+            if (page == Page.PHONE) {
+                own.flatMap { it.rows }.sortedBy { PHONE_ROWS.indexOf(it.stableId) }
+            } else {
+                val titled = own.count { it.header != null } > 1
+                own.flatMap { group ->
+                    // "General" says nothing on a page that has a name of its own.
+                    val title = group.header?.takeIf { titled && it.stableId != "general" }
+                        ?.let { SettingItem.SubHeader("section_${it.stableId}", it.titleResId) }
+                    listOfNotNull(title) + group.rows
+                }
+            }
+        }
+    }
+
+    /** Every page under its own header, for the search, which looks through all of them. */
+    fun allPages(pages: Map<Page, List<SettingItem>>): List<SettingItem> =
+        pages.flatMap { (page, rows) -> listOf(SettingItem.CategoryHeader(page.id, page.titleResId)) + rows }
+
+    /** The page to show: [wanted] while it has rows, else the first one that does. */
+    fun shown(pages: Map<Page, List<SettingItem>>, wanted: String?): Page? =
+        pages.keys.firstOrNull { it.id == wanted } ?: pages.keys.firstOrNull()
+}
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/CrashLog.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/CrashLog.kt
new file mode 100644
index 0000000..5094053
--- /dev/null
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/CrashLog.kt
@@ -0,0 +1,75 @@
+package com.andrerinas.openheadunit.utils
+
+import android.app.ActivityManager
+import android.content.Context
+import android.os.Debug
+import java.io.File
+import java.text.SimpleDateFormat
+import java.util.Date
+import java.util.Locale
+
+/**
+ * A small file of process starts, screens, memory warnings and Java crashes, kept across restarts.
+ *
+ * Each start also saves the last system log lines this app may read, which hold how the run before it
+ * ended, native crashes included. A start with nothing above it means the system killed the app. It sits in the app's external folder so a file manager can copy it off a unit whose app
+ * will not stay open long enough to export a log.
+ */
+object CrashLog {
+    private const val MAX_BYTES = 256 * 1024
+
+    fun install(context: Context) {
+        // Null while the Application is still attaching, which is when this runs.
+        val app = context.applicationContext ?: context
+        note(app, "START")
+        Thread({ saveLastRun(app) }, "CrashLog").start()
+        val previous = Thread.getDefaultUncaughtExceptionHandler()
+        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
+            note(app, "CRASH on ${thread.name}\n${error.stackTraceToString()}")
+            previous?.uncaughtException(thread, error)
+        }
+    }
+
+    private fun saveLastRun(context: Context) {
+        try {
+            val process = ProcessBuilder("logcat", "-d", "-t", "300", "-v", "threadtime", "-b", "main", "-b", "crash")
+                .redirectErrorStream(true).start()
+            val lines = process.inputStream.bufferedReader().readText()
+            append(file(context), "--- log at start\n$lines--- end\n")
+        } catch (_: Throwable) {
+        }
+    }
+
+    /** Never throws: it runs while the app is starting, short of memory, or already dying. */
+    fun note(context: Context, what: String) {
+        try {
+            append(file(context), "${stamp()} $what ${memory(context)}\n")
+        } catch (_: Throwable) {
+        }
+    }
+
+    fun read(context: Context): String = try {
+        file(context).takeIf { it.exists() }?.readText().orEmpty()
+    } catch (_: Exception) {
+        ""
+    }
+
+    @Synchronized
+    internal fun append(file: File, line: String) {
+        if (file.length() > MAX_BYTES) file.writeText(file.readText().takeLast(MAX_BYTES / 2))
+        file.appendText(line)
+    }
+
+    private fun file(context: Context) = File(context.getExternalFilesDir(null) ?: context.filesDir, "crash-log.txt")
+
+    private fun stamp() = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
+
+    private fun memory(context: Context): String {
+        val info = ActivityManager.MemoryInfo()
+        (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(info)
+        val heap = Runtime.getRuntime()
+        return "[free ${info.availMem shr 20} of ${info.totalMem shr 20} MB, low=${info.lowMemory}, " +
+            "java ${(heap.totalMemory() - heap.freeMemory()) shr 20} of ${heap.maxMemory() shr 20} MB, " +
+            "native ${Debug.getNativeHeapAllocatedSize() shr 20} MB]"
+    }
+}
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/HomeUiHelper.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/HomeUiHelper.kt
index 09963d1..0c4362c 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/utils/HomeUiHelper.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/HomeUiHelper.kt
@@ -24,6 +24,7 @@ import android.os.Build
 import android.provider.Settings as SystemSettings
 import android.util.TypedValue
 import android.view.Gravity
+import android.text.TextUtils
 import android.view.View
 import android.view.ViewGroup
 import android.view.animation.AccelerateDecelerateInterpolator
@@ -37,6 +38,8 @@ import androidx.annotation.IdRes
 import androidx.core.content.ContextCompat
 import androidx.core.view.doOnNextLayout
 import com.andrerinas.openheadunit.R
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxPhoneInfo
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxPolicy.HomeStatus as BoxStatus
 import com.andrerinas.openheadunit.connection.ConnectionStage
 import com.andrerinas.openheadunit.main.BarFitPolicy
 import com.andrerinas.openheadunit.main.HomeColorPolicy
@@ -90,7 +93,10 @@ object HomeUiHelper {
         R.id.favorite_slot_1, R.id.favorite_slot_2, R.id.favorite_slot_3, R.id.favorite_slot_4
     )
 
-    private val scaledTiles = listOf(
+    /** The driver's own apps in the side bar. The portrait bar has none. */
+    val barSlotIds = listOf(R.id.bar_slot_1, R.id.bar_slot_2, R.id.bar_slot_3)
+
+    private val scaledTiles = barSlotIds + listOf(
         R.id.usb_button, R.id.wifi_button, R.id.self_mode_button, R.id.settings_button, R.id.exit_button,
         R.id.sidebar_apps_button,
         // The scroll view keeps the tiles' width, so it scales with them.
@@ -101,7 +107,7 @@ object HomeUiHelper {
      * What [fitDriverBar] shrinks: every tile in the bar, Exit included. Exit has its label under
      * the icon like the others, so it stays readable at the smallest scale too.
      */
-    private val fittedTiles = listOf(
+    private val fittedTiles = barSlotIds + listOf(
         R.id.usb_button, R.id.wifi_button, R.id.self_mode_button, R.id.settings_button, R.id.exit_button,
         R.id.sidebar_apps_button,
         R.id.home_bar_scroll
@@ -267,14 +273,15 @@ object HomeUiHelper {
                 setStroke(dp(context, 6), palette.countdownRing)
             }
         }
-        favoriteSlotIds.mapNotNull { rootView.findViewById<ViewGroup>(it) }.forEach {
+        (favoriteSlotIds + barSlotIds).mapNotNull { rootView.findViewById<ViewGroup>(it) }.forEach {
             paintFavoriteSlot(context, it, it.getTag(R.id.home_favorite_filled) == true, palette)
         }
     }
 
     /** A filled slot is a tile with the app's own icon; a free one is a dashed outline with a "+". */
     fun paintFavoriteSlot(context: Context, slot: ViewGroup, filled: Boolean, palette: Palette) {
-        paintSlot(context, slot, R.id.favorite_icon, R.id.favorite_label, filled, palette)
+        paintSlot(context, slot, R.id.favorite_icon, R.id.favorite_label, filled, palette,
+            Settings(context).homeAppBoxOpacityPercent)
     }
 
     /** The "+" that adds a widget: the dashes an empty favorite slot already uses. */
@@ -316,13 +323,15 @@ object HomeUiHelper {
         @IdRes iconId: Int,
         @IdRes labelId: Int,
         filled: Boolean,
-        palette: Palette
+        palette: Palette,
+        boxPercent: Int = HomeSurfaceOpacityPolicy.DEFAULT
     ) {
+        fun box(@ColorInt color: Int) = HomeSurfaceOpacityPolicy.apply(color, boxPercent)
         slot.setTag(R.id.home_favorite_filled, filled)
         val icon = slot.findViewById<ImageView>(iconId)
         val label = slot.findViewById<TextView>(labelId)
         if (filled) {
-            slot.background = tileBackground(context, palette)
+            slot.background = tileBackground(context, palette, boxPercent)
             icon?.clearColorFilter()
             // App icons keep their colors; extreme dark only turns them down.
             icon?.alpha = if (palette.mode == Mode.EXTREME_DARK) EXTREME_APP_ICON_ALPHA else 1f
@@ -333,7 +342,7 @@ object HomeUiHelper {
             val gap = dp(context, 6).toFloat()
             slot.background = pressable(
                 palette.ripple,
-                { shape(palette.panel, radius, palette.slotStroke, dp(context, 2), dash, gap) },
+                { shape(box(palette.panel), radius, box(palette.slotStroke), dp(context, 2), dash, gap) },
                 { shape(palette.tilePressed, radius, palette.slotStroke, dp(context, 2), dash, gap) }
             )
             icon?.setColorFilter(palette.textMuted, PorterDuff.Mode.SRC_IN)
@@ -398,12 +407,16 @@ object HomeUiHelper {
         paintTile(settingsTile, tileBackground(context, palette), palette.text, palette.text)
     }
 
-    private fun tileBackground(context: Context, palette: Palette): Drawable {
+    private fun tileBackground(
+        context: Context, palette: Palette, percent: Int = HomeSurfaceOpacityPolicy.DEFAULT
+    ): Drawable {
+        val fill = HomeSurfaceOpacityPolicy.apply(palette.tile, percent)
+        val stroke = HomeSurfaceOpacityPolicy.apply(palette.tileStroke, percent)
         val radius = context.resources.getDimension(R.dimen.home_tile_radius)
         val strokePx = dp(context, 1)
         return pressable(
             palette.ripple,
-            { shape(palette.tile, radius, palette.tileStroke, strokePx) },
+            { shape(fill, radius, stroke, strokePx) },
             { shape(palette.tilePressed, radius, palette.tileStroke, strokePx) }
         )
     }
@@ -434,6 +447,13 @@ object HomeUiHelper {
         rootView.setTag(R.id.home_bar_fit, null)
     }
 
+    /** Shows the side bar's own apps. [fitDriverBar] has to run after it. */
+    fun applyBarApps(rootView: View, shown: Set<Int>) {
+        barSlotIds.forEachIndexed { slot, id ->
+            rootView.findViewById<View>(id)?.visibility = if (slot in shown) View.VISIBLE else View.GONE
+        }
+    }
+
     /**
      * Shrinks the bar tiles when the screen is too short for them at their current size, which is
      * what keeps the pinned Exit tile on screen: without it Exit was the child that got clipped.
@@ -466,7 +486,8 @@ object HomeUiHelper {
             scale(view, tileScale)
             (view as? ViewGroup)?.let { scaleTileContent(it, tileScale) }
         }
-        widenForWholeWords(rootView, visible + listOfNotNull(exit))
+        // An app's name comes later and can be any length, so it never sets the bar's width.
+        widenForWholeWords(rootView, visible.filterNot { it.id in barSlotIds } + listOfNotNull(exit))
     }
 
     /**
@@ -547,15 +568,21 @@ object HomeUiHelper {
         secondsLeft: Int,
         palette: Palette,
         /** The WiFi Direct group, shown under the step while a connection comes up. */
-        networkLine: String? = null
+        networkLine: String? = null,
+        /** The CarPlay box, which runs outside [decision] and comes before it while it has a session. */
+        box: BoxStatus = BoxStatus.NONE,
+        /** The phone on that box, or the last one while none is on. */
+        boxPhone: CarPlayBoxPhoneInfo.Shown? = null
     ) {
         val card = rootView.findViewById<View>(R.id.home_primary_card) ?: return
         (card as? FrameLayout)?.let {
             applyFocusRing(context, it, context.resources.getDimension(R.dimen.home_panel_radius), palette)
         }
-        val reconnecting = decision.status == Status.RECONNECTING
-        val connecting = decision.status == Status.CONNECTING
-        val stage = decision.stage
+        val onBox = box != BoxStatus.NONE
+        val reconnecting = !onBox && decision.status == Status.RECONNECTING
+        val connecting = !onBox && decision.status == Status.CONNECTING
+        val stage = decision.stage.takeUnless { onBox }
+        val phoneKind = boxPhone?.kind.takeIf { box == BoxStatus.CONNECTED }
 
         val kicker = rootView.findViewById<TextView>(R.id.home_primary_kicker)
         val title = rootView.findViewById<TextView>(R.id.home_primary_title)
@@ -573,7 +600,34 @@ object HomeUiHelper {
         val titleText: String
         val subtitleText: String?
         val actionLabel: String
-        if (carPlayLive || carPlayOnly) {
+        if (onBox) {
+            val connected = box == BoxStatus.CONNECTED
+            kickerText = context.getString(phoneKind?.label ?: R.string.home_kicker_dongle)
+            titleText = if (phoneKind != null) boxPhone?.name ?: context.getString(phoneKind.noName) else context.getString(
+                when {
+                    connected -> R.string.home_title_active
+                    box == BoxStatus.OFF -> R.string.carplay_box_off
+                    else -> R.string.carplay_box_plug_phone
+                }
+            )
+            subtitleText = when {
+                phoneKind != null -> context.getString(R.string.carplay_box_connected)
+                connected -> null
+                box == BoxStatus.OFF -> boxPhone?.name
+                else -> context.getString(R.string.home_subtitle_box_waiting)
+            }
+            actionLabel = context.getString(
+                when {
+                    box == BoxStatus.OFF -> R.string.carplay_box_connect_again
+                    !connected -> R.string.home_action_box_status
+                    phoneKind == CarPlayBoxPhoneInfo.Kind.ANDROID_AUTO -> R.string.home_action_back_to_android_auto
+                    phoneKind == CarPlayBoxPhoneInfo.Kind.CARPLAY -> R.string.home_action_back_to_carplay
+                    carPlayOnly -> R.string.home_action_back_to_carplay
+                    settings.showsCarPlay() -> R.string.home_action_back_to_phone
+                    else -> R.string.home_action_back_to_android_auto
+                }
+            )
+        } else if (carPlayLive || carPlayOnly) {
             kickerText = context.getString(R.string.category_carplay)
             titleText = when {
                 carPlayLive -> context.getString(R.string.home_title_active)
@@ -598,8 +652,22 @@ object HomeUiHelper {
                 ?: subtitleRes(decision, usbAsWireless)?.let { context.getString(it) }
             actionLabel = context.getString(actionRes(decision, usbAsWireless))
         }
-        kicker?.text = kickerText
-        title?.text = titleText
+        kicker?.apply {
+            contentDescription = kickerText
+            // What the phone runs is read at a glance, so it is larger than a label and keeps its own capitals.
+            isAllCaps = phoneKind == null
+            setTextSize(
+                TypedValue.COMPLEX_UNIT_PX,
+                if (phoneKind == null) context.resources.getDimension(R.dimen.home_card_kicker)
+                else context.resources.getDimension(R.dimen.home_card_title) * KIND_TEXT_SCALE
+            )
+        }
+        title?.apply {
+            text = titleText
+            // A phone can carry a long name of its owner's choice.
+            maxLines = if (phoneKind == null) 2 else 1
+            ellipsize = if (phoneKind == null) null else TextUtils.TruncateAt.END
+        }
         subtitle?.apply {
             text = subtitleText.orEmpty()
             visibility = if (subtitleText.isNullOrEmpty()) View.GONE else View.VISIBLE
@@ -613,10 +681,14 @@ object HomeUiHelper {
             else withLeadingIcon(context, actionIconRes(decision, usbAsWireless), actionLabel, color)
         // Nothing to start while a connection is on its way; Cancel is the one thing left to do.
         action?.visibility = if (connecting) View.GONE else View.VISIBLE
-        icon?.setImageResource(iconRes(decision.primary))
+        icon?.setImageResource(
+            phoneKind?.logo ?: if (box == BoxStatus.OFF) R.drawable.ic_phone else iconRes(decision.primary)
+        )
         val cancel = rootView.findViewById<TextView>(R.id.home_primary_cancel)
         // The status pill's X lived here before: it stops the bring-up, listening included.
-        cancel?.visibility = if (reconnecting || stage != null) View.VISIBLE else View.GONE
+        // The dongle has nothing to cancel here, so its card offers the other phones instead.
+        cancel?.visibility = if (onBox || reconnecting || stage != null) View.VISIBLE else View.GONE
+        cancel?.setText(if (onBox) R.string.carplay_box_choose_phone else R.string.cancel)
         rootView.findViewById<TextView>(R.id.home_countdown)?.apply {
             visibility = if (reconnecting) View.VISIBLE else View.GONE
             text = secondsLeft.toString()
@@ -642,6 +714,9 @@ object HomeUiHelper {
         val ctaRadius = resources.getDimension(R.dimen.home_cta_height) / 2f
         val cancelRadius = resources.getDimension(R.dimen.home_secondary_cta_height) / 2f
         val iconTile = rootView.findViewById<View>(R.id.home_primary_icon_tile)
+        // As the home app the card has no icon tile, so the phone's logo leads the text instead.
+        kicker?.text = if (phoneKind == null || iconTile?.visibility == View.VISIBLE) kickerText
+            else withLeadingIcon(context, phoneKind.logo, kickerText, if (palette.isDark) color else Color.WHITE)
 
         if (!palette.isDark) {
             // Day: the whole card wears the connection's color, as see-through as the panels.
@@ -916,6 +991,8 @@ object HomeUiHelper {
 
     private const val SCAN_SPIN_MS = 900L
     private const val ACTION_TINT = 0.07f
+    /** What the phone runs, next to the phone's name. */
+    private const val KIND_TEXT_SCALE = 0.65f
     private const val BAND_WASH_ALPHA_DARK = 0x59
 
     /** What the main button leads with: the link for a connect, the arrow back to a session. */
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/LogExporter.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/LogExporter.kt
index 0838e0b..b61d712 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/utils/LogExporter.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/LogExporter.kt
@@ -449,7 +449,7 @@ object LogExporter {
                     "exportElapsedMs=${SystemClock.elapsedRealtime()} " +
                     "(identifies the exporting app; earlier captured sessions may differ)\n" +
                     AudioDiagnostics.snapshot(SystemClock.elapsedRealtime()) + "\n" +
-                    AppLog.recentLogSnapshot() + "\n").toByteArray())
+                    AppLog.recentLogSnapshot() + "\nCrash log:\n" + CrashLog.read(context) + "\n").toByteArray())
             }
         } catch (e: Exception) {
             AppLog.w("LogExporter: could not write the session banner into ${file.name}: ${e.message}")
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/ProblemReport.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/ProblemReport.kt
new file mode 100644
index 0000000..8e5c1e2
--- /dev/null
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/ProblemReport.kt
@@ -0,0 +1,39 @@
+package com.andrerinas.openheadunit.utils
+
+import java.net.URLEncoder
+
+/**
+ * A filled-in GitHub issue for the user to read, complete and send from their own phone and account.
+ * The issue is public, so it carries no log, no names and no exception messages, only where it crashed.
+ */
+object ProblemReport {
+    private const val NEW_ISSUE = "https://github.com/ycryga/open-headunit-ccpa-releases/issues/new"
+    // Few and short: every character makes the code denser and harder to scan off a small screen.
+    private const val MAX_FRAMES = 4
+    private const val MAX_LINE = 64
+    private const val OWN_PACKAGE = "com.andrerinas.openheadunit."
+
+    fun url(versionName: String, device: String, android: String, crashLog: String): String {
+        val body = buildString {
+            append("**What happened?**\n\n\n**What were you doing just before?**\n\n\n---\n")
+            append("App $versionName, $device, Android $android")
+            lastCrash(crashLog)?.let { append("\n\nLast crash:\n```\n$it\n```") }
+        }
+        return "$NEW_ISSUE?title=${encode("Problem in $versionName: ")}&body=${encode(body)}"
+    }
+
+    /** When, which error and the first places it passed through, from the text [CrashLog] keeps. */
+    internal fun lastCrash(crashLog: String): String? {
+        val lines = crashLog.lines()
+        val at = lines.indexOfLast { " CRASH on " in it }
+        if (at < 0) return null
+        val time = lines[at].substringBefore(" CRASH on ")
+        val error = lines.getOrNull(at + 1)?.substringBefore(':')?.trim().orEmpty()
+        val frames = lines.drop(at + 2).dropWhile { !isFrame(it) }.takeWhile(::isFrame).take(MAX_FRAMES).map { it.trim().replace(OWN_PACKAGE, "") }
+        return (listOf(time, error) + frames).joinToString("\n") { it.take(MAX_LINE) }
+    }
+
+    private fun isFrame(line: String) = line.startsWith("\tat ")
+
+    private fun encode(text: String) = URLEncoder.encode(text, "UTF-8")
+}
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/ProblemReportDialog.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/ProblemReportDialog.kt
new file mode 100644
index 0000000..dd782ed
--- /dev/null
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/ProblemReportDialog.kt
@@ -0,0 +1,64 @@
+package com.andrerinas.openheadunit.utils
+
+import android.content.Context
+import android.content.res.Configuration
+import android.os.Build
+import android.view.Gravity
+import android.view.LayoutInflater
+import android.view.View
+import android.widget.ImageView
+import android.widget.LinearLayout
+import android.widget.TextView
+import com.andrerinas.openheadunit.BuildConfig
+import com.andrerinas.openheadunit.R
+import com.google.android.material.dialog.MaterialAlertDialogBuilder
+
+/** Hands the report to the user's phone, where they are signed in to GitHub and can type. */
+object ProblemReportDialog {
+
+    fun show(context: Context) {
+        val url = ProblemReport.url(
+            BuildConfig.VERSION_NAME, "${Build.MANUFACTURER} ${Build.MODEL}", Build.VERSION.RELEASE, CrashLog.read(context),
+        )
+        val view = LayoutInflater.from(context).inflate(R.layout.dialog_projection_setup_qr, null)
+        val container = view.findViewById<View>(R.id.layout_qr_container)
+        val image = view.findViewById<ImageView>(R.id.img_qr_code)
+        // Drawn at the size it is shown, as big as fits under the title, so its small squares stay sharp.
+        val side = context.resources.displayMetrics.heightPixels * 55 / 100
+        val margins = container.paddingLeft + container.paddingRight + image.paddingLeft + image.paddingRight
+        val bitmap = QrCodeGenerator.generateQrCode(url, side - margins)
+        if (bitmap != null) {
+            container.layoutParams = container.layoutParams.apply { width = side; height = side }
+            image.apply {
+                setImageBitmap(bitmap)
+                contentDescription = context.getString(R.string.report_problem)
+            }
+            container.visibility = View.VISIBLE
+            view.findViewById<View>(R.id.tv_qr_error_message).visibility = View.GONE
+            view.findViewById<TextView>(R.id.tv_scan_instruction).apply {
+                setText(R.string.report_problem_scan)
+                textSize = 16f
+                // Beside the code on a wide screen: under it, the word that the report is public is off the screen.
+                val row = parent as LinearLayout
+                if (context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE) {
+                    row.orientation = LinearLayout.HORIZONTAL
+                    row.gravity = Gravity.CENTER_VERTICAL
+                    gravity = Gravity.START
+                    layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
+                    setPadding(row.paddingLeft, 0, 0, 0)
+                }
+                visibility = View.VISIBLE
+            }
+        } else {
+            view.findViewById<TextView>(R.id.tv_qr_error_message).apply {
+                setText(R.string.report_problem_no_qr)
+                visibility = View.VISIBLE
+            }
+        }
+        MaterialAlertDialogBuilder(context, R.style.DarkAlertDialog)
+            .setTitle(R.string.report_problem)
+            .setView(view)
+            .setPositiveButton(android.R.string.ok, null)
+            .show()
+    }
+}
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/Settings.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/Settings.kt
index efa5cf9..cd9a881 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/utils/Settings.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/Settings.kt
@@ -253,6 +253,11 @@ class Settings(private val context: Context) {
         get() = prefs.getInt("ui-scale-exit-dialog-percent", 100).coerceIn(100, 150)
         set(value) { prefs.edit().putInt("ui-scale-exit-dialog-percent", value.coerceIn(100, 150)).apply() }
 
+    /** For a head unit whose microphone hears the driver only faintly. Read at each recording. */
+    var micBoost: Int
+        get() = prefs.getInt("mic-boost", 1).takeIf { it in MicBoosts } ?: 1
+        set(value) { prefs.edit().putInt("mic-boost", value).apply() }
+
     /**
      * The rate the microphone hardware is opened at when 16 kHz cannot be opened. Not what the phone
      * receives: that is always 16 kHz mono, because Android Auto validates the announced config and
@@ -1030,9 +1035,15 @@ class Settings(private val context: Context) {
 
     /** Opens a plugged-in CarPlay box instead of ignoring it. Off until a real box and iPhone pass. */
     var carPlayBoxEnabled: Boolean
-        get() = prefs.getBoolean("carplay-box-enabled", false)
+        // On from the start: this build is for the dongle, and with it off the dongle is ignored in silence.
+        get() = prefs.getBoolean("carplay-box-enabled", true)
         set(value) { prefs.edit().putBoolean("carplay-box-enabled", value).apply() }
 
+    /** The Bluetooth name to give the box; empty keeps the one it has. */
+    var carPlayBoxBtName: String
+        get() = prefs.getString("carplay-box-bt-name", "") ?: ""
+        set(value) { prefs.edit().putString("carplay-box-bt-name", value).apply() }
+
     /** Opens an iPhone itself, with no box. Off until an iPhone round passes. */
     var carPlayNativeEnabled: Boolean
         get() = prefs.getBoolean("carplay-native-enabled", false)
@@ -2252,16 +2263,32 @@ class Settings(private val context: Context) {
             prefs.edit().putInt("home-button-scale-percent", valid).apply()
         }
 
-    /** What each favorite slot holds, in slot order. See [FavoriteAppsPolicy]. */
+    /** What each favorite slot holds: the row's slots, then the side bar's. See [FavoriteAppsPolicy]. */
     var homeFavoriteApps: List<FavoriteTarget>
-        get() = FavoriteAppsPolicy.decode(prefs.getString("home-favorite-apps", "") ?: "")
-        set(value) { prefs.edit().putString("home-favorite-apps", FavoriteAppsPolicy.encode(value)).apply() }
+        get() = FavoriteAppsPolicy.decode(prefs.getString("home-favorite-apps", "") ?: "") +
+            FavoriteAppsPolicy.decode(prefs.getString("home-bar-apps", "") ?: "", FavoriteAppsPolicy.BAR_SLOT_COUNT)
+        set(value) {
+            prefs.edit()
+                .putString("home-favorite-apps", FavoriteAppsPolicy.encode(value.take(FavoriteAppsPolicy.SLOT_COUNT)))
+                .putString("home-bar-apps", FavoriteAppsPolicy.encode(value.drop(FavoriteAppsPolicy.SLOT_COUNT)))
+                .apply()
+        }
 
     /** The one-time hint on the launcher home that a touch and hold on an empty spot adds pages. */
     var homePagesHintShown: Boolean
         get() = prefs.getBoolean("home-pages-hint-shown", false)
         set(value) { prefs.edit().putBoolean("home-pages-hint-shown", value).apply() }
 
+    /** How solid the boxes behind the home's apps are, on top of [homeSurfaceOpacityPercent]. */
+    var homeAppBoxOpacityPercent: Int
+        get() = HomeSurfaceOpacityPolicy.clamp(prefs.getInt("home-app-box-opacity-percent", HomeSurfaceOpacityPolicy.DEFAULT))
+        set(value) { prefs.edit().putInt("home-app-box-opacity-percent", HomeSurfaceOpacityPolicy.clamp(value)).apply() }
+
+    /** The "Add app" tiles in the launcher home's empty slots. */
+    var showAddAppButtons: Boolean
+        get() = prefs.getBoolean("show-add-app-buttons", true)
+        set(value) { prefs.edit().putBoolean("show-add-app-buttons", value).apply() }
+
     /** The favorite apps on the launcher home; off, they are hidden but kept. */
     var showHomeFavoriteApps: Boolean
         get() = prefs.getBoolean("show-home-favorite-apps", true)
@@ -2957,6 +2984,9 @@ class Settings(private val context: Context) {
          */
         val MicSampleRates = listOf(16000, 48000)
 
+        /** How many times louder the microphone is made. 1 leaves it alone. */
+        val MicBoosts = listOf(1, 2, 4, 8)
+
         fun getNextMicSampleRate(currentRate: Int): Int {
             val currentIndex = MicSampleRates.indexOf(currentRate)
             return if (currentIndex != -1 && currentIndex < MicSampleRates.size - 1) {
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/SettingsBackupManager.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/SettingsBackupManager.kt
index 056c5e2..1a54690 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/utils/SettingsBackupManager.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/SettingsBackupManager.kt
@@ -99,9 +99,12 @@ object SettingsBackupManager {
         "custom-wifi-button-color" to ValueType.INT,
         "home-button-scale-percent" to ValueType.INT,
         "home-favorite-apps" to ValueType.STRING,
+        "home-bar-apps" to ValueType.STRING,
         "show-home-favorite-apps" to ValueType.BOOLEAN,
+        "show-add-app-buttons" to ValueType.BOOLEAN,
         "show-home-widgets" to ValueType.BOOLEAN,
         "home-surface-opacity-percent" to ValueType.INT,
+        "home-app-box-opacity-percent" to ValueType.INT,
         "show-home-clock" to ValueType.BOOLEAN,
         "show-home-speed" to ValueType.BOOLEAN,
         "use-fixed-sun-location" to ValueType.BOOLEAN,
@@ -150,6 +153,7 @@ object SettingsBackupManager {
         "ui-scale-home-percent" to ValueType.INT,
         "ui-scale-settings-percent" to ValueType.INT,
         "mic-sample-rate" to ValueType.INT,
+        "mic-boost" to ValueType.INT,
         "gps-navigation" to ValueType.BOOLEAN,
         "show-navigation-notifications" to ValueType.BOOLEAN,
         Settings.KEY_SYNC_MEDIA_SESSION_AA_METADATA to ValueType.BOOLEAN,
@@ -260,6 +264,7 @@ object SettingsBackupManager {
         "auto-request-usb-permission" to ValueType.BOOLEAN,
         "usb-wireless-dongle" to ValueType.BOOLEAN,
         "carplay-box-enabled" to ValueType.BOOLEAN,
+        "carplay-box-bt-name" to ValueType.STRING,
         "carplay-native-enabled" to ValueType.BOOLEAN,
         "carplay-wireless-link" to ValueType.INT,
         "carplay-network-ssid" to ValueType.STRING,
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/UpdateChecker.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/UpdateChecker.kt
index 30bbafb..cb14f0a 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/utils/UpdateChecker.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/UpdateChecker.kt
@@ -4,12 +4,17 @@ import android.content.Context
 import android.content.Intent
 import android.net.Uri
 import android.os.Build
+import androidx.core.content.FileProvider
 import com.andrerinas.openheadunit.BuildConfig
 import com.andrerinas.openheadunit.ssl.ConscryptInitializer
 import kotlinx.coroutines.Dispatchers
+import kotlinx.coroutines.ensureActive
 import kotlinx.coroutines.withContext
 import org.json.JSONArray
+import org.json.JSONObject
 import java.io.BufferedReader
+import java.io.File
+import java.io.IOException
 import java.io.InputStreamReader
 import java.net.HttpURLConnection
 import java.net.URL
@@ -64,6 +69,8 @@ data class AppVersion(
                         stage = 2
                         preNum = suffix.removePrefix("rc").toIntOrNull() ?: 0
                     }
+                    // This build's own counter: it goes up on top of a stable version.
+                    suffix.startsWith("ccpa") -> preNum = suffix.removePrefix("ccpa").toIntOrNull() ?: 0
                 }
             }
 
@@ -83,8 +90,9 @@ data class UpdateInfo(
 
 object UpdateChecker {
     private const val TAG = "UpdateChecker"
-    private const val GITHUB_RELEASES_API = "https://api.github.com/repos/andreknieriem/open-headunit/releases?per_page=5"
-    const val GITHUB_RELEASES_WEB = "https://github.com/andreknieriem/open-headunit/releases"
+    // Only the release marked latest: the full list is not newest first, and an old 4.3.0 beta leads it.
+    private const val GITHUB_RELEASES_API = "https://api.github.com/repos/ycryga/open-headunit-ccpa-releases/releases/latest"
+    const val GITHUB_RELEASES_WEB = "https://github.com/ycryga/open-headunit-ccpa-releases/releases"
 
     fun isPlayStoreInstallation(context: Context): Boolean {
         if (BuildConfig.FLAVOR == "playstore") return true
@@ -103,17 +111,8 @@ object UpdateChecker {
 
     suspend fun check(context: Context): Result<UpdateInfo> = withContext(Dispatchers.IO) {
         try {
-            val url = URL(GITHUB_RELEASES_API)
-            val conn = (url.openConnection() as HttpURLConnection).apply {
-                connectTimeout = 8000
-                readTimeout = 8000
-                requestMethod = "GET"
-                setRequestProperty("User-Agent", "OpenHeadunit-App")
-                setRequestProperty("Accept", "application/vnd.github.v3+json")
-            }
-            if (conn is HttpsURLConnection) {
-                ConscryptInitializer.httpsSocketFactory(context)?.let { conn.sslSocketFactory = it }
-            }
+            val conn = connect(context, GITHUB_RELEASES_API)
+            conn.setRequestProperty("Accept", "application/vnd.github.v3+json")
 
             val code = conn.responseCode
             if (code != 200) {
@@ -124,7 +123,7 @@ object UpdateChecker {
                 BufferedReader(InputStreamReader(stream)).readText()
             }
 
-            val releasesJson = JSONArray(responseText)
+            val releasesJson = JSONArray().put(JSONObject(responseText))
             if (releasesJson.length() == 0) {
                 return@withContext Result.failure(Exception("No releases found"))
             }
@@ -169,6 +168,68 @@ object UpdateChecker {
         }
     }
 
+    private fun connect(context: Context, url: String): HttpURLConnection {
+        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
+            connectTimeout = 8000
+            readTimeout = 8000
+            requestMethod = "GET"
+            setRequestProperty("User-Agent", "OpenHeadunit-App")
+        }
+        if (conn is HttpsURLConnection) {
+            ConscryptInitializer.httpsSocketFactory(context)?.let { conn.sslSocketFactory = it }
+        }
+        return conn
+    }
+
+    /** Fetches the APK to the cache. Throws unless all of it arrived and it is this app. [onPercent] runs on the main thread. */
+    suspend fun download(context: Context, apkUrl: String, onPercent: (Int) -> Unit): File = withContext(Dispatchers.IO) {
+        // Before Android 7 the installer reads the file itself, so it cannot be in the private cache.
+        val dir = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) context.cacheDir else context.externalCacheDir ?: context.cacheDir
+        val file = File(dir, "update.apk")
+        val conn = connect(context, apkUrl)
+        try {
+            if (conn.responseCode != 200) throw IOException("HTTP error ${conn.responseCode}")
+            val total = conn.contentLength
+            var got = 0L
+            var shown = 0
+            conn.inputStream.use { input ->
+                file.outputStream().use { output ->
+                    val buf = ByteArray(64 * 1024)
+                    while (true) {
+                        ensureActive()
+                        val n = input.read(buf)
+                        if (n < 0) break
+                        output.write(buf, 0, n)
+                        got += n
+                        val percent = if (total > 0) (got * 100 / total).toInt() else 0
+                        if (percent != shown) {
+                            shown = percent
+                            withContext(Dispatchers.Main) { onPercent(percent) }
+                        }
+                    }
+                }
+            }
+            if (total > 0 && got != total.toLong()) throw IOException("got $got of $total bytes")
+        } finally {
+            conn.disconnect()
+        }
+        val name = context.packageManager.getPackageArchiveInfo(file.absolutePath, 0)?.packageName
+        if (name != context.packageName) throw IOException("the download is not this app: $name")
+        file
+    }
+
+    /** Opens Android's installer. It asks the user, and refuses an APK signed with another key. */
+    fun install(context: Context, apk: File) {
+        val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
+            FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", apk)
+        } else {
+            Uri.fromFile(apk)
+        }
+        context.startActivity(Intent(Intent.ACTION_VIEW)
+            .setDataAndType(uri, "application/vnd.android.package-archive")
+            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
+    }
+
     private fun assetPairs(assets: JSONArray?): List<Pair<String, String>> {
         if (assets == null) return emptyList()
         val pairs = ArrayList<Pair<String, String>>(assets.length())
diff --git a/app/src/main/res/drawable/ic_carplay_white.xml b/app/src/main/res/drawable/ic_carplay_white.xml
new file mode 100644
index 0000000..2145d72
--- /dev/null
+++ b/app/src/main/res/drawable/ic_carplay_white.xml
@@ -0,0 +1,14 @@
+<vector xmlns:android="http://schemas.android.com/apk/res/android"
+    android:width="64dp"
+    android:height="64dp"
+    android:viewportWidth="24"
+    android:viewportHeight="24">
+    <path
+        android:pathData="M18.8,5.6A9.3,9.3 0 1,0 18.8,18.4"
+        android:strokeColor="#FFFFFF"
+        android:strokeWidth="2.6"
+        android:strokeLineCap="round" />
+    <path
+        android:fillColor="#FFFFFF"
+        android:pathData="M10,7.9v8.2c0,0.8 0.9,1.3 1.6,0.8l7.8,-4.1c0.7,-0.4 0.7,-1.3 0,-1.7l-7.8,-4.1c-0.7,-0.4 -1.6,0.1 -1.6,0.9z" />
+</vector>
diff --git a/app/src/main/res/layout-land/fragment_settings.xml b/app/src/main/res/layout-land/fragment_settings.xml
index 4422252..ca6e587 100644
--- a/app/src/main/res/layout-land/fragment_settings.xml
+++ b/app/src/main/res/layout-land/fragment_settings.xml
@@ -67,33 +67,6 @@
             app:srcCompat="@drawable/ic_sym_search"
             app:tint="?attr/settingsOnSurfaceVariant" />
 
-        <ImageButton
-            android:id="@+id/settingsReset"
-            style="@style/SettingsIconButton"
-            android:contentDescription="@string/reset_settings"
-            app:srcCompat="@drawable/ic_sym_restart_alt"
-            app:tint="?attr/settingsOnSurfaceVariant" />
-
-        <com.google.android.material.button.MaterialButton
-            android:id="@+id/settingsSave"
-            style="@style/Widget.Material3.Button"
-            android:layout_width="wrap_content"
-            android:layout_height="@dimen/settings_header_control_height"
-            android:layout_marginStart="4dp"
-            android:layout_marginLeft="4dp"
-            android:enabled="false"
-            android:insetTop="0dp"
-            android:insetBottom="0dp"
-            android:maxLines="1"
-            android:minWidth="64dp"
-            android:paddingLeft="20dp"
-            android:paddingRight="20dp"
-            android:text="@string/save"
-            android:textAllCaps="false"
-            android:textSize="@dimen/settings_control_text_size"
-            app:iconPadding="6dp"
-            app:iconSize="@dimen/settings_control_icon_size" />
-
     </LinearLayout>
 
     <!-- A RelativeLayout rather than a weighted row: one weight level keeps the list from being
@@ -132,14 +105,25 @@
                 android:paddingTop="4dp"
                 android:paddingEnd="8dp"
                 android:paddingRight="8dp"
-                android:paddingBottom="16dp" />
+                android:paddingBottom="4dp" />
 
         </LinearLayout>
 
+        <include
+            layout="@layout/layout_settings_save_bar"
+            android:layout_width="match_parent"
+            android:layout_height="wrap_content"
+            android:layout_alignParentBottom="true"
+            android:layout_alignWithParentIfMissing="true"
+            android:layout_toEndOf="@id/settingsRail"
+            android:layout_toRightOf="@id/settingsRail"
+            android:visibility="gone" />
+
         <androidx.recyclerview.widget.RecyclerView
             android:id="@+id/settingsRecyclerView"
             android:layout_width="match_parent"
             android:layout_height="match_parent"
+            android:layout_above="@id/settingsSaveBar"
             android:layout_toEndOf="@id/settingsRail"
             android:layout_toRightOf="@id/settingsRail"
             android:layout_alignWithParentIfMissing="true"
diff --git a/app/src/main/res/layout/activity_carplay_box.xml b/app/src/main/res/layout/activity_carplay_box.xml
index c46c84a..ba0e3b2 100644
--- a/app/src/main/res/layout/activity_carplay_box.xml
+++ b/app/src/main/res/layout/activity_carplay_box.xml
@@ -45,14 +45,39 @@
             android:textSize="16sp"
             android:visibility="gone" />
 
-        <com.google.android.material.button.MaterialButton
-            android:id="@+id/carplay_loading_cancel"
-            style="@style/Widget.MaterialComponents.Button.OutlinedButton"
+        <LinearLayout
             android:layout_width="wrap_content"
             android:layout_height="wrap_content"
             android:layout_marginTop="24dp"
-            android:text="@string/cancel"
-            android:textColor="@android:color/white" />
+            android:orientation="horizontal">
+
+            <com.google.android.material.button.MaterialButton
+                android:id="@+id/carplay_loading_choose_phone"
+                style="@style/Widget.MaterialComponents.Button.OutlinedButton"
+                android:layout_width="wrap_content"
+                android:layout_height="56dp"
+                android:layout_marginEnd="16dp"
+                android:layout_marginRight="16dp"
+                android:text="@string/carplay_box_choose_phone"
+                android:textColor="@android:color/white" />
+
+            <com.google.android.material.button.MaterialButton
+                android:id="@+id/carplay_loading_cancel"
+                style="@style/Widget.MaterialComponents.Button.OutlinedButton"
+                android:layout_width="wrap_content"
+                android:layout_height="56dp"
+                android:text="@string/cancel"
+                android:textColor="@android:color/white" />
+        </LinearLayout>
+
+        <TextView
+            android:id="@+id/carplay_loading_steps"
+            android:layout_width="wrap_content"
+            android:layout_height="wrap_content"
+            android:layout_marginTop="12dp"
+            android:textColor="#B0B0B0"
+            android:textSize="13sp"
+            android:visibility="gone" />
     </LinearLayout>
 
 </FrameLayout>
diff --git a/app/src/main/res/layout/fragment_home.xml b/app/src/main/res/layout/fragment_home.xml
index eef1843..64373c8 100644
--- a/app/src/main/res/layout/fragment_home.xml
+++ b/app/src/main/res/layout/fragment_home.xml
@@ -90,6 +90,21 @@
                         android:text="@string/settings" />
                 </LinearLayout>
 
+                <include
+                    android:id="@+id/bar_slot_1"
+                    layout="@layout/item_home_bar_app"
+                    android:visibility="gone" />
+
+                <include
+                    android:id="@+id/bar_slot_2"
+                    layout="@layout/item_home_bar_app"
+                    android:visibility="gone" />
+
+                <include
+                    android:id="@+id/bar_slot_3"
+                    layout="@layout/item_home_bar_app"
+                    android:visibility="gone" />
+
                 <View
                     android:layout_width="0dp"
                     android:layout_height="0dp"
diff --git a/app/src/main/res/layout/fragment_settings.xml b/app/src/main/res/layout/fragment_settings.xml
index e50ced1..89cb38a 100644
--- a/app/src/main/res/layout/fragment_settings.xml
+++ b/app/src/main/res/layout/fragment_settings.xml
@@ -48,33 +48,6 @@
             app:srcCompat="@drawable/ic_sym_search"
             app:tint="?attr/settingsOnSurfaceVariant" />
 
-        <ImageButton
-            android:id="@+id/settingsReset"
-            style="@style/SettingsIconButton"
-            android:contentDescription="@string/reset_settings"
-            app:srcCompat="@drawable/ic_sym_restart_alt"
-            app:tint="?attr/settingsOnSurfaceVariant" />
-
-        <com.google.android.material.button.MaterialButton
-            android:id="@+id/settingsSave"
-            style="@style/Widget.Material3.Button"
-            android:layout_width="wrap_content"
-            android:layout_height="@dimen/settings_header_control_height"
-            android:layout_marginStart="4dp"
-            android:layout_marginLeft="4dp"
-            android:enabled="false"
-            android:insetTop="0dp"
-            android:insetBottom="0dp"
-            android:maxLines="1"
-            android:minWidth="64dp"
-            android:paddingLeft="20dp"
-            android:paddingRight="20dp"
-            android:text="@string/save"
-            android:textAllCaps="false"
-            android:textSize="@dimen/settings_control_text_size"
-            app:iconPadding="6dp"
-            app:iconSize="@dimen/settings_control_icon_size" />
-
     </LinearLayout>
 
     <include
@@ -121,4 +94,6 @@
         android:paddingBottom="24dp"
         android:scrollbars="vertical" />
 
+    <include layout="@layout/layout_settings_save_bar" />
+
 </LinearLayout>
diff --git a/app/src/main/res/layout/item_home_bar_app.xml b/app/src/main/res/layout/item_home_bar_app.xml
new file mode 100644
index 0000000..50bf1c6
--- /dev/null
+++ b/app/src/main/res/layout/item_home_bar_app.xml
@@ -0,0 +1,15 @@
+<?xml version="1.0" encoding="utf-8"?>
+<!-- One of the driver's own apps in the side bar: a favorite slot the size of the bar's other tiles. -->
+<LinearLayout
+    xmlns:android="http://schemas.android.com/apk/res/android"
+    xmlns:app="http://schemas.android.com/apk/res-auto"
+    style="@style/HomeTile">
+    <ImageView
+        android:id="@+id/favorite_icon"
+        style="@style/HomeTileIcon"
+        app:srcCompat="@drawable/ic_add_white" />
+    <com.andrerinas.openheadunit.view.WordFitTextView
+        android:id="@+id/favorite_label"
+        style="@style/HomeTileLabel.Wrap"
+        android:text="@string/home_add_favorite" />
+</LinearLayout>
diff --git a/app/src/main/res/layout/layout_setting_item.xml b/app/src/main/res/layout/layout_setting_item.xml
index d9f3432..95e4de1 100644
--- a/app/src/main/res/layout/layout_setting_item.xml
+++ b/app/src/main/res/layout/layout_setting_item.xml
@@ -26,40 +26,13 @@
         android:layout_weight="1"
         android:orientation="vertical">
 
-        <androidx.constraintlayout.widget.ConstraintLayout
-            android:layout_width="match_parent"
-            android:layout_height="wrap_content">
-
-            <TextView
-                android:id="@+id/settingName"
-                android:layout_width="wrap_content"
-                android:layout_height="wrap_content"
-                android:textColor="?attr/settingsOnSurface"
-                android:textSize="@dimen/settings_row_title_size"
-                tools:text="Connection mode"
-                app:layout_constrainedWidth="true"
-                app:layout_constraintBottom_toBottomOf="parent"
-                app:layout_constraintEnd_toStartOf="@id/settingHelp"
-                app:layout_constraintHorizontal_bias="0"
-                app:layout_constraintHorizontal_chainStyle="packed"
-                app:layout_constraintStart_toStartOf="parent"
-                app:layout_constraintTop_toTopOf="parent" />
-
-            <ImageButton
-                android:id="@+id/settingHelp"
-                android:layout_width="48dp"
-                android:layout_height="48dp"
-                android:background="?attr/selectableItemBackgroundBorderless"
-                android:padding="14dp"
-                android:scaleType="fitCenter"
-                android:visibility="gone"
-                app:layout_constraintBottom_toBottomOf="parent"
-                app:layout_constraintEnd_toEndOf="parent"
-                app:layout_constraintStart_toEndOf="@id/settingName"
-                app:layout_constraintTop_toTopOf="parent"
-                tools:ignore="ContentDescription" />
-
-        </androidx.constraintlayout.widget.ConstraintLayout>
+        <TextView
+            android:id="@+id/settingName"
+            android:layout_width="wrap_content"
+            android:layout_height="wrap_content"
+            android:textColor="?attr/settingsOnSurface"
+            android:textSize="@dimen/settings_row_title_size"
+            tools:text="Connection mode" />
 
         <TextView
             android:id="@+id/settingDescription"
@@ -99,6 +72,16 @@
         android:textSize="@dimen/settings_row_value_size"
         tools:text="USB" />
 
+    <ImageButton
+        android:id="@+id/settingHelp"
+        android:layout_width="48dp"
+        android:layout_height="48dp"
+        android:background="?attr/selectableItemBackgroundBorderless"
+        android:padding="14dp"
+        android:scaleType="fitCenter"
+        android:visibility="gone"
+        tools:ignore="ContentDescription" />
+
     <ImageView
         android:layout_width="@dimen/settings_row_icon_size"
         android:layout_height="@dimen/settings_row_icon_size"
diff --git a/app/src/main/res/layout/layout_setting_item_toggle.xml b/app/src/main/res/layout/layout_setting_item_toggle.xml
index 97b54c6..ba3e7b9 100644
--- a/app/src/main/res/layout/layout_setting_item_toggle.xml
+++ b/app/src/main/res/layout/layout_setting_item_toggle.xml
@@ -25,40 +25,13 @@
         android:layout_weight="1"
         android:orientation="vertical">
 
-        <androidx.constraintlayout.widget.ConstraintLayout
-            android:layout_width="match_parent"
-            android:layout_height="wrap_content">
-
-            <TextView
-                android:id="@+id/settingName"
-                android:layout_width="wrap_content"
-                android:layout_height="wrap_content"
-                android:textColor="?attr/settingsOnSurface"
-                android:textSize="@dimen/settings_row_title_size"
-                tools:text="Audio Sink"
-                app:layout_constrainedWidth="true"
-                app:layout_constraintBottom_toBottomOf="parent"
-                app:layout_constraintEnd_toStartOf="@id/settingHelp"
-                app:layout_constraintHorizontal_bias="0"
-                app:layout_constraintHorizontal_chainStyle="packed"
-                app:layout_constraintStart_toStartOf="parent"
-                app:layout_constraintTop_toTopOf="parent" />
-
-            <ImageButton
-                android:id="@+id/settingHelp"
-                android:layout_width="48dp"
-                android:layout_height="48dp"
-                android:background="?attr/selectableItemBackgroundBorderless"
-                android:padding="14dp"
-                android:scaleType="fitCenter"
-                android:visibility="gone"
-                app:layout_constraintBottom_toBottomOf="parent"
-                app:layout_constraintEnd_toEndOf="parent"
-                app:layout_constraintStart_toEndOf="@id/settingName"
-                app:layout_constraintTop_toTopOf="parent"
-                tools:ignore="ContentDescription" />
-
-        </androidx.constraintlayout.widget.ConstraintLayout>
+        <TextView
+            android:id="@+id/settingName"
+            android:layout_width="wrap_content"
+            android:layout_height="wrap_content"
+            android:textColor="?attr/settingsOnSurface"
+            android:textSize="@dimen/settings_row_title_size"
+            tools:text="Audio Sink" />
 
         <TextView
             android:id="@+id/settingDescription"
@@ -73,6 +46,16 @@
 
     </LinearLayout>
 
+    <ImageButton
+        android:id="@+id/settingHelp"
+        android:layout_width="48dp"
+        android:layout_height="48dp"
+        android:background="?attr/selectableItemBackgroundBorderless"
+        android:padding="14dp"
+        android:scaleType="fitCenter"
+        android:visibility="gone"
+        tools:ignore="ContentDescription" />
+
     <androidx.appcompat.widget.SwitchCompat
         android:id="@+id/settingSwitch"
         style="@style/Widget.AppCompat.CompoundButton.Switch"
diff --git a/app/src/main/res/layout/layout_setting_subheader.xml b/app/src/main/res/layout/layout_setting_subheader.xml
index b38e4bb..e003b84 100644
--- a/app/src/main/res/layout/layout_setting_subheader.xml
+++ b/app/src/main/res/layout/layout_setting_subheader.xml
@@ -13,7 +13,6 @@
     android:paddingEnd="@dimen/settings_row_padding_start"
     android:paddingRight="@dimen/settings_row_padding_start"
     android:paddingBottom="@dimen/settings_section_title_padding_bottom"
-    android:textAllCaps="true"
     android:textColor="?attr/settingsOnSurfaceVariant"
     android:textSize="@dimen/settings_row_description_size"
     tools:text="Bluetooth route" />
diff --git a/app/src/main/res/layout/layout_settings_save_bar.xml b/app/src/main/res/layout/layout_settings_save_bar.xml
new file mode 100644
index 0000000..ac25210
--- /dev/null
+++ b/app/src/main/res/layout/layout_settings_save_bar.xml
@@ -0,0 +1,52 @@
+<?xml version="1.0" encoding="utf-8"?>
+<!-- Shown under the settings list only while there are unsaved changes. Colors set in code. -->
+<LinearLayout xmlns:android="http://schemas.android.com/apk/res/android"
+    android:id="@+id/settingsSaveBar"
+    android:layout_width="match_parent"
+    android:layout_height="wrap_content"
+    android:gravity="center_vertical"
+    android:orientation="horizontal"
+    android:paddingLeft="@dimen/settings_row_padding_start"
+    android:paddingTop="8dp"
+    android:paddingRight="16dp"
+    android:paddingBottom="8dp"
+    android:visibility="gone">
+
+    <TextView
+        android:id="@+id/settingsSaveNote"
+        android:layout_width="0dp"
+        android:layout_height="wrap_content"
+        android:layout_weight="1"
+        android:accessibilityLiveRegion="polite"
+        android:maxLines="2"
+        android:text="@string/unsaved_changes"
+        android:textSize="@dimen/settings_control_text_size" />
+
+    <com.google.android.material.button.MaterialButton
+        android:id="@+id/settingsDiscard"
+        style="@style/Widget.Material3.Button.TextButton"
+        android:layout_width="wrap_content"
+        android:layout_height="@dimen/settings_header_control_height"
+        android:layout_marginLeft="12dp"
+        android:insetTop="0dp"
+        android:insetBottom="0dp"
+        android:maxLines="1"
+        android:text="@string/discard"
+        android:textAllCaps="false"
+        android:textSize="@dimen/settings_control_text_size" />
+
+    <com.google.android.material.button.MaterialButton
+        android:id="@+id/settingsSave"
+        style="@style/Widget.Material3.Button"
+        android:layout_width="wrap_content"
+        android:layout_height="@dimen/settings_header_control_height"
+        android:layout_marginLeft="12dp"
+        android:insetTop="0dp"
+        android:insetBottom="0dp"
+        android:maxLines="1"
+        android:minWidth="120dp"
+        android:text="@string/save"
+        android:textAllCaps="false"
+        android:textSize="@dimen/settings_control_text_size" />
+
+</LinearLayout>
diff --git a/app/src/main/res/layout/view_home_primary_card.xml b/app/src/main/res/layout/view_home_primary_card.xml
index 5cf6060..5d18e33 100644
--- a/app/src/main/res/layout/view_home_primary_card.xml
+++ b/app/src/main/res/layout/view_home_primary_card.xml
@@ -281,6 +281,7 @@
         android:layout_height="wrap_content"
         android:layout_gravity="top|right"
         android:layout_marginTop="@dimen/home_card_padding_v"
+        android:layout_marginLeft="@dimen/home_card_padding_h"
         android:layout_marginRight="@dimen/home_card_padding_h"
         android:orientation="vertical"
         android:gravity="right"
diff --git a/app/src/main/res/values-ar/strings.xml b/app/src/main/res/values-ar/strings.xml
index 719e907..4864891 100644
--- a/app/src/main/res/values-ar/strings.xml
+++ b/app/src/main/res/values-ar/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">القائمة</string>
     <string name="settings">الإعدادات</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">لم يتم العثور على تطبيقات</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">الوضع الذاتي</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">إزالة</string>
     <string name="usb">USB</string>
     <string name="wifi">WiFi</string>
diff --git a/app/src/main/res/values-cs/strings.xml b/app/src/main/res/values-cs/strings.xml
index 7e02ab6..48e98f6 100644
--- a/app/src/main/res/values-cs/strings.xml
+++ b/app/src/main/res/values-cs/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Nabídka</string>
     <string name="settings">Nastavení</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Nenalezeny žádné aplikace</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Samostatný režim</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Odstranit</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-de/strings.xml b/app/src/main/res/values-de/strings.xml
index d6cb20e..0b51ef6 100644
--- a/app/src/main/res/values-de/strings.xml
+++ b/app/src/main/res/values-de/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menü</string>
     <string name="settings">Einstellungen</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Keine Apps gefunden</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Self Mode</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Entfernen</string>
     <string name="usb">USB</string>
     <string name="wifi">WLAN</string>
diff --git a/app/src/main/res/values-es-rES/strings.xml b/app/src/main/res/values-es-rES/strings.xml
index 2bd2ffc..332fcc5 100644
--- a/app/src/main/res/values-es-rES/strings.xml
+++ b/app/src/main/res/values-es-rES/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menú</string>
     <string name="settings">Ajustes</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">No se encontraron aplicaciones</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Modo autónomo</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Eliminar</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-es/strings.xml b/app/src/main/res/values-es/strings.xml
index 6649033..622958a 100644
--- a/app/src/main/res/values-es/strings.xml
+++ b/app/src/main/res/values-es/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menú</string>
     <string name="settings">Configuración</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">No se encontraron aplicaciones</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Modo autónomo</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Eliminar</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-fr/strings.xml b/app/src/main/res/values-fr/strings.xml
index 664743b..80795da 100644
--- a/app/src/main/res/values-fr/strings.xml
+++ b/app/src/main/res/values-fr/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menu</string>
     <string name="settings">Paramètres</string>
 
@@ -231,7 +231,7 @@
     <string name="no_apps_found">Aucune application trouvée</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Mode autonome</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Retirer</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-h460dp-land/dimens_settings.xml b/app/src/main/res/values-h460dp-land/dimens_settings.xml
index 2df1aa2..677446d 100644
--- a/app/src/main/res/values-h460dp-land/dimens_settings.xml
+++ b/app/src/main/res/values-h460dp-land/dimens_settings.xml
@@ -8,10 +8,10 @@
     <dimen name="settings_header_control_height">58dp</dimen>
     <dimen name="settings_tab_height">52dp</dimen>
     <dimen name="settings_tab_min_width">146dp</dimen>
-    <dimen name="settings_rail_item_height">62dp</dimen>
+    <dimen name="settings_rail_item_height">54dp</dimen>
     <dimen name="settings_rail_text_size">20sp</dimen>
     <dimen name="settings_row_min_height">78dp</dimen>
-    <dimen name="settings_row_padding_vertical">12dp</dimen>
+    <dimen name="settings_row_padding_vertical">8dp</dimen>
     <dimen name="settings_row_padding_start">26dp</dimen>
     <dimen name="settings_group_radius">26dp</dimen>
     <dimen name="settings_section_spacing">20dp</dimen>
@@ -19,7 +19,7 @@
     <dimen name="settings_section_title_padding_bottom">10dp</dimen>
     <dimen name="settings_scope_notice_min_height">62dp</dimen>
     <dimen name="settings_row_title_size">21sp</dimen>
-    <dimen name="settings_row_description_size">18sp</dimen>
+    <dimen name="settings_row_description_size">16sp</dimen>
     <dimen name="settings_content_padding_start">16dp</dimen>
     <dimen name="settings_content_padding_end">32dp</dimen>
     <dimen name="settings_title_text_size">29sp</dimen>
diff --git a/app/src/main/res/values-hi/strings.xml b/app/src/main/res/values-hi/strings.xml
index 97c0979..e8b621f 100644
--- a/app/src/main/res/values-hi/strings.xml
+++ b/app/src/main/res/values-hi/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">मेनू</string>
     <string name="settings">सेटिंग्स</string>
 
@@ -237,7 +237,7 @@
     <string name="no_apps_found">कोई ऐप नहीं मिला</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">सेल्फ़ मोड</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">हटाएं</string>
     <string name="usb">यूएसबी</string>
     <string name="wifi">वाई-फ़ाई</string>
diff --git a/app/src/main/res/values-hu/strings.xml b/app/src/main/res/values-hu/strings.xml
index af598ad..47efb5e 100644
--- a/app/src/main/res/values-hu/strings.xml
+++ b/app/src/main/res/values-hu/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menü</string>
     <string name="settings">Beállítások</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Nem találhatók alkalmazások</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Önálló mód</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Eltávolítás</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-in/strings.xml b/app/src/main/res/values-in/strings.xml
index 040d234..34b60e5 100644
--- a/app/src/main/res/values-in/strings.xml
+++ b/app/src/main/res/values-in/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menu</string>
     <string name="settings">Setelan</string>
 
@@ -237,7 +237,7 @@
     <string name="no_apps_found">Tidak ada aplikasi yang ditemukan</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Mode Mandiri</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Hapus</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-it/strings.xml b/app/src/main/res/values-it/strings.xml
index 52389a9..67d4e30 100644
--- a/app/src/main/res/values-it/strings.xml
+++ b/app/src/main/res/values-it/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menu</string>
     <string name="settings">Impostazioni</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Nessuna app trovata</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Modalità autonoma</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Rimuovi</string>
     <string name="usb">USB</string>
     <string name="wifi">WiFi</string>
diff --git a/app/src/main/res/values-ja/strings.xml b/app/src/main/res/values-ja/strings.xml
index 698c36c..d4500af 100644
--- a/app/src/main/res/values-ja/strings.xml
+++ b/app/src/main/res/values-ja/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">メニュー</string>
     <string name="settings">設定</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">アプリが見つかりません</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">セルフモード</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">削除</string>
     <string name="usb">USB</string>
     <string name="wifi">WiFi</string>
diff --git a/app/src/main/res/values-ka/strings.xml b/app/src/main/res/values-ka/strings.xml
index e42ad82..d09346b 100644
--- a/app/src/main/res/values-ka/strings.xml
+++ b/app/src/main/res/values-ka/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">მენიუ</string>
     <string name="settings">პარამეტრები</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">აპები ვერ მოიძებნა</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">ავტონომიური რეჟიმი</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">წაშლა</string>
     <string name="usb">USB</string>
     <string name="wifi">WiFi</string>
diff --git a/app/src/main/res/values-ko/strings.xml b/app/src/main/res/values-ko/strings.xml
index 8d5f0ad..98cb050 100644
--- a/app/src/main/res/values-ko/strings.xml
+++ b/app/src/main/res/values-ko/strings.xml
@@ -3,7 +3,7 @@
     <string name="aaudio_output">AAudio 출력</string>
     <string name="aaudio_output_description">AAudio로 저지연 미디어 출력을 시도합니다. AAudio를 사용할 수 없으면 AudioTrack을 자동으로 사용합니다.</string>
     <string name="aaudio_output_help">Android Auto 미디어를 지연 시간이 짧은 오디오 출력인 AAudio로 재생합니다. 앱은 Android 9 이상에서만 사용합니다. 소리가 화면보다 늦을 때 사용 설정하세요. AAudio를 시작할 수 없으면 앱이 일반 오디오 출력을 사용합니다. 사용 설정했을 때 소리가 지직거리거나 끊기면 사용 중지하세요.</string>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">메뉴</string>
     <string name="settings">설정</string>
 
@@ -24,7 +24,7 @@
     <string name="no_apps_found">앱을 찾을 수 없습니다.</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">단독 모드</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">제거</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-nl/strings.xml b/app/src/main/res/values-nl/strings.xml
index 77a9611..b6599ed 100644
--- a/app/src/main/res/values-nl/strings.xml
+++ b/app/src/main/res/values-nl/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menu</string>
     <string name="settings">Instellingen</string>
     <string name="title_activity_settings">Instellingen</string>
@@ -19,7 +19,7 @@
     <string name="no_apps_found">Geen apps gevonden</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Zelfstandige modus</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Verwijderen</string>
     <string name="usb">USB</string>
     <string name="wifi">WiFi</string>
diff --git a/app/src/main/res/values-pl/strings.xml b/app/src/main/res/values-pl/strings.xml
index 56102ac..9eeefbd 100644
--- a/app/src/main/res/values-pl/strings.xml
+++ b/app/src/main/res/values-pl/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menu</string>
     <string name="settings">Ustawienia</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Nie znaleziono aplikacji</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Tryb samodzielny</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Usuń</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-pt-rBR/strings.xml b/app/src/main/res/values-pt-rBR/strings.xml
index 7cf5a06..7f68793 100644
--- a/app/src/main/res/values-pt-rBR/strings.xml
+++ b/app/src/main/res/values-pt-rBR/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menu</string>
     <string name="settings">Configurações</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Nenhum aplicativo encontrado</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Modo autônomo</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Remover</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-pt-rPT/strings.xml b/app/src/main/res/values-pt-rPT/strings.xml
index e9dca48..cee3e45 100644
--- a/app/src/main/res/values-pt-rPT/strings.xml
+++ b/app/src/main/res/values-pt-rPT/strings.xml
@@ -1,6 +1,6 @@
 <?xml version="1.0" encoding="utf-8"?>
 <resources>
-<string name="app_name">Open Headunit</string>
+<string name="app_name">OHU CCPA</string>
     <string name="menu">Menu</string>
     <string name="settings">Definições</string>
 
@@ -238,7 +238,7 @@
     <string name="no_apps_found">Nenhuma aplicação encontrada</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Modo Próprio</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Remover</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-ro/strings.xml b/app/src/main/res/values-ro/strings.xml
index a2ec303..e4cb58e 100644
--- a/app/src/main/res/values-ro/strings.xml
+++ b/app/src/main/res/values-ro/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Meniu</string>
     <string name="settings">Setări</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Nicio aplicație găsită</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Mod autonom</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Elimină</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-ru/strings.xml b/app/src/main/res/values-ru/strings.xml
index ae2f35a..8783cd1 100644
--- a/app/src/main/res/values-ru/strings.xml
+++ b/app/src/main/res/values-ru/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Меню</string>
     <string name="settings">Настройки</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Приложения не найдены</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Автономный режим</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Удалить</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi‑Fi</string>
diff --git a/app/src/main/res/values-th/strings.xml b/app/src/main/res/values-th/strings.xml
index 1e3cbd9..49b89ac 100644
--- a/app/src/main/res/values-th/strings.xml
+++ b/app/src/main/res/values-th/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">เมนู</string>
     <string name="settings">การตั้งค่า</string>
 
@@ -237,7 +237,7 @@
     <string name="no_apps_found">ไม่พบแอปพลิเคชัน</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">โหมดตนเอง (Self Mode)</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">ลบ</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-tr/strings.xml b/app/src/main/res/values-tr/strings.xml
index c70274b..b9b470d 100644
--- a/app/src/main/res/values-tr/strings.xml
+++ b/app/src/main/res/values-tr/strings.xml
@@ -1,6 +1,6 @@
 
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menü</string>
     <string name="settings">Ayarlar</string>
 
@@ -21,7 +21,7 @@
     <string name="no_apps_found">Uygulama bulunamadı</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Bağımsız Mod</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Kaldır</string>
     <string name="usb">USB</string>
     <string name="wifi">WiFi</string>
diff --git a/app/src/main/res/values-uk/strings.xml b/app/src/main/res/values-uk/strings.xml
index 4d2b36f..4f89b50 100644
--- a/app/src/main/res/values-uk/strings.xml
+++ b/app/src/main/res/values-uk/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Меню</string>
     <string name="settings">Налаштування</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Додатки не знайдено</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Автономний режим</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Видалити</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values-vi/strings.xml b/app/src/main/res/values-vi/strings.xml
index b5892b9..21a061b 100644
--- a/app/src/main/res/values-vi/strings.xml
+++ b/app/src/main/res/values-vi/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Trình đơn</string>
     <string name="settings">Cài đặt</string>
 
@@ -20,7 +20,7 @@
     <string name="no_apps_found">Không tìm thấy ứng dụng nào</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Chế độ độc lập</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Xoá</string>
     <string name="usb">USB</string>
     <string name="wifi">WiFi</string>
diff --git a/app/src/main/res/values-w400dp-port/bools_settings.xml b/app/src/main/res/values-w720dp-land/bools_settings.xml
similarity index 53%
rename from app/src/main/res/values-w400dp-port/bools_settings.xml
rename to app/src/main/res/values-w720dp-land/bools_settings.xml
index 3d00b72..abb0053 100644
--- a/app/src/main/res/values-w400dp-port/bools_settings.xml
+++ b/app/src/main/res/values-w720dp-land/bools_settings.xml
@@ -1,4 +1,4 @@
 <?xml version="1.0" encoding="utf-8"?>
 <resources>
-    <bool name="settings_save_full_label">true</bool>
+    <bool name="settings_rail_always_open">true</bool>
 </resources>
diff --git a/app/src/main/res/values-w900dp/bools_settings.xml b/app/src/main/res/values-w900dp/bools_settings.xml
deleted file mode 100644
index 3d00b72..0000000
--- a/app/src/main/res/values-w900dp/bools_settings.xml
+++ /dev/null
@@ -1,4 +0,0 @@
-<?xml version="1.0" encoding="utf-8"?>
-<resources>
-    <bool name="settings_save_full_label">true</bool>
-</resources>
diff --git a/app/src/main/res/values-w960dp-h460dp-land/dimens_settings.xml b/app/src/main/res/values-w960dp-h460dp-land/dimens_settings.xml
index f46483e..5b41120 100644
--- a/app/src/main/res/values-w960dp-h460dp-land/dimens_settings.xml
+++ b/app/src/main/res/values-w960dp-h460dp-land/dimens_settings.xml
@@ -2,4 +2,5 @@
 <resources>
     <!-- The category rail on car panels, wider for the car-sized labels (values-h460dp-land). -->
     <dimen name="settings_rail_width">296dp</dimen>
+    <dimen name="settings_inline_value_max_width">320dp</dimen>
 </resources>
diff --git a/app/src/main/res/values-zh-rCN/strings.xml b/app/src/main/res/values-zh-rCN/strings.xml
index 055521f..a86633c 100644
--- a/app/src/main/res/values-zh-rCN/strings.xml
+++ b/app/src/main/res/values-zh-rCN/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">菜单</string>
     <string name="settings">设置</string>
     <string name="title_activity_settings">设置</string>
@@ -19,7 +19,7 @@
     <string name="no_apps_found">未找到应用</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">独立模式</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">移除</string>
     <string name="usb">USB</string>
     <string name="wifi">WiFi</string>
diff --git a/app/src/main/res/values-zh-rTW/strings.xml b/app/src/main/res/values-zh-rTW/strings.xml
index 0090b19..c9d6ecf 100644
--- a/app/src/main/res/values-zh-rTW/strings.xml
+++ b/app/src/main/res/values-zh-rTW/strings.xml
@@ -1,5 +1,5 @@
 <resources>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">選單</string>
     <string name="settings">設定</string>
     <string name="title_activity_settings">設定</string>
@@ -19,7 +19,7 @@
     <string name="no_apps_found">找不到應用程式</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">本機模式</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">移除</string>
     <string name="usb">USB</string>
     <string name="wifi">Wi-Fi</string>
diff --git a/app/src/main/res/values/bools_settings.xml b/app/src/main/res/values/bools_settings.xml
index 94b3765..567c84b 100644
--- a/app/src/main/res/values/bools_settings.xml
+++ b/app/src/main/res/values/bools_settings.xml
@@ -6,10 +6,10 @@
     <bool name="settings_rail_foldable">true</bool>
     <!-- A search field in the header when it fits; otherwise a search button that opens one. -->
     <bool name="settings_search_inline">false</bool>
-    <!-- "Save (Reconnect needed)" spelled out when it fits; otherwise "Save" with a sync icon. -->
-    <bool name="settings_save_full_label">false</bool>
     <!-- The screen title, dropped on narrow landscape panels where the header is one row. -->
     <bool name="settings_show_title">true</bool>
     <!-- The check mark on the selected tab, dropped where the tabs are tight. -->
     <bool name="settings_tab_check_icon">false</bool>
+    <!-- Room for every category name, so the rail needs no fold button. -->
+    <bool name="settings_rail_always_open">false</bool>
 </resources>
diff --git a/app/src/main/res/values/strings.xml b/app/src/main/res/values/strings.xml
index 6b2af96..4c1171c 100644
--- a/app/src/main/res/values/strings.xml
+++ b/app/src/main/res/values/strings.xml
@@ -9,7 +9,7 @@
     <string name="bt_manufacturer_devices_title">Devices paired through the head unit</string>
     <string name="bt_manufacturer_devices_message">The head unit saved these devices in its own Bluetooth list:\n\n%1$s\n\nAndroid does not list them as paired. They cannot be selected for Android Bluetooth triggers or phone wake-up here. This saved list does not tell us whether they are connected or whether an Android Auto connection is available.</string>
     <string name="bt_manufacturer_devices_android_unavailable">The head unit saved these devices in its own Bluetooth list:\n\n%1$s\n\nThe Android Bluetooth list is currently unavailable. This saved list alone cannot be used for Android Bluetooth triggers or phone wake-up. It does not tell us whether these devices are connected or whether an Android Auto connection is available.</string>
-    <string name="app_name">Open Headunit</string>
+    <string name="app_name">OHU CCPA</string>
     <string name="menu">Menu</string>
     <string name="settings">Settings</string>
 
@@ -268,7 +268,7 @@
     <string name="no_apps_found">No applications found</string>
     <string name="video">Android Auto</string>
     <string name="self_mode">Self Mode</string>
-    <string name="title">Open Headunit</string>
+    <string name="title">OHU CCPA</string>
     <string name="remove">Remove</string>
     <string name="usb">USB</string>
     <string name="wifi">WiFi</string>
@@ -483,7 +483,7 @@
     <string name="reset">Reset</string>
     <string name="reset_settings">Reset to Defaults</string>
     <string name="reset_settings_confirm">Are you sure you want to reset all settings to their default values? This will restart the app.</string>
-    <string name="reset_settings_description">Clears all configuration, cached data and auto-connect preferences. The app will restart to apply the factory defaults.</string>
+    <string name="reset_settings_description">Puts every setting back to its default. Backups are kept.</string>
     <string name="gps_for_navigation">Use this unit\'s GPS in Android Auto</string>
     <string name="gps_for_navigation_description">Android Auto takes the car\'s position from this unit, not from the phone.</string>
     <string name="gps_for_navigation_help">Chooses where Android Auto gets the car\'s position for maps and navigation. On: this app sends this unit\'s own GPS position to the phone. Off: the phone uses its own location. Turn it on when this unit has a GPS antenna with a better view of the sky than the phone. The app sends only a real GPS fix, never a network position. If this unit loses its GPS fix for a while, the phone uses its own location again. Turning this off does not turn off this unit\'s GPS. Applies at the next connection.</string>
@@ -625,6 +625,10 @@
     <string name="start_log_capture_in_silent">Unable to start recording: Silent logging level selected</string>
     <string name="stop_log_capture">Stop Capturing Logs</string>
     <string name="stop_log_capture_description">Recording in progress… tap to stop.</string>
+    <string name="report_problem">Report a problem</string>
+    <string name="report_problem_description">Scan a code with your phone to send a bug report on GitHub.</string>
+    <string name="report_problem_scan">Scan this with your phone, sign in to GitHub, describe the problem and send it. The report is public. It includes the app version, this unit\'s model and where the app last crashed, but no logs or phone names.</string>
+    <string name="report_problem_no_qr">The code can\'t be shown on this unit. Report the problem at github.com/ycryga/open-headunit-ccpa-releases/issues</string>
     <string name="export_logs">Export Logs</string>
     <string name="export_logs_description">Save logs for debugging.</string>
 
@@ -662,6 +666,14 @@
     <string name="change_language">Change Language</string>
 
     <!-- Categories for SettingsFragment -->
+    <string name="settings_page_phone">Dongle and phone</string>
+    <string name="settings_page_connection">USB and Wi-Fi</string>
+    <string name="settings_page_native_carplay">Direct CarPlay</string>
+    <string name="settings_page_screen">Screen</string>
+    <string name="settings_page_controls">Controls and GPS</string>
+    <string name="settings_page_look">Appearance</string>
+    <string name="settings_page_system">System and help</string>
+    <string name="settings_unsaved_reconnect">Unsaved changes. Your phone may need to reconnect.</string>
     <string name="category_general">General</string>
     <string name="auto_start_self_mode">Auto start Self-Mode</string>
     <string name="auto_start_self_mode_description">Automatically start Self-Mode when the application is opened.</string>
@@ -684,8 +696,8 @@
     <string name="auto_request_usb_permission_label">Automatically request USB permission</string>
     <string name="auto_request_usb_permission_summary">Request USB access automatically if Android does not open this app on plug-in.</string>
     <string name="auto_request_usb_permission_help">Keep this on for Android head units and permanently plugged-in USB dongles whose system skips Android\'s USB chooser or forgets defaults after reboot. Turn it off if you share USB devices with another app and want only Android\'s own dialog to ask.</string>
-    <string name="usb_wireless_dongle_label">Wireless USB dongle</string>
-    <string name="usb_wireless_dongle_summary">Show wireless labels on the home screen instead of cable for USB connections.</string>
+    <string name="usb_wireless_dongle_label">Wireless labels on the home screen</string>
+    <string name="usb_wireless_dongle_summary">Only changes the words shown for USB. It does not turn a dongle on.</string>
     <string name="usb_wireless_dongle_help">Turn this on if you connect via a wireless USB adapter such as AAWireless or Carlinkit. Open Headunit cannot tell a dongle apart from a direct cable, so this changes the home screen labels from cable to wireless.</string>
     <string name="show_toast_messages">Show Toast Messages</string>
     <string name="show_toast_messages_description">Display status toast popups on connection, disconnect, and mode switching.</string>
@@ -697,7 +709,7 @@
     <string name="auto_start_usb_open_label">Open the app when plugged in</string>
     <string name="auto_start_usb_open_description">Opens Open Headunit when a phone or dongle is plugged in. It also starts the app after a boot or a wake to look for a plugged-in phone, and keeps it watching after Exit.</string>
     <string name="auto_start_usb_open_summary">Opens the app when a phone or dongle is plugged in.</string>
-    <string name="auto_start_settings">Auto-start settings</string>
+    <string name="auto_start_settings">Start automatically</string>
     <string name="auto_start_settings_description">Configure when the app starts automatically.</string>
     <string name="auto_start_oem_warning">This device may require enabling auto-start and removing battery optimization or background restrictions for this app.\n\nOn head units with Quick Boot (fast boot), auto-start may not work. Look for \"DuraSpeed\" in your system settings and enable this app there. On some head units, DuraSpeed is hidden and you may need an app like \"Hidden Settings\" to find it. If you don\'t have DuraSpeed, try disabling Quick Boot.</string>
     <string name="car_launcher_autostart_info">Open Headunit is configured as your car launcher. It starts automatically on system boot.</string>
@@ -805,7 +817,7 @@
     <string name="auto_connect_last_session_description">Automatically reconnect to the last used device on app startup.</string>
     <string name="auto_connect_single_usb">Auto-connect USB device</string>
     <string name="auto_connect_single_usb_description">Automatically connect when only one compatible device is available.</string>
-    <string name="auto_connect_settings">Auto-Connect Settings</string>
+    <string name="auto_connect_settings">Connect automatically</string>
     <string name="auto_connect_settings_description">Configure auto-connect methods and their priority order.</string>
     <string name="auto_connect_help">These methods run automatically when the app opens. Enable the ones you want, then drag to set the order. The first enabled method that succeeds will be used.</string>
     <string name="auto_connect_screen_help">Sets how the app connects by itself when it opens. Turn on the methods you want and drag them into the order to try. The first that succeeds is used. The delay gives WiFi time to wake on a slow unit. Nothing here changes a connection you start yourself. Save applies the changes.</string>
@@ -862,7 +874,7 @@
     <string name="device_specific_pause_projection_reverse_summary">Pause Android Auto while the car is in Reverse.</string>
     <string name="device_specific_pause_projection_reverse_tengshi_help">Android Auto stays behind the rear camera while the car is in Reverse and comes back after it. The fix needs the unit\'s MainUI service.</string>
     <string name="device_specific_pause_projection_reverse_help">While the car is in Reverse, the app releases Android Auto video focus so the rear camera can show. When Reverse ends, the projection comes back. The app reads the gear from the unit\'s MCU, so the fix works only where the app can reach the MCU.</string>
-    <string name="pref_enable_car_launcher_title">Use as Car Launcher</string>
+    <string name="pref_enable_car_launcher_title">Use as home screen</string>
     <string name="pref_enable_car_launcher_summary">Open the app from the Home button.</string>
     <string name="pref_enable_car_launcher_help">Registers Open Headunit as a Home screen app, so it opens when the car or headunit Home button is pressed.</string>
     <string name="pref_set_default_launcher_title">Default Home App</string>
@@ -1067,15 +1079,23 @@
     <string name="attach_hw_dsp_equalizer">Hardware DSP Equalizer Trigger</string>
     <string name="attach_hw_dsp_equalizer_description">Attaches a dummy Equalizer effect to the audio session to force hardware DSP routing on specific headunits. Keep disabled if using ViPER4Android / ViperFX or if sound is muffled on older Android versions.</string>
     <string name="attach_hw_dsp_equalizer_summary">Attach a dummy Equalizer to force hardware DSP routing on some units.</string>
-    <string name="audio_volume_offset">Audio Volume Offset</string>
-    <string name="audio_volume_offset_help" formatted="false">Sets the loudness of three Android Auto sound streams on this unit: media, navigation guidance and system sounds. Each goes from 0% to 200%. 100% plays a stream as the phone sends it. Use it to balance navigation against music.</string>
+    <string name="audio_volume_offset">Loudness of phone sound</string>
+    <string name="audio_volume_offset_help" formatted="false">Sets how loud the phone\'s media, navigation and system sounds play on this unit, each from 0% to 250%. 100% plays them as the phone sends them. Raise media if the phone is quieter than the radio. Very high values can distort.</string>
     <string name="microphone_settings">Microphone Settings</string>
     <string name="use_head_unit_microphone">Head unit microphone</string>
     <string name="use_head_unit_microphone_description">On: Android Auto hears this device\'s microphone. Off: this device never records and the phone uses its own microphone, or a headset or intercom paired to the phone, so the voice assistant still works. Needs Android 11 or newer on the phone.</string>
     <string name="use_head_unit_microphone_summary">Android Auto uses this device\'s microphone. Off: the phone\'s own.</string>
-    <string name="head_unit_microphone_off_info">The head unit microphone is off, so nothing below applies. Android Auto is told this device cannot record and is a motorcycle, which is what makes the phone record for itself. On Android 10 and older the phone forgets that between sessions and may stop connecting.</string>
+    <string name="head_unit_microphone_off_info">The head unit microphone is off, so nothing below applies. Android Auto is told this device cannot record and is a motorcycle, which is what makes the phone record for itself. On Android 10 and older the phone forgets that between sessions and may stop connecting. With the wireless dongle, keep this on: the phone then does not record for itself.</string>
     <string name="microphone_settings_description">Configure microphone input and audio processing.</string>
     <string name="mic_wire_format_info">Android Auto always receives the microphone at 16000 Hz, 16-bit, mono. It rejects anything else, so these settings change what the hardware does, not what the phone is sent.</string>
+    <string name="mic_boost">Microphone boost</string>
+    <string name="mic_boost_off">Off</string>
+    <string name="mic_boost_times">%1$d times louder</string>
+    <string name="mic_last_recording">Last recording</string>
+    <string name="mic_last_recording_none">Nothing recorded yet</string>
+    <string name="mic_last_recording_failed">Could not start (%1$d)</string>
+    <string name="mic_last_recording_silent">Silence, no sound at all</string>
+    <string name="mic_last_recording_heard">Loudest sound %1$d%%, %2$d s</string>
     <string name="mic_input_source">Microphone Input Source</string>
     <string name="mic_input_source_description">Choose the audio source for the microphone.</string>
     <string name="mic_input_source_help">Chooses the Android audio source that the app records from. Default lets the system decide. Built-in Microphone records raw sound. Voice Recognition and Voice Communication add the system\'s own noise and echo filters. Bluetooth Headset records through a Bluetooth headset. Change it if the phone cannot hear you. If Android Auto is connected, saving a change stops the session.</string>
@@ -1149,6 +1169,9 @@
     <string name="open_play_store">Open Play Store</string>
     <string name="open_github_releases">Open GitHub Releases</string>
     <string name="download_apk">Download APK</string>
+    <string name="update_install">Download and install</string>
+    <string name="update_downloading">Downloading… %1$d%%</string>
+    <string name="update_install_failed">The update could not be downloaded or opened. Try again, or download it with the browser.</string>
     <string name="about_title">About Open Headunit</string>
     <string name="about_carplay_credit" translatable="false">CarPlay support is based on LIVI by Lasse Heitgres (https://github.com/f-io/LIVI)</string>
     <string name="copyright">© 2025-%d André Rinas</string>
@@ -1774,10 +1797,29 @@
     <string name="hotspot_qr_description">Wireless Helper Configuration QR Code</string>
     <string name="scan_with_wireless_helper">Scan this QR Code using the QR Scanner in Wireless Helper on your phone.</string>
     <string name="share_hotspot_qr_error">Could not retrieve active Wi-Fi hotspot credentials. Please ensure your hotspot is turned on and Location is enabled.</string>
-    <string name="carplay_box_title">CarPlay box (experimental)</string>
-    <string name="carplay_box_plug_phone">Plug your iPhone into the CarPlay box</string>
+    <string name="carplay_box_title">Use the wireless dongle</string>
+    <string name="carplay_box_name_title">Dongle Bluetooth name</string>
+    <string name="carplay_box_name_message">The name your phone shows for the dongle. Up to 15 letters, numbers, spaces or hyphens. Save, connect the dongle once, then unplug it and plug it in again. Leave it empty to keep the name the dongle has.</string>
+    <string name="carplay_box_name_invalid">Use up to 15 letters, numbers, spaces or hyphens.</string>
+    <string name="carplay_box_choose_phone">Choose phone</string>
+    <string name="carplay_box_phone_connected">Connected now</string>
+    <string name="carplay_box_kind_carplay">CarPlay</string>
+    <string name="carplay_box_connected">Connected</string>
+    <string name="carplay_box_android_phone">Android phone</string>
+    <string name="carplay_box_iphone">iPhone</string>
+    <string name="carplay_box_disconnect">Disconnect</string>
+    <string name="carplay_box_disconnect_detail">Stays off until you connect again</string>
+    <string name="carplay_box_connect_again">Connect again</string>
+    <string name="carplay_box_off">Phone disconnected</string>
+    <string name="carplay_box_pair_new">Pair a new phone</string>
+    <string name="carplay_box_pair_new_detail">Disconnects the current phone and waits 2 minutes. On the new phone, open Bluetooth settings and tap %1$s</string>
+    <string name="carplay_box_forget">Forget a phone</string>
+    <string name="carplay_box_forget_question">Forget %1$s?</string>
+    <string name="carplay_box_forget_confirm">Forget this phone</string>
+    <string name="carplay_box_forget_detail">To use it again you have to pair it again. Also remove the dongle in that phone\'s Bluetooth settings.</string>
+    <string name="carplay_box_plug_phone">Waiting for your phone</string>
     <string name="carplay_box_bt_name">Or pair your phone over Bluetooth with %1$s</string>
-    <string name="carplay_box_description">Opens a plugged-in CarPlay box. Keep this app open. Untested with an iPhone.</string>
+    <string name="carplay_box_description">Opens a plugged-in Carlinkit-type dongle for Android Auto or CarPlay.</string>
     <string name="carplay_native_header">Native CarPlay (experimental)</string>
     <string name="carplay_native_title">Native CarPlay over USB</string>
     <string name="carplay_native_description">Experimental. iOS 17 and your own Apple identity. Takes the VPN slot.</string>
@@ -1807,7 +1849,7 @@
     <string name="carplay_native_wireless_connected">Wireless: connected</string>
     <string name="carplay_native_wireless_bt_mac_hint">Wireless: Bluetooth MAC hidden by Android — set Bluetooth Address under Wireless Connection</string>
     <string name="category_carplay">Apple CarPlay</string>
-    <string name="projection_platform">Projection platform</string>
+    <string name="projection_platform">Phone type</string>
     <string name="projection_platform_help">Choose whether you use Android Auto, Apple CarPlay, or both. Settings and background listeners for the unused platform are hidden.</string>
     <string name="projection_platform_android_auto">Android Auto</string>
     <string name="projection_platform_carplay">Apple CarPlay</string>
@@ -2058,6 +2100,10 @@
     <string name="home_subtitle_wifi">Over WiFi</string>
     <string name="home_subtitle_self">Runs Android Auto on the radio itself</string>
     <string name="home_action_back_to_android_auto">Back to Android Auto</string>
+    <string name="home_kicker_dongle">Wireless dongle</string>
+    <string name="home_subtitle_box_waiting">Keep Bluetooth and Wi-Fi on</string>
+    <string name="home_action_box_status">See progress</string>
+    <string name="home_action_back_to_phone">Back to phone screen</string>
     <string name="home_action_connect_now">Connect now</string>
     <string name="home_action_search_again">Search again</string>
     <string name="home_action_connect_usb">Connect over USB</string>
@@ -2066,6 +2112,11 @@
     <string name="home_action_start_self_mode">Start Self Mode</string>
     <string name="home_all_apps">All</string>
     <string name="home_add_favorite">Add app</string>
+    <string name="home_show_add_app">\"Add app\" buttons on the home screen</string>
+    <string name="home_app_boxes">Boxes behind the home screen apps</string>
+    <string name="home_app_boxes_solid">Solid</string>
+    <string name="home_app_boxes_half">See-through</string>
+    <string name="home_app_boxes_none">No box</string>
     <string name="home_favorite_change">Change</string>
     <string name="home_add_to_favorites">Add to favorites</string>
     <string name="home_favorites_full">All four favorites are taken. Long-press one on the home screen to change it.</string>
diff --git a/app/src/main/res/xml/shortcuts.xml b/app/src/main/res/xml/shortcuts.xml
index be444dd..2d9bfd6 100644
--- a/app/src/main/res/xml/shortcuts.xml
+++ b/app/src/main/res/xml/shortcuts.xml
@@ -8,7 +8,7 @@
         android:shortcutLongLabel="@string/shortcut_connect_desc">
         <intent
             android:action="com.andrerinas.openheadunit.ACTION_CONNECT"
-            android:targetPackage="com.andrerinas.headunitrevived"
+            android:targetPackage="com.andrerinas.headunitrevived.ccpa"
             android:targetClass="com.andrerinas.openheadunit.main.AutomationActivity" />
     </shortcut>
     <shortcut
@@ -19,7 +19,7 @@
         android:shortcutLongLabel="@string/shortcut_selfmode_desc">
         <intent
             android:action="com.andrerinas.openheadunit.ACTION_START_SELF_MODE"
-            android:targetPackage="com.andrerinas.headunitrevived"
+            android:targetPackage="com.andrerinas.headunitrevived.ccpa"
             android:targetClass="com.andrerinas.openheadunit.main.AutomationActivity" />
     </shortcut>
 
@@ -31,7 +31,7 @@
         android:shortcutLongLabel="@string/shortcut_disconnect_desc">
         <intent
             android:action="com.andrerinas.openheadunit.ACTION_DISCONNECT"
-            android:targetPackage="com.andrerinas.headunitrevived"
+            android:targetPackage="com.andrerinas.headunitrevived.ccpa"
             android:targetClass="com.andrerinas.openheadunit.main.AutomationActivity" />
     </shortcut>
 
@@ -43,7 +43,7 @@
         android:shortcutLongLabel="@string/shortcut_exit_desc">
         <intent
             android:action="com.andrerinas.openheadunit.ACTION_STOP_SERVICE"
-            android:targetPackage="com.andrerinas.headunitrevived"
+            android:targetPackage="com.andrerinas.headunitrevived.ccpa"
             android:targetClass="com.andrerinas.openheadunit.main.AutomationActivity" />
     </shortcut>
 
@@ -55,7 +55,7 @@
         android:shortcutLongLabel="@string/shortcut_night_mode_day_desc">
         <intent
             android:action="com.andrerinas.openheadunit.ACTION_SET_NIGHT_MODE"
-            android:targetPackage="com.andrerinas.headunitrevived"
+            android:targetPackage="com.andrerinas.headunitrevived.ccpa"
             android:targetClass="com.andrerinas.openheadunit.main.AutomationActivity">
             <extra android:name="state" android:value="day" />
         </intent>
@@ -69,7 +69,7 @@
         android:shortcutLongLabel="@string/shortcut_night_mode_night_desc">
         <intent
             android:action="com.andrerinas.openheadunit.ACTION_SET_NIGHT_MODE"
-            android:targetPackage="com.andrerinas.headunitrevived"
+            android:targetPackage="com.andrerinas.headunitrevived.ccpa"
             android:targetClass="com.andrerinas.openheadunit.main.AutomationActivity">
             <extra android:name="state" android:value="night" />
         </intent>
@@ -83,7 +83,7 @@
         android:shortcutLongLabel="@string/shortcut_night_mode_auto_desc">
         <intent
             android:action="com.andrerinas.openheadunit.ACTION_SET_NIGHT_MODE"
-            android:targetPackage="com.andrerinas.headunitrevived"
+            android:targetPackage="com.andrerinas.headunitrevived.ccpa"
             android:targetClass="com.andrerinas.openheadunit.main.AutomationActivity">
             <extra android:name="state" android:value="auto" />
         </intent>
diff --git a/app/src/test/java/com/andrerinas/openheadunit/aap/AapServiceReverseReplayTest.kt b/app/src/test/java/com/andrerinas/openheadunit/aap/AapServiceReverseReplayTest.kt
index 7a62f00..559f43a 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/aap/AapServiceReverseReplayTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/aap/AapServiceReverseReplayTest.kt
@@ -43,7 +43,7 @@ class AapServiceReverseReplayTest {
             .apply { isAccessible = true }.set(app, lazyOf(component))
         val service = mock<AapService>(defaultAnswer = CALLS_REAL_METHODS)
         doReturn(app).whenever(service).applicationContext
-        doReturn("com.andrerinas.headunitrevived").whenever(service).packageName
+        doReturn("com.andrerinas.headunitrevived.ccpa").whenever(service).packageName
         doNothing().whenever(service).startActivity(org.mockito.kotlin.any())
         AapService::class.java.getDeclaredMethod(
             "replayAfterReverse", ReverseCameraHold.Owed::class.java, String::class.java
diff --git a/app/src/test/java/com/andrerinas/openheadunit/aap/MicRecorderSessionTest.kt b/app/src/test/java/com/andrerinas/openheadunit/aap/MicRecorderSessionTest.kt
index 45dc2dc..a1dc6a8 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/aap/MicRecorderSessionTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/aap/MicRecorderSessionTest.kt
@@ -288,6 +288,19 @@ class MicRecorderSessionTest {
         verify(f.claim, never()).release()
     }
 
+    @Test fun `the box recorder reads 20 ms at a time and the others the whole buffer`(): Unit = Fixture(source = 1).use { f ->
+        f.open()
+        assertTrue(f.firstReadEntered.await(3, TimeUnit.SECONDS))
+        verify(f.records.constructed().single(), atLeastOnce()).read(any<ByteArray>(), eq(0), eq(8192))
+        f.controller.close(shutdown = true); f.workAll()
+        val box = MicRecorder(f.context, readBytes = 640) { f.work.add(it) }
+        val session = f.connect(box)
+        try {
+            session.open(2); f.workAll()
+            verify(f.records.constructed().last(), timeout(3000).atLeastOnce()).read(any<ByteArray>(), eq(0), eq(640))
+        } finally { session.close(shutdown = true); f.workAll() }
+    }
+
     @Test fun `late old callback and repeated cleanup preserve a new transport recorder`() = Fixture().use { f ->
         f.open()
         val old = f.receivers.single()
diff --git a/app/src/test/java/com/andrerinas/openheadunit/aap/NavigationUpdateSharePolicyTest.kt b/app/src/test/java/com/andrerinas/openheadunit/aap/NavigationUpdateSharePolicyTest.kt
index 44f0061..e2f5f0a 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/aap/NavigationUpdateSharePolicyTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/aap/NavigationUpdateSharePolicyTest.kt
@@ -6,7 +6,7 @@ import org.junit.Assert.assertTrue
 import org.junit.Test
 
 class NavigationUpdateSharePolicyTest {
-    private val own = "com.andrerinas.headunitrevived"
+    private val own = "com.andrerinas.headunitrevived.ccpa"
 
     @Test
     fun `nothing chosen sends no addressed copy`() {
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/AudioDecoderBoxSinkTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/AudioDecoderBoxSinkTest.kt
index b286e71..d44687f 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/AudioDecoderBoxSinkTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/AudioDecoderBoxSinkTest.kt
@@ -27,6 +27,8 @@ class AudioDecoderBoxSinkTest {
         val requests = mutableListOf<Pair<Int, Int>>()
         val usages = mutableListOf<AudioRoutingPolicy.CarUsage?>()
         var abandons = 0
+        var lost: (() -> Unit)? = null
+        override fun onLost(callback: () -> Unit) { lost = callback }
         override fun request(stream: Int, focusGain: Int, carUsage: AudioRoutingPolicy.CarUsage?) {
             requests += stream to focusGain
             usages += carUsage
@@ -39,7 +41,7 @@ class AudioDecoderBoxSinkTest {
     @Test
     fun focusGainMatchesChannelRole() {
         assertEquals(AudioManager.AUDIOFOCUS_GAIN, AudioDecoderBoxSink.focusGainFor(Channel.ID_AUD))
-        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK, AudioDecoderBoxSink.focusGainFor(Channel.ID_AU1))
+        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, AudioDecoderBoxSink.focusGainFor(Channel.ID_AU1))
         assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, AudioDecoderBoxSink.focusGainFor(Channel.ID_AU2))
     }
 
@@ -61,12 +63,12 @@ class AudioDecoderBoxSinkTest {
         assertEquals(
             listOf(
                 AudioConfigs.stream(Channel.ID_AUD, settings) to AudioManager.AUDIOFOCUS_GAIN,
-                AudioConfigs.stream(Channel.ID_AU1, settings) to AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
+                // Navigation over music keeps the music's lasting focus.
             ),
             focus.requests,
         )
         // Android streams, the default off an automotive device: no usage replaces the streams.
-        assertEquals(listOf(null, null), focus.usages)
+        assertEquals(listOf(null), focus.usages)
         assertEquals(1, focus.abandons)
     }
 
@@ -86,13 +88,14 @@ class AudioDecoderBoxSinkTest {
 
         sink.open()
         sink.configure(Channel.ID_AUD, CarPlayBoxAudioFormat.Format(48_000, 2))
+        sink.command(11)
         sink.configure(Channel.ID_AU1, CarPlayBoxAudioFormat.Format(16_000, 1))
         sink.close()
 
         assertEquals(
             listOf(
                 AudioManager.STREAM_MUSIC to AudioManager.AUDIOFOCUS_GAIN,
-                AudioManager.STREAM_MUSIC to AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
+                AudioManager.STREAM_MUSIC to AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
             ),
             focus.requests,
         )
@@ -102,6 +105,100 @@ class AudioDecoderBoxSinkTest {
         )
     }
 
+    private var now = 1_000L
+
+    private fun openSink(focus: FakeFocus): AudioDecoderBoxSink {
+        val settings = Settings(RuntimeEnvironment.getApplication()).apply { enableAudioSink = true }
+        val decoder = mock(AudioDecoder::class.java)
+        val session = AudioDecoder().captureSession()
+        `when`(decoder.openSession(org.mockito.ArgumentMatchers.any() ?: AudioDecoder.PlaybackCallbacks())).thenReturn(session)
+        return AudioDecoderBoxSink(decoder, settings, focus, clock = { now }).apply { open() }
+    }
+
+    private fun AudioDecoderBoxSink.sound(channel: Int) = write(channel, ByteArray(16), 0, 16)
+
+    @Test
+    fun musicThatStopsAndStartsPausesTheRadioEachTime() {
+        val focus = FakeFocus()
+        val sink = openSink(focus)
+        sink.configure(Channel.ID_AUD, CarPlayBoxAudioFormat.Format(48_000, 2))
+        sink.sound(Channel.ID_AUD)
+        sink.command(11)
+        assertEquals(1, focus.abandons)
+        sink.command(10)
+        sink.sound(Channel.ID_AUD)
+        assertEquals(listOf(AudioManager.AUDIOFOCUS_GAIN, AudioManager.AUDIOFOCUS_GAIN), focus.requests.map { it.second })
+    }
+
+    @Test
+    fun navigationAlonePausesTheRadioAndGivesItBack() {
+        val focus = FakeFocus()
+        val sink = openSink(focus)
+        sink.configure(Channel.ID_AU1, CarPlayBoxAudioFormat.Format(16_000, 1))
+        sink.command(7)
+        assertEquals(listOf(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT), focus.requests.map { it.second })
+        assertEquals(1, focus.abandons)
+    }
+
+    @Test
+    fun theRadioTakingOverPausesThePhoneAndIsNotTakenStraightBack() {
+        val focus = FakeFocus()
+        val sink = openSink(focus)
+        var pauses = 0
+        sink.onMusicTakenOver { pauses++ }
+        sink.configure(Channel.ID_AUD, CarPlayBoxAudioFormat.Format(48_000, 2))
+        sink.sound(Channel.ID_AUD)
+        focus.lost!!.invoke()
+        assertEquals(1, pauses)
+        now += 100
+        sink.sound(Channel.ID_AUD)
+        assertEquals(1, focus.requests.size)
+        now += AudioDecoderBoxSink.RESUME_GAP_MS
+        sink.sound(Channel.ID_AUD)
+        assertEquals(2, focus.requests.size)
+    }
+
+    @Test
+    fun theBoxSayingMusicStoppedAfterATakeOverDoesNotTakeTheRadioBack() {
+        val focus = FakeFocus()
+        val sink = openSink(focus)
+        sink.configure(Channel.ID_AUD, CarPlayBoxAudioFormat.Format(48_000, 2))
+        sink.sound(Channel.ID_AUD)
+        focus.lost!!.invoke()
+        now += 100
+        sink.command(11)
+        sink.sound(Channel.ID_AUD)
+        assertEquals(1, focus.requests.size)
+        sink.command(10)
+        sink.sound(Channel.ID_AUD)
+        assertEquals(2, focus.requests.size)
+    }
+
+    @Test
+    fun aTakeOverWhileThePhoneIsQuietPausesNothing() {
+        val focus = FakeFocus()
+        val sink = openSink(focus)
+        var pauses = 0
+        sink.onMusicTakenOver { pauses++ }
+        sink.configure(Channel.ID_AUD, CarPlayBoxAudioFormat.Format(48_000, 2))
+        sink.sound(Channel.ID_AUD)
+        now += AudioDecoderBoxSink.RESUME_GAP_MS
+        focus.lost!!.invoke()
+        assertEquals(0, pauses)
+    }
+
+    @Test
+    fun savedLoudnessReachesTheMusicThatIsPlaying() {
+        val settings = Settings(RuntimeEnvironment.getApplication()).apply { enableAudioSink = true }
+        val decoder = mock(AudioDecoder::class.java)
+        val session = AudioDecoder().captureSession()
+        `when`(decoder.openSession(org.mockito.ArgumentMatchers.any() ?: AudioDecoder.PlaybackCallbacks())).thenReturn(session)
+        val sink = AudioDecoderBoxSink(decoder, settings, FakeFocus()).apply { open() }
+        settings.mediaVolumeOffset = 80
+        sink.updateGains()
+        verify(decoder).setGain(Channel.ID_AUD, 1.8f, session)
+    }
+
     @Test
     fun disabledAudioSinkNeverRequestsFocusOrOpensSession() {
         val context = RuntimeEnvironment.getApplication()
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxAndroidAutoTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxAndroidAutoTest.kt
new file mode 100644
index 0000000..217e3e2
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxAndroidAutoTest.kt
@@ -0,0 +1,278 @@
+package com.andrerinas.openheadunit.connection.carplaybox
+
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxLinkSession.Action
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxLinkSession.Event
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxLinkSession.State
+import org.junit.Assert.assertEquals
+import org.junit.Assert.assertFalse
+import org.junit.Assert.assertTrue
+import org.junit.Test
+
+class CarPlayBoxAndroidAutoTest {
+
+    private fun run(vararg steps: Pair<Long, Event>, aa: Boolean = true): List<Pair<Long, Action>> {
+        var state = State(androidAuto = aa, surfaceReady = true)
+        val out = ArrayList<Pair<Long, Action>>()
+        for ((at, event) in steps) {
+            val r = CarPlayBoxLinkSession.reduce(state, event, at)
+            state = r.state
+            r.actions.forEach { out.add(at to it) }
+        }
+        return out.filter { it.second == Action.SendAndroidAutoSetup || it.second == Action.SendWifiConnect }
+    }
+
+    @Test
+    fun `the setup follows the echo once and the phone search follows the setup once`() {
+        val got = run(
+            0L to Event.Started, 100L to Event.OpenEchoed, 150L to Event.OpenEchoed, 1000L to Event.Tick,
+            1100L to Event.Tick, 5000L to Event.Tick, 9000L to Event.Tick,
+        )
+        assertEquals(listOf(100L to Action.SendAndroidAutoSetup, 1100L to Action.SendWifiConnect), got)
+    }
+
+    @Test
+    fun `a box that never echoes still gets the setup`() {
+        val got = run(0L to Event.Started, 2999L to Event.Tick, 3000L to Event.Tick, 4000L to Event.Tick)
+        assertEquals(listOf(3000L to Action.SendAndroidAutoSetup, 4000L to Action.SendWifiConnect), got)
+    }
+
+    @Test
+    fun `a round that reached no phone is asked for again soon`() {
+        for (end in listOf(1004, 1005)) {
+            val got = run(
+                0L to Event.Started, 100L to Event.OpenEchoed, 1100L to Event.Tick, 5000L to Event.BoxCommand(end),
+                14_999L to Event.Tick, 15_000L to Event.Tick, 16_000L to Event.Tick,
+            )
+            assertEquals(listOf(1100L, 15_000L), got.filter { it.second == Action.SendWifiConnect }.map { it.first })
+        }
+    }
+
+    @Test
+    fun `the end of a round is ignored once its phone connected`() {
+        val got = run(
+            0L to Event.Started, 100L to Event.OpenEchoed, 1100L to Event.Tick, 3600L to Event.PhoneConnected,
+            5400L to Event.BoxCommand(1004), 60_000L to Event.Tick,
+        )
+        assertEquals(listOf(1100L), got.filter { it.second == Action.SendWifiConnect }.map { it.first })
+    }
+
+    @Test
+    fun `a connected phone is never searched for`() {
+        assertTrue(run(0L to Event.Started, 50L to Event.PhoneConnected, 9000L to Event.Tick).isEmpty())
+    }
+
+    @Test
+    fun `a dropped phone is searched for once`() {
+        val got = run(
+            0L to Event.Started, 50L to Event.PhoneConnected, 60_000L to Event.PhoneGone,
+            62_999L to Event.Tick, 63_000L to Event.Tick, 70_000L to Event.Tick,
+        )
+        assertEquals(listOf(63_000L to Action.SendWifiConnect), got)
+    }
+
+    @Test
+    fun `a CarPlay only platform sends none of it`() {
+        val got = run(
+            0L to Event.Started, 100L to Event.OpenEchoed, 5000L to Event.Tick, 6000L to Event.PhoneConnected,
+            7000L to Event.PhoneGone, 20_000L to Event.Tick, aa = false,
+        )
+        assertTrue(got.isEmpty())
+    }
+
+    @Test
+    fun `the picture is a fixed Android Auto size for the display`() {
+        assertEquals(800 to 480, CarPlayBoxMessages.androidAutoSize(1024, 600))
+        assertEquals(800 to 480, CarPlayBoxMessages.androidAutoSize(800, 480))
+        assertEquals(1280 to 720, CarPlayBoxMessages.androidAutoSize(1280, 720))
+        assertEquals(1920 to 1080, CarPlayBoxMessages.androidAutoSize(2000, 1200))
+        assertEquals(480 to 800, CarPlayBoxMessages.androidAutoSize(600, 1024))
+    }
+
+    @Test
+    fun `the default state has Android Auto off`() {
+        assertFalse(State().androidAuto)
+    }
+
+    @Test
+    fun `keyframe asks are five seconds apart for Android Auto and one for CarPlay`() {
+        fun asks(aa: Boolean): Int {
+            var state = CarPlayBoxLinkSession.reduce(State(), Event.Started, 0).state
+            for (e in listOf(Event.PhoneKind(aa), Event.PhoneConnected, Event.FrameSeen)) {
+                state = CarPlayBoxLinkSession.reduce(state, e, 10).state
+            }
+            return (1L..10L).count { s ->
+                val r = CarPlayBoxLinkSession.reduce(state, Event.DecoderAskedKeyframe, s * 1000)
+                state = r.state
+                Action.SendKeyframeRequest in r.actions
+            }
+        }
+        assertEquals(2, asks(true))
+        assertEquals(10, asks(false))
+    }
+
+    private fun switching(vararg script: Pair<Long, Event>, aa: Boolean = true): List<Pair<Long, Action>> {
+        var state = State(androidAuto = aa, surfaceReady = true)
+        val out = ArrayList<Pair<Long, Action>>()
+        for ((at, event) in script) {
+            val r = CarPlayBoxLinkSession.reduce(state, event, at)
+            state = r.state
+            r.actions.forEach { out.add(at to it) }
+        }
+        return out.filter {
+            it.second is Action.ConnectPhone || it.second is Action.ForgetPhone || it.second == Action.DisconnectPhone || it.second == Action.SendWifiConnect
+        }
+    }
+
+    private val other = "AA:BB:CC:DD:EE:02"
+
+    @Test
+    fun `picking a phone sends the connected one away and calls only the picked one`() {
+        val got = switching(
+            0L to Event.Started, 50L to Event.PhoneConnected, 10_000L to Event.ChoosePhone(other),
+            11_000L to Event.PhoneGone, 13_999L to Event.Tick, 14_000L to Event.Tick,
+            20_000L to Event.PhoneConnected, 90_000L to Event.Tick,
+        )
+        assertEquals(listOf(10_000L to Action.DisconnectPhone, 14_000L to Action.ConnectPhone(other)), got)
+    }
+
+    @Test
+    fun `a picked phone that does not answer is called again and then any phone is looked for`() {
+        val got = switching(
+            0L to Event.Started, 100L to Event.OpenEchoed, 1000L to Event.ChoosePhone(other),
+            5000L to Event.BoxCommand(1005), 15_000L to Event.Tick, 60_000L to Event.Tick, 105_000L to Event.Tick,
+        )
+        assertEquals(
+            listOf(
+                1000L to Action.ConnectPhone(other), 15_000L to Action.ConnectPhone(other),
+                60_000L to Action.ConnectPhone(other), 105_000L to Action.SendWifiConnect,
+            ),
+            got,
+        )
+    }
+
+    @Test
+    fun `the old phone named once more while leaving does not cancel the switch`() {
+        val got = switching(
+            0L to Event.Started, 50L to Event.PhoneConnected, 10_000L to Event.ChoosePhone(other),
+            10_100L to Event.PhoneConnected, 11_000L to Event.PhoneGone, 14_000L to Event.Tick,
+        )
+        assertEquals(Action.ConnectPhone(other), got.last().second)
+    }
+
+    @Test
+    fun `pairing a new phone keeps the box quiet for two minutes`() {
+        val got = switching(
+            0L to Event.Started, 50L to Event.PhoneConnected, 10_000L to Event.PairNewPhone,
+            11_000L to Event.PhoneGone, 12_000L to Event.BoxCommand(1005), 60_000L to Event.Tick,
+            129_999L to Event.Tick, 130_000L to Event.Tick,
+        )
+        assertEquals(listOf(10_000L to Action.DisconnectPhone, 130_000L to Action.SendWifiConnect), got)
+    }
+
+    @Test
+    fun `a new phone that pairs ends the quiet time`() {
+        val got = switching(
+            0L to Event.Started, 100L to Event.OpenEchoed, 1000L to Event.PairNewPhone,
+            30_000L to Event.PhoneConnected, 60_000L to Event.PhoneGone, 63_000L to Event.Tick,
+        )
+        assertEquals(listOf(63_000L to Action.SendWifiConnect), got)
+    }
+
+    @Test
+    fun `a CarPlay only platform calls the picked phone and never searches`() {
+        val got = switching(
+            0L to Event.Started, 100L to Event.OpenEchoed, 1000L to Event.ChoosePhone(other),
+            46_000L to Event.Tick, 91_000L to Event.Tick, 200_000L to Event.Tick, aa = false,
+        )
+        assertEquals(listOf(1000L to Action.ConnectPhone(other), 46_000L to Action.ConnectPhone(other)), got)
+    }
+
+    @Test
+    fun `without word that the old phone left the picked one is called once`() {
+        val got = switching(
+            0L to Event.Started, 50L to Event.PhoneConnected, 10_000L to Event.ChoosePhone(other),
+            18_000L to Event.Tick, 25_000L to Event.PhoneConnected, 65_000L to Event.Tick, 120_000L to Event.Tick,
+        )
+        assertEquals(listOf(10_000L to Action.DisconnectPhone, 18_000L to Action.ConnectPhone(other)), got)
+    }
+
+    @Test
+    fun `forgetting a phone sends it away first when it is connected and stops calling it`() {
+        val connected = switching(
+            0L to Event.Started, 50L to Event.PhoneConnected, 5000L to Event.ForgetPhone(other, isConnected = true),
+        )
+        assertEquals(listOf(5000L to Action.DisconnectPhone, 5000L to Action.ForgetPhone(other)), connected)
+        val picked = switching(
+            0L to Event.Started, 100L to Event.OpenEchoed, 1000L to Event.ChoosePhone(other),
+            2000L to Event.ForgetPhone(other, isConnected = false), 46_000L to Event.Tick,
+        )
+        assertEquals(
+            listOf(1000L to Action.ConnectPhone(other), 2000L to Action.ForgetPhone(other), 46_000L to Action.SendWifiConnect),
+            picked,
+        )
+    }
+
+    @Test
+    fun `after a Disconnect nothing calls a phone for hours`() {
+        val late = (1..240).map { 20_000L + it * 60_000L to Event.Tick as Event }
+        val got = switching(
+            0L to Event.Started, 50L to Event.PhoneConnected, 10_000L to Event.Disconnect, 11_000L to Event.PhoneGone,
+            12_000L to Event.BoxCommand(1005), 13_000L to Event.BoxCommand(1004), *late.toTypedArray(),
+        )
+        assertEquals(listOf(10_000L to Action.DisconnectPhone), got)
+    }
+
+    @Test
+    fun `a phone that comes back by itself after a Disconnect is sent away every time and never shown`() {
+        var state = State(androidAuto = true, surfaceReady = true)
+        val script = listOf(
+            0L to Event.Started, 50L to Event.PhoneConnected, 10_000L to Event.Disconnect, 11_000L to Event.PhoneGone,
+            20_000L to Event.PhoneConnected, 20_500L to Event.BoxCommand(7), 21_000L to Event.PhoneGone, 29_000L to Event.Tick,
+            30_000L to Event.PhoneConnected, 35_000L to Event.Tick, 36_000L to Event.PhoneGone, 60_000L to Event.Tick,
+        )
+        val sent = ArrayList<Long>()
+        for ((at, event) in script) {
+            val r = CarPlayBoxLinkSession.reduce(state, event, at)
+            state = r.state
+            if (Action.DisconnectPhone in r.actions) sent.add(at)
+            if (at > 11_000L) {
+                assertFalse(state.hasPhone)
+                assertFalse(Action.RaiseScreen in r.actions || Action.MicOn in r.actions || Action.SendWifiConnect in r.actions)
+            }
+        }
+        // 35 s: the box never said that the phone left, so it is told again.
+        assertEquals(listOf(10_000L, 20_000L, 30_000L, 35_000L), sent)
+    }
+
+    @Test
+    fun `a session that starts disconnected is set up but looks for no phone`() {
+        var state = State(androidAuto = true, raiseOnPhone = true, phoneOff = true)
+        val seen = ArrayList<Action>()
+        for ((at, event) in listOf(0L to Event.Started, 100L to Event.OpenEchoed, 1100L to Event.Tick, 60_000L to Event.Tick)) {
+            val r = CarPlayBoxLinkSession.reduce(state, event, at)
+            state = r.state
+            seen += r.actions
+        }
+        assertTrue(Action.SendAndroidAutoSetup in seen)
+        assertFalse(Action.SendWifiConnect in seen)
+    }
+
+    @Test
+    fun `connecting again, picking a phone or pairing one ends the Disconnect`() {
+        fun after(vararg then: Pair<Long, Event>) = switching(
+            0L to Event.Started, 50L to Event.PhoneConnected, 10_000L to Event.Disconnect, 11_000L to Event.PhoneGone, *then,
+        ).drop(1)
+        assertEquals(
+            listOf(20_100L to Action.SendWifiConnect),
+            after(20_000L to Event.ConnectAgain, 20_100L to Event.Tick, 22_000L to Event.PhoneConnected, 90_000L to Event.Tick),
+        )
+        assertEquals(
+            listOf(20_000L to Action.ConnectPhone(other)),
+            after(20_000L to Event.ChoosePhone(other), 22_000L to Event.PhoneConnected, 90_000L to Event.Tick),
+        )
+        assertEquals(
+            emptyList<Any>(),
+            after(20_000L to Event.PairNewPhone, 40_000L to Event.PhoneConnected, 90_000L to Event.Tick),
+        )
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSessionTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSessionTest.kt
index d92f773..f1c0508 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSessionTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSessionTest.kt
@@ -89,6 +89,21 @@ class CarPlayBoxLinkSessionTest {
         assertTrue(run.step(Event.BoxCommand(99), 30).isEmpty())
     }
 
+    @Test
+    fun `box commands 1 and 2 start and stop recording`() {
+        val run = started()
+        assertEquals(listOf(Action.MicOn), run.step(Event.BoxCommand(1), 10))
+        assertEquals(listOf(Action.MicOff), run.step(Event.BoxCommand(2), 20))
+    }
+
+    @Test
+    fun `a phone that leaves while it listens stops the recording`() {
+        val run = started()
+        run.step(Event.PhoneConnected, 10)
+        run.step(Event.BoxCommand(1), 20)
+        assertTrue(run.step(Event.PhoneGone, 30).contains(Action.MicOff))
+    }
+
     @Test
     fun `two keyframe asks 400 ms apart give one request`() {
         val run = started()
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManagerTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManagerTest.kt
index cf9fce5..4d5947c 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManagerTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManagerTest.kt
@@ -4,6 +4,7 @@ import com.andrerinas.openheadunit.aap.protocol.Channel
 import com.andrerinas.openheadunit.connection.ConnectionArbiter
 import com.andrerinas.openheadunit.connection.projection.ProjectionConnection
 import com.andrerinas.openheadunit.utils.AppLog
+import com.andrerinas.openheadunit.utils.Settings
 import java.nio.ByteBuffer
 import java.nio.ByteOrder
 import java.util.concurrent.CopyOnWriteArrayList
@@ -30,11 +31,12 @@ class CarPlayBoxManagerTest {
         val written = CopyOnWriteArrayList<ByteArray>()
         @Volatile var connected = false
         @Volatile var disconnects = 0
+        @Volatile var connects = 0
 
         override val type = ProjectionConnection.Type.USB
         override val isConnected get() = connected
         override val isSingleMessage = false
-        override suspend fun connect(): Boolean { connected = true; return true }
+        override suspend fun connect(): Boolean { connects++; connected = true; return true }
         override fun disconnect() { disconnects++; connected = false; incoming.offer(closeMarker) }
         override fun sendBlocking(buf: ByteArray, length: Int, timeout: Int): Int {
             written.add(buf.copyOf(length))
@@ -92,6 +94,11 @@ class CarPlayBoxManagerTest {
     private var savedLogger: AppLog.Logger? = null
     @Volatile private var now = 1_000L
     private var aaLive = false
+    private var offersAndroidAuto = false
+    private var pickedName = ""
+    private var ownMic = true
+    private var rightHandDrive = false
+    private var tick = 3_600_000L
     private lateinit var video: FakeVideo
     private lateinit var audio: FakeAudio
     private lateinit var mic: FakeMic
@@ -114,13 +121,16 @@ class CarPlayBoxManagerTest {
         video = FakeVideo()
         audio = FakeAudio()
         mic = FakeMic()
-        manager = CarPlayBoxManager(
-            scope, video, audio, mic,
-            aaSessionLive = { aaLive }, displaySize = { 1025 to 601 }, densityDpi = { 240 },
-            clock = { now }, tickMs = 3_600_000L,
-        )
+        manager = newManager()
     }
 
+    private fun newManager() = CarPlayBoxManager(
+        scope, video, audio, mic,
+        aaSessionLive = { aaLive }, displaySize = { 1025 to 601 }, densityDpi = { 240 },
+        clock = { now }, tickMs = tick, androidAuto = { offersAndroidAuto }, pickedBtName = { pickedName },
+        useOwnMic = { ownMic }, rightHandDrive = { rightHandDrive },
+    )
+
     @After
     fun tearDown() {
         manager.stop("test over")
@@ -210,6 +220,78 @@ class CarPlayBoxManagerTest {
         waitFor("mic off") { !mic.running }
     }
 
+    @Test
+    fun `with the phone's microphone the box is told so and this unit never records`() {
+        ownMic = false
+        val box = begin()
+        waitFor("phone mic") { 21 in box.commands() }
+        assertFalse(7 in box.commands())
+        box.push(boxCommand(1))
+        box.push(boxCommand(9999))
+        waitFor("both read") { logs.any { it.contains("box command 9999") } }
+        assertFalse(mic.running)
+    }
+
+    @Test
+    fun `the box's own record commands run this unit's microphone`() {
+        val box = begin()
+        assertTrue(7 in box.commands())
+        box.push(boxCommand(1))
+        waitFor("mic on") { mic.running }
+        box.push(boxCommand(2))
+        waitFor("mic off") { !mic.running }
+    }
+
+    @Test
+    fun `the assistant and a call start and stop the microphone from the audio stream`() {
+        val box = begin()
+        for ((start, stop) in listOf(8 to 9, 4 to 5)) {
+            box.push(audioFrame(5, 1, byteArrayOf(start.toByte())))
+            waitFor("mic on at $start") { mic.running }
+            box.push(audioFrame(5, 1, byteArrayOf(stop.toByte())))
+            waitFor("mic off at $stop") { !mic.running }
+        }
+    }
+
+    @Test
+    fun `an Android Auto call gets the microphone at 8 kHz and the assistant after it at 16 kHz`() {
+        val box = begin()
+        fun sent(): ByteBuffer {
+            mic.onData!!.invoke(ByteArray(640) { if (it % 2 == 0) 100 else 0 }, 640)
+            return ByteBuffer.wrap(box.written.last { it[8].toInt() == 7 }).order(ByteOrder.LITTLE_ENDIAN)
+        }
+        box.push(audioFrame(5, 1, byteArrayOf(4)))
+        waitFor("mic on") { mic.running }
+        box.push(audioFrame(3, 1, byteArrayOf(3)))
+        waitFor("8 kHz") { logs.any { it.contains("microphone at type 3") } }
+        val call = sent()
+        assertEquals(3, call.getInt(16))
+        assertEquals(3, call.getInt(24))
+        assertEquals(16 + 12 + 320, call.capacity())
+        assertEquals(100, call.getShort(28).toInt())
+        box.push(audioFrame(3, 1, byteArrayOf(5)))
+        waitFor("mic off") { !mic.running }
+        box.push(audioFrame(5, 1, byteArrayOf(8)))
+        waitFor("mic on again") { mic.running }
+        val assistant = sent()
+        assertEquals(5, assistant.getInt(16))
+        assertEquals(16 + 12 + 640, assistant.capacity())
+    }
+
+    @Test
+    fun `the end of the assistant leaves the microphone on for the call it placed`() {
+        val box = begin()
+        box.push(audioFrame(5, 1, byteArrayOf(8)))
+        waitFor("mic on") { mic.running }
+        box.push(audioFrame(3, 1, byteArrayOf(4)))
+        box.push(audioFrame(5, 1, byteArrayOf(9)))
+        box.push(boxCommand(9999))
+        waitFor("all read") { logs.any { it.contains("box command 9999") } }
+        assertTrue(mic.running)
+        box.push(audioFrame(3, 1, byteArrayOf(5)))
+        waitFor("mic off") { !mic.running }
+    }
+
     @Test
     fun `a decoder keyframe callback writes one command 12 and two within a second write one`() {
         val box = begin()
@@ -457,4 +539,221 @@ class CarPlayBoxManagerTest {
         manager.stop("service ending")
         assertFalse(CarPlayBoxPolicy.phoneLeftPlugged(true, manager.state.value))
     }
+
+    private fun fileWrites(box: FakeBox) = box.written.filter {
+        ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN).getInt(8) == 0x99
+    }.map { String(it, Charsets.ISO_8859_1) }
+
+    @Test
+    fun `without Android Auto nothing about it is written`() {
+        val box = begin()
+        box.push(CarPlayBoxFrameCodec.encode(0x01))
+        waitFor("echo") { logs.any { it.contains("open echoed") } }
+        assertTrue(fileWrites(box).none { it.contains("android_work_mode") })
+        assertTrue(box.commands().none { it >= 1000 })
+    }
+
+    @Test
+    fun `the box is told which side the driver sits on`() {
+        offersAndroidAuto = true
+        for (right in listOf(false, true)) {
+            rightHandDrive = right
+            manager = newManager()
+            val box = begin()
+            val side = if (right) 1 else 0
+            assertTrue(String(box.written[2], 16, box.written[2].size - 16, Charsets.UTF_8).contains("\"drivePosition\":$side,"))
+            val file = box.written.single { String(it, Charsets.ISO_8859_1).contains("/tmp/hand_drive_mode") }
+            assertEquals(side, ByteBuffer.wrap(file).order(ByteOrder.LITTLE_ENDIAN).getInt(file.size - 4))
+            manager.stop("next side")
+        }
+    }
+
+    @Test
+    fun `with Android Auto the echo turns the mode on and the box then looks for the phone`() {
+        offersAndroidAuto = true
+        tick = 20L
+        manager = newManager()
+        val box = begin()
+        val json = String(box.written[2], 16, box.written[2].size - 16, Charsets.UTF_8)
+        assertTrue(json.contains("\"WiFiChannel\":36,"))
+        assertTrue(json.endsWith("\"androidAutoSizeW\":800,\"androidAutoSizeH\":480}"))
+        assertTrue(fileWrites(box).none { it.contains("android_work_mode") })
+        box.push(CarPlayBoxFrameCodec.encode(0x01))
+        waitFor("wifi on") { 1000 in box.commands() }
+        val mode = box.written.single { String(it, Charsets.ISO_8859_1).contains("/etc/android_work_mode") }
+        assertEquals(1, ByteBuffer.wrap(mode).order(ByteOrder.LITTLE_ENDIAN).getInt(mode.size - 4))
+        assertFalse(1002 in box.commands())
+        now += 1000
+        waitFor("wifi connect") { 1002 in box.commands() }
+        // With no screen the session ends after NO_SCREEN_MS.
+        manager.onSurfaceReady(1024, 600)
+        now += CarPlayBoxLinkSession.WIFI_CONNECT_REPEAT_MS
+        waitFor("a second look") { box.commands().count { it == 1002 } == 2 }
+        box.push(CarPlayBoxFrameCodec.encode(0x02, le(8).putInt(5).putInt(1).array()))
+        waitFor("phone") { logs.any { it.contains("phone is Android Auto") } }
+    }
+
+    @Test
+    fun `an unanswered look for the phone reopens the box and starts over`() {
+        offersAndroidAuto = true
+        tick = 20L
+        manager = newManager()
+        val box = begin()
+        manager.onSurfaceReady(1024, 600)
+        box.push(CarPlayBoxFrameCodec.encode(0x01))
+        waitFor("wifi on") { 1000 in box.commands() }
+        now += 1000
+        waitFor("a look") { 1002 in box.commands() }
+        now += CarPlayBoxLinkSession.ANSWER_LIMIT_MS
+        waitFor("a reopen") { box.connects == 2 && box.types().count { it == 0x01 } == 2 }
+        assertTrue(manager.isLive)
+        box.push(CarPlayBoxFrameCodec.encode(0x01))
+        waitFor("the setup again") { box.commands().count { it == 1000 } == 2 }
+        now += 1000
+        waitFor("a look again") { box.commands().count { it == 1002 } == 2 }
+        box.push(CarPlayBoxFrameCodec.encode(0x02, le(8).putInt(5).putInt(1).array()))
+        waitFor("phone") { logs.any { it.contains("phone is Android Auto") } }
+        now += CarPlayBoxLinkSession.ANSWER_LIMIT_MS
+        Thread.sleep(100)
+        assertEquals(2, box.connects)
+    }
+
+    @Test
+    fun `Exit on the phone keeps the session, and coming back asks for the picture once`() {
+        val box = begin()
+        box.push(CarPlayBoxFrameCodec.encode(0x02, le(8).putInt(5).putInt(1).array()))
+        waitFor("phone") { logs.any { it.contains("phone is Android Auto") } }
+        manager.onSurfaceReady(1024, 600)
+        assertFalse(500 in box.commands())
+        box.push(CarPlayBoxFrameCodec.encode(0x08, le(4).putInt(3).array()))
+        waitFor("the exit") { manager.hostUiRequests.value == 1 }
+        assertTrue(manager.isLive)
+        manager.onSurfaceReady(1024, 600)
+        waitFor("the picture ask") { 500 in box.commands() }
+        manager.onSurfaceReady(1024, 600)
+        Thread.sleep(100)
+        assertEquals(1, box.commands().count { it == 500 })
+    }
+
+    private fun nameWrites(box: FakeBox) = box.written.map { String(it, Charsets.ISO_8859_1) }.filter { it.contains("btName") }
+
+    @Test
+    fun `a picked name is sent once, and not to a box that has it`() {
+        pickedName = "My Car"
+        val box = begin()
+        box.push(CarPlayBoxFrameCodec.encode(0x0D, "AutoKit-0000\u0000".toByteArray()))
+        waitFor("the name") { nameWrites(box).size == 1 }
+        assertTrue(nameWrites(box).single().endsWith("{\"btName\":\"My Car\"}"))
+        box.push(CarPlayBoxFrameCodec.encode(0x0D, "AutoKit-0001\u0000".toByteArray()))
+        waitFor("the second report") { manager.boxBtName.value == "AutoKit-0001" }
+        assertEquals(1, nameWrites(box).size)
+        assertEquals(null, CarPlayBoxName.toSend("My Car", "My Car"))
+        assertEquals(null, CarPlayBoxName.toSend("My Car", "My Car-0000"))
+        assertEquals(null, CarPlayBoxName.toSend("", "AutoKit-0000"))
+    }
+
+    @Test
+    fun `a name the box could run as a command never leaves the app`() {
+        for (ok in listOf("My Car", "A", "Car-2", "123456789012345")) assertTrue(ok, CarPlayBoxName.isSafe(ok))
+        for (bad in listOf("", " Car", "Car ", "1234567890123456", "a\";id;\"", "a`id`", "a$(id)", "a/b", "a&b", "a\\b", "a\nb", "a\n", "Caf\u00e9"))
+            assertFalse(bad, CarPlayBoxName.isSafe(bad))
+        assertEquals(null, CarPlayBoxName.toSend("a\";id;\"", "AutoKit-0000"))
+    }
+
+    @Test
+    fun `leaving a box session never disconnects it`() {
+        val policy = CarPlayBoxPolicy
+        assertEquals(Settings.ExitAction.APP_HOME, policy.exitAction(Settings.ExitAction.DISCONNECT))
+        assertEquals(Settings.ExitAction.APP_HOME, policy.exitAction(Settings.ExitAction.APP_HOME))
+        assertEquals(Settings.ExitAction.OEM_LAUNCHER, policy.exitAction(Settings.ExitAction.OEM_LAUNCHER))
+    }
+
+    @Test
+    fun `only an unanswered ask counts as silence, and reopening has a limit`() {
+        val limit = CarPlayBoxLinkSession.ANSWER_LIMIT_MS
+        assertFalse(CarPlayBoxLinkSession.wentDeaf(0, 0, 0, 99_000))
+        assertFalse(CarPlayBoxLinkSession.wentDeaf(1000, 1000, 0, 99_000))
+        assertFalse(CarPlayBoxLinkSession.wentDeaf(1000, 900, 0, 999 + limit))
+        assertTrue(CarPlayBoxLinkSession.wentDeaf(1000, 900, 0, 1000 + limit))
+        assertFalse(CarPlayBoxLinkSession.wentDeaf(1000, 900, CarPlayBoxLinkSession.MAX_REOPENS, 1000 + limit))
+    }
+
+    @Test
+    fun `a picked phone from the box's list is asked for after the connected one is sent away`() {
+        val box = begin()
+        val list = "AA:BB:CC:DD:EE:01One\nAA:BB:CC:DD:EE:02Two\n\u0000".toByteArray()
+        box.push(CarPlayBoxFrameCodec.encode(0x12, list))
+        box.push(CarPlayBoxFrameCodec.encode(0x24, "AA:BB:CC:DD:EE:01".toByteArray()))
+        box.push(CarPlayBoxFrameCodec.encode(0x02, le(8).putInt(5).putInt(1).array()))
+        waitFor("phone on") { manager.connectedPhone == "AA:BB:CC:DD:EE:01" }
+        assertEquals(listOf("One", "Two"), manager.phones.map { it.name })
+        waitFor("its name") { manager.shownPhone.value == CarPlayBoxPhoneInfo.Shown(CarPlayBoxPhoneInfo.Kind.ANDROID_AUTO, "One") }
+        manager.choosePhone("AA:BB:CC:DD:EE:01")
+        manager.choosePhone("AA:BB:CC:DD:EE:02")
+        waitFor("sent away") { 0x0F in box.types() }
+        assertEquals(1, box.types().count { it == 0x0F })
+        box.push(CarPlayBoxFrameCodec.encode(0x04))
+        waitFor("phone gone") { manager.connectedPhone == null }
+        manager.choosePhone("AA:BB:CC:DD:EE:02")
+        waitFor("called") { 0x11 in box.types() }
+        box.push(CarPlayBoxFrameCodec.encode(0x24, "AA:BB:CC:DD:EE:02".toByteArray()))
+        assertEquals("One", manager.shownPhone.value?.name)
+        box.push(CarPlayBoxFrameCodec.encode(0x02, le(8).putInt(3).putInt(1).array()))
+        waitFor("the other name") { manager.shownPhone.value == CarPlayBoxPhoneInfo.Shown(CarPlayBoxPhoneInfo.Kind.CARPLAY, "Two") }
+        assertFalse("a phone's name is its owner's", logs.any { "One" in it || "Two" in it })
+        manager.forgetPhone("AA:BB:CC:DD:EE:01")
+        waitFor("forgotten") { 0x22 in box.types() }
+        assertEquals("AA:BB:CC:DD:EE:01", String(box.written.last { it[8].toInt() == 0x22 }.drop(16).toByteArray()))
+        assertEquals(listOf("Two"), manager.phones.map { it.name })
+    }
+
+    @Test
+    fun `a Disconnect silences the phone, outlives the box's reset and ends when the car was off`() {
+        val box = begin()
+        box.push(plugged())
+        waitFor("phone") { manager.state.value == CarPlayBoxLinkSession.Phase.Linked(true) }
+        assertFalse(manager.staysOff(userRequested = false))
+        manager.disconnectPhone()
+        waitFor("off") { manager.phoneOff.value && 0x0F in box.types() }
+        box.push(unplugged())
+        waitFor("gone") { manager.state.value == CarPlayBoxLinkSession.Phase.Linked(false) }
+        box.push(videoFrame(byteArrayOf(0, 0, 0, 1, 0x67, 1)))
+        box.push(audioFrame(4, 1, ByteArray(64)))
+        box.push(plugged())
+        waitFor("sent away again") { box.types().count { it == 0x0F } == 2 }
+        assertTrue(video.chunks.isEmpty() && audio.writes.isEmpty())
+        assertEquals(CarPlayBoxLinkSession.Phase.Linked(false), manager.state.value)
+        assertEquals(0, manager.screenRaises.value)
+
+        manager.stop("unplugged")
+        assertTrue(manager.staysOff(userRequested = false))
+        assertFalse(manager.staysOff(userRequested = true))
+        now += 30_001
+        assertFalse(manager.staysOff(userRequested = false))
+        assertTrue(manager.start("1314:1520", FakeBox()))
+        assertFalse(manager.phoneOff.value)
+    }
+
+    @Test
+    fun `a Disconnect outlives the reopening of a silent box`() {
+        offersAndroidAuto = true
+        tick = 20L
+        manager = newManager()
+        val box = begin()
+        manager.onSurfaceReady(1024, 600)
+        box.push(CarPlayBoxFrameCodec.encode(0x01))
+        waitFor("wifi on") { 1000 in box.commands() }
+        now += 1000
+        waitFor("a look") { 1002 in box.commands() }
+        manager.disconnectPhone()
+        waitFor("off") { manager.phoneOff.value }
+        now += CarPlayBoxLinkSession.ANSWER_LIMIT_MS
+        waitFor("a reopen") { box.connects == 2 && box.types().count { it == 0x01 } == 2 }
+        box.push(CarPlayBoxFrameCodec.encode(0x01))
+        waitFor("the setup again") { box.commands().count { it == 1000 } == 2 }
+        now += 60_000
+        Thread.sleep(150)
+        assertEquals(1, box.commands().count { it == 1002 })
+        assertTrue(manager.phoneOff.value)
+    }
 }
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessagesTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessagesTest.kt
index 061c4da..74899d7 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessagesTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessagesTest.kt
@@ -123,4 +123,26 @@ class CarPlayBoxMessagesTest {
         assertEquals(CarPlayBoxMessages.TYPE_BOX_SETTINGS, b.getInt(8))
         assertEquals(CarPlayBoxFrameCodec.encode(CarPlayBoxMessages.TYPE_BOX_SETTINGS, json).toList(), frame.toList())
     }
+
+    @Test
+    fun `the phone list is read as the box sends it`() {
+        val raw = "AA:BB:CC:DD:EE:01Sam's Fold\nAA:BB:CC:DD:EE:02Kim\u2019s iPhone\nAA:BB:CC:DD:EE:03\nnot a phone\n\u0000"
+        assertEquals(
+            listOf(
+                CarPlayBoxMessages.Phone("AA:BB:CC:DD:EE:01", "Sam's Fold"),
+                CarPlayBoxMessages.Phone("AA:BB:CC:DD:EE:02", "Kim\u2019s iPhone"),
+                CarPlayBoxMessages.Phone("AA:BB:CC:DD:EE:03", "AA:BB:CC:DD:EE:03"),
+            ),
+            CarPlayBoxMessages.parsePhones(raw.toByteArray(Charsets.UTF_8)),
+        )
+        assertEquals(emptyList<CarPlayBoxMessages.Phone>(), CarPlayBoxMessages.parsePhones(ByteArray(0)))
+    }
+
+    @Test
+    fun `calling a phone sends its bare address and refuses anything else`() {
+        val frame = CarPlayBoxMessages.connectPhone("AA:BB:CC:DD:EE:01")
+        assertEquals(0x11, frame[8].toInt())
+        assertEquals("AA:BB:CC:DD:EE:01", String(frame, 16, frame.size - 16, Charsets.US_ASCII))
+        org.junit.Assert.assertThrows(IllegalArgumentException::class.java) { CarPlayBoxMessages.connectPhone("x; reboot") }
+    }
 }
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhoneInfoTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhoneInfoTest.kt
new file mode 100644
index 0000000..8b19ccf
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhoneInfoTest.kt
@@ -0,0 +1,47 @@
+package com.andrerinas.openheadunit.connection.carplaybox
+
+import android.app.Application
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxPhoneInfo.Kind
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxPhoneInfo.Shown
+import org.junit.Assert.assertEquals
+import org.junit.Assert.assertNull
+import org.junit.Test
+import org.junit.runner.RunWith
+import org.robolectric.RobolectricTestRunner
+import org.robolectric.annotation.Config
+
+@RunWith(RobolectricTestRunner::class)
+@Config(application = Application::class, sdk = [34])
+class CarPlayBoxPhoneInfoTest {
+
+    private val listed = CarPlayBoxMessages.Phone("AA:BB:CC:DD:EE:01", "Sarah's iPhone")
+    private fun parse(json: String) = CarPlayBoxPhoneInfo.parse(json.toByteArray())
+
+    @Test
+    fun `the phone report and the known phones are read and broken ones are not`() {
+        val phone = parse("""{"MDLinkType":"AndroidAuto","MDModel":"Google Pixel 10","btMacAddr":"AA:BB:CC:DD:EE:02","btName":"Pixel 10"}\u0000""")!!
+        assertEquals(listOf("AA:BB:CC:DD:EE:02", "Pixel 10", "Google Pixel 10", true), listOf(phone.address, phone.name, phone.model, phone.isPhone))
+        val box = parse("""{"btName":"Dongle","DevList":[{"id":"aa:bb:cc:dd:ee:01","type":"CarPlay"},{"id":"AA:BB:CC:DD:EE:02","type":"AndroidAuto"},{"type":"HiCar"},7]}""")!!
+        assertEquals(mapOf("AA:BB:CC:DD:EE:01" to Kind.CARPLAY, "AA:BB:CC:DD:EE:02" to Kind.ANDROID_AUTO), box.kinds)
+        assertEquals(false, box.isPhone)
+        assertNull(parse("{broken"))
+        assertNull(CarPlayBoxPhoneInfo.parse(ByteArray(0)))
+    }
+
+    @Test
+    fun `the Bluetooth name comes before the model and a code is never shown`() {
+        fun model(m: String) = parse("""{"MDModel":"$m","btName":""}""")
+        assertEquals("Sarah's iPhone", CarPlayBoxPhoneInfo.shown(Kind.CARPLAY, listed, Kind.CARPLAY, model("iPhone15,4")).name)
+        assertEquals("iPhone 15", CarPlayBoxPhoneInfo.shown(Kind.CARPLAY, null, null, model("iPhone15,4")).name)
+        assertEquals("Google Pixel 10", CarPlayBoxPhoneInfo.shown(Kind.ANDROID_AUTO, null, null, model("Google Pixel 10")).name)
+        for (code in listOf("iPhone99,1", "samsung SM-X000")) {
+            assertNull(CarPlayBoxPhoneInfo.shown(null, null, null, model(code)).name)
+        }
+        assertNull(CarPlayBoxPhoneInfo.shown(null, listed.copy(name = listed.address), null, null).name)
+    }
+
+    @Test
+    fun `the name of the phone before is not put on a phone of the other kind`() {
+        assertEquals(Shown(Kind.ANDROID_AUTO, null), CarPlayBoxPhoneInfo.shown(Kind.ANDROID_AUTO, listed, Kind.CARPLAY, null))
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhonesDialogTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhonesDialogTest.kt
new file mode 100644
index 0000000..3dc5aa6
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPhonesDialogTest.kt
@@ -0,0 +1,96 @@
+package com.andrerinas.openheadunit.connection.carplaybox
+
+import android.app.Application
+import android.app.Dialog
+import android.view.View
+import android.view.ViewGroup
+import android.widget.LinearLayout
+import android.widget.TextView
+import androidx.appcompat.app.AppCompatActivity
+import com.andrerinas.openheadunit.R
+import com.andrerinas.openheadunit.main.HomeThemePolicy
+import com.andrerinas.openheadunit.utils.HomeUiHelper
+import kotlinx.coroutines.flow.MutableStateFlow
+import org.junit.Assert.assertEquals
+import org.junit.Test
+import org.junit.runner.RunWith
+import org.mockito.Mockito.anyString
+import org.mockito.Mockito.mock
+import org.mockito.Mockito.never
+import org.mockito.Mockito.verify
+import org.mockito.Mockito.`when`
+import org.robolectric.Robolectric
+import org.robolectric.RobolectricTestRunner
+import org.robolectric.annotation.Config
+
+@RunWith(RobolectricTestRunner::class)
+@Config(application = Application::class, sdk = [34], qualifiers = "w1024dp-h600dp-land-mdpi")
+class CarPlayBoxPhonesDialogTest {
+
+    private val one = CarPlayBoxMessages.Phone("AA:BB:CC:DD:EE:01", "One")
+    private val two = CarPlayBoxMessages.Phone("AA:BB:CC:DD:EE:02", "Two")
+    private lateinit var top: Dialog
+
+    private fun open(phones: List<CarPlayBoxMessages.Phone>, connected: Boolean = true, off: Boolean = false): CarPlayBoxManager {
+        val activity = Robolectric.buildActivity(AppCompatActivity::class.java)
+            .also { it.get().setTheme(R.style.AppTheme) }.setup().get()
+        val box = mock(CarPlayBoxManager::class.java)
+        `when`(box.phones).thenReturn(phones)
+        `when`(box.connectedPhone).thenReturn(one.address)
+        `when`(box.state).thenReturn(MutableStateFlow<CarPlayBoxLinkSession.Phase>(CarPlayBoxLinkSession.Phase.Linked(connected)))
+        `when`(box.phoneOff).thenReturn(MutableStateFlow(off))
+        `when`(box.kindOf(one)).thenReturn(CarPlayBoxPhoneInfo.Kind.ANDROID_AUTO)
+        `when`(box.kindOf(two)).thenReturn(CarPlayBoxPhoneInfo.Kind.CARPLAY)
+        `when`(box.boxBtName).thenReturn(MutableStateFlow("Dongle"))
+        CarPlayBoxPhonesDialog(activity, box, HomeUiHelper.palette(activity, HomeThemePolicy.Mode.DARK)) { top = it }.show()
+        return box
+    }
+
+    private fun rows(): List<View> {
+        val list: ViewGroup = top.findViewById<LinearLayout>(R.id.home_actions_list)
+        return (0 until list.childCount).map { list.getChildAt(it) }
+    }
+    private fun titles() = rows().map { it.findViewById<TextView>(R.id.home_action_title).text.toString() }
+    private fun tap(title: String) = rows()[titles().indexOf(title)].performClick()
+
+    @Test
+    fun `a tap on a phone picks it`() {
+        val box = open(listOf(one, two))
+        assertEquals(listOf("One", "Two", "Disconnect", "Pair a new phone", "Forget a phone"), titles())
+        assertEquals("One. Android Auto, Connected now", rows()[0].contentDescription)
+        assertEquals("Two. CarPlay", rows()[1].contentDescription)
+        fun tick(row: Int) = rows()[row].findViewById<TextView>(R.id.home_action_title).compoundDrawables[2] != null
+        assertEquals(listOf(true, false), listOf(tick(0), tick(1)))
+        tap("Two")
+        verify(box).choosePhone(two.address)
+    }
+
+    @Test
+    fun `a phone is forgotten only after the question`() {
+        val box = open(listOf(one, two))
+        tap("Forget a phone")
+        assertEquals(listOf("One", "Two"), titles())
+        tap("Two")
+        verify(box, never()).forgetPhone(anyString())
+        assertEquals("Forget Two?", top.findViewById<TextView>(R.id.home_actions_title).text.toString())
+        tap("Forget this phone")
+        verify(box).forgetPhone(two.address)
+    }
+
+    @Test
+    fun `without known phones only pairing is offered`() {
+        open(emptyList(), connected = false)
+        assertEquals(listOf("Pair a new phone"), titles())
+    }
+
+    @Test
+    fun `a row disconnects, and the first one connects again once disconnected`() {
+        val on = open(listOf(one))
+        tap("Disconnect")
+        verify(on).disconnectPhone()
+        val off = open(listOf(one), connected = false, off = true)
+        assertEquals("Connect again", titles().first())
+        tap("Connect again")
+        verify(off).connectAgain()
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicyTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicyTest.kt
index 83598f6..955a368 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicyTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicyTest.kt
@@ -174,4 +174,13 @@ class CarPlayBoxPolicyTest {
         assertFalse(CarPlayBoxPolicy.phoneLeftPlugged(true, CarPlayBoxLinkSession.Phase.Ended("unplugged")))
         assertFalse(CarPlayBoxPolicy.phoneLeftPlugged(true, null))
     }
+
+    @Test
+    fun `the home says connected only once the phone is on the box`() {
+        assertEquals(CarPlayBoxPolicy.HomeStatus.CONNECTED, CarPlayBoxPolicy.homeStatus(CarPlayBoxLinkSession.Phase.Linked(true)))
+        assertEquals(CarPlayBoxPolicy.HomeStatus.WAITING, CarPlayBoxPolicy.homeStatus(CarPlayBoxLinkSession.Phase.Linked(false)))
+        assertEquals(CarPlayBoxPolicy.HomeStatus.WAITING, CarPlayBoxPolicy.homeStatus(CarPlayBoxLinkSession.Phase.Opening))
+        assertEquals(CarPlayBoxPolicy.HomeStatus.NONE, CarPlayBoxPolicy.homeStatus(CarPlayBoxLinkSession.Phase.Idle))
+        assertEquals(CarPlayBoxPolicy.HomeStatus.NONE, CarPlayBoxPolicy.homeStatus(CarPlayBoxLinkSession.Phase.Ended("x")))
+    }
 }
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxStepsTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxStepsTest.kt
new file mode 100644
index 0000000..114e169
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxStepsTest.kt
@@ -0,0 +1,31 @@
+package com.andrerinas.openheadunit.connection.carplaybox
+
+import org.junit.Assert.assertEquals
+import org.junit.Assert.assertNull
+import org.junit.Test
+
+class CarPlayBoxStepsTest {
+    private fun le(n: Int) = byteArrayOf(n.toByte(), (n shr 8).toByte(), 0, 0)
+    private fun step(type: Int, payload: ByteArray = ByteArray(0)) = CarPlayBoxSteps.describe(type, payload)
+
+    @Test fun `the frames of a real Android Auto start read as steps`() {
+        assertEquals("dongle Wi-Fi channel 36", step(0x19, """{"HiCar":1,"WiFiChannel":36,"CusCode":""}""".toByteArray()))
+        assertEquals("dongle is looking for phones", step(0x08, le(1003)))
+        assertEquals("Bluetooth: calling phone EE:FF", step(0x23, "AA:BB:CC:DD:EE:FF".toByteArray()))
+        assertEquals("Bluetooth: phone EE:FF CONNECTED", step(0x24, "AA:BB:CC:DD:EE:FF".toByteArray()))
+        assertEquals("phone ready: Android Auto", step(0x02, le(5) + le(1)))
+        assertEquals("phone JOINED the dongle's Wi-Fi", step(0x08, le(1009)))
+    }
+
+    @Test fun `media and routine frames add nothing`() {
+        assertNull(step(0x06, ByteArray(40)))
+        assertNull(step(0x07, ByteArray(40)))
+        assertNull(step(0x08, le(7)))
+        assertNull(step(0x19, "{}".toByteArray()))
+        assertNull(step(0x02 + 0x28))
+    }
+
+    @Test fun `short payloads do not throw`() {
+        for (type in 0..0xCC) step(type)
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/decoder/audio/MicBoostTest.kt b/app/src/test/java/com/andrerinas/openheadunit/decoder/audio/MicBoostTest.kt
new file mode 100644
index 0000000..fe28e50
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/decoder/audio/MicBoostTest.kt
@@ -0,0 +1,27 @@
+package com.andrerinas.openheadunit.decoder.audio
+
+import org.junit.Assert.assertEquals
+import org.junit.Test
+import java.nio.ByteBuffer
+import java.nio.ByteOrder
+
+class MicBoostTest {
+
+    private fun boosted(times: Int, vararg samples: Int): List<Int> {
+        val buf = ByteBuffer.allocate(samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
+        samples.forEach { buf.putShort(it.toShort()) }
+        MicRecorder.boostPcm16(buf.array(), buf.capacity(), times)
+        return samples.indices.map { buf.getShort(it * 2).toInt() }
+    }
+
+    @Test
+    fun `quiet samples get louder and keep their sign`() =
+        assertEquals(listOf(4000, -4000, 0, 4, -4), boosted(4, 1000, -1000, 0, 1, -1))
+
+    @Test
+    fun `loud samples stop at the limit and do not wrap around`() =
+        assertEquals(listOf(32767, -32768), boosted(8, 20000, -20000))
+
+    @Test
+    fun `one leaves the sound alone`() = assertEquals(listOf(1234, -32768), boosted(1, 1234, -32768))
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/decoder/audio/MusicStartupTest.kt b/app/src/test/java/com/andrerinas/openheadunit/decoder/audio/MusicStartupTest.kt
index 9563da7..9f7c9f9 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/decoder/audio/MusicStartupTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/decoder/audio/MusicStartupTest.kt
@@ -19,6 +19,25 @@ class MusicStartupTest {
         assertTrue(details, buffers.all { it.rebanks == 0L && it.concealedFrames == 0L && it.droppedFrames == 0L })
     }
 
+    @Test fun `a unit still busy booting stalls the music only without the slow start reserve`() {
+        // Supply stops for 700ms every 5s in the first minute, then arrives all at once.
+        fun run(slowStart: Boolean) = AdaptivePcmBuffer(latencyMultiplier = 16, isMediaSink = true, slowStart = slowStart)
+            .also { play(it, 240_000, 2) { now -> now in 3_000L..60_000L && now % 5000 < 700 } }
+        assertTrue(run(false).rebanks > 0)
+        val slow = run(true)
+        assertEquals("gaps", 0L, slow.rebanks)
+        assertEquals("dropped", 0L, slow.droppedFrames)
+        assertTrue("the extra delay goes away again, depth=${slow.depthFrames()}", slow.depthFrames() < 600 * 48)
+    }
+
+    @Test fun `a slow start keeps a full second that arrives at once on top of its reserve`() {
+        val buffer = AdaptivePcmBuffer(latencyMultiplier = 16, isMediaSink = true, slowStart = true)
+        play(buffer, 5_000, 1)
+        val packet = ShortArray(4096) { 12000 }
+        repeat(24) { buffer.noteArrival(5_001, 2048); buffer.write(packet, packet.size, 5_001) }
+        assertEquals(0L, buffer.droppedFrames)
+    }
+
     @Test fun `music waits for a usable opening bank instead of taking the short prompt escape`() {
         val buffer = musicBuffer()
         val packet = ShortArray(4096) { 12000 }
diff --git a/app/src/test/java/com/andrerinas/openheadunit/main/FavoriteAppsPolicyTest.kt b/app/src/test/java/com/andrerinas/openheadunit/main/FavoriteAppsPolicyTest.kt
index 1337452..aa42939 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/main/FavoriteAppsPolicyTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/main/FavoriteAppsPolicyTest.kt
@@ -146,6 +146,32 @@ class FavoriteAppsPolicyTest {
         )
     }
 
+    @Test
+    fun `the bar shows its apps and one plus`() {
+        val e = FavoriteTarget.Empty
+        assertEquals(setOf(0), FavoriteAppsPolicy.shownBarSlots(listOf(e, e, e), 0))
+        assertEquals(setOf(0, 2), FavoriteAppsPolicy.shownBarSlots(listOf(e, e, app("radio")), 0))
+        assertEquals(setOf(0, 1, 2), FavoriteAppsPolicy.shownBarSlots(listOf(app("a"), app("b"), app("c")), 0))
+    }
+
+    @Test
+    fun `without the add buttons only slots that hold an app show`() {
+        val e = FavoriteTarget.Empty
+        assertEquals(emptySet<Int>(), FavoriteAppsPolicy.shownBarSlots(listOf(e, e, e), 0, showAdd = false))
+        assertEquals(setOf(2), FavoriteAppsPolicy.shownBarSlots(listOf(e, e, app("radio")), 0, showAdd = false))
+        // The row counts its own four slots only, not the bar's.
+        assertEquals(false, FavoriteAppsPolicy.rowHasTiles(listOf(e, e, e, e, app("radio")), showAdd = false))
+        assertEquals(true, FavoriteAppsPolicy.rowHasTiles(listOf(e, app("radio"), e, e), showAdd = false))
+        assertEquals(true, FavoriteAppsPolicy.rowHasTiles(listOf(e, e, e, e), showAdd = true))
+    }
+
+    @Test
+    fun `each connection button in the bar takes the place of an app, the plus first`() {
+        val bar = listOf(FavoriteTarget.Empty, app("radio"), FavoriteTarget.Empty)
+        assertEquals(setOf(1), FavoriteAppsPolicy.shownBarSlots(bar, 2))
+        assertEquals(emptySet<Int>(), FavoriteAppsPolicy.shownBarSlots(bar, 3))
+    }
+
     @Test
     fun `an uninstalled app frees its shortcut even when shortcuts cannot be read`() {
         assertEquals(
diff --git a/app/src/test/java/com/andrerinas/openheadunit/main/HomeBarAppsTest.kt b/app/src/test/java/com/andrerinas/openheadunit/main/HomeBarAppsTest.kt
new file mode 100644
index 0000000..1131e12
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/main/HomeBarAppsTest.kt
@@ -0,0 +1,78 @@
+package com.andrerinas.openheadunit.main
+
+import android.app.Application
+import android.view.View
+import android.widget.FrameLayout
+import androidx.appcompat.app.AppCompatActivity
+import com.andrerinas.openheadunit.R
+import com.andrerinas.openheadunit.utils.HomeUiHelper
+import com.andrerinas.openheadunit.utils.Settings
+import org.junit.Assert.assertEquals
+import org.junit.Assert.assertTrue
+import org.junit.Test
+import org.junit.runner.RunWith
+import org.robolectric.Robolectric
+import org.robolectric.RobolectricTestRunner
+import org.robolectric.RuntimeEnvironment
+import org.robolectric.annotation.Config
+
+@RunWith(RobolectricTestRunner::class)
+@Config(application = Application::class, sdk = [27], qualifiers = "w1024dp-h600dp-land-mdpi")
+class HomeBarAppsTest {
+
+    @Test
+    fun `apps saved before the bar had slots stay in the row, and the bar keeps its own`() {
+        val context = RuntimeEnvironment.getApplication()
+        val settings = Settings(context)
+        settings.homeFavoriteApps = listOf(FavoriteTarget.App("bluetooth"), FavoriteTarget.App("radio"))
+        assertEquals(7, settings.homeFavoriteApps.size)
+        settings.homeFavoriteApps = FavoriteAppsPolicy.place(settings.homeFavoriteApps, 5, FavoriteTarget.App("radio"))
+        val expected = MutableList<FavoriteTarget>(7) { FavoriteTarget.Empty }
+        expected[0] = FavoriteTarget.App("bluetooth")
+        expected[5] = FavoriteTarget.App("radio")
+        assertEquals(expected, Settings(context).homeFavoriteApps)
+    }
+
+    @Test
+    fun `a full bar keeps every button on the screen`() {
+        val activity = Robolectric.buildActivity(AppCompatActivity::class.java)
+            .also { it.get().setTheme(R.style.AppTheme) }.setup().get()
+        val root = FrameLayout(activity)
+        activity.layoutInflater.inflate(R.layout.fragment_home, root, true)
+        listOf(R.id.usb_button, R.id.wifi_button, R.id.self_mode_button, R.id.exit_button)
+            .forEach { root.findViewById<View>(it).visibility = View.GONE }
+        root.findViewById<View>(R.id.sidebar_apps_button).visibility = View.VISIBLE
+        HomeUiHelper.applyBarApps(root, setOf(0, 1, 2))
+        repeat(3) {
+            root.measure(View.MeasureSpec.makeMeasureSpec(1024, View.MeasureSpec.EXACTLY),
+                View.MeasureSpec.makeMeasureSpec(600, View.MeasureSpec.EXACTLY))
+            root.layout(0, 0, 1024, 600)
+            HomeUiHelper.fitDriverBar(root, 100)
+        }
+        val tiles = root.findViewById<View>(R.id.home_bar_tiles)
+        val scroll = root.findViewById<View>(R.id.home_bar_scroll)
+        assertTrue("${tiles.height} in ${scroll.height}", tiles.height <= scroll.height)
+        assertTrue(root.findViewById<View>(R.id.bar_slot_3).height >= 80)
+    }
+
+    @Test
+    fun `the app box setting clears the box and leaves the app readable`() {
+        val activity = Robolectric.buildActivity(AppCompatActivity::class.java)
+            .also { it.get().setTheme(R.style.AppTheme) }.setup().get()
+        val root = FrameLayout(activity)
+        activity.layoutInflater.inflate(R.layout.fragment_home, root, true)
+        val slot = root.findViewById<android.view.ViewGroup>(R.id.bar_slot_1)
+        val palette = HomeUiHelper.palette(activity, HomeThemePolicy.Mode.DARK)
+        fun pixel(percent: Int): Int {
+            Settings(activity).homeAppBoxOpacityPercent = percent
+            HomeUiHelper.paintFavoriteSlot(activity, slot, true, palette)
+            val ripple = slot.background as android.graphics.drawable.LayerDrawable
+            val fill = ripple.getDrawable(0) as android.graphics.drawable.GradientDrawable
+            return fill.color!!.defaultColor ushr 24
+        }
+        assertEquals(255, pixel(100))
+        assertEquals(128, pixel(50))
+        assertEquals(0, pixel(0))
+        assertEquals(palette.text, slot.findViewById<android.widget.TextView>(R.id.favorite_label).currentTextColor)
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/main/HomeBoxCardTest.kt b/app/src/test/java/com/andrerinas/openheadunit/main/HomeBoxCardTest.kt
new file mode 100644
index 0000000..fac46e6
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/main/HomeBoxCardTest.kt
@@ -0,0 +1,130 @@
+package com.andrerinas.openheadunit.main
+
+import android.app.Application
+import android.text.Spanned
+import android.text.style.ReplacementSpan
+import android.view.View
+import android.widget.FrameLayout
+import android.widget.TextView
+import androidx.appcompat.app.AppCompatActivity
+import com.andrerinas.openheadunit.R
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxPhoneInfo
+import com.andrerinas.openheadunit.connection.carplaybox.CarPlayBoxPolicy.HomeStatus
+import com.andrerinas.openheadunit.utils.HomeUiHelper
+import com.andrerinas.openheadunit.utils.Settings
+import org.junit.Assert.assertEquals
+import org.junit.Test
+import org.junit.runner.RunWith
+import org.robolectric.Robolectric
+import org.robolectric.RobolectricTestRunner
+import org.robolectric.annotation.Config
+
+/** With a phone on the dongle the home says so, even while the app's own reconnect counts down. */
+@RunWith(RobolectricTestRunner::class)
+@Config(application = Application::class, sdk = [34], qualifiers = "w1024dp-h600dp-land-mdpi")
+class HomeBoxCardTest {
+
+    private fun card(box: HomeStatus, phone: CarPlayBoxPhoneInfo.Shown? = null, launcher: Boolean = false): View {
+        val activity = Robolectric.buildActivity(AppCompatActivity::class.java)
+            .also { it.get().setTheme(R.style.AppTheme) }.setup().get()
+        val root = FrameLayout(activity)
+        activity.layoutInflater.inflate(R.layout.fragment_home, root, true)
+        val decision = HomePrimaryPolicy.decide(HomePrimaryPolicy.Input(
+            chosen = emptySet(), lastConnection = null, usbPhoneDetected = false, sessionActive = false,
+            reconnectTarget = HomePrimaryPolicy.Connection.USB, wifiScanning = false,
+        ))
+        // As the home app the card gives its icon's height to the apps.
+        HomeUiHelper.applyFavoritesVisibility(root, isLauncherActive = launcher, showFavorites = true)
+        HomeUiHelper.applyPrimaryCard(
+            activity, root, Settings(activity), decision, null, 9,
+            HomeUiHelper.palette(activity, HomeThemePolicy.Mode.DARK), box = box, boxPhone = phone
+        )
+        return root
+    }
+
+    private fun View.title() = findViewById<TextView>(R.id.home_primary_title).text.toString()
+    private fun View.action() = findViewById<View>(R.id.home_primary_action).contentDescription.toString()
+    private fun View.countdown() = findViewById<View>(R.id.home_countdown).visibility
+
+    @Test
+    fun `a connected phone is named as connected and the button leads back to it`() {
+        val card = card(HomeStatus.CONNECTED)
+        assertEquals("Your phone is connected", card.title())
+        assertEquals("Back to phone screen", card.action())
+        assertEquals(View.GONE, card.countdown())
+    }
+
+    @Test
+    fun `a dongle without its phone says it waits`() {
+        val card = card(HomeStatus.WAITING)
+        assertEquals("Waiting for your phone", card.title())
+        assertEquals("See progress", card.action())
+    }
+
+    @Test
+    fun `without a dongle session the card is as before`() {
+        val card = card(HomeStatus.NONE)
+        assertEquals("Reconnecting", card.title())
+        assertEquals("Connect now", card.action())
+        assertEquals(View.VISIBLE, card.countdown())
+    }
+
+    @Test
+    fun `the second button offers the phones on the dongle and cancels otherwise`() {
+        fun View.second() = findViewById<TextView>(R.id.home_primary_cancel)
+        for (status in listOf(HomeStatus.CONNECTED, HomeStatus.WAITING)) {
+            val button = card(status).second()
+            assertEquals(View.VISIBLE, button.visibility)
+            assertEquals("Choose phone", button.text.toString())
+        }
+        assertEquals("Cancel", card(HomeStatus.NONE).second().text.toString())
+    }
+
+    @Test
+    fun `a disconnected phone is named so and the button connects it again`() {
+        val card = card(HomeStatus.OFF)
+        assertEquals("Phone disconnected", card.title())
+        assertEquals("Connect again", card.action())
+        assertEquals("Choose phone", card.findViewById<TextView>(R.id.home_primary_cancel).text.toString())
+    }
+
+    @Test
+    fun `the card names the phone and what it runs`() {
+        fun View.kicker() = findViewById<TextView>(R.id.home_primary_kicker).text.toString()
+        fun View.subtitle() = findViewById<TextView>(R.id.home_primary_subtitle).text.toString()
+        val named = card(HomeStatus.CONNECTED, CarPlayBoxPhoneInfo.Shown(CarPlayBoxPhoneInfo.Kind.CARPLAY, "Sarah's iPhone"))
+        assertEquals(listOf("CarPlay", "Sarah's iPhone", "Connected", "Back to Apple CarPlay"), listOf(named.kicker(), named.title(), named.subtitle(), named.action()))
+        val unnamed = card(HomeStatus.CONNECTED, CarPlayBoxPhoneInfo.Shown(CarPlayBoxPhoneInfo.Kind.ANDROID_AUTO, null))
+        assertEquals(listOf("Android Auto", "Android phone", "Back to Android Auto"), listOf(unnamed.kicker(), unnamed.title(), unnamed.action()))
+        val off = card(HomeStatus.OFF, CarPlayBoxPhoneInfo.Shown(CarPlayBoxPhoneInfo.Kind.CARPLAY, "Sarah's iPhone"))
+        assertEquals(listOf("Phone disconnected", "Sarah's iPhone"), listOf(off.title(), off.subtitle()))
+        val waiting = card(HomeStatus.WAITING, CarPlayBoxPhoneInfo.Shown(CarPlayBoxPhoneInfo.Kind.CARPLAY, "Sarah's iPhone"))
+        assertEquals("Waiting for your phone", waiting.title())
+    }
+
+    @Test
+    fun `as the home app the logo stands beside what the phone runs, and only once`() {
+        fun View.logos(): Int {
+            val kicker = findViewById<TextView>(R.id.home_primary_kicker).text
+            val inText = (kicker as? Spanned)?.getSpans(0, kicker.length, ReplacementSpan::class.java)?.size ?: 0
+            return inText + if (findViewById<View>(R.id.home_primary_icon_tile).visibility == View.VISIBLE) 1 else 0
+        }
+        for (kind in CarPlayBoxPhoneInfo.Kind.values()) for (launcher in listOf(true, false)) {
+            val card = card(HomeStatus.CONNECTED, CarPlayBoxPhoneInfo.Shown(kind, "Phone"), launcher)
+            assertEquals("$kind, home app $launcher", 1, card.logos())
+        }
+        assertEquals(0, card(HomeStatus.WAITING, launcher = true).logos())
+    }
+
+    @Test
+    fun `the clock keeps its distance from the card's edge on either driver side`() {
+        for (rightHandDrive in listOf(false, true)) {
+            val root = card(HomeStatus.CONNECTED)
+            HomeUiHelper.applyDriverSide(root, rightHandDrive)
+            val info = root.findViewById<View>(R.id.home_info)
+            val params = info.layoutParams as FrameLayout.LayoutParams
+            val padding = info.resources.getDimensionPixelSize(R.dimen.home_card_padding_h)
+            assertEquals(padding, if (rightHandDrive) params.leftMargin else params.rightMargin)
+        }
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/main/HomeShadeSwipeTest.kt b/app/src/test/java/com/andrerinas/openheadunit/main/HomeShadeSwipeTest.kt
new file mode 100644
index 0000000..199f5e9
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/main/HomeShadeSwipeTest.kt
@@ -0,0 +1,16 @@
+package com.andrerinas.openheadunit.main
+
+import org.junit.Assert.assertFalse
+import org.junit.Assert.assertTrue
+import org.junit.Test
+
+class HomeShadeSwipeTest {
+    private fun swipe(dx: Float, dy: Float, ms: Long = 200) = HomeShadeSwipe.isSwipeDown(dx, dy, ms, density = 1f)
+
+    @Test fun `a quick swipe down opens`() = assertTrue(swipe(10f, 80f))
+    @Test fun `a tap that slips does not`() = assertFalse(swipe(0f, 30f))
+    @Test fun `a page swipe does not`() = assertFalse(swipe(200f, 80f))
+    @Test fun `a diagonal does not`() = assertFalse(swipe(60f, 80f))
+    @Test fun `a swipe up does not`() = assertFalse(swipe(0f, -200f))
+    @Test fun `a slow drag does not`() = assertFalse(swipe(0f, 200f, ms = 900))
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/main/HomeShadeSwipeTouchTest.kt b/app/src/test/java/com/andrerinas/openheadunit/main/HomeShadeSwipeTouchTest.kt
new file mode 100644
index 0000000..2658ce4
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/main/HomeShadeSwipeTouchTest.kt
@@ -0,0 +1,56 @@
+package com.andrerinas.openheadunit.main
+
+import android.view.MotionEvent
+import android.view.View
+import android.widget.FrameLayout
+import android.widget.ScrollView
+import com.andrerinas.openheadunit.main.HomeShadeSwipe.Verdict
+import org.junit.Assert.assertEquals
+import org.junit.Test
+import org.junit.runner.RunWith
+import org.robolectric.RobolectricTestRunner
+import org.robolectric.RuntimeEnvironment
+import org.robolectric.annotation.Config
+
+/** A home screen 1000 wide with a scrolling button column in its left 100. */
+@RunWith(RobolectricTestRunner::class)
+@Config(sdk = [27], application = android.app.Application::class)
+class HomeShadeSwipeTouchTest {
+    private var opened = 0
+    private val root = FrameLayout(RuntimeEnvironment.getApplication()).apply {
+        val column = ScrollView(context)
+        column.addView(View(context).apply { minimumHeight = 2000 }, 100, 2000)
+        addView(column, FrameLayout.LayoutParams(100, 600))
+        measure(View.MeasureSpec.makeMeasureSpec(1000, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(600, View.MeasureSpec.EXACTLY))
+        layout(0, 0, 1000, 600)
+    }
+    private val swipe = HomeShadeSwipe(root) { opened++ }
+
+    private fun touch(action: Int, x: Float, y: Float, at: Long, onHome: Boolean = true): Verdict {
+        val ev = MotionEvent.obtain(1000, 1000 + at, action, x, y, 0)
+        return swipe.onTouch(ev, onHome).also { ev.recycle() }
+    }
+
+    private fun swipeDown(x: Float, onHome: Boolean = true) = listOf(
+        touch(MotionEvent.ACTION_DOWN, x, 100f, 0, onHome),
+        touch(MotionEvent.ACTION_MOVE, x, 400f, 100),
+        touch(MotionEvent.ACTION_MOVE, x, 450f, 120),
+        touch(MotionEvent.ACTION_UP, x, 450f, 150),
+    )
+
+    @Test fun `a swipe opens once and the rest of it reaches nothing`() {
+        assertEquals(listOf(Verdict.PASS, Verdict.OPENED, Verdict.SWALLOW, Verdict.SWALLOW), swipeDown(500f))
+        assertEquals(1, opened)
+        assertEquals(Verdict.PASS, touch(MotionEvent.ACTION_DOWN, 500f, 100f, 0))
+    }
+
+    @Test fun `the button column still scrolls`() {
+        assertEquals(List(4) { Verdict.PASS }, swipeDown(50f))
+        assertEquals(0, opened)
+    }
+
+    @Test fun `other screens are left alone`() {
+        swipeDown(500f, onHome = false)
+        assertEquals(0, opened)
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/main/HomeSurfaceOpacityPolicyTest.kt b/app/src/test/java/com/andrerinas/openheadunit/main/HomeSurfaceOpacityPolicyTest.kt
index 0331893..5e21d8c 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/main/HomeSurfaceOpacityPolicyTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/main/HomeSurfaceOpacityPolicyTest.kt
@@ -35,4 +35,10 @@ class HomeSurfaceOpacityPolicyTest {
         assertEquals(0x801C212A.toInt(), HomeSurfaceOpacityPolicy.pressed(tile, 50))
         assertEquals(tile, HomeSurfaceOpacityPolicy.pressed(tile, HomeSurfaceOpacityPolicy.DEFAULT))
     }
+
+    @Test
+    fun `a tap on the app box setting goes from solid to see-through to none and back`() {
+        assertEquals(listOf(50, 0, 100), generateSequence(100, HomeSurfaceOpacityPolicy::nextAppBox).drop(1).take(3).toList())
+        assertEquals(50, HomeSurfaceOpacityPolicy.nextAppBox(75))
+    }
 }
diff --git a/app/src/test/java/com/andrerinas/openheadunit/main/SettingsPendingCopyTest.kt b/app/src/test/java/com/andrerinas/openheadunit/main/SettingsPendingCopyTest.kt
index 17b56a9..6f5b7c5 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/main/SettingsPendingCopyTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/main/SettingsPendingCopyTest.kt
@@ -163,16 +163,16 @@ class SettingsPendingCopyTest {
         assertFalse(fields().any { it.name == "advancedSettings" })
     }
 
-    @Test fun `the CarPlay box switch is off by default and a save writes it only when changed`() {
+    @Test fun `the CarPlay box switch is on by default and a save writes it only when changed`() {
         val settings = newSettings()
-        assertFalse(settings.carPlayBoxEnabled)
+        assertTrue(settings.carPlayBoxEnabled)
         val copy = SettingsPendingCopy()
         copy.loadFrom(settings)
         assertFalse(copy.differsFrom(settings))
-        copy.carPlayBoxEnabled = true
+        copy.carPlayBoxEnabled = false
         assertTrue(copy.differsFrom(settings))
         copy.carPlayBoxEnabled?.let { if (it != settings.carPlayBoxEnabled) settings.carPlayBoxEnabled = it }
-        assertTrue(settings.carPlayBoxEnabled)
+        assertFalse(settings.carPlayBoxEnabled)
         copy.loadFrom(settings)
         assertFalse(copy.differsFrom(settings))
     }
diff --git a/app/src/test/java/com/andrerinas/openheadunit/main/settings/SettingsPagePolicyTest.kt b/app/src/test/java/com/andrerinas/openheadunit/main/settings/SettingsPagePolicyTest.kt
new file mode 100644
index 0000000..2aff88c
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/main/settings/SettingsPagePolicyTest.kt
@@ -0,0 +1,56 @@
+package com.andrerinas.openheadunit.main.settings
+
+import com.andrerinas.openheadunit.main.settings.SettingsPagePolicy.Page
+import org.junit.Assert.assertEquals
+import org.junit.Assert.assertNull
+import org.junit.Test
+
+class SettingsPagePolicyTest {
+
+    private fun row(id: String) = SettingItem.SettingEntry(stableId = id, nameResId = 1, value = "", onClick = {})
+    private fun section(id: String) = SettingItem.CategoryHeader(id, id.hashCode())
+    private fun ids(rows: List<SettingItem>?) = rows?.map { it.stableId }
+
+    private val list = listOf(
+        section("general"), row("appLanguage"), row("projectionPlatform"), row("connectionMode"),
+        section("carPlay"), row("carPlayBoxEnabled"), row("carPlayBoxBtName"),
+        SettingItem.SubHeader("carPlayNative", 2), row("carPlayNativeEnabled"),
+        section("graphic"), row("resolution"),
+        section("video"), row("videoCodec"),
+        section("automation"), row("autoStartSettings"),
+        section("somethingNew"), row("newRow"),
+    )
+
+    @Test
+    fun `the first page has the dongle first and its name next`() {
+        val pages = SettingsPagePolicy.pages(list)
+        assertEquals(Page.PHONE, pages.keys.first())
+        assertEquals(listOf("carPlayBoxEnabled", "carPlayBoxBtName", "projectionPlatform", "autoStartSettings"), ids(pages[Page.PHONE]))
+    }
+
+    @Test
+    fun `every row lands on exactly one page, an unknown section included`() {
+        fun rows(items: List<SettingItem>) = items.filterIsInstance<SettingItem.SettingEntry>().map { it.stableId }
+        val pages = SettingsPagePolicy.pages(list)
+        assertEquals(rows(list).sorted(), pages.values.flatMap { rows(it) }.sorted())
+        assertEquals(rows(list).sorted(), rows(SettingsPagePolicy.allPages(pages)).sorted())
+        assertEquals(listOf("appLanguage", "section_somethingNew", "newRow"), ids(pages[Page.SYSTEM]))
+    }
+
+    @Test
+    fun `a page fed by two sections keeps their titles`() {
+        val pages = SettingsPagePolicy.pages(list)
+        assertEquals(listOf("section_graphic", "resolution", "section_video", "videoCodec"), ids(pages[Page.SCREEN]))
+        assertEquals(listOf("carPlayNative", "carPlayNativeEnabled"), ids(pages[Page.NATIVE_CARPLAY]))
+    }
+
+    @Test
+    fun `a page without rows is not offered and gives way to the first`() {
+        val pages = SettingsPagePolicy.pages(list)
+        assertNull(pages[Page.AUDIO])
+        assertEquals(Page.SCREEN, SettingsPagePolicy.shown(pages, "screen"))
+        assertEquals(Page.PHONE, SettingsPagePolicy.shown(pages, "audio"))
+        assertEquals(Page.PHONE, SettingsPagePolicy.shown(pages, null))
+        assertNull(SettingsPagePolicy.shown(emptyMap(), null))
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/utils/CrashLogTest.kt b/app/src/test/java/com/andrerinas/openheadunit/utils/CrashLogTest.kt
new file mode 100644
index 0000000..6c8216f
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/utils/CrashLogTest.kt
@@ -0,0 +1,25 @@
+package com.andrerinas.openheadunit.utils
+
+import org.junit.Assert.assertEquals
+import org.junit.Assert.assertTrue
+import org.junit.Test
+import java.io.File
+
+class CrashLogTest {
+    @Test
+    fun `lines add up and an old file is cut to its newest part`() {
+        val file = File.createTempFile("crash", ".txt")
+        try {
+            CrashLog.append(file, "first\n")
+            CrashLog.append(file, "second\n")
+            assertEquals("first\nsecond\n", file.readText())
+
+            file.writeText("x".repeat(300 * 1024) + "recent\n")
+            CrashLog.append(file, "newest\n")
+            assertTrue(file.length() < 200 * 1024)
+            assertTrue(file.readText().endsWith("recent\nnewest\n"))
+        } finally {
+            file.delete()
+        }
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/utils/ProblemReportDialogTest.kt b/app/src/test/java/com/andrerinas/openheadunit/utils/ProblemReportDialogTest.kt
new file mode 100644
index 0000000..64dbdf2
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/utils/ProblemReportDialogTest.kt
@@ -0,0 +1,47 @@
+package com.andrerinas.openheadunit.utils
+
+import android.app.Application
+import android.graphics.Bitmap
+import android.graphics.Canvas
+import android.view.View
+import android.widget.ImageView
+import androidx.appcompat.app.AppCompatActivity
+import com.andrerinas.openheadunit.R
+import com.google.zxing.BinaryBitmap
+import com.google.zxing.RGBLuminanceSource
+import com.google.zxing.common.HybridBinarizer
+import com.google.zxing.qrcode.QRCodeReader
+import org.junit.Assert.assertTrue
+import org.junit.Test
+import org.junit.runner.RunWith
+import org.robolectric.Robolectric
+import org.robolectric.RobolectricTestRunner
+import org.robolectric.annotation.Config
+import org.robolectric.annotation.GraphicsMode
+import org.robolectric.shadows.ShadowDialog
+
+@RunWith(RobolectricTestRunner::class)
+@GraphicsMode(GraphicsMode.Mode.NATIVE)
+@Config(application = Application::class, sdk = [34], qualifiers = "w682dp-h400dp-land-hdpi")
+class ProblemReportDialogTest {
+
+    @Test
+    fun `the code reads back as shown on a small screen`() {
+        val activity = Robolectric.buildActivity(AppCompatActivity::class.java)
+            .also { it.get().setTheme(R.style.AppTheme) }.setup().get()
+        val frames = (1..9).joinToString("") { "\tat com.andrerinas.openheadunit.connection.Some.longMethodName$it(SomeLongFile.kt:$it)\n" }
+        CrashLog.note(activity, "CRASH on main\njava.lang.IllegalStateException: x\n$frames")
+        ProblemReportDialog.show(activity)
+        val window = ShadowDialog.getLatestDialog().window!!.decorView
+        window.measure(View.MeasureSpec.makeMeasureSpec(900, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(600, View.MeasureSpec.AT_MOST))
+        window.layout(0, 0, window.measuredWidth, window.measuredHeight)
+        val image = window.findViewById<ImageView>(R.id.img_qr_code)
+        val shown = Bitmap.createBitmap(image.width, image.height, Bitmap.Config.ARGB_8888).also { image.draw(Canvas(it)) }
+        val pixels = IntArray(shown.width * shown.height).also { shown.getPixels(it, 0, shown.width, 0, 0, shown.width, shown.height) }
+        val text = QRCodeReader().decode(BinaryBitmap(HybridBinarizer(RGBLuminanceSource(shown.width, shown.height, pixels)))).text
+        assertTrue(text, text.startsWith("https://github.com/ycryga/open-headunit-ccpa-releases/issues/new?") && "longMethodName4" in text)
+        val notice = window.findViewById<View>(R.id.tv_scan_instruction)
+        assertTrue("the notice stands beside the code", notice.left >= window.findViewById<View>(R.id.layout_qr_container).right)
+        assertTrue("and is not cut off", notice.height > 0 && notice.bottom <= (notice.parent.parent as View).height)
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/utils/ProblemReportTest.kt b/app/src/test/java/com/andrerinas/openheadunit/utils/ProblemReportTest.kt
new file mode 100644
index 0000000..470bdbc
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/utils/ProblemReportTest.kt
@@ -0,0 +1,51 @@
+package com.andrerinas.openheadunit.utils
+
+import com.google.zxing.BarcodeFormat
+import com.google.zxing.qrcode.QRCodeWriter
+import java.net.URLDecoder
+import org.junit.Assert.assertEquals
+import org.junit.Assert.assertFalse
+import org.junit.Assert.assertNull
+import org.junit.Assert.assertTrue
+import org.junit.Test
+
+class ProblemReportTest {
+
+    private fun crash(time: String, error: String, frames: Int = 30) =
+        "$time CRASH on main\n$error\n" + (1..frames).joinToString("") { "\tat a.b.C$it.d(SourceFile:$it)\n" } + " [free 100 of 900 MB]\n"
+
+    @Test
+    fun `the report names the version, the unit and the newest crash`() {
+        val log = "2026-01-01 10:00:00 START [free]\n" + crash("2026-01-01 10:01:00", "java.lang.Old: x") +
+            crash("2026-01-02 10:01:00", "java.lang.IllegalStateException: phone Sam's Fold AA:BB:CC:DD:EE:01") +
+            "2026-01-02 10:02:00 START [free]\n"
+        val url = ProblemReport.url("4.2.3-ccpa21", "Acme T3", "8.1.0", log)
+        assertTrue(url.startsWith("https://github.com/ycryga/open-headunit-ccpa-releases/issues/new?title="))
+        val text = URLDecoder.decode(url, "UTF-8")
+        assertTrue(text, "App 4.2.3-ccpa21, Acme T3, Android 8.1.0" in text)
+        assertTrue(text, "2026-01-02 10:01:00\njava.lang.IllegalStateException\nat a.b.C1.d(SourceFile:1)\n" in text)
+        assertTrue(text, "C4.d" in text && "C5.d" !in text)
+        assertFalse("messages can hold names and addresses", "Sam" in text || "AA:BB" in text || "Old" in text)
+    }
+
+    @Test
+    fun `a message over several lines is left out whole`() {
+        val text = ProblemReport.lastCrash(crash("t", "java.lang.Error: one\nsecret two"))!!
+        assertEquals("t\njava.lang.Error\nat a.b.C1.d(SourceFile:1)", text.lines().take(3).joinToString("\n"))
+    }
+
+    @Test
+    fun `without a crash only the version and unit are given`() {
+        assertNull(ProblemReport.lastCrash("2026-01-01 10:00:00 START [free]"))
+        assertFalse("crash" in ProblemReport.url("1", "d", "8", ""))
+    }
+
+    @Test
+    fun `the longest report still makes a code a phone can read off the screen`() {
+        val long = "x".repeat(300)
+        val log = "2026-01-02 10:01:00 CRASH on main\n$long: m\n" + "\tat $long\n".repeat(20)
+        val url = ProblemReport.url("4.2.3-ccpa21", "Manufacturer Model", "8.1.0", log)
+        val modules = QRCodeWriter().encode(url, BarcodeFormat.QR_CODE, 1, 1).width
+        assertTrue("$modules modules for ${url.length} characters", modules <= 101)
+    }
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/utils/SettingsBackupManagerTest.kt b/app/src/test/java/com/andrerinas/openheadunit/utils/SettingsBackupManagerTest.kt
index 54d2425..ef73971 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/utils/SettingsBackupManagerTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/utils/SettingsBackupManagerTest.kt
@@ -97,6 +97,7 @@ class SettingsBackupManagerTest {
             "home-button-scale-percent" to 80,
             "custom-usb-button-color" to -1234567,
             "home-favorite-apps" to "[]",
+            "home-bar-apps" to "radio",
             "show-home-widgets" to false,
             "home-surface-opacity-percent" to 75,
             "show-home-clock" to true,
diff --git a/app/src/test/java/com/andrerinas/openheadunit/utils/UpdateLinkPolicyTest.kt b/app/src/test/java/com/andrerinas/openheadunit/utils/UpdateLinkPolicyTest.kt
index 0472e86..fb9b24c 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/utils/UpdateLinkPolicyTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/utils/UpdateLinkPolicyTest.kt
@@ -106,4 +106,15 @@ class UpdateLinkPolicyTest {
         assertNull(UpdateLinkPolicy.newestInstallable(listOf(release("v.4.0.1"), release("2.1.0-artefacts"))))
         assertNull(UpdateLinkPolicy.newestInstallable(listOf(release("nightly", "app.apk"))))
     }
+
+    @Test
+    fun aNewerTestBuildIsFoundByItsTag() {
+        val current = AppVersion.parse("4.2.3-ccpa17")!!
+        val newest = UpdateLinkPolicy.newestInstallable(
+            listOf(9, 18, 17).map { release("v4.2.3-ccpa$it", "open-headunit-ccpa.apk") }
+        )!!
+        assertEquals("4.2.3-ccpa18", newest.versionName)
+        assertTrue(newest.version > current)
+        assertTrue(AppVersion.parse("4.2.4-ccpa1")!! > newest.version)
+    }
 }
diff --git a/contract/src/main/java/com/andrerinas/openheadunit/contract/HeadUnitIntent.kt b/contract/src/main/java/com/andrerinas/openheadunit/contract/HeadUnitIntent.kt
index 3c96c3b..d88e627 100644
--- a/contract/src/main/java/com/andrerinas/openheadunit/contract/HeadUnitIntent.kt
+++ b/contract/src/main/java/com/andrerinas/openheadunit/contract/HeadUnitIntent.kt
@@ -12,7 +12,7 @@ import android.view.KeyEvent
  */
 
 object HeadUnit {
-    const val packageName = "com.andrerinas.headunitrevived"
+    const val packageName = "com.andrerinas.headunitrevived.ccpa"
 }
 
 class KeyIntent(event: KeyEvent): Intent(action) {
