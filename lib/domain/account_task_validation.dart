/// The account status/completion group is indivisible. Completion time is
/// device provenance in UTC epoch milliseconds, never a conflict ordering key.
bool validAccountStatusGroup(Object? value) {
  if (value is! Map ||
      value.length != 2 ||
      !value.containsKey('status') ||
      !value.containsKey('completed_at')) {
    return false;
  }
  final completedAt = value['completed_at'];
  return switch (value['status']) {
    'completed' =>
      completedAt is int &&
          completedAt >= -8640000000000000 &&
          completedAt <= 8640000000000000,
    'todo' || 'in_progress' || 'cancelled' => completedAt == null,
    _ => false,
  };
}

/// The most UTF-16 units an account description may have. Lower than the
/// guest limit so that every valid edit, which carries its base value and
/// its new value, fits one 64-KiB operation; see [accountDescriptionProblem].
const maxAccountDescriptionUnits = 8000;

/// Why [value] cannot be an account description, or null when it can. Never
/// trims or rewrites the text. NUL and unpaired surrogates cannot be stored
/// by the server, and other control characters (tab, line feed and carriage
/// return aside) would take six bytes each in JSON; refusing them keeps
/// every remaining unit at three bytes or fewer.
String? accountDescriptionProblem(String value) {
  if (value.length > maxAccountDescriptionUnits) {
    return 'In an account, a description can have at most 8,000 characters.';
  }
  final units = value.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final c = units[i];
    if (c < 0x20 && c != 0x09 && c != 0x0a && c != 0x0d) {
      return 'In an account, a description cannot contain control characters '
          'other than tabs and line breaks.';
    }
    if (c >= 0xdc00 && c <= 0xdfff ||
        c >= 0xd800 &&
            c <= 0xdbff &&
            (++i == units.length || units[i] < 0xdc00 || units[i] > 0xdfff)) {
      return 'The description contains a character that cannot be stored.';
    }
  }
  return null;
}

/// The server's rule, `sync_private.valid_description`, on both sides.
bool validAccountDescription(Object? value) =>
    value is String && accountDescriptionProblem(value) == null;

bool validAccountEstimate(Object? value) =>
    value == null || (value is int && value >= 1 && value <= 5256000);

/// Canonical order is an atomic object, independent from live child membership.
bool validAccountMilestoneOrder(Object? value) {
  if (value is! Map || value.length != 1 || value['ordered_ids'] is! List) {
    return false;
  }
  final ids = value['ordered_ids'] as List;
  final uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  return ids.every((id) => id is String && uuid.hasMatch(id)) &&
      ids.toSet().length == ids.length;
}
