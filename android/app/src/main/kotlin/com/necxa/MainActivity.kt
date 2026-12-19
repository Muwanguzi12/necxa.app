package com.necxa

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.os.BatteryManager
import android.os.Build
import android.os.Debug
import android.os.PowerManager
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.view.WindowManager
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.video.LocalVideoTrack
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.Signature
import java.util.Base64
import java.math.BigInteger

class MainActivity : FlutterFragmentActivity() {
  private val channelName = "com.necxa/liveness_keystore"
  private val faceEffectChannelName = "com.necxa/live_beauty"
  private val keepScreenOnChannelName = "com.necxa/keep_screen_on"
  private val deviceHealthChannelName = "com.necxa/device_health"
  private val securityChannelName = "com.necxa/security"
  private val alias = "necxa_liveness_p256"
  private val b64 = Base64.getUrlEncoder().withoutPadding()
  private val processors = mutableMapOf<String, FaceBeautyFrameProcessor>()

  override fun configureFlutterEngine(engine: FlutterEngine) {
    super.configureFlutterEngine(engine)
    MethodChannel(engine.dartExecutor.binaryMessenger, securityChannelName).setMethodCallHandler { call, result ->
      when (call.method) {
        "setPrivacyScreen" -> {
          val enabled = call.argument<Boolean>("enabled") ?: false
          runOnUiThread {
            if (enabled) {
              window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            } else {
              window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
          }
          result.success(enabled)
        }
        "getSecurityPosture" -> {
          val isDebuggable = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
          val isDebuggerConnected = Debug.isDebuggerConnected() || Debug.waitingForDebugger()
          val isTestKeysBuild = Build.TAGS?.contains("test-keys") == true
          result.success(
            mapOf(
              "isDebuggable" to isDebuggable,
              "isDebuggerConnected" to isDebuggerConnected,
              "isTestKeysBuild" to isTestKeysBuild,
            ),
          )
        }
        else -> result.notImplemented()
      }
    }
    MethodChannel(engine.dartExecutor.binaryMessenger, deviceHealthChannelName).setMethodCallHandler { call, result ->
      when (call.method) {
        "getBatteryStatus" -> {
          try {
            result.success(readDeviceHealthSnapshot())
          } catch (error: Exception) {
            result.error("DEVICE_HEALTH_ERROR", error.message, null)
          }
        }
        else -> result.notImplemented()
      }
    }
    MethodChannel(engine.dartExecutor.binaryMessenger, keepScreenOnChannelName).setMethodCallHandler { call, result ->
      when (call.method) {
        "setKeepScreenOn" -> {
          val enabled = call.argument<Boolean>("enabled") ?: false
          runOnUiThread {
            if (enabled) {
              window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
              window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
          }
          result.success(enabled)
        }
        else -> result.notImplemented()
      }
    }
    MethodChannel(engine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
      try {
        when (call.method) {
          "getKeyInfo" -> result.success(keyInfo())
          "sign" -> result.success(sign(call.argument<String>("payload") ?: ""))
          else -> result.notImplemented()
        }
      } catch (error: Exception) {
        result.error("KEYSTORE_ERROR", error.message, null)
      }
    }
    MethodChannel(engine.dartExecutor.binaryMessenger, faceEffectChannelName).setMethodCallHandler { call, result ->
      val trackId = call.argument<String>("trackId")
      when (call.method) {
        "getStats" -> {
          val processor = trackId?.let(processors::get)
          if (processor == null) result.error("not_attached", "Effect is not attached", null)
          else result.success(processor.performanceStats())
        }
        "attach" -> {
          if (trackId == null) {
            result.error("missing_track", "Camera track is unavailable", null)
            return@setMethodCallHandler
          }
          val track = FlutterWebRTCPlugin.sharedSingleton?.getLocalTrack(trackId)
          if (track !is LocalVideoTrack) {
            result.error("track_unavailable", "Live camera track is unavailable", null)
            return@setMethodCallHandler
          }
          val old = processors.remove(trackId)
          if (old != null) {
            track.removeProcessor(old)
            old.close()
          }
          val processor = FaceBeautyFrameProcessor()
          processor.intensity = (call.argument<Double>("intensity") ?: 0.35).toFloat()
          processor.mirrorLeft = call.argument<Boolean>("mirrorLeft")
          processor.smoothing = (call.argument<Double>("smoothing") ?: 0.0).toFloat()
          processor.brightness = (call.argument<Double>("brightness") ?: 0.0).toFloat()
          processor.contrast = (call.argument<Double>("contrast") ?: 1.0).toFloat()
          processor.saturation = (call.argument<Double>("saturation") ?: 1.0).toFloat()
          processor.hue = (call.argument<Double>("hue") ?: 0.0).toFloat()
          processor.warmth = (call.argument<Double>("warmth") ?: 0.0).toFloat()
          processor.makeupGender = (call.argument<Int>("makeupGender") ?: 0)
          processor.makeupStyle = (call.argument<Int>("makeupStyle") ?: 0)
          processor.makeupIntensity = (call.argument<Double>("makeupIntensity") ?: 0.0).toFloat()
          processors[trackId] = processor
          track.addProcessor(processor)
          result.success(true)
        }
        "setIntensity" -> {
          val processor = trackId?.let(processors::get)
          if (processor == null) result.error("not_attached", "Effect is not attached", null)
          else {
            processor.intensity = (call.argument<Double>("intensity") ?: 0.35).toFloat()
            if (call.hasArgument("mirrorLeft")) {
              processor.mirrorLeft = call.argument<Boolean>("mirrorLeft")
            }
            result.success(true)
          }
        }
        "setEffects" -> {
          val processor = trackId?.let(processors::get)
          if (processor == null) result.error("not_attached", "Effect is not attached", null)
          else {
            processor.intensity = (call.argument<Double>("symmetry") ?: 0.0).toFloat()
            processor.smoothing = (call.argument<Double>("smoothing") ?: 0.0).toFloat()
            processor.brightness = (call.argument<Double>("brightness") ?: 0.0).toFloat()
            processor.contrast = (call.argument<Double>("contrast") ?: 1.0).toFloat()
            processor.saturation = (call.argument<Double>("saturation") ?: 1.0).toFloat()
            processor.hue = (call.argument<Double>("hue") ?: 0.0).toFloat()
            processor.warmth = (call.argument<Double>("warmth") ?: 0.0).toFloat()
            processor.makeupGender = (call.argument<Int>("makeupGender") ?: 0)
            processor.makeupStyle = (call.argument<Int>("makeupStyle") ?: 0)
            processor.makeupIntensity = (call.argument<Double>("makeupIntensity") ?: 0.0).toFloat()
            if (call.hasArgument("mirrorLeft")) {
              processor.mirrorLeft = call.argument<Boolean>("mirrorLeft")
            }
            result.success(true)
          }
        }
        "detach" -> {
          val processor = trackId?.let(processors::remove)
          val track = if (trackId == null) null else FlutterWebRTCPlugin.sharedSingleton?.getLocalTrack(trackId)
          if (processor != null && track is LocalVideoTrack) track.removeProcessor(processor)
          processor?.close()
          result.success(true)
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun keyStore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").also { it.load(null) }
  private fun ensureKey() {
    if (keyStore().containsAlias(alias)) return
    val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore")
    generator.initialize(KeyGenParameterSpec.Builder(
      alias, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY
    ).setAlgorithmParameterSpec(java.security.spec.ECGenParameterSpec("secp256r1"))
      .setDigests(KeyProperties.DIGEST_SHA256)
      .setAttestationChallenge("necxa-sp2-liveness".toByteArray())
      .build())
    generator.generateKeyPair()
  }
  private fun keyInfo(): Map<String, Any> {
    ensureKey()
    val entry = keyStore().getEntry(alias, null) as KeyStore.PrivateKeyEntry
    val point = (entry.certificate.publicKey as java.security.interfaces.ECPublicKey).w
    fun coordinate(value: BigInteger) = b64.encode(value.toByteArray().let { bytes ->
      if (bytes.size == 32) bytes else if (bytes.size > 32) bytes.copyOfRange(bytes.size - 32, bytes.size) else ByteArray(32 - bytes.size) { 0 } + bytes
    }).toString()
    val certificates = (entry.certificateChain ?: arrayOf(entry.certificate)).map { b64.encode(it.encoded).toString() }
    return mapOf("keyId" to alias, "publicKeyJwk" to mapOf("kty" to "EC", "crv" to "P-256", "x" to coordinate(point.affineX), "y" to coordinate(point.affineY)), "attestationCertificates" to certificates)
  }
  private fun sign(payload: String): String {
    ensureKey()
    val signature = Signature.getInstance("SHA256withECDSA")
    signature.initSign((keyStore().getEntry(alias, null) as KeyStore.PrivateKeyEntry).privateKey)
    signature.update(Base64.getUrlDecoder().decode(payload))
    val der = signature.sign()
    // WebCrypto verifies the IEEE-P1363 (r || s) form, while Android's
    // Signature API returns ASN.1 DER.
    var offset = 2
    if (der[offset].toInt() and 0x80 != 0) offset += (der[offset].toInt() and 0x7f) + 1
    val rLength = der[offset + 1].toInt()
    val r = der.copyOfRange(offset + 2, offset + 2 + rLength)
    offset += rLength + 2
    val sLength = der[offset + 1].toInt()
    val s = der.copyOfRange(offset + 2, offset + 2 + sLength)
    fun pad(value: ByteArray) = ByteArray(32).also { out ->
      val source = if (value.size > 32) value.copyOfRange(value.size - 32, value.size) else value
      source.copyInto(out, 32 - source.size)
    }
    return b64.encode(pad(r) + pad(s)).toString()
  }

  private fun readDeviceHealthSnapshot(): Map<String, Any?> {
    val intent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    val levelRaw = intent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
    val scaleRaw = intent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
    val level = if (levelRaw >= 0 && scaleRaw > 0) ((levelRaw * 100) / scaleRaw) else null
    val status = intent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
    val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
      status == BatteryManager.BATTERY_STATUS_FULL
    val tempTenths = intent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE) ?: Int.MIN_VALUE
    val temperatureC = if (tempTenths != Int.MIN_VALUE && tempTenths > -500) tempTenths / 10.0 else null

    val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
    val isPowerSaveMode = powerManager?.isPowerSaveMode == true
    val thermalStatus = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      powerManager?.currentThermalStatus ?: 0
    } else {
      0
    }

    return mapOf(
      "level" to level,
      "isCharging" to isCharging,
      "temperatureC" to temperatureC,
      "isPowerSaveMode" to isPowerSaveMode,
      "thermalStatus" to thermalStatus,
    )
  }

  override fun onDestroy() {
    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    processors.values.forEach(FaceBeautyFrameProcessor::close)
    processors.clear()
    super.onDestroy()
  }
}
