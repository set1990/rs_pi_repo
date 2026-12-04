import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'udp_task_handler.dart';

const MethodChannel _native = MethodChannel('intercom/native');

const String kServerIp = '192.168.1.26';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();
  runApp(const IntercomApp());
}

class IntercomApp extends StatelessWidget {
  const IntercomApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Intercom Mobile',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: const IntercomScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}

// handshaking = HANDSHAKE wysłany, czekamy na CMD_ACCEPT:[PORT]
enum AppState { waiting, handshaking, ringing, connected }

class IntercomScreen extends StatefulWidget {
  const IntercomScreen({super.key});

  @override
  State<IntercomScreen> createState() => _IntercomScreenState();
}

class _IntercomScreenState extends State<IntercomScreen>
    with WidgetsBindingObserver {
  AppState _currentState = AppState.waiting;
  String _lastSenderIp = '';

  // Stan handshake'u raportowany przez serwis: none / waiting / approved
  String _handshakeState = 'none';
  // true, gdy handshake zakończył się timeoutem (Connection rejected)
  bool _handshakeFailed = false;
  // true, gdy to użytkownik w tej sesji okna nacisnął RUN
  bool _closeAfterApproval = false;

  bool _foreground = true;
  Timer? _stateTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FlutterForegroundTask.addTaskDataCallback(_onServiceData);

    _requestState();
    _stateTimer = Timer.periodic(const Duration(milliseconds: 700), (_) {
      if (_foreground &&
          (_currentState == AppState.waiting ||
              _currentState == AppState.handshaking)) {
        _requestState();
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) => _startService());
  }

  @override
  void dispose() {
    _stateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    FlutterForegroundTask.removeTaskDataCallback(_onServiceData);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _requestState();
  }

  Future<void> _startService() async {
    if (!Platform.isAndroid) return;

    final permission = await FlutterForegroundTask.checkNotificationPermission();
    if (permission != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
    if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    }
    if (!await FlutterForegroundTask.canDrawOverlays) {
      await FlutterForegroundTask.openSystemAlertWindowSettings();
    }

    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'intercom_service_v2',
        channelName: 'Intercom in background',
        channelDescription: 'Intercom',
        channelImportance: NotificationChannelImportance.MIN,
        priority: NotificationPriority.MIN,
        visibility: NotificationVisibility.VISIBILITY_SECRET,
        onlyAlertOnce: true,
        showWhen: false,
        showBadge: false,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: true,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );

    if (!await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: 'Intercom',
        notificationText: 'Intercom active',
        callback: startCallback,
      );
    }

    _requestState();
  }

  void _sendToService(Map<String, Object> data) {
    try {
      FlutterForegroundTask.sendDataToTask(data);
    } catch (_) {}
  }

  void _requestState() => _sendToService({'cmd': 'getState'});

  void _onServiceData(Object data) {
    if (data is! Map || !mounted) return;

    // --- flaga błędu handshake'u ---
    final failed = data['failed'];
    if (failed is bool && failed != _handshakeFailed) {
      setState(() => _handshakeFailed = failed);
    }

    // --- timeout: wróć z ekranu oczekiwania ---
    if (data['event'] == 'handshakeTimeout' &&
        _currentState == AppState.handshaking) {
      _closeAfterApproval = false;
      setState(() => _currentState = AppState.waiting);
    }

    // --- stan handshake'u ---
    final hs = data['handshake'];
    if (hs is String) _applyHandshake(hs);

    // --- dzwonek ---
    final event = data['event'];
    final ringing =
        event == 'ring' || (event == 'state' && data['ringing'] == true);

    if (ringing && _currentState == AppState.waiting) {
      setState(() {
        _currentState = AppState.ringing;
        _lastSenderIp = (data['ip'] as String?) ?? '';
      });
    }
  }

  void _applyHandshake(String hs) {
    _handshakeState = hs;

    if (hs == 'waiting' && _currentState == AppState.waiting) {
      // handshake poszedł wcześniej (np. okno otwarte ponownie z tła)
      setState(() => _currentState = AppState.handshaking);
    } else if (hs == 'approved' && _currentState == AppState.handshaking) {
      setState(() => _currentState = AppState.waiting);
      if (_closeAfterApproval) {
        _closeAfterApproval = false;
        _closeWindow();
      }
    }
  }

  void _sendUdpPacket(String message, {String? ip}) {
    _sendToService({
      'cmd': 'send',
      'message': message,
      'ip': ip ?? _lastSenderIp,
    });
  }

  void _onAcceptPressed() {
    _sendUdpPacket('CMD_ACCEPT');
    _sendToService({'cmd': 'accepted'});
    setState(() => _currentState = AppState.connected);
  }

  void _onRejectPressed() {
    _sendUdpPacket('CMD_REJECT');
    _sendToService({'cmd': 'finish'});
    setState(() => _currentState = AppState.waiting);
    _closeWindow();
  }

  void _onOpenPressed() {
    _sendUdpPacket('CMD_OPEN');
  }

  void _onEndPressed() {
    _sendUdpPacket('CMD_END');
    _sendToService({'cmd': 'finish'});
    setState(() => _currentState = AppState.waiting);
    _closeWindow();
  }

  Future<void> _closeWindow() async {
    await Future.delayed(const Duration(milliseconds: 400));
    try {
      await _native.invokeMethod('closeApp');
    } catch (_) {
      await SystemNavigator.pop();
    }
  }

  Future<void> _onRunPressed() async {
    switch (_handshakeState) {
      case 'none':
      // Serwis sam pilnuje, żeby HANDSHAKE poszedł tylko raz
        _handshakeFailed = false;
        _closeAfterApproval = true;
        _handshakeState = 'waiting';
        _sendToService({'cmd': 'handshake', 'ip': kServerIp});
        setState(() => _currentState = AppState.handshaking);
        break;
      case 'waiting':
      // już wysłany wcześniej - pokaż oczekiwanie, nie wysyłaj ponownie
        _closeAfterApproval = true;
        setState(() => _currentState = AppState.handshaking);
        break;
      default: // approved
        await _closeWindow();
    }
  }

  /// EXIT: kasuje zapamiętany handshake (stan, port, IP serwera),
  /// zatrzymuje serwis i kończy aplikację.
  Future<void> _onExitPressed() async {
    _closeAfterApproval = false;
    _handshakeFailed = false;
    _handshakeState = 'none';

    try {
      await FlutterForegroundTask.removeData(key: kPrefHandshake);
      await FlutterForegroundTask.removeData(key: kPrefPort);
      await FlutterForegroundTask.removeData(key: kPrefServerIp);
    } catch (_) {}
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
    try {
      await _native.invokeMethod('killApp');
    } catch (_) {
      await SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final handshaking = _currentState == AppState.handshaking;
    return WithForegroundTask(
      child: Scaffold(
        // biały napis wymaga ciemnego tła
        backgroundColor: handshaking ? Colors.blueGrey.shade900 : null,
        appBar: AppBar(
          title: Text('Intercom Mobile (${_currentState.name.toUpperCase()})'),
          backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: _buildBodyContent(),
          ),
        ),
      ),
    );
  }

  Widget _wideButton({
    required VoidCallback onPressed,
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return SizedBox(
      width: 240,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon),
        label: Text(label),
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
        ),
      ),
    );
  }

  Widget _buildBodyContent() {
    switch (_currentState) {
      case AppState.waiting:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Image(
              image: AssetImage('assets/images/logo.png'),
              width: 300,
              height: 300,
            ),
            const SizedBox(height: 20),
            const Text(
              'Waiting For The Call...',
              style: TextStyle(fontSize: 18),
              textAlign: TextAlign.center,
            ),
            if (_handshakeFailed && _handshakeState == 'none') ...[
              const SizedBox(height: 16),
              const Text(
                'Connection rejected',
                style: TextStyle(
                  fontSize: 18,
                  color: Colors.red,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 40),
            _wideButton(
              onPressed: _onRunPressed,
              icon: Icons.play_arrow,
              label: 'RUN',
              color: Colors.green,
            ),
            const SizedBox(height: 12),
            _wideButton(
              onPressed: _onExitPressed,
              icon: Icons.power_settings_new,
              label: 'EXIT',
              color: Colors.red,
            ),
          ],
        );

      case AppState.handshaking:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 64,
              height: 64,
              child: CircularProgressIndicator(
                strokeWidth: 5,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 28),
            const Text(
              'Waiting for approval',
              style: TextStyle(fontSize: 20, color: Colors.white),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 40),
            _wideButton(
              onPressed: _onExitPressed,
              icon: Icons.power_settings_new,
              label: 'EXIT',
              color: Colors.red,
            ),
          ],
        );

      case AppState.ringing:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.ring_volume, size: 100, color: Colors.orange),
            const SizedBox(height: 20),
            const Text(
              'Call!!!',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            Text('from: $_lastSenderIp',
                style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 40),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(
                  onPressed: _onRejectPressed,
                  icon: const Icon(Icons.call_end),
                  label: const Text('Decline'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white),
                ),
                ElevatedButton.icon(
                  onPressed: _onAcceptPressed,
                  icon: const Icon(Icons.call),
                  label: const Text('Accept'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white),
                ),
              ],
            ),
          ],
        );

      case AppState.connected:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.phone_in_talk, size: 100, color: Colors.green),
            const SizedBox(height: 20),
            const Text(
              'Active call',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 40),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(
                  onPressed: _onOpenPressed,
                  icon: const Icon(Icons.lock_open),
                  label: const Text('Open door'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue,
                      foregroundColor: Colors.white),
                ),
                ElevatedButton.icon(
                  onPressed: _onEndPressed,
                  icon: const Icon(Icons.call_end),
                  label: const Text('Finish call'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white),
                ),
              ],
            ),
          ],
        );
    }
  }
}