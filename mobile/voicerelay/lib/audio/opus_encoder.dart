// Cross-platform entry: real FFI encoder on mobile, always-unavailable stub on web.
export 'opus_encoder_stub.dart' if (dart.library.ffi) 'opus_encoder_ffi.dart';