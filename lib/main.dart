import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:geolocator/geolocator.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:telephony/telephony.dart';
import 'package:battery_plus/battery_plus.dart';
import 'database_helper.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SilentSosApp());
}

class SilentSosApp extends StatelessWidget {
  const SilentSosApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        primaryColor: Colors.orange,
        scaffoldBackgroundColor: Colors.black,
      ),
      home: const CalculatorScreen(),
    );
  }
}

class CalculatorScreen extends StatefulWidget {
  const CalculatorScreen({super.key});
  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> with WidgetsBindingObserver {
  String _displayValue = "0";
  final _audioRecorder = AudioRecorder();
  int _savedDuration = 15;
  final Battery _battery = Battery();
  StreamSubscription<BatteryState>? _batterySubscription;
  bool _hasTriggeredBatterySOS = false;
  int _smsCount = 0;
  bool _isFakePowerOff = false;
  bool _showShutdownAnimation = true;

  Timer? _deadMansTimer;
  int _deadMansSecondsLeft = 60;
  bool _isDeadMansActive = false;
  int _dmsDurationSetting = 60;
  int _dmsTargetIndex = 0;

  final FocusNode _focusNode = FocusNode();

  static const _widgetChannel = MethodChannel('com.silentsos.app/widget');
  int _widgetTapCount = 0;
  Timer? _widgetTapTimer;

  Position? _lastValidPosition;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _requestPermissionsFirst();
    _checkFirstTimeUser();
    _loadSettings();
    _initBatteryListener();
    _focusNode.requestFocus();
    _initSmsListener();
    _initWidgetListener();
  }

  void _initWidgetListener() {
    _widgetChannel.setMethodCallHandler((call) async {
      if (call.method == 'widgetTapped') {
        _widgetTapCount++;
        _widgetTapTimer?.cancel();
        if (_widgetTapCount >= 3) {
          _widgetTapCount = 0;
          _triggerSOSToSpecificContact(0, isDuress: false);
        } else {
          _widgetTapTimer = Timer(const Duration(seconds: 2), () {
            _widgetTapCount = 0;
          });
        }
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _batterySubscription?.cancel();
    _deadMansTimer?.cancel();
    _audioRecorder.dispose();
    _focusNode.dispose();
    _widgetTapTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _focusNode.requestFocus();
      _widgetTapCount = 0;
    }
  }

  void _initSmsListener() {
  }

  Future<void> _requestPermissionsFirst() async {
    await [
      Permission.sms,
      Permission.location,
      Permission.microphone,
    ].request();
    if (await Permission.location.isGranted) {
      await Permission.locationAlways.request();
    }
  }

  void _initBatteryListener() {
    _batterySubscription = _battery.onBatteryStateChanged.listen((BatteryState state) async {
      final level = await _battery.batteryLevel;
      if (level <= 2 && !_hasTriggeredBatterySOS) {
        _hasTriggeredBatterySOS = true;
        _triggerSOSToSpecificContact(0, isDuress: false);
      } else if (level > 5) {
        _hasTriggeredBatterySOS = false;
      }
    });
  }

  String _evaluateExpression(String expr) {
    try {
      final RegExp regExp = RegExp(r'^(\d+(?:\.\d+)?)([\+\-\x\/])(\d+(?:\.\d+)?)$');
      final match = regExp.firstMatch(expr);
      if (match != null) {
        double num1 = double.parse(match.group(1)!);
        String op = match.group(2)!;
        double num2 = double.parse(match.group(3)!);
        double result = 0;
        switch (op) {
          case '+': result = num1 + num2; break;
          case '-': result = num1 - num2; break;
          case 'x': result = num1 * num2; break;
          case '/':
            if (num2 == 0) return "Error";
            result = num1 / num2;
            break;
        }
        if (result % 1 == 0) return result.toInt().toString();
        return result.toStringAsFixed(2);
      }
    } catch (_) {}
    return "Error";
  }

  void _startDeadMansSwitch(int targetContactIndex) async {
    _deadMansTimer?.cancel();
    setState(() {
      _dmsTargetIndex = targetContactIndex;
      _deadMansSecondsLeft = _dmsDurationSetting;
      _isDeadMansActive = true;
    });

    try {
      if (await Permission.microphone.isGranted) {
        if (await _audioRecorder.isRecording()) await _audioRecorder.stop();
        Directory directory = await getApplicationDocumentsDirectory();
        String path = "${directory.path}/DMS_${DateTime.now().millisecondsSinceEpoch}.m4a";
        await _audioRecorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000), path: path);
      }
    } catch (_) {}

    String targetName = targetContactIndex == 0 ? "ALL CONTACTS" : "CONTACT #$targetContactIndex";
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text("Safety Timer Activated for $targetName. Recording..."),
      backgroundColor: Colors.blue,
      duration: const Duration(seconds: 3),
    ));

    _deadMansTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (_deadMansSecondsLeft > 0) {
        setState(() { _deadMansSecondsLeft--; });
      } else {
        timer.cancel();
        setState(() { _isDeadMansActive = false; });
        if (await _audioRecorder.isRecording()) await _audioRecorder.stop();
        _triggerSOSToSpecificContact(_dmsTargetIndex, isDuress: false);
      }
    });
  }

  void _stopDeadMansSwitch() async {
    if (_isDeadMansActive) {
      _deadMansTimer?.cancel();
      if (await _audioRecorder.isRecording()) await _audioRecorder.stop();
      setState(() { _isDeadMansActive = false; });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Safety Timer Deactivated. Audio saved."),
        backgroundColor: Colors.green,
      ));
    }
  }

  String _formatPhoneNumber(String phone) {
    String clean = phone.replaceAll(RegExp(r'[\s\-\(\)]'), '').trim();
    if (clean.isEmpty) return '';
    if (clean.startsWith('+')) return clean;
    if (clean.startsWith('60') && clean.length >= 10) return '+$clean';
    if (clean.startsWith('0')) return '+60${clean.substring(1)}';
    return '+60$clean';
  }

  Future<Position?> _getAccUniformPosition() async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return null;
    }
    if (permission == LocationPermission.deniedForever) return null;
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return null;

    Position? bestPosition;

    try {
      bestPosition = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.best,
          timeLimit: const Duration(seconds: 10)
      );
      if (bestPosition.accuracy <= 50) return bestPosition;
    } catch (_) {}

    try {
      Position medPos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.medium,
          timeLimit: const Duration(seconds: 7)
      );
      if (bestPosition == null || medPos.accuracy < bestPosition.accuracy) {
        bestPosition = medPos;
      }
    } catch (_) {}

    if (bestPosition == null || bestPosition.accuracy > 500) {
      try {
        Position? lastPos = await Geolocator.getLastKnownPosition();
        if (lastPos != null) {
          final difference = DateTime.now().difference(lastPos.timestamp);
          if (difference.inMinutes <= 15) {
            bestPosition = lastPos;
          }
        }
      } catch (_) {}
    }

    return bestPosition;
  }

  Future<bool> _executeSilentRawSMS(List<String> phones, String message) async {
    final Telephony telephony = Telephony.instance;
    bool allSent = true;
    bool? permissionsGranted = await telephony.requestPhoneAndSmsPermissions;
    if (permissionsGranted != true) return false;
    for (String phone in phones) {
      final formattedPhone = _formatPhoneNumber(phone);
      if (formattedPhone.isEmpty) continue;
      try {
        await telephony.sendSms(to: formattedPhone, message: message, isMultipart: true);
      } catch (e) {
        allSent = false;
      }
      await Future.delayed(const Duration(seconds: 1));
    }
    return allSent;
  }

  String _buildEmergencyMessage(Position? pos, {required bool isPanic, required int currentCount}) {
    final panicPrefix = isPanic ? "PANIC MODE! " : "";
    final sequenceInfo = "(Loc $currentCount/5)";
    if (pos == null) return "${panicPrefix}Emergency! Help needed!\n$sequenceInfo\nGPS unavailable. Track my phone.";
    final lat = pos.latitude.toStringAsFixed(6);
    final lng = pos.longitude.toStringAsFixed(6);
    final acc = pos.accuracy.toStringAsFixed(0);
    return "${panicPrefix}Emergency! Help needed!\n$sequenceInfo\nAcc: ±${acc}m\n\n$lat, $lng";
  }

  void _startIntervalSOS(List<Map<String, String>> contacts, bool isPanic, bool isDuress) async {
    _smsCount = 0;
    if (contacts.isEmpty) {
      if (mounted && !isDuress) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("No contacts set."), backgroundColor: Colors.orange));
      }
      return;
    }
    if (mounted && !isDuress) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("SOS Triggered! Sending 5 times..."),
          backgroundColor: Colors.red,
          duration: Duration(seconds: 4)
      ));
    }
    for (int i = 0; i < 5; i++) {
      _smsCount = i + 1;
      await _executeSOSSequence(contacts, isPanic: isPanic);
      if (i < 4) {
        await Future.delayed(const Duration(minutes: 2));
      }
    }
    if (mounted && !isDuress) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("SOS complete."),
          backgroundColor: Colors.green
      ));
    }
  }

  Future<void> _executeSOSSequence(List<Map<String, String>> contacts, {required bool isPanic}) async {
    try {
      Position? pos = await _getAccUniformPosition();
      if (pos != null) {
        _lastValidPosition = pos;
      } else {
        pos = _lastValidPosition;
      }
      final message = _buildEmergencyMessage(pos, isPanic: isPanic, currentCount: _smsCount);
      final contactNames = contacts.map((c) => c['name']).join(', ');
      final phones = contacts.map((c) => c['phone'] ?? '').toList();
      await DatabaseHelper().insertLocationWithContact(pos?.latitude ?? 0.0, pos?.longitude ?? 0.0, DateTime.now().toString(), contactNames, isPanic ? 'PANIC' : 'NORMAL');
      await HapticFeedback.vibrate();
      await _executeSilentRawSMS(phones, message);
    } catch (_) {}
  }

  Future<void> _triggerSOSToSpecificContact(int contactIndex, {required bool isDuress}) async {
    await _loadSettings();
    if (!_isDeadMansActive) {
      await _startAudioRecording();
    }

    final prefs = await SharedPreferences.getInstance();
    List<Map<String, String>> targetContacts = [];
    bool isPanic = false;
    if (contactIndex == 0) {
      isPanic = true;
      for (int i = 1; i <= 3; i++) {
        String name = prefs.getString('contact_name_$i') ?? '';
        String phone = prefs.getString('contact_phone_$i') ?? '';
        if (phone.isNotEmpty) targetContacts.add({'name': name, 'phone': phone});
      }
    } else {
      String name = prefs.getString('contact_name_$contactIndex') ?? '';
      String phone = prefs.getString('contact_phone_$contactIndex') ?? '';
      if (phone.isNotEmpty) targetContacts.add({'name': name, 'phone': phone});
    }
    _startIntervalSOS(targetContacts, isPanic, isDuress);
  }

  Future<void> _startAudioRecording() async {
    try {
      if (!await Permission.microphone.isGranted) return;
      if (await _audioRecorder.isRecording()) await _audioRecorder.stop();
      Directory directory = await getApplicationDocumentsDirectory();
      String path = "${directory.path}/SOS_${DateTime.now().millisecondsSinceEpoch}.m4a";
      await _audioRecorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000), path: path);
      Future.delayed(Duration(seconds: _savedDuration), () async {
        if (await _audioRecorder.isRecording()) await _audioRecorder.stop();
      });
    } catch (_) {}
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _savedDuration = prefs.getInt('sos_duration') ?? 15;
        _dmsDurationSetting = prefs.getInt('dms_duration') ?? 60;
      });
    }
  }

  void _checkFirstTimeUser() async {
    final prefs = await SharedPreferences.getInstance();
    bool hideGuide = prefs.getBool('hide_guide') ?? false;
    if (!hideGuide) WidgetsBinding.instance.addPostFrameCallback((_) => _showUserGuideDialog());
  }

  void _showUserGuideDialog() async {
    final prefs = await SharedPreferences.getInstance();
    String currentKeyword = prefs.getString('remote_keyword') ?? "UPDATE REPORT 00";

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Colors.grey[900],
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
          title: const Row(children: [Icon(Icons.info_outline, color: Colors.orange), SizedBox(width: 8), Text("User Guide", style: TextStyle(color: Colors.orange, fontSize: 17))]),
          content: SingleChildScrollView(
            child: Text("SECRET CODES:\n• 111 = → Send to Contact #1\n• 222 = → Send to Contact #2\n• 0 = → PANIC MODE (All Contacts)\n• 000 = → DURESS PROTOCOL\n\n[NEW] SAFETY TIMERS:\n• 991 = → Timer for Contact #1\n• 992 = → Timer for Contact #2\n• 993 = → Timer for Contact #3\n• 999 = → Timer for PANIC MODE\n• 1234 = → Cancel Timer\n\n• 888 = → Trigger Fake Power Off Screen\n\nVAULTS:\n• + then = → Real Audio Vault\n• - then = → Real GPS Vault\n• x then = → Decoy Vault\n\n[NEW] STEALTH WIDGET:\nTap the invisible widget 3 times on home screen to trigger SOS.\n\n[NEW] REMOTE TRACKING:\nText '$currentKeyword' to this phone to silently get GPS location.", style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.5)),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await prefs.setBool('hide_guide', true);
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text("UNDERSTOOD", style: TextStyle(color: Colors.orange, fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
  }

  void _onBtnPressed(String k) {
    _focusNode.requestFocus();
    setState(() {
      if (k == "=") {
        if (_displayValue == "111") { _triggerSOSToSpecificContact(1, isDuress: false); _displayValue = "0"; }
        else if (_displayValue == "222") { _triggerSOSToSpecificContact(2, isDuress: false); _displayValue = "0"; }
        else if (_displayValue == "333") { _triggerSOSToSpecificContact(3, isDuress: false); _displayValue = "0"; }
        else if (_displayValue == "0") { _triggerSOSToSpecificContact(0, isDuress: false); _displayValue = "0"; }
        else if (_displayValue == "000") { _triggerSOSToSpecificContact(0, isDuress: true); _displayValue = "0"; }

        else if (_displayValue == "991") { _startDeadMansSwitch(1); _displayValue = "0"; }
        else if (_displayValue == "992") { _startDeadMansSwitch(2); _displayValue = "0"; }
        else if (_displayValue == "993") { _startDeadMansSwitch(3); _displayValue = "0"; }
        else if (_displayValue == "999") { _startDeadMansSwitch(0); _displayValue = "0"; }
        else if (_displayValue == "1234") { _stopDeadMansSwitch(); _displayValue = "0"; }

        else if (_displayValue == "888") {
          _isFakePowerOff = true;
          _showShutdownAnimation = true;
          _triggerSOSToSpecificContact(0, isDuress: false);
          _displayValue = "0";
          Timer(const Duration(seconds: 3), () { setState(() { _showShutdownAnimation = false; }); });
        }
        else if (_displayValue == "+") { Navigator.push(context, MaterialPageRoute(builder: (c) => const RecordingsScreen())); _displayValue = "0"; }
        else if (_displayValue == "-") { Navigator.push(context, MaterialPageRoute(builder: (c) => const GpsVaultScreen())); _displayValue = "0"; }
        else if (_displayValue == "x") { Navigator.push(context, MaterialPageRoute(builder: (c) => const DecoyVaultScreen())); _displayValue = "0"; }
        else {
          _displayValue = _evaluateExpression(_displayValue);
        }
      } else if (k == "C") {
        _displayValue = "0";
      } else {
        _displayValue = (_displayValue == "0") ? k : _displayValue + k;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget currentScreen;

    String min = (_deadMansSecondsLeft ~/ 60).toString().padLeft(2, '0');
    String sec = (_deadMansSecondsLeft % 60).toString().padLeft(2, '0');

    if (_isFakePowerOff) {
      currentScreen = Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          onLongPress: () {
            setState(() { _isFakePowerOff = false; });
          },
          child: Container(
            color: Colors.black,
            width: double.infinity,
            height: double.infinity,
            child: _showShutdownAnimation
                ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(color: Colors.white30),
                  const SizedBox(height: 16),
                  Text("Shutting down...", style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 14))
                ],
              ),
            )
                : const SizedBox(),
          ),
        ),
      );
    } else {
      currentScreen = Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.black,
          title: GestureDetector(
            onLongPress: () => Navigator.push(context, MaterialPageRoute(builder: (c) => const SettingsScreen())).then((_) => _loadSettings()),
            child: const Text("Calculator", style: TextStyle(color: Colors.white24)),
          ),
          actions: [
            if (_isDeadMansActive)
              Center(child: Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: Text(" $min:$sec", style: const TextStyle(color: Colors.red, fontSize: 18, fontWeight: FontWeight.bold)),
              )),
            IconButton(icon: const Icon(Icons.help_outline, color: Colors.orange), onPressed: () => _showUserGuideDialog())
          ],
        ),
        body: Column(
          children: [
            Expanded(child: Container(alignment: Alignment.bottomRight, padding: const EdgeInsets.all(24), child: Text(_displayValue, style: const TextStyle(fontSize: 54)))),
            _row(["7", "8", "9", "/"]),
            _row(["4", "5", "6", "x"]),
            _row(["1", "2", "3", "-"]),
            _row(["C", "0", "=", "+"]),
            const SizedBox(height: 20),
          ],
        ),
      );
    }

    return currentScreen;
  }

  Widget _row(List<String> buttons) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: buttons.map((s) => Padding(
        padding: const EdgeInsets.all(8.0),
        child: GestureDetector(
          onLongPress: () { if (s == "C") Navigator.push(context, MaterialPageRoute(builder: (c) => const FakeCallScreen())); },
          child: ElevatedButton(
            onPressed: () => _onBtnPressed(s),
            style: ElevatedButton.styleFrom(fixedSize: const Size(70, 70), shape: const CircleBorder(), backgroundColor: s == "=" ? Colors.orange : Colors.grey[900]),
            child: Text(s, style: const TextStyle(fontSize: 24, color: Colors.white)),
          ),
        ),
      )).toList(),
    );
  }
}

class SettingsScreen extends StatefulWidget { const SettingsScreen({super.key}); @override State<SettingsScreen> createState() => _SettingsScreenState(); }
class _SettingsScreenState extends State<SettingsScreen> {
  final List<TextEditingController> _nameControllers = List.generate(3, (i) => TextEditingController());
  final List<TextEditingController> _phoneControllers = List.generate(3, (i) => TextEditingController());
  final TextEditingController _keywordController = TextEditingController();
  int _dmsDuration = 60;

  @override
  void initState() { super.initState(); _loadSettings(); }

  @override
  void dispose() {
    for (var c in _nameControllers) { c.dispose(); }
    for (var c in _phoneControllers) { c.dispose(); }
    _keywordController.dispose();
    super.dispose();
  }

  void _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) setState(() {
      _dmsDuration = prefs.getInt('dms_duration') ?? 60;
      _keywordController.text = prefs.getString('remote_keyword') ?? 'UPDATE REPORT 00';
      for (int i = 0; i < 3; i++) {
        _nameControllers[i].text = prefs.getString('contact_name_${i + 1}') ?? '';
        _phoneControllers[i].text = prefs.getString('contact_phone_${i + 1}') ?? '';
      }
    });
  }

  Future<void> _saveContact(int index) async {
    final phone = _phoneControllers[index].text.trim(); final name = _nameControllers[index].text.trim();
    if (name.isEmpty || phone.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('contact_name_${index + 1}', name); await prefs.setString('contact_phone_${index + 1}', phone);
    await DatabaseHelper().insertContact(index + 1, name, phone, 0);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Contact ${index + 1} Saved!"), backgroundColor: Colors.green));
  }

  Future<void> _deleteContact(int index) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('contact_name_${index + 1}');
    await prefs.remove('contact_phone_${index + 1}');
    await DatabaseHelper().insertContact(index + 1, '', '', 0);
    setState(() {
      _nameControllers[index].clear();
      _phoneControllers[index].clear();
    });
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Contact ${index + 1} Cleared!"), backgroundColor: Colors.red));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(title: const Text("Settings"), backgroundColor: Colors.grey[900]),
        body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: Colors.grey[900],
                margin: const EdgeInsets.only(bottom: 16),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text("Remote SMS Keyword:", style: TextStyle(color: Colors.orange, fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      const Text("This keyword triggers silent GPS reply when received via SMS.", style: TextStyle(color: Colors.white54, fontSize: 12)),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _keywordController,
                        decoration: const InputDecoration(
                          labelText: "Custom Keyword",
                          hintText: "e.g., TRACK ME NOW",
                        ),
                      ),
                      const SizedBox(height: 10),
                      ElevatedButton(
                          onPressed: () async {
                            final prefs = await SharedPreferences.getInstance();
                            String kw = _keywordController.text.trim();
                            if (kw.isEmpty) kw = "UPDATE REPORT 00";
                            await prefs.setString('remote_keyword', kw);
                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Keyword Saved!"), backgroundColor: Colors.green));
                          },
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
                          child: const Text("Save Keyword", style: TextStyle(color: Colors.white))
                      )
                    ],
                  ),
                ),
              ),

              Card(
                  color: Colors.grey[900],
                  margin: const EdgeInsets.only(bottom: 24),
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text("Safety Timer Duration:", style: TextStyle(color: Colors.white, fontSize: 16)),
                            DropdownButton<int>(
                                value: _dmsDuration,
                                dropdownColor: Colors.grey[800],
                                style: const TextStyle(color: Colors.orange, fontWeight: FontWeight.bold),
                                items: const [
                                  DropdownMenuItem(value: 60, child: Text("1 Minute")),
                                  DropdownMenuItem(value: 300, child: Text("5 Minutes")),
                                  DropdownMenuItem(value: 600, child: Text("10 Minutes")),
                                  DropdownMenuItem(value: 1800, child: Text("30 Minutes")),
                                ],
                                onChanged: (val) async {
                                  if (val != null) {
                                    final prefs = await SharedPreferences.getInstance();
                                    await prefs.setInt('dms_duration', val);
                                    setState(() { _dmsDuration = val; });
                                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Timer Saved!"), backgroundColor: Colors.green));
                                  }
                                }
                            )
                          ]
                      )
                  )
              ),

              ...List.generate(3, (i) => Card(
                  color: Colors.grey[900],
                  margin: const EdgeInsets.only(bottom: 16),
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          children: [
                            TextField(controller: _nameControllers[i], decoration: InputDecoration(labelText: "Contact Name ${i + 1}")),
                            TextField(controller: _phoneControllers[i], decoration: InputDecoration(labelText: "Phone Number")),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                ElevatedButton(
                                    onPressed: () => _saveContact(i),
                                    style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                                    child: const Text("Save Contact", style: TextStyle(color: Colors.white))
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                                  onPressed: () => _deleteContact(i),
                                  tooltip: "Clear Contact",
                                )
                              ],
                            )
                          ]
                      )
                  )
              ))
            ]
        )
    );
  }
}

class GpsVaultScreen extends StatefulWidget { const GpsVaultScreen({super.key}); @override State<GpsVaultScreen> createState() => _GpsVaultScreenState(); }
class _GpsVaultScreenState extends State<GpsVaultScreen> {
  List<Map<String, dynamic>> _locations = [];
  @override void initState() { super.initState(); _fetchLocations(); }
  Future<void> _fetchLocations() async { final locs = await DatabaseHelper().getLocations(); if (mounted) setState(() => _locations = locs); }
  @override Widget build(BuildContext context) { return Scaffold(backgroundColor: Colors.black, appBar: AppBar(title: const Text("GPS Log Vault (Genuine)"), backgroundColor: Colors.grey[900]), body: ListView.builder(itemCount: _locations.length, itemBuilder: (c, i) => ListTile(title: Text("Lat: ${_locations[i]['lat']} Lng: ${_locations[i]['lng']}"), subtitle: Text("Time: ${_locations[i]['timestamp']}")))); }
}

class RecordingsScreen extends StatefulWidget {
  const RecordingsScreen({super.key});
  @override
  State<RecordingsScreen> createState() => _RecordingsScreenState();
}

class _RecordingsScreenState extends State<RecordingsScreen> {
  List<FileSystemEntity> _files = [];
  final AudioPlayer _audioPlayer = AudioPlayer();

  @override
  void initState() {
    super.initState();
    _loadFiles();
  }

  @override
  void dispose() {
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _loadFiles() async {
    Directory dir = await getApplicationDocumentsDirectory();
    if (mounted) {
      setState(() {
        _files = dir.listSync().where((item) => item.path.endsWith('.m4a')).toList()
          ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(title: const Text("Audio Vault (Genuine)"), backgroundColor: Colors.grey[900]),
        body: _files.isEmpty
            ? const Center(child: Text("No recordings found.", style: TextStyle(color: Colors.white54)))
            : ListView.builder(
            itemCount: _files.length,
            itemBuilder: (c, i) {
              File file = File(_files[i].path);
              int sizeBytes = file.existsSync() ? file.lengthSync() : 0;
              String sizeStr = (sizeBytes / 1024).toStringAsFixed(1) + " KB";

              return Card(
                color: Colors.grey[850],
                margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: ListTile(
                  leading: const Icon(Icons.play_circle_fill, color: Colors.orange, size: 36),
                  title: Text(_files[i].path.split('/').last, style: const TextStyle(color: Colors.white, fontSize: 13)),
                  subtitle: Text("Size: $sizeStr • Tap to listen", style: const TextStyle(color: Colors.white54, fontSize: 11)),
                  onTap: () async {
                    if (sizeBytes == 0) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Recording empty (0 KB) or corrupted!"), backgroundColor: Colors.red));
                      return;
                    }
                    try {
                      await _audioPlayer.play(DeviceFileSource(_files[i].path));
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text("Playing recording..."), backgroundColor: Colors.green, duration: Duration(seconds: 2))
                        );
                      }
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Error playing audio."), backgroundColor: Colors.red));
                    }
                  },
                ),
              );
            }
        )
    );
  }
}

class FakeCallScreen extends StatelessWidget { const FakeCallScreen({super.key}); @override Widget build(BuildContext context) { return Scaffold(backgroundColor: Colors.black, body: Center(child: ElevatedButton(onPressed: () => Navigator.pop(context), child: const Text("End Fake Call")))); } }

class DecoyVaultScreen extends StatelessWidget {
  const DecoyVaultScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final List<Map<String, String>> decoyFiles = [
      {"title": "Advanced_Calculus_Assignment_1.pdf", "size": "2.4 MB", "date": "Yesterday"},
      {"title": "Database_Systems_Notes_Chapter4.pdf", "size": "4.1 MB", "date": "04 June 2026"},
      {"title": "Group_Discussion_Audio_Record.mp3", "size": "12.5 MB", "date": "28 May 2026"},
      {"title": "Neural_Network_Exam_Answers.docx", "size": "840 KB", "date": "15 May 2026"},
    ];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: const Text("Document Vault"), backgroundColor: Colors.grey[900]),
      body: ListView.builder(
        itemCount: decoyFiles.length,
        padding: const EdgeInsets.all(8),
        itemBuilder: (context, index) {
          final file = decoyFiles[index];
          return Card(
            color: Colors.grey[850],
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(file['title']!.endsWith('.pdf') ? Icons.picture_as_pdf : Icons.audiotrack, color: Colors.orange),
              title: Text(file['title']!, style: const TextStyle(fontSize: 14, color: Colors.white)),
              subtitle: Text("Size: ${file['size']} • Modified: ${file['date']}", style: const TextStyle(color: Colors.white54, fontSize: 11)),
              trailing: const Icon(Icons.more_vert, color: Colors.white38),
              onTap: () {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("File encrypted. Unlocked from secure partition only."), backgroundColor: Colors.grey));
              },
            ),
          );
        },
      ),
    );
  }
}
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
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

class DatabaseHelper {
  static final DatabaseHelper _instance = DatabaseHelper._internal();
  factory DatabaseHelper() => _instance;
  DatabaseHelper._internal();

  static Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await initDb();
    return _db!;
  }

  Future<Database> initDb() async {
    String path = join(await getDatabasesPath(), 'silentsos_whatsapp_v2.db');
    return await openDatabase(
      path,
      version: 1,
      onCreate: _onCreate,
    );
  }

  void _onCreate(Database db, int version) async {
    await db.execute(
      'CREATE TABLE contacts(id INTEGER PRIMARY KEY, name TEXT, phone TEXT, trigger_count INTEGER)',
    );
    await db.execute(
      'CREATE TABLE locations('
          'id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'lat REAL, '
          'lng REAL, '
          'timestamp TEXT, '
          'contact_name TEXT, '
          'trigger_type TEXT'
          ')',
    );
  }

  // ==========================================
  // CONTACTS
  // ==========================================
  Future<void> insertContact(int id, String name, String phone, [int triggerCount = 0]) async {
    final dbClient = await db;
    await dbClient.insert(
      'contacts',
      {'id': id, 'name': name, 'phone': phone, 'trigger_count': triggerCount},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getContacts() async {
    final dbClient = await db;
    return await dbClient.query('contacts');
  }

  // ==========================================
  // GPS VAULT — dengan nama kenalan + jenis trigger
  // ==========================================
  Future<void> insertLocationWithContact(
      double lat,
      double lng,
      String timestamp,
      String contactName,
      String triggerType,
      ) async {
    final dbClient = await db;
    await dbClient.insert('locations', {
      'lat': lat,
      'lng': lng,
      'timestamp': timestamp,
      'contact_name': contactName,
      'trigger_type': triggerType,
    });
  }

  // ==========================================
  // BACKWARD COMPATIBILITY
  // ==========================================
  Future<void> insertLocation(double lat, double lng, String timestamp) async {
    final dbClient = await db;
    await dbClient.insert('locations', {
      'lat': lat,
      'lng': lng,
      'timestamp': timestamp,
      'contact_name': 'Unknown',
      'trigger_type': 'NORMAL',
    });
  }

  Future<List<Map<String, dynamic>>> getLocations() async {
    final dbClient = await db;
    return await dbClient.query('locations', orderBy: 'id DESC');
  }

  Future<void> deleteLocation(int id) async {
    final dbClient = await db;
    await dbClient.delete('locations', where: 'id = ?', whereArgs: [id]);
  }
}
