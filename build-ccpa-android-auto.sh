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
index 68a31d6..a5d0549 100644
--- a/app/build.gradle.kts
+++ b/app/build.gradle.kts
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
index 1fd5a00..4f25cf9 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/aap/AapService.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/aap/AapService.kt
@@ -250,6 +250,7 @@ class AapService : Service() {
                     preset = com.andrerinas.openheadunit.utils.CarPlayScreenSize.preset(this@AapService, app.settings),
                 )
             },
+            androidAuto = { app.settings.showsAndroidAuto() },
         ).also {
             watchCarModeSource(it.state)
             watchCarPlayBoxRaises(it)
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt
index e93b834..7030955 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxLinkSession.kt
@@ -10,7 +10,15 @@ object CarPlayBoxLinkSession {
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
 
     const val BOX_CMD_REQUEST_HOST_UI = 3
     const val BOX_CMD_LINK_UP = 4
@@ -43,6 +51,14 @@ object CarPlayBoxLinkSession {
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
@@ -50,6 +66,8 @@ object CarPlayBoxLinkSession {
         object Tick : Event()
         object OpenEchoed : Event()
         data class VersionSeen(val version: String) : Event()
+        /** Comes right before [PhoneConnected]. */
+        data class PhoneKind(val androidAuto: Boolean) : Event()
         object PhoneConnected : Event()
         object PhoneGone : Event()
         object FrameSeen : Event()
@@ -66,6 +84,9 @@ object CarPlayBoxLinkSession {
         object SendInit : Action()
         object SendOpen : Action()
         object SendKeyframeRequest : Action()
+        /** SendFile for the Android work mode, then Command 1000. */
+        object SendAndroidAutoSetup : Action()
+        object SendWifiConnect : Action()
         object MicOn : Action()
         object MicOff : Action()
         object RequestHostUi : Action()
@@ -112,18 +133,27 @@ object CarPlayBoxLinkSession {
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
@@ -133,6 +163,8 @@ object CarPlayBoxLinkSession {
                     raiseOnPhone = false,
                     micHeld = false,
                     raisedAt = if (state.raiseOnPhone) nowMs else state.raisedAt,
+                    androidAutoSetupAt = NEVER,
+                    wifiConnectAt = NEVER,
                 ),
                 listOfNotNull(
                     Action.Log("phone connected"),
@@ -144,7 +176,10 @@ object CarPlayBoxLinkSession {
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
@@ -182,12 +217,24 @@ object CarPlayBoxLinkSession {
             actions.add(Action.SendOpen)
             next = next.copy(nextOpenAt = nowMs + OPEN_RETRY_MS)
         }
+        if (next.androidAutoSetupAt != NEVER && nowMs >= next.androidAutoSetupAt) {
+            actions.add(Action.SendAndroidAutoSetup)
+            next = androidAutoSent(next, nowMs)
+        }
+        if (next.wifiConnectAt != NEVER && nowMs >= next.wifiConnectAt) {
+            actions.add(Action.SendWifiConnect)
+            next = next.copy(wifiConnectAt = NEVER)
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
index 668c10a..55e565e 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManager.kt
@@ -33,6 +33,8 @@ class CarPlayBoxManager(
     private val densityDpi: () -> Int,
     private val clock: () -> Long = { SystemClock.elapsedRealtime() },
     private val tickMs: Long = 250L,
+    /** Whether the user's platform includes Android Auto. Read at each start. */
+    private val androidAuto: () -> Boolean = { false },
 ) : CommManager.BoxKeyTarget {
 
     private val lifecycleLock = Any()
@@ -42,6 +44,7 @@ class CarPlayBoxManager(
     @Volatile private var connection: ProjectionConnection? = null
     @Volatile private var live = false
     private var tickJob: Job? = null
+    @Volatile private var offersAndroidAuto = false
     private var linkState = CarPlayBoxLinkSession.State()
     private var decoder = CarPlayBoxFrameCodec.Decoder()
     private val commandCounts = HashMap<Int, Int>()
@@ -88,7 +91,10 @@ class CarPlayBoxManager(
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
@@ -232,7 +238,17 @@ class CarPlayBoxManager(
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
@@ -304,7 +320,13 @@ class CarPlayBoxManager(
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
@@ -316,6 +338,15 @@ class CarPlayBoxManager(
                 AppLog.i("CarPlayBox: keyframe requested ($keyframeReason)")
                 send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_KEYFRAME))
             }
+            Action.SendAndroidAutoSetup -> {
+                AppLog.i("CarPlayBox: Android Auto mode on")
+                send(CarPlayBoxMessages.sendFileInt(CarPlayBoxMessages.FILE_ANDROID_WORK_MODE, 1))
+                send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_WIFI_ENABLE))
+            }
+            Action.SendWifiConnect -> {
+                AppLog.i("CarPlayBox: asking the box to look for the phone")
+                send(CarPlayBoxMessages.command(CarPlayBoxMessages.CMD_WIFI_CONNECT))
+            }
             Action.MicOn -> if (!micOn) {
                 micOn = true
                 AppLog.i("CarPlayBox: microphone on")
diff --git a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt
index ba96b04..6adaa33 100644
--- a/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt
+++ b/app/src/main/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxMessages.kt
@@ -27,6 +27,16 @@ object CarPlayBoxMessages {
     /** Audio over USB. Command 22 stays unsent: with it AutoKit's reader drops every audio frame. */
     const val CMD_AUDIO_OVER_USB = 23
 
+    /** Turns the box's Wi-Fi on, then asks it to look for the last phone it knew. */
+    const val CMD_WIFI_ENABLE = 1000
+    const val CMD_WIFI_CONNECT = 1002
+
+    /** Written as 1, the box offers Android Auto. It falls back to 0 when the box leaves the bus. */
+    const val FILE_ANDROID_WORK_MODE = "/etc/android_work_mode"
+
+    const val PHONE_TYPE_CARPLAY = 3
+    const val PHONE_TYPE_ANDROID_AUTO = 5
+
     const val AUDIO_TYPE_MIC = 3
     const val DECODE_TYPE_MIC = 5
     const val PHONE_WORK_MODE_CARPLAY = 2
@@ -49,6 +59,30 @@ object CarPlayBoxMessages {
             """{"screenPhysicalW":$widthMm,"screenPhysicalH":$heightMm}""".toByteArray(Charsets.UTF_8),
         )
 
+    /** [boxSettingsPhysicalSize] plus the picture size the box asks an Android Auto phone for. */
+    fun boxSettingsWithAndroidAuto(widthMm: Int, heightMm: Int, aaWidth: Int, aaHeight: Int): ByteArray =
+        CarPlayBoxFrameCodec.encode(
+            TYPE_BOX_SETTINGS,
+            ("""{"screenPhysicalW":$widthMm,"screenPhysicalH":$heightMm,""" +
+                """"androidAutoSizeW":$aaWidth,"androidAutoSizeH":$aaHeight}""").toByteArray(Charsets.UTF_8),
+        )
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
diff --git a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxAndroidAutoTest.kt b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxAndroidAutoTest.kt
new file mode 100644
index 0000000..80ac1eb
--- /dev/null
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxAndroidAutoTest.kt
@@ -0,0 +1,92 @@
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
index cf9fce5..da15e69 100644
--- a/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManagerTest.kt
+++ b/app/src/test/java/com/andrerinas/openheadunit/connection/carplaybox/CarPlayBoxManagerTest.kt
@@ -92,6 +92,8 @@ class CarPlayBoxManagerTest {
     private var savedLogger: AppLog.Logger? = null
     @Volatile private var now = 1_000L
     private var aaLive = false
+    private var offersAndroidAuto = false
+    private var tick = 3_600_000L
     private lateinit var video: FakeVideo
     private lateinit var audio: FakeAudio
     private lateinit var mic: FakeMic
@@ -114,13 +116,15 @@ class CarPlayBoxManagerTest {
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
+        clock = { now }, tickMs = tick, androidAuto = { offersAndroidAuto },
+    )
+
     @After
     fun tearDown() {
         manager.stop("test over")
@@ -457,4 +461,37 @@ class CarPlayBoxManagerTest {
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
+        assertTrue(json.endsWith("\"androidAutoSizeW\":800,\"androidAutoSizeH\":480}"))
+        assertTrue(fileWrites(box).none { it.contains("android_work_mode") })
+        box.push(CarPlayBoxFrameCodec.encode(0x01))
+        waitFor("wifi on") { 1000 in box.commands() }
+        val mode = box.written.single { String(it, Charsets.ISO_8859_1).contains("/etc/android_work_mode") }
+        assertEquals(1, ByteBuffer.wrap(mode).order(ByteOrder.LITTLE_ENDIAN).getInt(mode.size - 4))
+        assertFalse(1002 in box.commands())
+        now += 1000
+        waitFor("wifi connect") { 1002 in box.commands() }
+        box.push(CarPlayBoxFrameCodec.encode(0x02, le(8).putInt(5).putInt(1).array()))
+        waitFor("phone") { logs.any { it.contains("phone is Android Auto") } }
+    }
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
