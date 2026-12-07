package com.alkawlani.yellow_flash

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.alkawlani.yellow_flash/network"
    private var localHotspotReservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "startLocalHotspot" -> {
                    startLocalHotspot(result)
                }
                "stopLocalHotspot" -> {
                    stopLocalHotspot()
                    result.success(true)
                }
                "connectToWifi" -> {
                    val ssid = call.argument<String>("ssid") ?: ""
                    val password = call.argument<String>("password") ?: ""
                    connectToWifi(ssid, password, result)
                }
                "disconnectWifi" -> {
                    disconnectWifi()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startLocalHotspot(result: MethodChannel.Result) {
        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                localHotspotReservation?.close()
                wifiManager.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation?) {
                        super.onStarted(reservation)
                        localHotspotReservation = reservation
                        val config = reservation?.wifiConfiguration
                        val ssid = config?.SSID ?: ""
                        val password = config?.preSharedKey ?: ""
                        val response = mapOf(
                            "ssid" to ssid,
                            "password" to password,
                            "ip" to "192.168.43.1"
                        )
                        result.success(response)
                    }

                    override fun onStopped() {
                        super.onStopped()
                        localHotspotReservation = null
                    }

                    override fun onFailed(reason: Int) {
                        super.onFailed(reason)
                        result.error("HOTSPOT_FAILED", "فشل إنشاء نقطة الاتصال: $reason", null)
                    }
                }, Handler(Looper.getMainLooper()))
            } catch (e: SecurityException) {
                result.error("PERMISSION_DENIED", "يرجى منح صلاحيات الموقع والواي فاي", e.message)
            } catch (e: Exception) {
                result.error("ERROR", e.message, null)
            }
        } else {
            result.error("UNSUPPORTED", "يتطلب أندرويد 8.0 أو أحدث", null)
        }
    }

    private fun stopLocalHotspot() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            localHotspotReservation?.close()
            localHotspotReservation = null
        }
    }

    private fun connectToWifi(ssid: String, password: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // أندرويد 10 وما فوق
            val specifier = WifiNetworkSpecifier.Builder()
                .setSsid(ssid)
                .setWpa2Passphrase(password)
                .build()

            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specifier)
                .build()

            val connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            networkCallback?.let {
                try { connectivityManager.unregisterNetworkCallback(it) } catch (_: Exception) {}
            }

            var isReplied = false
            networkCallback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    super.onAvailable(network)
                    connectivityManager.bindProcessToNetwork(network)
                    if (!isReplied) {
                        isReplied = true
                        Handler(Looper.getMainLooper()).post { result.success(true) }
                    }
                }

                override fun onUnavailable() {
                    super.onUnavailable()
                    if (!isReplied) {
                        isReplied = true
                        Handler(Looper.getMainLooper()).post {
                            result.error("UNAVAILABLE", "تعذر الاتصال بنقطة الوميض الأصفر", null)
                        }
                    }
                }
            }
            connectivityManager.requestNetwork(request, networkCallback!!)
        } else {
            // أندرويد 8 و 9 (API 26 - 28)
            try {
                val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                if (!wifiManager.isWifiEnabled) {
                    wifiManager.isWifiEnabled = true
                }
                val wifiConfig = WifiConfiguration().apply {
                    SSID = String.format("\"%s\"", ssid)
                    preSharedKey = String.format("\"%s\"", password)
                }
                val netId = wifiManager.addNetwork(wifiConfig)
                if (netId != -1) {
                    wifiManager.disconnect()
                    wifiManager.enableNetwork(netId, true)
                    wifiManager.reconnect()
                    Handler(Looper.getMainLooper()).postDelayed({
                        result.success(true)
                    }, 2500)
                } else {
                    result.error("ADD_NET_FAILED", "فشل إضافة الشبكة على أندرويد 8/9", null)
                }
            } catch (e: Exception) {
                result.error("WIFI_ERROR", e.message, null)
            }
        }
    }

    private fun disconnectWifi() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            connectivityManager.bindProcessToNetwork(null)
            networkCallback?.let {
                try { connectivityManager.unregisterNetworkCallback(it) } catch (_: Exception) {}
            }
        }
    }
}