import 'package:flutter/services.dart';

/// Text shared to the app on Android. The platform keeps the latest until it
/// is taken, so a share that started the app is not lost.
abstract final class AndroidShares {
  static const channel = MethodChannel('app.dourstuff/share/v1');

  /// Calls [onShared] for text waiting now and for every later share.
  static Future<void> listen(
    void Function(String text, String? subject) onShared,
  ) async {
    Future<void> take() async {
      final value = await channel.invokeMapMethod<String, String?>('take');
      if (value?['text'] case final text? when text.trim().isNotEmpty) {
        onShared(text, value!['subject']);
      }
    }

    channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') await take();
    });
    await take();
  }
}

/// Files in a place the user chooses, through Android's document picker.
abstract final class AndroidDocuments {
  static const channel = MethodChannel('app.dourstuff/document/v1');

  /// Asks where to create [name], writes [text] there and returns the name
  /// it got. Null when the user cancelled; throws when it was not written.
  static Future<String?> create(String name, String text) =>
      channel.invokeMethod<String>('create', {'name': name, 'text': text});
}
