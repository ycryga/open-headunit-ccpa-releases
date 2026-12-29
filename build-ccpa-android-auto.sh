#!/usr/bin/env bash
# Builds Open Headunit with wireless Android Auto support for the Carlinkit CPC200-CCPA.
# Source: https://github.com/andreknieriem/open-headunit (AGPL-3.0), commit de3f35f47fa2202ce1ba0f5e7374caa65622f8ce
set -euo pipefail
SHA=de3f35f47fa2202ce1ba0f5e7374caa65622f8ce
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
DIR="${1:-$PWD/open-headunit-ccpa}"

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
./gradlew :app:assembleGithubDebug --no-daemon
echo
echo "Done. Copy this file to the head unit:"
find "$PWD/app/build/outputs/apk/github/debug" -name '*.apk'
exit 0
__PATCH__
diff --git a/app/src/main/java/com/andrerinas/openheadunit/aap/AapService.kt b/app/src/main/java/com/andrerinas/openheadunit/aap/AapService.kt
index 4f1005f..fb8ff54 100644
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
