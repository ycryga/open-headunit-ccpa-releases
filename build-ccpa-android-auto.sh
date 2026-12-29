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
index 68a31d6..ac44dd1 100644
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
+        versionCode = 144
+        versionName = "4.2.3-ccpa11"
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
index 1fd5a00..84ace4c 100644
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
@@ -250,6 +251,8 @@ class AapService : Service() {
                     preset = com.andrerinas.openheadunit.utils.CarPlayScreenSize.preset(this@AapService, app.settings),
                 )
             },
+            androidAuto = { app.settings.showsAndroidAuto() },
+            pickedBtName = { app.settings.carPlayBoxBtName },
         ).also {
             watchCarModeSource(it.state)
             watchCarPlayBoxRaises(it)
@@ -265,12 +268,26 @@ class AapService : Service() {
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
 
@@ -5007,6 +5024,7 @@ class AapService : Service() {
     // -------------------------------------------------------------------------
 
     companion object {
+        private const val PROMPT_WAIT_MS = 10_000L
         private const val CAR_MODE_OWNER_PREFS = "car_mode_owner"
         private const val CAR_MODE_HELD_KEY = "car-mode-held"
 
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
index 1fc4061..429de3b 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxActivity.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxActivity.kt
@@ -10,6 +10,7 @@ import android.widget.TextView
 import androidx.activity.OnBackPressedCallback
 import androidx.lifecycle.lifecycleScope
 import com.andrerinas.openheadunit.App
+import com.andrerinas.openheadunit.BuildConfig
 import com.andrerinas.openheadunit.R
 import com.andrerinas.openheadunit.aap.AapService
 import com.andrerinas.openheadunit.connection.CarPlayScreenActivity
@@ -36,6 +37,12 @@ class CarPlayBoxActivity : CarPlayScreenActivity() {
 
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
@@ -64,6 +71,12 @@ class CarPlayBoxActivity : CarPlayScreenActivity() {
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
@@ -88,6 +101,8 @@ class CarPlayBoxActivity : CarPlayScreenActivity() {
         manager?.onSurfaceReady(width, height)
     }
 
+    override fun exitAction() = CarPlayBoxPolicy.exitAction(settings.aaExitAction)
+
     override fun endSession() {
         manager?.stop("oem exit")
     }
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt
index e93b834..d72371a 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt
@@ -10,8 +10,25 @@ object CarPlayBoxLinkSession {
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
+    const val BOX_CMD_SEARCH_FOUND = 1004
+    const val BOX_CMD_SEARCH_FAILED = 1005
     const val BOX_CMD_REQUEST_HOST_UI = 3
     const val BOX_CMD_LINK_UP = 4
     const val BOX_CMD_MIC_ON = 7
@@ -43,6 +60,14 @@ object CarPlayBoxLinkSession {
         val micHeld: Boolean = false,
         /** When a background session asked for its screen; the no-screen limit counts from here. */
         val raisedAt: Long = NEVER,
+        /** The user's platform includes Android Auto, so the box is set up to offer it. */
+        val androidAuto: Boolean = false,
+        /** The phone on the box runs Android Auto, not CarPlay. */
+        val androidAutoPhone: Boolean = false,
+        /** When a box that has not echoed Open gets the setup anyway; [NEVER] once it is sent. */
+        val androidAutoSetupAt: Long = NEVER,
+        /** When to ask the box to look for the phone; [NEVER] when nothing is due. */
+        val wifiConnectAt: Long = NEVER,
     )
 
     sealed class Event {
@@ -50,6 +75,8 @@ object CarPlayBoxLinkSession {
         object Tick : Event()
         object OpenEchoed : Event()
         data class VersionSeen(val version: String) : Event()
+        /** Comes right before [PhoneConnected]. */
+        data class PhoneKind(val androidAuto: Boolean) : Event()
         object PhoneConnected : Event()
         object PhoneGone : Event()
         object FrameSeen : Event()
@@ -66,6 +93,9 @@ object CarPlayBoxLinkSession {
         object SendInit : Action()
         object SendOpen : Action()
         object SendKeyframeRequest : Action()
+        /** SendFile for the Android work mode, then Command 1000. */
+        object SendAndroidAutoSetup : Action()
+        object SendWifiConnect : Action()
         object MicOn : Action()
         object MicOff : Action()
         object RequestHostUi : Action()
@@ -90,6 +120,10 @@ object CarPlayBoxLinkSession {
         else -> false
     }
 
+    /** Whether an ask sent at [askedAt] was never answered, so the link must be opened again. */
+    fun wentDeaf(askedAt: Long, heardAt: Long, reopens: Int, nowMs: Long): Boolean =
+        askedAt != 0L && heardAt < askedAt && nowMs - askedAt >= ANSWER_LIMIT_MS && reopens < MAX_REOPENS
+
     enum class WaitPanel { PLUG_PHONE, CONNECTING, NONE }
 
     /** What covers the box screen until the phone's first picture, so the screen is never blank. */
@@ -112,18 +146,27 @@ object CarPlayBoxLinkSession {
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
+            is Event.PhoneKind -> Result(state.copy(androidAutoPhone = event.androidAuto), emptyList())
             Event.PhoneConnected -> Result(
                 state.copy(
                     phase = Phase.Linked(true),
@@ -133,6 +176,8 @@ object CarPlayBoxLinkSession {
                     raiseOnPhone = false,
                     micHeld = false,
                     raisedAt = if (state.raiseOnPhone) nowMs else state.raisedAt,
+                    androidAutoSetupAt = NEVER,
+                    wifiConnectAt = NEVER,
                 ),
                 listOfNotNull(
                     Action.Log("phone connected"),
@@ -144,7 +189,10 @@ object CarPlayBoxLinkSession {
                 val linked = state.phase as? Phase.Linked
                 if (linked == null || !linked.phoneConnected) Result(state, emptyList())
                 else Result(
-                    state.copy(phase = Phase.Linked(false), phoneWasGone = true, awaitingLink = false),
+                    state.copy(
+                        phase = Phase.Linked(false), phoneWasGone = true, awaitingLink = false,
+                        wifiConnectAt = if (state.androidAuto) nowMs + WIFI_RECONNECT_DELAY_MS else NEVER,
+                    ),
                     listOf(Action.Log("phone gone"), Action.ClearPicture),
                 )
             }
@@ -157,6 +205,12 @@ object CarPlayBoxLinkSession {
                 BOX_CMD_MIC_ON ->
                     if (state.raiseOnPhone) Result(state.copy(micHeld = true), listOf(Action.Log("microphone held until a phone connects")))
                     else Result(state, listOf(Action.MicOn))
+                // The box also reports the end of a round whose phone did connect; nothing is due then.
+                BOX_CMD_SEARCH_FOUND, BOX_CMD_SEARCH_FAILED -> Result(
+                    if (state.wifiConnectAt == NEVER) state
+                    else state.copy(wifiConnectAt = minOf(state.wifiConnectAt, nowMs + WIFI_CONNECT_AGAIN_MS)),
+                    emptyList(),
+                )
                 BOX_CMD_MIC_OFF -> Result(state.copy(micHeld = false), listOf(Action.MicOff))
                 else -> Result(state, emptyList())
             }
@@ -182,12 +236,24 @@ object CarPlayBoxLinkSession {
             actions.add(Action.SendOpen)
             next = next.copy(nextOpenAt = nowMs + OPEN_RETRY_MS)
         }
+        if (next.androidAutoSetupAt != NEVER && nowMs >= next.androidAutoSetupAt) {
+            actions.add(Action.SendAndroidAutoSetup)
+            next = androidAutoSent(next, nowMs)
+        }
+        if (next.wifiConnectAt != NEVER && nowMs >= next.wifiConnectAt) {
+            actions.add(Action.SendWifiConnect)
+            next = next.copy(wifiConnectAt = nowMs + WIFI_CONNECT_REPEAT_MS)
+        }
         return Result(next, actions)
     }
 
+    private fun androidAutoSent(state: State, nowMs: Long): State =
+        state.copy(androidAutoSetupAt = NEVER, wifiConnectAt = nowMs + WIFI_CONNECT_DELAY_MS)
+
     private fun keyframe(state: State, nowMs: Long): Result {
         if (state.awaitingLink) return Result(state, listOf(Action.Log("keyframe ask held until the phone link is up")))
-        if (nowMs - state.lastKeyframeAt < KEYFRAME_MIN_MS) return Result(state, emptyList())
+        val gap = if (state.androidAutoPhone) KEYFRAME_MIN_ANDROID_AUTO_MS else KEYFRAME_MIN_MS
+        if (nowMs - state.lastKeyframeAt < gap) return Result(state, emptyList())
         return Result(state.copy(lastKeyframeAt = nowMs), listOf(Action.SendKeyframeRequest))
     }
 
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt
index 668c10a..88d6bd3 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt
@@ -33,6 +33,10 @@ class CarPlayBoxManager(
     private val densityDpi: () -> Int,
     private val clock: () -> Long = { SystemClock.elapsedRealtime() },
     private val tickMs: Long = 250L,
+    /** Whether the user's platform includes Android Auto. Read at each start. */
+    private val androidAuto: () -> Boolean = { false },
+    /** The Bluetooth name the user picked for the box; empty keeps its own. */
+    private val pickedBtName: () -> String = { "" },
 ) : CommManager.BoxKeyTarget {
 
     private val lifecycleLock = Any()
@@ -42,6 +46,7 @@ class CarPlayBoxManager(
     @Volatile private var connection: ProjectionConnection? = null
     @Volatile private var live = false
     private var tickJob: Job? = null
+    @Volatile private var offersAndroidAuto = false
     private var linkState = CarPlayBoxLinkSession.State()
     private var decoder = CarPlayBoxFrameCodec.Decoder()
     private val commandCounts = HashMap<Int, Int>()
@@ -52,6 +57,14 @@ class CarPlayBoxManager(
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
@@ -60,6 +73,16 @@ class CarPlayBoxManager(
     private val boxBtNameFlow = MutableStateFlow<String?>(null)
     /** The name a wireless box shows to phones over Bluetooth, once the box has sent it. */
     val boxBtName: StateFlow<String?> get() = boxBtNameFlow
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
@@ -88,7 +111,10 @@ class CarPlayBoxManager(
             live = true
             exitedWithNoPhoneAt = null
             this.connection = connection
-            synchronized(reducerLock) { linkState = CarPlayBoxLinkSession.State(raiseOnPhone = raiseOnPhone) }
+            offersAndroidAuto = androidAuto()
+            synchronized(reducerLock) {
+                linkState = CarPlayBoxLinkSession.State(raiseOnPhone = raiseOnPhone, androidAuto = offersAndroidAuto)
+            }
             decoder = CarPlayBoxFrameCodec.Decoder()
             commandCounts.clear()
             audioDecodeTypes.clear()
@@ -97,11 +123,23 @@ class CarPlayBoxManager(
             lastVideoSize = null
             videoSizeFlow.value = null
             boxBtNameFlow.value = null
+            stepsFlow.value = emptyList()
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
@@ -111,7 +149,12 @@ class CarPlayBoxManager(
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
@@ -161,7 +204,15 @@ class CarPlayBoxManager(
         boxUserExited = false
     }
 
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
@@ -185,19 +236,55 @@ class CarPlayBoxManager(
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
+                    surfaceReady = linkState.surfaceReady,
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
@@ -224,15 +311,27 @@ class CarPlayBoxManager(
         } catch (e: Exception) {
             if (connection === conn) AppLog.e("CarPlayBox: read failed: ${e.message}")
         }
-        if (live && connection === conn) feed(Event.StreamEnded("read error"))
+        if (live && connection === conn && id == readerId) feed(Event.StreamEnded("read error"))
     }
 
     private fun handle(frame: CarPlayBoxFrameCodec.Frame) {
+        heardAt = clock()
+        CarPlayBoxSteps.describe(frame.type, frame.payload)?.let { step(it) }
         when (frame.type) {
             CarPlayBoxMessages.TYPE_VIDEO -> handleVideo(frame.payload)
             CarPlayBoxMessages.TYPE_AUDIO -> handleAudio(frame.payload)
             CarPlayBoxMessages.TYPE_OPEN -> feed(Event.OpenEchoed)
-            CarPlayBoxMessages.TYPE_PLUGGED -> feed(Event.PhoneConnected)
+            CarPlayBoxMessages.TYPE_PLUGGED -> {
+                val type = CarPlayBoxMessages.parsePluggedPhoneType(frame.payload)
+                val kind = when (type) {
+                    CarPlayBoxMessages.PHONE_TYPE_CARPLAY -> "CarPlay"
+                    CarPlayBoxMessages.PHONE_TYPE_ANDROID_AUTO -> "Android Auto"
+                    else -> "type $type"
+                }
+                AppLog.i("CarPlayBox: phone is $kind")
+                feed(Event.PhoneKind(type == CarPlayBoxMessages.PHONE_TYPE_ANDROID_AUTO))
+                feed(Event.PhoneConnected)
+            }
             CarPlayBoxMessages.TYPE_UNPLUGGED -> feed(Event.PhoneGone)
             CarPlayBoxMessages.TYPE_SOFTWARE_VERSION ->
                 feed(Event.VersionSeen(CarPlayBoxMessages.parseSoftwareVersion(frame.payload)))
@@ -240,6 +339,12 @@ class CarPlayBoxManager(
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
@@ -269,7 +374,10 @@ class CarPlayBoxManager(
 
     private fun handleAudio(payload: ByteArray) {
         val header = CarPlayBoxMessages.parseAudio(payload) ?: return
-        if (header.command != null) return
+        if (header.command != null) {
+            audioSink.command(header.command)
+            return
+        }
         val channel = CarPlayBoxAudioRouting.channelFor(header.decodeType, header.audioType) ?: return
         val format = CarPlayBoxAudioFormat.forDecodeType(header.decodeType) ?: return
         if (audioDecodeTypes[channel] != header.decodeType) {
@@ -304,7 +412,13 @@ class CarPlayBoxManager(
                 val wMm = CarPlayDpiPolicy.physicalMm(w, dpi)
                 val hMm = CarPlayDpiPolicy.physicalMm(h, dpi)
                 AppLog.i("CarPlayBox: screen size ${w}x$h at $dpi dpi, sending ${wMm}x$hMm mm")
-                send(CarPlayBoxMessages.boxSettingsPhysicalSize(wMm, hMm))
+                if (offersAndroidAuto) {
+                    val (aaW, aaH) = CarPlayBoxMessages.androidAutoSize(w, h)
+                    AppLog.i("CarPlayBox: Android Auto picture ${aaW}x$aaH")
+                    send(CarPlayBoxMessages.boxSettingsWithAndroidAuto(wMm, hMm, aaW, aaH))
+                } else {
+                    send(CarPlayBoxMessages.boxSettingsPhysicalSize(wMm, hMm))
+                }
                 send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_MIC_CAR))
                 send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_AUDIO_OVER_USB))
             }
@@ -316,6 +430,18 @@ class CarPlayBoxManager(
                 AppLog.i("CarPlayBox: keyframe requested ($keyframeReason)")
                 send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_KEYFRAME))
             }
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
             Action.MicOn -> if (!micOn) {
                 micOn = true
                 AppLog.i("CarPlayBox: microphone on")
@@ -328,6 +454,7 @@ class CarPlayBoxManager(
             }
             Action.RequestHostUi -> {
                 AppLog.i("CarPlayBox: box requested host UI (OEM icon tapped)")
+                onPictureLeft()
                 hostUiRequestsFlow.value = hostUiRequestsFlow.value + 1
             }
             Action.RaiseScreen -> screenRaisesFlow.value = screenRaisesFlow.value + 1
@@ -346,6 +473,7 @@ class CarPlayBoxManager(
             for (chunk in CarPlayBoxFrameCodec.chunks(frame)) {
                 if (conn.sendBlocking(chunk, chunk.size, WRITE_TIMEOUT_MS) < 0) {
                     AppLog.w("CarPlayBox: write failed")
+                    step("app: SENDING FAILED")
                     return
                 }
             }
@@ -354,5 +482,6 @@ class CarPlayBoxManager(
 
     private companion object {
         const val WRITE_TIMEOUT_MS = 2000
+        const val REOPEN_JOIN_MS = 500L
     }
 }
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt
index ba96b04..1a16bfa 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt
@@ -27,6 +27,19 @@ object CarPlayBoxMessages {
     /** Audio over USB. Command 22 stays unsent: with it AutoKit's reader drops every audio frame. */
     const val CMD_AUDIO_OVER_USB = 23
 
+    /** Turns the box's Wi-Fi on, then asks it to look for the last phone it knew. */
+    const val CMD_WIFI_ENABLE = 1000
+    const val CMD_WIFI_CONNECT = 1002
+    const val CMD_REQUEST_VIDEO_FOCUS = 500
+
+    /** Written as 1, the box offers Android Auto. It falls back to 0 when the box leaves the bus. */
+    const val FILE_ANDROID_WORK_MODE = "/etc/android_work_mode"
+
+    /** 5 GHz. On the box's own default, 6 (2.4 GHz), a Galaxy phone linked over Bluetooth but never joined the Wi-Fi. */
+    const val ANDROID_AUTO_WIFI_CHANNEL = 36
+    const val PHONE_TYPE_CARPLAY = 3
+    const val PHONE_TYPE_ANDROID_AUTO = 5
+
     const val AUDIO_TYPE_MIC = 3
     const val DECODE_TYPE_MIC = 5
     const val PHONE_WORK_MODE_CARPLAY = 2
@@ -49,6 +62,37 @@ object CarPlayBoxMessages {
             """{"screenPhysicalW":$widthMm,"screenPhysicalH":$heightMm}""".toByteArray(Charsets.UTF_8),
         )
 
+    /** [boxSettingsPhysicalSize] plus the box's Wi-Fi channel and the picture size it asks an Android Auto phone for. */
+    fun boxSettingsWithAndroidAuto(widthMm: Int, heightMm: Int, aaWidth: Int, aaHeight: Int): ByteArray =
+        CarPlayBoxFrameCodec.encode(
+            TYPE_BOX_SETTINGS,
+            ("""{"screenPhysicalW":$widthMm,"screenPhysicalH":$heightMm,""" +
+                """"WiFiChannel":$ANDROID_AUTO_WIFI_CHANNEL,""" +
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
     fun heartbeat(): ByteArray = CarPlayBoxFrameCodec.encode(TYPE_HEARTBEAT)
 
     fun command(n: Int): ByteArray =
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
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicy.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicy.kt
index 87fb16e..a59a89d 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicy.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxPolicy.kt
@@ -1,6 +1,7 @@
 package com.andrerinas.openheadunit.connection.carplaybox
 
 import com.andrerinas.openheadunit.connection.usb.UsbDeviceIdentityPolicy.Device
+import com.andrerinas.openheadunit.utils.Settings
 import java.util.Locale
 
 /** Which USB devices are a CarPlay box, and whether an attach may open one. */
@@ -94,6 +95,13 @@ object CarPlayBoxPolicy {
         !userRequested &&
             (handedOff == deviceName || (userExitAgeMs != null && userExitAgeMs <= REATTACH_AFTER_EXIT_MS))
 
+    /**
+     * Leaving a box session never ends it: its phone would not be let back in until the box is plugged
+     * in again, and the setting that chooses this is hidden while this app is the launcher.
+     */
+    fun exitAction(chosen: Settings.ExitAction): Settings.ExitAction =
+        if (chosen == Settings.ExitAction.DISCONNECT) Settings.ExitAction.APP_HOME else chosen
+
     enum class RowTap { RaiseScreen, Start, SettingOff }
 
     /** What a tap on a box row in the USB list does. It never asks for the Android Auto switch. */
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxSinks.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxSinks.kt
index 7defb7d..546ac28 100644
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
@@ -28,6 +29,10 @@ interface BoxAudioSink {
     fun open()
     fun configure(channel: Int, format: CarPlayBoxAudioFormat.Format)
     fun write(channel: Int, buf: ByteArray, off: Int, len: Int)
+    /** The box's own word that a kind of sound starts or stops. */
+    fun command(n: Int) = Unit
+    /** Called when another player on the unit takes the sound for good while the phone's music plays. */
+    fun onMusicTakenOver(callback: () -> Unit) = Unit
     fun close()
 }
 
@@ -74,6 +79,7 @@ interface BoxAudioFocus {
     /** [carUsage] non-null asks with that usage instead of the one [stream] maps to. */
     fun request(stream: Int, focusGain: Int, carUsage: AudioRoutingPolicy.CarUsage? = null)
     fun abandon()
+    fun onLost(callback: () -> Unit) = Unit
 }
 
 object NoOpBoxAudioFocus : BoxAudioFocus {
@@ -91,7 +97,19 @@ class AndroidBoxAudioFocus(context: Context) : BoxAudioFocus {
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
@@ -155,10 +173,65 @@ class AudioDecoderBoxSink(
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
+            CMD_CALL_START, CMD_ASSISTANT_START -> Channel.ID_AU2 to true
+            CMD_CALL_STOP, CMD_ASSISTANT_STOP -> Channel.ID_AU2 to false
+            CMD_NAVIGATION_START -> Channel.ID_AU1 to true
+            CMD_NAVIGATION_STOP -> Channel.ID_AU1 to false
+            CMD_MUSIC_START -> Channel.ID_AUD to true
+            CMD_MUSIC_STOP -> Channel.ID_AUD to false
+            else -> return
+        }
+        synchronized(soundLock) {
+            // The next write then counts as a start, however soon it comes.
+            lastWriteAt.remove(channel)
+            if (!starts && sounding.remove(channel)) updateFocus()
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
@@ -170,7 +243,10 @@ class AudioDecoderBoxSink(
         // Car usages replace the stream choices; see AudioRoutingPolicy. Null keeps the streams.
         val carUsage = if (settings.usesCarAudioUsages) AudioRoutingPolicy.carOutput(channel) else null
         val stream = carUsage?.legacyStream ?: AudioConfigs.stream(channel, settings)
-        focus.request(stream, focusGainFor(channel), carUsage)
+        synchronized(soundLock) {
+            outputs[channel] = stream to carUsage
+            startSounding(channel)
+        }
         val offset = when (channel) {
             Channel.ID_AUD -> settings.mediaVolumeOffset
             Channel.ID_AU1 -> settings.guidanceVolumeOffset
@@ -196,19 +272,41 @@ class AudioDecoderBoxSink(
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
+        private const val CMD_CALL_START = 4
+        private const val CMD_CALL_STOP = 5
+        private const val CMD_NAVIGATION_START = 6
+        private const val CMD_NAVIGATION_STOP = 7
+        private const val CMD_ASSISTANT_START = 8
+        private const val CMD_ASSISTANT_STOP = 9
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
index 554777e..d2cdac0 100644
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
@@ -770,10 +787,11 @@ class UsbLauncherManager(val service: AapService) {
                 val background = CarPlayBoxPolicy.startsInBackground(
                     backgroundBox, device.deviceName, userRequested, box.userExitAgeMs(),
                 )
-                if (box.start(id, StandardUsbProjectionConnection(usbManager, device), raiseOnPhone = background)) {
+                if (box.start(id, StandardUsbProjectionConnection(usbManager, device, resetConfiguration = true), raiseOnPhone = background)) {
                     backgroundBox = null
                     if (background) AppLog.i("CarPlayBox: box $id waits for a phone with no screen")
-                    else service.raiseCarPlayBox()
+                    else if (userRequested) service.raiseCarPlayBox()
+                    else service.raiseCarPlayBoxAfterPrompt()
                 }
             }
         }
@@ -1225,6 +1243,8 @@ class UsbLauncherManager(val service: AapService) {
          *  when UsbAttachedActivity doesn't fire (common on Chinese MediaTek headunits). */
         const val ATTACH_FALLBACK_DELAY_MS = 2000L
 
+        private const val CARLINKIT_VID = 0x1314
+
         /** The box the attach screen handed to a stopped service, until its session starts. */
         @Volatile var backgroundBox: String? = null
 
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
 
diff --git a/app/src/main/java/com/andrerinas/openheadunit/main/SettingsFragment.kt b/app/src/main/java/com/andrerinas/openheadunit/main/SettingsFragment.kt
index f95df78..e4574d4 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/main/SettingsFragment.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/main/SettingsFragment.kt
@@ -153,7 +153,7 @@ class SettingsFragment : Fragment() {
         // General
         "autoOptimize", "projectionPlatform", "connectionMode", "appLanguage", "listenForUsbDevices", "autoRequestUsbPermission", "usbWirelessDongle",
         // Apple CarPlay
-        "carPlayBoxEnabled", "carPlayNativeEnabled", "carPlayNativeStatus", "carPlayIdentityImport", "carPlayBluetoothAddress",
+        "carPlayBoxEnabled", "carPlayBoxBtName", "carPlayNativeEnabled", "carPlayNativeStatus", "carPlayIdentityImport", "carPlayBluetoothAddress",
         "carPlayWirelessLink", "carPlayNetworkSsid", "carPlayNetworkPassword",
         // Wireless (shown in Basic only when WiFi is among the selected connection modes).
         // The hotspot entries come along with the transport choice: they only render once Hotspot
@@ -251,6 +251,7 @@ class SettingsFragment : Fragment() {
     private var pendingAllowExternalConfiguration by pending::allowExternalConfiguration
     private var pendingKeepDummyVpnDuringSession by pending::keepDummyVpnDuringSession
     private var pendingCarPlayBoxEnabled by pending::carPlayBoxEnabled
+    private var pendingCarPlayBoxBtName by pending::carPlayBoxBtName
     private var pendingCarPlayNativeEnabled by pending::carPlayNativeEnabled
     private var pendingCarPlayWirelessLink by pending::carPlayWirelessLink
     private var pendingCarPlayNetworkSsid by pending::carPlayNetworkSsid
@@ -820,6 +821,7 @@ class SettingsFragment : Fragment() {
         pendingAllowExternalConfiguration?.let { if (it != settings.allowExternalConfiguration) settings.allowExternalConfiguration = it }
         pendingKeepDummyVpnDuringSession?.let { if (it != settings.keepDummyVpnDuringSession) settings.keepDummyVpnDuringSession = it }
         pendingCarPlayBoxEnabled?.let { if (it != settings.carPlayBoxEnabled) settings.carPlayBoxEnabled = it }
+        pendingCarPlayBoxBtName?.let { if (it != settings.carPlayBoxBtName) settings.carPlayBoxBtName = it }
         if (pending.saveCarPlayNativeTo(settings)) restartCarPlayWireless()
 
         val wirelessConfigBefore = wirelessRearmConfig()
@@ -1223,6 +1225,31 @@ class SettingsFragment : Fragment() {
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
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/Settings.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/Settings.kt
index efa5cf9..6b8d027 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/utils/Settings.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/Settings.kt
@@ -1030,9 +1030,15 @@ class Settings(private val context: Context) {
 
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
diff --git a/app/src/main/java/com/andrerinas/openheadunit/utils/SettingsBackupManager.kt b/app/src/main/java/com/andrerinas/openheadunit/utils/SettingsBackupManager.kt
index 056c5e2..2caf850 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/utils/SettingsBackupManager.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/utils/SettingsBackupManager.kt
@@ -260,6 +260,7 @@ object SettingsBackupManager {
         "auto-request-usb-permission" to ValueType.BOOLEAN,
         "usb-wireless-dongle" to ValueType.BOOLEAN,
         "carplay-box-enabled" to ValueType.BOOLEAN,
+        "carplay-box-bt-name" to ValueType.STRING,
         "carplay-native-enabled" to ValueType.BOOLEAN,
         "carplay-wireless-link" to ValueType.INT,
         "carplay-network-ssid" to ValueType.STRING,
diff --git a/app/src/main/res/layout/activity_carplay_box.xml b/app/src/main/res/layout/activity_carplay_box.xml
index c46c84a..9149cee 100644
--- a/app/src/main/res/layout/activity_carplay_box.xml
+++ b/app/src/main/res/layout/activity_carplay_box.xml
@@ -53,6 +53,15 @@
             android:layout_marginTop="24dp"
             android:text="@string/cancel"
             android:textColor="@android:color/white" />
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
diff --git a/app/src/main/res/values/strings.xml b/app/src/main/res/values/strings.xml
index 6b2af96..f00d4ba 100644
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
@@ -1775,7 +1775,10 @@
     <string name="scan_with_wireless_helper">Scan this QR Code using the QR Scanner in Wireless Helper on your phone.</string>
     <string name="share_hotspot_qr_error">Could not retrieve active Wi-Fi hotspot credentials. Please ensure your hotspot is turned on and Location is enabled.</string>
     <string name="carplay_box_title">CarPlay box (experimental)</string>
-    <string name="carplay_box_plug_phone">Plug your iPhone into the CarPlay box</string>
+    <string name="carplay_box_name_title">Dongle Bluetooth name</string>
+    <string name="carplay_box_name_message">The name your phone shows for the dongle. Up to 15 letters, numbers, spaces or hyphens. Save, connect the dongle once, then unplug it and plug it in again. Leave it empty to keep the name the dongle has.</string>
+    <string name="carplay_box_name_invalid">Use up to 15 letters, numbers, spaces or hyphens.</string>
+    <string name="carplay_box_plug_phone">Waiting for your phone</string>
     <string name="carplay_box_bt_name">Or pair your phone over Bluetooth with %1$s</string>
     <string name="carplay_box_description">Opens a plugged-in CarPlay box. Keep this app open. Untested with an iPhone.</string>
     <string name="carplay_native_header">Native CarPlay (experimental)</string>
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
index b286e71..978ad8b 100644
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
@@ -102,6 +105,72 @@ class AudioDecoderBoxSinkTest {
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
     @Test
     fun disabledAudioSinkNeverRequestsFocusOrOpensSession() {
         val context = RuntimeEnvironment.getApplication()
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxAndroidAutoTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxAndroidAutoTest.kt
new file mode 100644
index 0000000..d74fe21
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxAndroidAutoTest.kt
@@ -0,0 +1,112 @@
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
+}
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManagerTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManagerTest.kt
index cf9fce5..b46c963 100644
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
@@ -92,6 +94,9 @@ class CarPlayBoxManagerTest {
     private var savedLogger: AppLog.Logger? = null
     @Volatile private var now = 1_000L
     private var aaLive = false
+    private var offersAndroidAuto = false
+    private var pickedName = ""
+    private var tick = 3_600_000L
     private lateinit var video: FakeVideo
     private lateinit var audio: FakeAudio
     private lateinit var mic: FakeMic
@@ -114,13 +119,15 @@ class CarPlayBoxManagerTest {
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
+    )
+
     @After
     fun tearDown() {
         manager.stop("test over")
@@ -457,4 +464,127 @@ class CarPlayBoxManagerTest {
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
