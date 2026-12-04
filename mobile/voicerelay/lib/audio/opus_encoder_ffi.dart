import 'dart:typed_data';

import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;

/// Encodes 16 kHz mono PCM16 into 40 ms Opus packets.
/// Falls back to PCM16 transport when init fails (see VoiceRelayClient).
class OpusFrameEncoder {
  static const int sampleRate = 16000;
  static const int channels = 1;
  static const int frameSamples = 640; // 40 ms
  static const int frameBytes = frameSamples * 2;

  SimpleOpusEncoder? _encoder;
  final List<int> _pending = <int>[];

  bool get available => _encoder != null;

  Future<void> init() async {
    final library = await opus_flutter.load();
    // opus_dart resolves dart:ffi vs web_ffi per platform; on mobile this is
    // a dart:ffi DynamicLibrary. The cast stays dynamic for the web analyzer.
    initOpus(library as dynamic);
    _encoder = SimpleOpusEncoder(
      sampleRate: sampleRate,
      channels: channels,
      application: Application.voip,
    );
  }

  /// Feed PCM16LE bytes of any size; whole 40 ms frames are encoded immediately.
  void encode(List<int> pcm16, void Function(List<int> packet) emit) {
    final encoder = _encoder;
    if (encoder == null) return;
    _pending.addAll(pcm16);
    while (_pending.length >= frameBytes) {
      final frame = _pending.sublist(0, frameBytes);
      _pending.removeRange(0, frameBytes);
      emit(encoder.encode(input: _toInt16(frame)));
    }
  }

  /// Pads the last partial frame with silence so it still gets encoded.
  void flush(void Function(List<int> packet) emit) {
    final encoder = _encoder;
    if (encoder == null || _pending.isEmpty) return;
    final frame = List<int>.filled(frameBytes, 0);
    frame.setRange(0, _pending.length, _pending);
    _pending.clear();
    emit(encoder.encode(input: _toInt16(frame)));
  }

  /// Drops buffered samples between sessions while keeping the encoder alive;
  /// recreating libopus on every reconnect was occasionally failing.
  void reset() {
    _pending.clear();
  }

  void destroy() {
    _pending.clear();
    _encoder?.destroy();
    _encoder = null;
  }

  Int16List _toInt16(List<int> littleEndianBytes) {
    final samples = Int16List(littleEndianBytes.length ~/ 2);
    for (var i = 0; i < samples.length; i++) {
      var value = littleEndianBytes[2 * i] | (littleEndianBytes[2 * i + 1] << 8);
      if (value >= 0x8000) value -= 0x10000;
      samples[i] = value;
    }
    return samples;
  }
}