import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';
import '../router.dart';

class NotificationService {
  static final NotificationService instance = NotificationService._();
  NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidInit);
    await _plugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null && payload.startsWith('/')) {
          rootNavigatorKey.currentContext?.go(payload);
        }
      },
    );
    _initialized = true;
  }

  Future<void> showActiveSiteNotification(
    String projectName,
    String siteNumber, {
    required int projectId,
    required int siteId,
  }) async {
    await init();
    const androidDetails = AndroidNotificationDetails(
      'plotdata_active_site',
      'Active Site',
      channelDescription: 'Shows the current project and site number',
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
    );
    const details = NotificationDetails(android: androidDetails);
    final payload = '/projects/$projectId/sites/$siteId';
    await _plugin.show(1, projectName, siteNumber, details, payload: payload);
  }

  Future<void> clearNotification() async {
    await init();
    await _plugin.cancel(1);
  }
}
