package com.example.silent_sos_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.location.LocationManager
import android.provider.Telephony
import android.telephony.SmsManager
import android.util.Log

class NativeSmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Telephony.Sms.Intents.SMS_RECEIVED_ACTION) {
            val messages = Telephony.Sms.Intents.getMessagesFromIntent(intent)
            if (messages.isEmpty()) return

            val messageBody = messages[0].messageBody ?: ""
            val sender = messages[0].originatingAddress ?: return

            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val keyword = prefs.getString("flutter.remote_keyword", "UPDATE REPORT 00") ?: "UPDATE REPORT 00"

            if (messageBody.uppercase().contains(keyword.uppercase())) {
                replyWithLocation(context, sender)
            }
        }
    }

    private fun replyWithLocation(context: Context, sender: String) {
        val locationManager = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        var lat = ""
        var lng = ""

        try {
            val isGpsEnabled = locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER)
            val isNetworkEnabled = locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)

            var location = if (isGpsEnabled) locationManager.getLastKnownLocation(LocationManager.GPS_PROVIDER) else null
            if (location == null && isNetworkEnabled) {
                location = locationManager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
            }

            if (location != null) {
                lat = String.format("%.6f", location.latitude)
                lng = String.format("%.6f", location.longitude)
            }
        } catch (e: SecurityException) {
            Log.e("NativeSms", "Missing location permissions")
        }

        val smsManager = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
            context.getSystemService(SmsManager::class.java)
        } else {
            @Suppress("DEPRECATION")
            SmsManager.getDefault()
        }

        val finalMsg = if (lat.isNotEmpty() && lng.isNotEmpty()) {
            "SILENT SOS: Target located.\n\n$lat, $lng"
        } else {
            "SILENT SOS: Target located.\nGPS unavailable."
        }

        try {
            smsManager?.sendTextMessage(sender, null, finalMsg, null, null)
        } catch (e: Exception) {
            Log.e("NativeSms", "Failed to send SMS")
        }
    }
}
