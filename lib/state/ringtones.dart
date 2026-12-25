import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

class RingtoneOption {
  const RingtoneOption(this.id, this.label);
  final String id;
  final String label;
}

/// Built-in ringtones. They are generated here as small WAV files (no third-party audio is bundled)
/// and written once to the user's local app-data folder; the native plugin loops the file.
class Ringtones {
  static const options = [
    RingtoneOption('classic', 'Classic phone'),
    RingtoneOption('chime', 'Soft chime'),
    RingtoneOption('digital', 'Digital'),
    RingtoneOption('office', 'Office'),
  ];

  static const _rate = 16000;

  static const _ch = MethodChannel('voxphone/sip');
  static const _customExt = ['mp3', 'wav', 'ogg', 'm4a', 'aac', 'flac'];
  static const maxCustomBytes = 15 * 1024 * 1024;

  /// The app's private, permanent folder for ringtones (Android: the app's files folder; Windows: %LOCALAPPDATA%).
  static Future<Directory> _dir() async {
    final sep = Platform.pathSeparator;
    String? base;
    try {
      base = await _ch.invokeMethod<String>('appDir');
    } catch (_) {}
    if (base == null || base.isEmpty) {
      final local = Platform.environment['LOCALAPPDATA'];
      base = '${local ?? Directory.systemTemp.path}${sep}VOXPHONE';
    }
    final dir = Directory('$base${sep}ringtones');
    await dir.create(recursive: true);
    return dir;
  }

  /// Copies a file chosen in the phone's file picker into the app's private folder and returns the new path.
  /// Throws a FormatException with a readable message when the file cannot be used.
  static Future<String> importCustom(String source) async {
    final dot = source.lastIndexOf('.');
    final ext = dot < 0 ? '' : source.substring(dot + 1).toLowerCase();
    if (!_customExt.contains(ext)) {
      throw const FormatException('Choose an audio file: MP3, WAV, OGG, M4A, AAC or FLAC.');
    }
    final f = File(source);
    if (!await f.exists()) throw const FormatException('Could not read that file.');
    if (await f.length() > maxCustomBytes) {
      throw const FormatException('That file is larger than 15 MB. Choose a shorter ringtone.');
    }
    final dir = await _dir();
    final dest = File('${dir.path}${Platform.pathSeparator}custom-${DateTime.now().millisecondsSinceEpoch}.$ext');
    await f.copy(dest.path);
    return dest.path;
  }

  /// Deletes an earlier imported ringtone, but only a copy this app made itself (never a file the user owns).
  static Future<void> deleteIfOwned(String path) async {
    try {
      final dir = await _dir();
      final name = path.split(RegExp(r'[\\/]')).last;
      if (path.startsWith(dir.path) && name.startsWith('custom-')) await File(path).delete();
    } catch (_) {}
  }

  static Future<String> pathFor(String id) async {
    final safe = options.any((o) => o.id == id) ? id : 'classic';
    final dir = await _dir();
    final f = File('${dir.path}${Platform.pathSeparator}$safe-v1.wav');
    if (!await f.exists()) await f.writeAsBytes(_wav(safe), flush: true);
    return f.path;
  }

  static Uint8List _wav(String id) {
    final s = <double>[];
    void tone(List<double> freqs, double sec, {double decay = 0}) {
      final n = (sec * _rate).round();
      final fadeLen = 0.008 * _rate;
      for (var i = 0; i < n; i++) {
        final t = i / _rate;
        var v = 0.0;
        for (final f in freqs) {
          v += math.sin(2 * math.pi * f * t) / freqs.length;
        }
        final fade = math.min(1.0, math.min(i, n - 1 - i) / fadeLen); // no clicks at the edges
        final env = decay > 0 ? math.exp(-decay * t) : 1.0;
        s.add(v * fade * env * 0.55);
      }
    }

    void gap(double sec) => s.addAll(List<double>.filled((sec * _rate).round(), 0));

    switch (id) {
      case 'chime':
        for (final f in const [659.25, 783.99, 880.0, 1046.5]) {
          tone([f], 0.32, decay: 6);
        }
        gap(1.3);
        break;
      case 'digital':
        for (var g = 0; g < 2; g++) {
          for (var i = 0; i < 3; i++) {
            tone([1000], 0.1);
            gap(0.07);
          }
          gap(0.35);
        }
        gap(1.2);
        break;
      case 'office':
        tone([425], 0.4);
        gap(0.2);
        tone([425], 0.4);
        gap(2.0);
        break;
      default: // classic
        tone([440, 480], 1.0);
        gap(2.0);
    }

    final data = ByteData(44 + s.length * 2);
    void str(int o, String t) {
      for (var i = 0; i < t.length; i++) {
        data.setUint8(o + i, t.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    data.setUint32(4, 36 + s.length * 2, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little); // PCM
    data.setUint16(22, 1, Endian.little); // mono
    data.setUint32(24, _rate, Endian.little);
    data.setUint32(28, _rate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    str(36, 'data');
    data.setUint32(40, s.length * 2, Endian.little);
    for (var i = 0; i < s.length; i++) {
      data.setInt16(44 + i * 2, (s[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
    }
    return data.buffer.asUint8List();
  }
}
