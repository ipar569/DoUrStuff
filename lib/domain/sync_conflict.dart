/// One change of this device that waits for a keep mine / keep theirs
/// choice, described for display. Values are plain text, never raw data.
final class SyncConflict {
  const SyncConflict({
    required this.id,
    required this.subject,
    required this.field,
    required this.mine,
    required this.theirs,
    required this.canKeepMine,
  });

  /// Opaque to the screen; pass it back to choose.
  final String id;

  /// What changed, such as `Task "Plan trip"`.
  final String subject;

  /// Which part of it, such as `Title`.
  final String field;

  /// This device's change, and what is kept now.
  final String mine, theirs;

  /// False when this device's change cannot be applied over what is kept
  /// now, for example on something deleted elsewhere.
  final bool canKeepMine;
}

/// Offered by a repository whose changes can wait for a choice.
abstract interface class ConflictReview {
  /// What waits now, oldest first.
  Future<List<SyncConflict>> conflicts();

  /// Applies this device's change over what is kept now.
  Future<void> keepMine(String id);

  /// Keeps what is there now and drops this device's change.
  Future<void> keepTheirs(String id);
}
