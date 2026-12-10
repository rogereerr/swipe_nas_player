import 'dart:async';
import 'dart:typed_data';

/// Random-access byte stream abstraction consumed by [SmbStreamProxy].
///
/// Decouples HTTP Range serving from `smb_connect`, enabling 100% deterministic
/// unit tests using in-memory byte buffers or local files.
abstract interface class RandomAccessByteSource {
  /// Total byte length of the underlying file.
  Future<int> getLength();

  /// Opens a stream reading bytes from [start] (inclusive) to [end] (exclusive).
  Stream<Uint8List> openRange(int start, int end);

  /// Optional MIME content type (e.g. `video/mp4`).
  String get contentType;
}

/// Pure in-memory implementation of [RandomAccessByteSource] for testing.
class MemoryByteSource implements RandomAccessByteSource {
  MemoryByteSource(
    this.bytes, {
    this.contentType = 'video/mp4',
    this.chunkSize = 64 * 1024,
  });

  final Uint8List bytes;
  final int chunkSize;

  @override
  final String contentType;

  @override
  Future<int> getLength() async => bytes.length;

  @override
  Stream<Uint8List> openRange(int start, int end) async* {
    var offset = start;
    while (offset < end) {
      final next = (offset + chunkSize) > end ? end : (offset + chunkSize);
      yield Uint8List.sublistView(bytes, offset, next);
      offset = next;
    }
  }
}
