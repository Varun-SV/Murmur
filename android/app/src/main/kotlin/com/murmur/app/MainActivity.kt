package com.murmur.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var permissionResult: MethodChannel.Result? = null
    private lateinit var audio: AudioCaptureChannel
    private lateinit var models: ModelChannel
    private lateinit var plans: PlanChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audio = AudioCaptureChannel(this)
        audio.register(flutterEngine)
        models = ModelChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        plans = PlanChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    fun startListening(result: MethodChannel.Result) {
        if (models.downloading) {
            result.error("BUSY", "Finish downloading before listening.", null)
            return
        }
        if (permissionResult != null) {
            result.error("BUSY", "Waiting for permission.", null)
            return
        }
        val permissions = mutableListOf(Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT >= 33) permissions.add(Manifest.permission.POST_NOTIFICATIONS)
        val missing = permissions.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty()) {
            audio.start(result)
        } else {
            permissionResult = result
            requestPermissions(missing.toTypedArray(), 81)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 82) plans.onPermission()
        if (requestCode != 81) return
        val result = permissionResult ?: return
        permissionResult = null
        if (grantResults.isEmpty() || grantResults.any { it != PackageManager.PERMISSION_GRANTED }) {
            result.error("DENIED", "Allow microphone and notifications in Android settings to start listening.", null)
        } else {
            audio.start(result)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == ModelChannel.PICK_MODEL) {
            models.onPicked(if (resultCode == RESULT_OK) data?.data else null)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        permissionResult = null
        audio.detach()
        models.detach()
        plans.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
