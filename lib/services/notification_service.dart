import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../models/app_notification.dart';

/// Top-level handler invoked when an FCM message arrives while the app is
/// in the background or terminated.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
}

/// Strongly typed per-user notification preference flags stored under
/// `users/{uid}.notificationPreferences`.
class NotificationPreferences {
  final bool flashDropAlerts;
  final bool booksOpenAlerts;
  final bool bookingReminders;
  final bool artistMessages;
  final bool bookingAlerts;
  final bool reminderAlerts;
  final bool clientMessages;

  const NotificationPreferences({
    this.flashDropAlerts = true,
    this.booksOpenAlerts = true,
    this.bookingReminders = true,
    this.artistMessages = true,
    this.bookingAlerts = true,
    this.reminderAlerts = true,
    this.clientMessages = true,
  });

  factory NotificationPreferences.fromMap(
    Map<String, dynamic>? map, {
    bool defaultEnabled = true,
  }) {
    if (map == null) {
      return NotificationPreferences(
        flashDropAlerts: defaultEnabled,
        booksOpenAlerts: defaultEnabled,
        bookingReminders: defaultEnabled,
        artistMessages: defaultEnabled,
        bookingAlerts: defaultEnabled,
        reminderAlerts: defaultEnabled,
        clientMessages: defaultEnabled,
      );
    }
    return NotificationPreferences(
      flashDropAlerts: map['flashDropAlerts'] is bool
          ? map['flashDropAlerts'] as bool
          : defaultEnabled,
      booksOpenAlerts: map['booksOpenAlerts'] is bool
          ? map['booksOpenAlerts'] as bool
          : defaultEnabled,
      bookingReminders: map['bookingReminders'] is bool
          ? map['bookingReminders'] as bool
          : defaultEnabled,
      artistMessages: map['artistMessages'] is bool
          ? map['artistMessages'] as bool
          : defaultEnabled,
      bookingAlerts: map['bookingAlerts'] is bool
          ? map['bookingAlerts'] as bool
          : defaultEnabled,
      reminderAlerts: map['reminderAlerts'] is bool
          ? map['reminderAlerts'] as bool
          : defaultEnabled,
      clientMessages: map['clientMessages'] is bool
          ? map['clientMessages'] as bool
          : defaultEnabled,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'flashDropAlerts': flashDropAlerts,
      'booksOpenAlerts': booksOpenAlerts,
      'bookingReminders': bookingReminders,
      'artistMessages': artistMessages,
      'bookingAlerts': bookingAlerts,
      'reminderAlerts': reminderAlerts,
      'clientMessages': clientMessages,
    };
  }

  NotificationPreferences copyWith({
    bool? flashDropAlerts,
    bool? booksOpenAlerts,
    bool? bookingReminders,
    bool? artistMessages,
    bool? bookingAlerts,
    bool? reminderAlerts,
    bool? clientMessages,
  }) {
    return NotificationPreferences(
      flashDropAlerts: flashDropAlerts ?? this.flashDropAlerts,
      booksOpenAlerts: booksOpenAlerts ?? this.booksOpenAlerts,
      bookingReminders: bookingReminders ?? this.bookingReminders,
      artistMessages: artistMessages ?? this.artistMessages,
      bookingAlerts: bookingAlerts ?? this.bookingAlerts,
      reminderAlerts: reminderAlerts ?? this.reminderAlerts,
      clientMessages: clientMessages ?? this.clientMessages,
    );
  }
}

/// Manages push (FCM) and local notification setup, token lifecycle,
/// foreground/tap handling, in-app notification state, OS icon badge syncing,
/// and Firestore preference synchronization.
class NotificationService {
  static const String highImportanceChannelId =
      'flash_ink_high_importance_channel';
  static const String highImportanceChannelName = 'Flash.Ink Alerts';
  static const MethodChannel _badgeChannel = MethodChannel('flash_ink/app_badge');

  /// Observable payload updated whenever the user taps a local or remote notification.
  static final ValueNotifier<Map<String, dynamic>?> lastTappedPayload =
      ValueNotifier<Map<String, dynamic>?>(null);

  /// Live list of the current user's notifications ordered newest-first.
  static final ValueNotifier<List<AppNotification>> notificationsNotifier =
      ValueNotifier<List<AppNotification>>(const []);

  /// Live unread notification count for the current user.
  static final ValueNotifier<int> unreadCountNotifier = ValueNotifier<int>(0);

  @visibleForTesting
  static Future<void> Function(int count, {required bool clearDelivered})?
      debugBadgeSyncHandler;

  static FlutterLocalNotificationsPlugin? _localNotificationsPlugin;
  static StreamSubscription<RemoteMessage>? _onMessageSub;
  static StreamSubscription<RemoteMessage>? _onMessageOpenedSub;
  static StreamSubscription<String>? _onTokenRefreshSub;
  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _notificationsSub;
  static String? _boundUid;
  static FirebaseFirestore? _boundFirestore;
  static int? _lastSyncedBadgeCount;

  static bool get _isWidgetTest =>
      WidgetsBinding.instance.runtimeType.toString().contains('Test');

  /// Initializes FCM background handling, local notifications, permission prompts,
  /// foreground presentation, tap payloads, and token refresh listeners.
  static Future<void> initialize({
    FirebaseMessaging? messaging,
    FlutterLocalNotificationsPlugin? localNotifications,
    FirebaseFirestore? firestore,
  }) async {
    if (_isWidgetTest && messaging == null && localNotifications == null) {
      return;
    }

    final fcm = messaging ?? FirebaseMessaging.instance;
    final plugin = localNotifications ?? FlutterLocalNotificationsPlugin();
    _localNotificationsPlugin = plugin;

    if (messaging == null) {
      try {
        FirebaseMessaging.onBackgroundMessage(
          firebaseMessagingBackgroundHandler,
        );
      } catch (_) {}
    }

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const initSettings = InitializationSettings(
      android: androidInit,
      iOS: darwinInit,
      macOS: darwinInit,
    );

    try {
      await plugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          final rawPayload = response.payload;
          if (rawPayload != null && rawPayload.isNotEmpty) {
            try {
              final decoded = jsonDecode(rawPayload);
              if (decoded is Map) {
                _handleTappedPayloadMap(
                  Map<String, dynamic>.from(decoded),
                  firestore: firestore,
                );
                return;
              }
            } catch (_) {}
            lastTappedPayload.value = {'raw': rawPayload};
          }
        },
      );
    } catch (e) {
      debugPrint('[NotificationService] Local notification init failed: $e');
    }

    try {
      final androidPlugin = plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        const channel = AndroidNotificationChannel(
          highImportanceChannelId,
          highImportanceChannelName,
          description:
              'Immediate alerts for flash drops, bookings, reminders, and messages.',
          importance: Importance.max,
        );
        await androidPlugin.createNotificationChannel(channel);
      }
    } catch (_) {}

    try {
      await fcm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      await fcm.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
    } catch (e) {
      debugPrint('[NotificationService] Permission setup failed: $e');
    }

    await _onMessageSub?.cancel();
    _onMessageSub = FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      _handleForegroundMessage(message, plugin);
    });

    await _onMessageOpenedSub?.cancel();
    _onMessageOpenedSub =
        FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      if (message.data.isNotEmpty) {
        _handleTappedPayloadMap(
          Map<String, dynamic>.from(message.data),
          firestore: firestore,
        );
      }
    });

    try {
      final initialMessage = await fcm.getInitialMessage();
      if (initialMessage != null && initialMessage.data.isNotEmpty) {
        _handleTappedPayloadMap(
          Map<String, dynamic>.from(initialMessage.data),
          firestore: firestore,
        );
      }
    } catch (_) {}

    await _onTokenRefreshSub?.cancel();
    _onTokenRefreshSub = fcm.onTokenRefresh.listen((String newToken) async {
      try {
        final user = FirebaseAuth.instance.currentUser;
        if (user != null && user.uid.isNotEmpty) {
          await syncFcmTokenForUser(
            user.uid,
            firestore: firestore,
            messaging: fcm,
            tokenOverride: newToken,
          );
        }
      } catch (_) {}
    });

    try {
      await syncFcmTokenForCurrentUser(
        firestore: firestore,
        messaging: fcm,
      );
    } catch (_) {}

    User? currentUser;
    try {
      currentUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}
    if (currentUser == null ||
        currentUser.isAnonymous ||
        currentUser.uid.trim().isEmpty) {
      await clearAppBadge(force: true);
    } else {
      await bindNotificationsForUser(
        currentUser.uid,
        firestore: firestore,
      );
      if (unreadCountNotifier.value == 0) {
        await syncAppBadgeCount(0, force: true);
      }
    }
  }

  static void _handleTappedPayloadMap(
    Map<String, dynamic> payload, {
    FirebaseFirestore? firestore,
  }) {
    lastTappedPayload.value = payload;
    final notifId = payload['notificationId']?.toString().trim() ?? '';
    if (notifId.isNotEmpty) {
      unawaited(markAsRead(notifId, firestore: firestore));
    }
  }

  /// Synchronizes the native app icon badge count with [count].
  ///
  /// When [count] is `0`, delivered notifications are also cleared so the OS
  /// never retains a stale badge.
  static Future<void> syncAppBadgeCount(
    int count, {
    bool force = false,
  }) async {
    final safeCount = count < 0 ? 0 : count;
    if (!force && _lastSyncedBadgeCount == safeCount) {
      return;
    }
    _lastSyncedBadgeCount = safeCount;

    final handler = debugBadgeSyncHandler;
    if (handler != null) {
      await handler(safeCount, clearDelivered: safeCount == 0);
      return;
    }

    if (_isWidgetTest) return;

    final isMobilePlatform = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    if (!isMobilePlatform) return;

    try {
      await _badgeChannel.invokeMethod<void>('setBadgeCount', {
        'count': safeCount,
        'clearDelivered': safeCount == 0,
      });
    } catch (e) {
      debugPrint('[NotificationService] Failed to sync app badge: $e');
    }

    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        safeCount == 0) {
      try {
        await (_localNotificationsPlugin ?? FlutterLocalNotificationsPlugin())
            .cancelAll();
      } catch (_) {}
    }
  }

  /// Clears the app icon badge count back to `0` and dismisses delivered alerts.
  static Future<void> clearAppBadge({bool force = true}) {
    return syncAppBadgeCount(0, force: force);
  }

  /// Subscribes to live notifications for [uid] and keeps the in-memory list,
  /// unread count, and native OS app icon badge synchronized.
  static Future<void> bindNotificationsForUser(
    String? uid, {
    FirebaseFirestore? firestore,
    bool useMock = false,
  }) async {
    final cleanUid = uid?.trim() ?? '';
    if (useMock || cleanUid.isEmpty) {
      await _notificationsSub?.cancel();
      _notificationsSub = null;
      _boundUid = null;
      _boundFirestore = null;
      notificationsNotifier.value = const [];
      unreadCountNotifier.value = 0;
      unawaited(clearAppBadge(force: true));
      return;
    }

    if (_isWidgetTest && firestore == null) {
      _boundUid = cleanUid;
      _boundFirestore = null;
      return;
    }

    if (_boundUid == cleanUid &&
        _notificationsSub != null &&
        identical(_boundFirestore, firestore)) {
      return;
    }

    await _notificationsSub?.cancel();
    _boundUid = cleanUid;
    _boundFirestore = firestore;

    try {
      final db = firestore ?? FirebaseFirestore.instance;
      _notificationsSub = db
          .collection('notifications')
          .where('recipientId', isEqualTo: cleanUid)
          .snapshots()
          .listen(
        (snapshot) {
          final parsed = snapshot.docs
              .map((doc) => AppNotification.fromMap(doc.data(), doc.id))
              .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          notificationsNotifier.value = parsed;
          final unread = parsed.where((n) => !n.isRead).length;
          unreadCountNotifier.value = unread;
          unawaited(syncAppBadgeCount(unread, force: unread == 0));
        },
        onError: (Object error) {
          debugPrint('[NotificationService] Notification stream error: $error');
        },
      );
    } catch (e) {
      debugPrint('[NotificationService] Failed to bind notifications: $e');
    }
  }

  /// Re-synchronizes notification state and OS app icon badge when the app
  /// returns to the foreground.
  static Future<void> handleAppResumed({FirebaseFirestore? firestore}) async {
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {}

    if (user == null || user.isAnonymous || user.uid.trim().isEmpty) {
      await clearAppBadge(force: true);
      return;
    }

    await bindNotificationsForUser(user.uid, firestore: firestore);
    await syncAppBadgeCount(unreadCountNotifier.value, force: true);
  }

  /// Marks a single notification [notificationId] as read locally and in Firestore.
  static Future<void> markAsRead(
    String notificationId, {
    FirebaseFirestore? firestore,
  }) async {
    final cleanId = notificationId.trim();
    if (cleanId.isEmpty) return;

    final current = notificationsNotifier.value;
    var changed = false;
    final updated = current.map((item) {
      if (item.id == cleanId && !item.isRead) {
        changed = true;
        return item.copyWith(isRead: true);
      }
      return item;
    }).toList(growable: false);

    if (changed) {
      notificationsNotifier.value = updated;
      final unread = updated.where((n) => !n.isRead).length;
      unreadCountNotifier.value = unread;
      unawaited(syncAppBadgeCount(unread, force: unread == 0));
    }

    if (_isWidgetTest && firestore == null) {
      return;
    }

    try {
      final db = firestore ?? FirebaseFirestore.instance;
      await db.collection('notifications').doc(cleanId).update({
        'isRead': true,
        'readAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('[NotificationService] Failed to mark $cleanId as read: $e');
    }
  }

  /// Marks all currently loaded unread notifications as read and clears the badge.
  static Future<void> markAllAsRead({
    String? uid,
    FirebaseFirestore? firestore,
  }) async {
    final current = notificationsNotifier.value;
    final unreadIds = current
        .where((item) =>
            !item.isRead &&
            (uid == null || uid.trim().isEmpty || item.recipientId == uid.trim()))
        .map((item) => item.id)
        .where((id) => id.isNotEmpty)
        .toList(growable: false);

    if (current.any((item) => !item.isRead)) {
      notificationsNotifier.value = current
          .map((item) => item.isRead ? item : item.copyWith(isRead: true))
          .toList(growable: false);
    }
    unreadCountNotifier.value = 0;
    unawaited(clearAppBadge(force: true));

    if (unreadIds.isEmpty || (_isWidgetTest && firestore == null)) {
      return;
    }

    await _batchMarkReadInFirestore(unreadIds, firestore: firestore);
  }

  /// Marks all unread notifications belonging to chat [threadId] as read.
  static Future<void> markThreadNotificationsAsRead(
    String threadId, {
    FirebaseFirestore? firestore,
  }) async {
    final cleanThreadId = threadId.trim();
    if (cleanThreadId.isEmpty) return;

    final current = notificationsNotifier.value;
    final matchingIds = <String>[];
    final updated = current.map((item) {
      if (item.threadId == cleanThreadId && !item.isRead) {
        if (item.id.isNotEmpty) {
          matchingIds.add(item.id);
        }
        return item.copyWith(isRead: true);
      }
      return item;
    }).toList(growable: false);

    if (matchingIds.isEmpty) return;

    notificationsNotifier.value = updated;
    final unread = updated.where((n) => !n.isRead).length;
    unreadCountNotifier.value = unread;
    unawaited(syncAppBadgeCount(unread, force: unread == 0));

    if (_isWidgetTest && firestore == null) {
      return;
    }

    await _batchMarkReadInFirestore(matchingIds, firestore: firestore);
  }

  static Future<void> _batchMarkReadInFirestore(
    List<String> ids, {
    FirebaseFirestore? firestore,
  }) async {
    if (ids.isEmpty) return;
    try {
      final db = firestore ?? FirebaseFirestore.instance;
      const chunkSize = 450;
      for (var i = 0; i < ids.length; i += chunkSize) {
        final end = (i + chunkSize < ids.length) ? i + chunkSize : ids.length;
        final chunk = ids.sublist(i, end);
        final batch = db.batch();
        for (final id in chunk) {
          batch.update(db.collection('notifications').doc(id), {
            'isRead': true,
            'readAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
        await batch.commit();
      }
    } catch (e) {
      debugPrint('[NotificationService] Batch mark read failed: $e');
    }
  }

  /// Deletes a single notification [notificationId] locally and in Firestore.
  static Future<void> deleteNotification(
    String notificationId, {
    FirebaseFirestore? firestore,
  }) async {
    final cleanId = notificationId.trim();
    if (cleanId.isEmpty) return;

    final current = notificationsNotifier.value;
    final updated =
        current.where((item) => item.id != cleanId).toList(growable: false);
    if (updated.length != current.length) {
      notificationsNotifier.value = updated;
      final unread = updated.where((n) => !n.isRead).length;
      unreadCountNotifier.value = unread;
      unawaited(syncAppBadgeCount(unread, force: unread == 0));
    }

    if (_isWidgetTest && firestore == null) {
      return;
    }

    try {
      final db = firestore ?? FirebaseFirestore.instance;
      await db.collection('notifications').doc(cleanId).delete();
    } catch (e) {
      debugPrint('[NotificationService] Failed to delete $cleanId: $e');
    }
  }

  /// Resets in-memory notification listeners and state (e.g., on sign-out).
  static Future<void> resetInMemoryState({bool clearBadge = true}) async {
    await _notificationsSub?.cancel();
    _notificationsSub = null;
    _boundUid = null;
    _boundFirestore = null;
    _lastSyncedBadgeCount = null;
    notificationsNotifier.value = const [];
    unreadCountNotifier.value = 0;
    if (clearBadge) {
      await clearAppBadge(force: true);
    }
  }

  static Future<void> _handleForegroundMessage(
    RemoteMessage message,
    FlutterLocalNotificationsPlugin plugin,
  ) async {
    final notification = message.notification;
    final title =
        notification?.title ?? message.data['title']?.toString();
    final body =
        notification?.body ?? message.data['body']?.toString();

    if (title == null && body == null) return;

    // On Apple platforms, setForegroundNotificationPresentationOptions already
    // presents notifications that include an APNs `notification` block.
    final isAppleWithSystemBanner = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS) &&
        notification != null;
    if (isAppleWithSystemBanner) {
      return;
    }

    const androidDetails = AndroidNotificationDetails(
      highImportanceChannelId,
      highImportanceChannelName,
      channelDescription:
          'Immediate alerts for flash drops, bookings, reminders, and messages.',
      importance: Importance.max,
      priority: Priority.high,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );
    const details = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
    );

    try {
      final id = message.messageId?.hashCode ??
          DateTime.now().millisecondsSinceEpoch.remainder(1 << 31);
      await plugin.show(
        id,
        title,
        body,
        details,
        payload: message.data.isNotEmpty ? jsonEncode(message.data) : null,
      );
    } catch (e) {
      debugPrint('[NotificationService] Foreground local display failed: $e');
    }
  }

  /// Syncs the device FCM token for [user] (or `FirebaseAuth.instance.currentUser`)
  /// when signed into a non-anonymous account.
  static Future<String?> syncFcmTokenForCurrentUser({
    User? user,
    FirebaseFirestore? firestore,
    FirebaseMessaging? messaging,
    String? tokenOverride,
  }) async {
    User? targetUser = user;
    if (targetUser == null) {
      try {
        targetUser = FirebaseAuth.instance.currentUser;
      } catch (_) {
        return null;
      }
    }
    if (targetUser == null ||
        targetUser.isAnonymous ||
        targetUser.uid.trim().isEmpty) {
      return null;
    }

    return syncFcmTokenForUser(
      targetUser.uid,
      firestore: firestore,
      messaging: messaging,
      tokenOverride: tokenOverride,
    );
  }

  /// Fetches the current device FCM token (or uses [tokenOverride]) and stores it
  /// in `users/{uid}.fcmTokens`.
  static Future<String?> syncFcmTokenForUser(
    String uid, {
    FirebaseFirestore? firestore,
    FirebaseMessaging? messaging,
    String? tokenOverride,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return null;
    if (_isWidgetTest && messaging == null && tokenOverride == null) {
      return null;
    }

    try {
      final token = tokenOverride ??
          await (messaging ?? FirebaseMessaging.instance).getToken();
      if (token == null || token.trim().isEmpty) return null;

      final cleanToken = token.trim();
      final db = firestore ?? FirebaseFirestore.instance;
      await db.collection('users').doc(cleanUid).set({
        'fcmTokens': FieldValue.arrayUnion([cleanToken]),
        'fcmTokenUpdatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      return cleanToken;
    } catch (e) {
      debugPrint('[NotificationService] Failed to sync FCM token: $e');
      return null;
    }
  }

  /// Removes the current device FCM token (or [tokenOverride]) from `users/{uid}.fcmTokens`.
  static Future<void> removeFcmTokenForUser(
    String uid, {
    FirebaseFirestore? firestore,
    FirebaseMessaging? messaging,
    String? tokenOverride,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return;
    if (_isWidgetTest && messaging == null && tokenOverride == null) {
      return;
    }

    try {
      final token = tokenOverride ??
          await (messaging ?? FirebaseMessaging.instance).getToken();
      if (token == null || token.trim().isEmpty) return;

      final cleanToken = token.trim();
      final db = firestore ?? FirebaseFirestore.instance;
      await db.collection('users').doc(cleanUid).update({
        'fcmTokens': FieldValue.arrayRemove([cleanToken]),
      });
    } catch (e) {
      debugPrint('[NotificationService] Failed to remove FCM token: $e');
    }
  }

  /// Loads `notificationPreferences` for [uid] from Firestore, returning defaults
  /// when unavailable.
  static Future<NotificationPreferences> loadPreferences(
    String uid, {
    FirebaseFirestore? firestore,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return const NotificationPreferences();
    if (_isWidgetTest && firestore == null) {
      return const NotificationPreferences();
    }

    try {
      final db = firestore ?? FirebaseFirestore.instance;
      final snap = await db.collection('users').doc(cleanUid).get();
      final data = snap.data();
      if (data == null) {
        return const NotificationPreferences();
      }
      final defaultEnabled = data['notificationsEnabled'] != false;
      final rawMap = data['notificationPreferences'] is Map
          ? Map<String, dynamic>.from(data['notificationPreferences'] as Map)
          : null;
      return NotificationPreferences.fromMap(
        rawMap,
        defaultEnabled: defaultEnabled,
      );
    } catch (_) {
      return const NotificationPreferences();
    }
  }

  /// Persists a single notification preference toggle under
  /// `users/{uid}.notificationPreferences`.
  static Future<void> updatePreference(
    String uid, {
    required String key,
    required bool value,
    FirebaseFirestore? firestore,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return;
    if (_isWidgetTest && firestore == null) {
      return;
    }

    try {
      final db = firestore ?? FirebaseFirestore.instance;
      await db.collection('users').doc(cleanUid).set({
        'notificationPreferences': {key: value},
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('[NotificationService] Failed to update preference $key: $e');
    }
  }

  /// Persists whether [uid] is following [artistId] under
  /// `users/{uid}.followedArtistIds` for Flash Drop push alerts.
  static Future<void> syncFollowedArtist(
    String uid, {
    required String artistId,
    required bool isFollowed,
    FirebaseFirestore? firestore,
  }) async {
    final cleanUid = uid.trim();
    final cleanArtistId = artistId.trim();
    if (cleanUid.isEmpty || cleanArtistId.isEmpty) return;
    if (_isWidgetTest && firestore == null) {
      return;
    }

    try {
      final db = firestore ?? FirebaseFirestore.instance;
      await db.collection('users').doc(cleanUid).set({
        'followedArtistIds': isFollowed
            ? FieldValue.arrayUnion([cleanArtistId])
            : FieldValue.arrayRemove([cleanArtistId]),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint(
        '[NotificationService] Failed to sync followed artist $cleanArtistId: $e',
      );
    }
  }
}
