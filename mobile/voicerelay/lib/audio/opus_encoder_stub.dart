/// Web fallback: no FFI Opus encoder; the client keeps using PCM16.
class OpusFrameEncoder {
  bool get available => false;

  Future<void> init() async {
    throw UnsupportedError('Opus encoder is not available on this platform');
  }

  void encode(List<int> pcm16, void Function(List<int> packet) emit) {}

  void flush(void Function(List<int> packet) emit) {}

  void destroy() {}

  void reset() {}
}