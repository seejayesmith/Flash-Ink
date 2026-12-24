import 'package:cloud_firestore/cloud_firestore.dart';

/// Represents an in-app notification record stored in `notifications/{id}`.
class AppNotification {
  final String id;
  final String recipientId;
  final String senderId;
  final String title;
  final String body;
  final String category;
  final String? appointmentId;
  final String? threadId;
  final String? artistId;
  final String? bookingId;
  final bool isRead;
  final DateTime createdAt;

  const AppNotification({
    required this.id,
    required this.recipientId,
    required this.senderId,
    required this.title,
    required this.body,
    required this.category,
    this.appointmentId,
    this.threadId,
    this.artistId,
    this.bookingId,
    this.isRead = false,
    required this.createdAt,
  });

  factory AppNotification.fromMap(Map<String, dynamic> map, String id) {
    String? readOptionalString(String key) {
      final raw = map[key];
      if (raw is String && raw.trim().isNotEmpty) {
        return raw.trim();
      }
      return null;
    }

    final rawTitle = map['title']?.toString().trim() ?? '';
    final rawBody = (map['body'] ?? map['message'])?.toString().trim() ?? '';
    final rawCategory =
        (map['category'] ?? map['type'])?.toString().trim() ?? '';

    return AppNotification(
      id: id.trim().isNotEmpty ? id.trim() : (readOptionalString('id') ?? ''),
      recipientId: readOptionalString('recipientId') ?? '',
      senderId: readOptionalString('senderId') ?? '',
      title: rawTitle.isNotEmpty ? rawTitle : 'Flash.Ink',
      body: rawBody,
      category: rawCategory.isNotEmpty ? rawCategory : 'general',
      appointmentId: readOptionalString('appointmentId'),
      threadId: readOptionalString('threadId'),
      artistId: readOptionalString('artistId'),
      bookingId: readOptionalString('bookingId'),
      isRead: map['isRead'] == true,
      createdAt: _parseCreatedAt(map['createdAt']),
    );
  }

  static DateTime _parseCreatedAt(dynamic raw) {
    if (raw is Timestamp) {
      return raw.toDate();
    }
    if (raw is DateTime) {
      return raw;
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim()) ??
          DateTime.fromMillisecondsSinceEpoch(0);
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  AppNotification copyWith({bool? isRead}) {
    return AppNotification(
      id: id,
      recipientId: recipientId,
      senderId: senderId,
      title: title,
      body: body,
      category: category,
      appointmentId: appointmentId,
      threadId: threadId,
      artistId: artistId,
      bookingId: bookingId,
      isRead: isRead ?? this.isRead,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toPayload() {
    return {
      'notificationId': id,
      'category': category,
      'senderId': senderId,
      if (appointmentId != null && appointmentId!.isNotEmpty)
        'appointmentId': appointmentId,
      if (threadId != null && threadId!.isNotEmpty) 'threadId': threadId,
      if (artistId != null && artistId!.isNotEmpty) 'artistId': artistId,
      if (bookingId != null && bookingId!.isNotEmpty) 'bookingId': bookingId,
    };
  }
}
