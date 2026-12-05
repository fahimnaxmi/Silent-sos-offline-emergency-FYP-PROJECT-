import 'package:telephony/telephony.dart';

class SOSService {
  // Initialize the Telephony instance
  static final Telephony telephony = Telephony.instance;

  // Main function to execute the background SMS
  static Future<void> sendSilentSMS(String targetNumber, String gpsLink) async {

    // 1. Request SMS permissions from the user
    bool? permissionsGranted = await telephony.requestPhoneAndSmsPermissions;

    if (permissionsGranted != null && permissionsGranted) {

      // 2. Construct the emergency message
      String sosMessage = "URGENT SOS! I am in danger. My location: $gpsLink";

      try {
        // 3. Execute direct SMS sending via Telephony API
        await telephony.sendSms(
          to: targetNumber,
          message: sosMessage,
          isMultipart: true, // Essential to prevent splitting of long GPS URLs
        );

        print("SUCCESS: Silent SOS message has been sent to $targetNumber in the background.");

      } catch (e) {
        print("ERROR: Failed to send SOS message. Details: $e");
      }

    } else {
      print("PERMISSION DENIED: The user did not grant SMS permissions.");
    }
  }
}
