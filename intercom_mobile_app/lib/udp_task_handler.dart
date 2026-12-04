import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

const int kTargetPort = 8889;
const int kHandshakeLocalPort = 0;

const int kCallNotificationId = 1;
const Duration kHandshakeTimeout = Duration(seconds: 30);

const String kPrefHandshake = 'handshake_state';
const String kPrefPort = 'listen_port';
const String kPrefServerIp = 'server_ip';

enum HandshakeState { none, waiting, approved }

@pragma('vm:entry-point')
void startCallback() {
  FlutterForegroundTask.setTaskHandler(UdpTaskHandler());
}

class UdpTaskHandler extends TaskHandler {
  RawDatagramSocket? _socket;
  final FlutterLocalNotificationsPlugin _notifications =
  FlutterLocalNotificationsPlugin();

  bool _ringing = false;
  String _lastSenderIp = '';
  int _lastSenderPort = 0;

  HandshakeState _handshake = HandshakeState.none;
  String _serverIp = '';
  int? _listenPort;
  Timer? _handshakeTimer;
  bool _handshakeFailed = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    await _notifications.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/launcher_icon'),
      ),
    );
    final savedState =
    await FlutterForegroundTask.getData<String>(key: kPrefHandshake);
    _handshake = HandshakeState.values.firstWhere(
          (s) => s.name == savedState,
      orElse: () => HandshakeState.none,
    );
    _serverIp =
        await FlutterForegroundTask.getData<String>(key: kPrefServerIp) ?? '';
    final savedPort = await FlutterForegroundTask.getData<int>(key: kPrefPort);

    if (_handshake == HandshakeState.approved && savedPort != null) {
      if (!await _bind(savedPort)) await _resetHandshake();
    } else if (_handshake != HandshakeState.none) {
      await _resetHandshake();
    }
  }

  Future<void> _resetHandshake() async {
    _handshakeTimer?.cancel();
    _closeSocket();
    _handshake = HandshakeState.none;
    _serverIp = '';
    await FlutterForegroundTask.saveData(
        key: kPrefHandshake, value: _handshake.name);
    await FlutterForegroundTask.removeData(key: kPrefPort);
    await FlutterForegroundTask.removeData(key: kPrefServerIp);
  }

  void _closeSocket() {
    _socket?.close();
    _socket = null;
    _listenPort = null;
  }

  Future<bool> _bind(int port) async {
    try {
      final s = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
      );
      final old = _socket;
      _socket = s;
      s.listen((e) => _onSocketEvent(s, e));
      old?.close();
      _listenPort = s.port;
      return true;
    } catch (e) {
      // ignore: avoid_print
      print('UDP bind on $port failed: $e');
      return false;
    }
  }

  void _onSocketEvent(RawDatagramSocket socket, RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final datagram = socket.receive();
    if (datagram == null) return;

    final message = utf8.decode(datagram.data, allowMalformed: true).trim();


    if (_handshake == HandshakeState.waiting &&
        message.startsWith('CMD_ACCEPT:')) {
      if (_serverIp.isNotEmpty && datagram.address.address != _serverIp) {
        return;
      }
      final port = int.tryParse(message.substring('CMD_ACCEPT:'.length).trim());
      if (port != null && port > 0 && port <= 65535) {
        _onHandshakeAccepted(port);
      }
      return;
    }

    if (_handshake == HandshakeState.approved &&
        message == 'CMD_RING_START' &&
        !_ringing) {
      _ringing = true;
      _lastSenderIp = datagram.address.address;
      _lastSenderPort = datagram.port;
      _showIncomingCall(_lastSenderIp);
      _bringAppToFront();
      FlutterForegroundTask.sendDataToMain({
        'event': 'ring',
        'ip': _lastSenderIp,
      });
    }
  }

  Future<void> _startHandshake(String ip) async {
    if (_handshake != HandshakeState.none || ip.isEmpty) {
      _publishState();
      return;
    }

    if (!await _bind(kHandshakeLocalPort)) {
      _publishState();
      return;
    }

    _serverIp = ip;
    _handshake = HandshakeState.waiting;
    try {
      _socket!.send(utf8.encode('CMD_HANDSHAKE'), InternetAddress(ip),
          kTargetPort);
    } catch (e) {
      print('Handshake send failed: $e');
      _closeSocket();
      _handshake = HandshakeState.none;
      _serverIp = '';
      _publishState();
      return;
    }
    await FlutterForegroundTask.saveData(
        key: kPrefHandshake, value: _handshake.name);
    await FlutterForegroundTask.saveData(key: kPrefServerIp, value: _serverIp);
    _handshakeFailed = false;
    _armTimeout();
    _publishState();
  }

  void _armTimeout() {
    _handshakeTimer?.cancel();
    _handshakeTimer = Timer(kHandshakeTimeout, _onHandshakeTimeout);
  }

  Future<void> _onHandshakeTimeout() async {
    if (_handshake != HandshakeState.waiting) return;
    _closeSocket();
    _handshake = HandshakeState.none;
    _handshakeFailed = true;
    _serverIp = '';
    await FlutterForegroundTask.saveData(
        key: kPrefHandshake, value: _handshake.name);
    FlutterForegroundTask.sendDataToMain({'event': 'handshakeTimeout'});
    _publishState();
  }

  Future<void> _onHandshakeAccepted(int port) async {
    final ok = await _bind(port);
    if (!ok) return;
    _handshakeTimer?.cancel();
    _handshakeFailed = false;
    _handshake = HandshakeState.approved;
    await FlutterForegroundTask.saveData(key: kPrefPort, value: port);
    await FlutterForegroundTask.saveData(
        key: kPrefHandshake, value: _handshake.name);
    _publishState();
  }

  void _publishState() {
    FlutterForegroundTask.sendDataToMain({
      'event': 'state',
      'ringing': _ringing,
      'ip': _lastSenderIp,
      'handshake': _handshake.name,
      'failed': _handshakeFailed,
      'port': _listenPort,
    });
  }

  Future<void> _showIncomingCall(String ip) async {
    await _notifications.show(
      kCallNotificationId,
      'Dzwonek do drzwi',
      'Połączenie od $ip',
      NotificationDetails(
        android: AndroidNotificationDetails(
          'calls_v3',
          'Połączenia',
          channelDescription: 'Przychodzące połączenia z domofonu',
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.call,
          fullScreenIntent: true,
          ongoing: true,
          autoCancel: false,
          playSound: true,
          sound: const RawResourceAndroidNotificationSound('ring'),
          audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
          additionalFlags: Int32List.fromList(<int>[4]),
          enableVibration: true,
          vibrationPattern: Int64List.fromList(<int>[0, 1000, 1000, 1000]),
        ),
      ),
    );
  }

  Future<void> _bringAppToFront() async {
    try {
      if (await FlutterForegroundTask.canDrawOverlays) {
        FlutterForegroundTask.launchApp();
      }
    } catch (e) {
      print('launchApp failed: $e');
    }
  }

  void _sendUdp(String message) {
    if (_socket == null || _lastSenderIp.isEmpty || _lastSenderPort == 0) {
      return;
    }
    _socket!.send(
      utf8.encode(message),
      InternetAddress(_lastSenderIp),
      _lastSenderPort,
    );
  }

  @override
  void onReceiveData(Object data) {
    if (data is! Map) return;

    switch (data['cmd']) {
      case 'handshake':
        final ip = data['ip'];
        if (ip is String) _startHandshake(ip);
        break;
      case 'send':
        _sendUdp(data['message'] as String);
        break;
      case 'accepted':
        _notifications.cancel(kCallNotificationId);
        break;
      case 'finish':
        _ringing = false;
        _notifications.cancel(kCallNotificationId);
        break;
      case 'getState':
        _publishState();
        break;
    }
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp) async {
    _handshakeTimer?.cancel();
    _notifications.cancel(kCallNotificationId);
    _closeSocket();
  }
}
