/// Integration contracts between the domain and the device or network.
abstract interface class Clock {
  DateTime nowUtc();
}

final class SystemClock implements Clock {
  const SystemClock();
  @override
  DateTime nowUtc() => DateTime.now().toUtc();
}

abstract interface class AuthSessionStore {
  Future<String?> readRefreshToken(String accountId);
  Future<void> writeRefreshToken(String accountId, String token);
  Future<void> removeSession(String accountId);
}

/// The device's notification service. Registration IDs are chosen by the
/// caller and are private to this installation.
abstract interface class ReminderNotifier {
  /// Whether the OS currently lets this app show notifications.
  Future<bool> permitted();

  /// Asks the user where the OS has a prompt; returns the outcome.
  Future<bool> requestPermission();

  /// Registers one notification at [atUtc], replacing any with the same [id].
  /// The payload never carries credentials or task content.
  Future<void> schedule({
    required int id,
    required DateTime atUtc,
    required String title,
    required String body,
    required String payload,
  });

  /// Removes a registered or already shown notification.
  Future<void> cancel(int id);
  Future<void> cancelAll();

  /// IDs the OS still holds for later, or null when it cannot say.
  Future<Set<int>?> pendingIds();
}

abstract interface class TimeZoneProvider {
  String get deviceIanaZone;
  String get databaseVersion;
}
