package com.remotion.remotion_app

import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity is required by local_auth (BiometricPrompt).
class MainActivity : FlutterFragmentActivity() {
    private val permissionChannel = "remotion/permissions"
    private val localNetworkPermission = "android.permission.ACCESS_LOCAL_NETWORK"
    private val localNetworkRequestCode = 47800
    private var pendingLocalNetworkResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, permissionChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ensureLocalNetwork" -> ensureLocalNetwork(result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun ensureLocalNetwork(result: MethodChannel.Result) {
        // ACCESS_LOCAL_NETWORK is a runtime permission on Android 16+/17.
        if (Build.VERSION.SDK_INT < 36) {
            result.success(true)
            return
        }
        if (checkSelfPermission(localNetworkPermission) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        if (pendingLocalNetworkResult != null) {
            result.error("busy", "Permission request already in progress", null)
            return
        }
        pendingLocalNetworkResult = result
        requestPermissions(arrayOf(localNetworkPermission), localNetworkRequestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == localNetworkRequestCode) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingLocalNetworkResult?.success(granted)
            pendingLocalNetworkResult = null
        }
    }
}
