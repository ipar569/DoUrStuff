// Draws the app icon files from lib/app/logo.dart.
// Run: flutter test tool/render_logo.dart
// Writes the Windows icon, which tool/package_windows.ps1 also makes the
// package's images from, and the icons for Android 7. Later Android versions
// use the vector drawables in android/app/src/main/res/drawable.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dourstuff/app/logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Uint8List> _draw(int size, ui.ImageByteFormat format) async {
  final recorder = ui.PictureRecorder();
  // Icons of a few pixels need a larger mark to stay readable.
  LogoPainter(markScale: size <= 24 ? 1.16 : 1)
      .paint(Canvas(recorder), Size.square(size.toDouble()));
  final image = await recorder.endRecording().toImage(size, size);
  final data = await image.toByteData(format: format);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// A 32-bit icon bitmap: rows from the bottom up, then an unused mask.
Future<Uint8List> _bitmap(int size) async {
  final rgba = await _draw(size, ui.ImageByteFormat.rawStraightRgba);
  final mask = (size + 31) ~/ 32 * 4 * size;
  final out = ByteData(40 + rgba.length + mask)
    ..setUint32(0, 40, Endian.little)
    ..setInt32(4, size, Endian.little)
    ..setInt32(8, size * 2, Endian.little)
    ..setUint16(12, 1, Endian.little)
    ..setUint16(14, 32, Endian.little)
    ..setUint32(20, rgba.length + mask, Endian.little);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final from = (y * size + x) * 4;
      final to = 40 + ((size - 1 - y) * size + x) * 4;
      for (final (i, channel) in [2, 1, 0, 3].indexed) {
        out.setUint8(to + i, rgba[from + channel]);
      }
    }
  }
  return out.buffer.asUint8List();
}

void main() => test('draws the icon files', () async {
  final frames = {
    for (final size in [16, 20, 24, 30, 32, 36, 40, 48, 64])
      size: await _bitmap(size),
    256: await _draw(256, ui.ImageByteFormat.png),
  };
  final header = ByteData(6 + 16 * frames.length)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, frames.length, Endian.little);
  var offset = header.lengthInBytes;
  for (final (i, MapEntry(key: size, value: bytes)) in frames.entries.indexed) {
    final at = 6 + 16 * i;
    header
      ..setUint8(at, size % 256)
      ..setUint8(at + 1, size % 256)
      ..setUint16(at + 4, 1, Endian.little)
      ..setUint16(at + 6, 32, Endian.little)
      ..setUint32(at + 8, bytes.length, Endian.little)
      ..setUint32(at + 12, offset, Endian.little);
    offset += bytes.length;
  }
  File('windows/runner/resources/app_icon.ico').writeAsBytesSync([
    ...header.buffer.asUint8List(),
    for (final bytes in frames.values) ...bytes,
  ]);
  for (final (density, size) in [
    ('mdpi', 48),
    ('hdpi', 72),
    ('xhdpi', 96),
    ('xxhdpi', 144),
    ('xxxhdpi', 192),
  ]) {
    File('android/app/src/main/res/mipmap-$density/ic_launcher.png')
        .writeAsBytesSync(await _draw(size, ui.ImageByteFormat.png));
  }
});
