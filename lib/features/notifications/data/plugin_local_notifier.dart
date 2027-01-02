import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:inventrix/features/notifications/domain/notification_ports.dart';
import 'package:timezone/timezone.dart' as tz;

/// Device notifications through `flutter_local_notifications`. Nothing is
/// pushed from a server.
final class PluginLocalNotifier implements LocalNotifier {
  /// Creates the notifier. [onOpen] receives the screen of a tapped
  /// notification.
  PluginLocalNotifier({
    required void Function(String route) onOpen,
    FlutterLocalNotificationsPlugin? plugin,
  }) : _onOpen = onOpen,
       _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final void Function(String route) _onOpen;
  final FlutterLocalNotificationsPlugin _plugin;
  Future<void>? _ready;

  /// Identifies this app to Windows; never change it.
  static const String _windowsGuid = '6f1c3a52-9b0e-4d7a-a1c4-2f8e5d3b7c91';

  bool get _android => defaultTargetPlatform == TargetPlatform.android;

  /// Initialises the plugin and follows a notification that started the app.
  Future<void> initialize() => _ready ??= _initialize();

  Future<void> _initialize() async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        windows: WindowsInitializationSettings(
          appName: 'Inventrix',
          appUserModelId: 'com.rk.inventrix',
          guid: _windowsGuid,
          // Lets an unpackaged app remove its own notifications.
          groupName: 'inventrix',
        ),
      ),
      onDidReceiveNotificationResponse: (response) => _open(response.payload),
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      _open(launch!.notificationResponse?.payload);
    }
  }

  void _open(String? route) {
    // Only the app's own screens.
    if (route != null && route.startsWith('/')) {
      _onOpen(route);
    }
  }

  AndroidFlutterLocalNotificationsPlugin? get _androidPlugin => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<bool> enabled() async {
    await initialize();
    // Windows has no permission to ask for.
    return !_android ||
        (await _androidPlugin?.areNotificationsEnabled() ?? false);
  }

  @override
  Future<bool> requestPermission() async {
    await initialize();
    return !_android ||
        (await _androidPlugin?.requestNotificationsPermission() ?? false);
  }

  NotificationDetails _details(DeviceNotification n) => NotificationDetails(
    android: AndroidNotificationDetails(
      n.channel.id,
      n.channel.label,
      styleInformation: BigTextStyleInformation(n.message),
    ),
  );

  @override
  Future<void> show(DeviceNotification n) async {
    await initialize();
    await _plugin.show(
      id: n.id,
      title: n.title,
      body: n.message,
      notificationDetails: _details(n),
      payload: n.route,
    );
  }

  @override
  Future<void> schedule(DeviceNotification n, DateTime at) async {
    await initialize();
    await _plugin.zonedSchedule(
      id: n.id,
      title: n.title,
      body: n.message,
      // An absolute instant in UTC: correct in whatever time zone the device
      // is when it fires.
      scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
      notificationDetails: _details(n),
      // Reminders need no exact alarm and no special permission.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: n.route,
    );
  }

  @override
  Future<void> cancel(int id) async {
    await initialize();
    await _plugin.cancel(id: id);
  }

  @override
  Future<void> cancelAll() async {
    await initialize();
    await _plugin.cancelAll();
  }
}
