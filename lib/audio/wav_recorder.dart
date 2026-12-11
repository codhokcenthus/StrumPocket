import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Metadata returned once a performance recording has been written to `.wav`.
class WavRecordingResult {
  const WavRecordingResult({
    required this.filePath,
    required this.fileName,
    required this.duration,
    required this.sampleCount,
    required this.fileSizeBytes,
  });

  final String filePath;
  final String fileName;
  final Duration duration;
  final int sampleCount;
  final int fileSizeBytes;
}

/// Captures 44.1 kHz 16-bit mono PCM audio frames in memory pages and encodes
/// a valid RIFF `.wav` file to local application storage.
class WavRecorder {
  WavRecorder({
    this.sampleRate = 44100,
    this.channels = 1,
  });

  static const int _pageSizeSamples = 16384; // 32 KB per Int16List page.
  static const int _bitsPerSample = 16;

  final int sampleRate;
  final int channels;

  final List<Int16List> _pages = <Int16List>[];
  Int16List _currentPage = Int16List(_pageSizeSamples);
  int _pageOffset = 0;
  int _totalSamples = 0;

  int get totalSamples => _totalSamples;

  Duration get recordedDuration {
    final frames = _totalSamples ~/ channels;
    final microseconds = (frames * 1000000) ~/ sampleRate;
    return Duration(microseconds: microseconds);
  }

  /// Appends [frameCount] float32 samples (`-1.0..1.0`) as 16-bit signed PCM.
  void addFloatSamples(Float32List samples, int frameCount) {
    final count = frameCount < samples.length ? frameCount : samples.length;
    for (int i = 0; i < count; i++) {
      if (_pageOffset >= _pageSizeSamples) {
        _pages.add(_currentPage);
        _currentPage = Int16List(_pageSizeSamples);
        _pageOffset = 0;
      }
      final clamped = samples[i].clamp(-1.0, 1.0);
      _currentPage[_pageOffset++] = (clamped * 32767.0).round();
      _totalSamples++;
    }
  }

  /// Clears all recorded audio buffers.
  void clear() {
    _pages.clear();
    _currentPage = Int16List(_pageSizeSamples);
    _pageOffset = 0;
    _totalSamples = 0;
  }

  /// Builds a standard 44-byte RIFF/WAVE PCM header for [dataByteLength] bytes.
  static Uint8List buildWavHeader({
    required int dataByteLength,
    required int sampleRate,
    required int channels,
    int bitsPerSample = _bitsPerSample,
  }) {
    final byteRate = sampleRate * channels * (bitsPerSample ~/ 8);
    final blockAlign = channels * (bitsPerSample ~/ 8);
    final header = ByteData(44);

    // "RIFF" chunk descriptor
    header.setUint8(0, 0x52); // R
    header.setUint8(1, 0x49); // I
    header.setUint8(2, 0x46); // F
    header.setUint8(3, 0x46); // F
    header.setUint32(4, 36 + dataByteLength, Endian.little);
    header.setUint8(8, 0x57); // W
    header.setUint8(9, 0x41); // A
    header.setUint8(10, 0x56); // V
    header.setUint8(11, 0x45); // E

    // "fmt " sub-chunk
    header.setUint8(12, 0x66); // f
    header.setUint8(13, 0x6D); // m
    header.setUint8(14, 0x74); // t
    header.setUint8(15, 0x20); // ' '
    header.setUint32(16, 16, Endian.little); // PCM sub-chunk size
    header.setUint16(20, 1, Endian.little); // AudioFormat = 1 (PCM)
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, bitsPerSample, Endian.little);

    // "data" sub-chunk
    header.setUint8(36, 0x64); // d
    header.setUint8(37, 0x61); // a
    header.setUint8(38, 0x74); // t
    header.setUint8(39, 0x61); // a
    header.setUint32(40, dataByteLength, Endian.little);

    return header.buffer.asUint8List();
  }

  /// Generates a timestamped filename: `StrumPocket_YYYYMMDD_HHMMSS.wav`.
  static String buildTimestampedFileName([DateTime? timestamp]) {
    final now = timestamp ?? DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final datePart = '${now.year}${two(now.month)}${two(now.day)}';
    final timePart = '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    return 'StrumPocket_${datePart}_$timePart.wav';
  }

  /// Encodes the current buffered PCM audio as a full in-memory `.wav` byte array.
  Uint8List toWavBytes() {
    final dataBytes = _totalSamples * 2;
    final result = Uint8List(44 + dataBytes);
    final header = buildWavHeader(
      dataByteLength: dataBytes,
      sampleRate: sampleRate,
      channels: channels,
    );
    result.setRange(0, 44, header);

    int writeOffset = 44;
    for (final page in _pages) {
      final bytes = page.buffer.asUint8List(0, page.length * 2);
      result.setRange(writeOffset, writeOffset + bytes.length, bytes);
      writeOffset += bytes.length;
    }
    if (_pageOffset > 0) {
      final tailBytes = _currentPage.buffer.asUint8List(0, _pageOffset * 2);
      result.setRange(writeOffset, writeOffset + tailBytes.length, tailBytes);
    }
    return result;
  }

  /// Streams the RIFF header and recorded PCM pages directly to a local `.wav` file.
  Future<WavRecordingResult> saveToFile({DateTime? timestamp}) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final recordingsDir = Directory('${docsDir.path}/recordings');
    if (!await recordingsDir.exists()) {
      await recordingsDir.create(recursive: true);
    }

    final fileName = buildTimestampedFileName(timestamp);
    final filePath = '${recordingsDir.path}/$fileName';
    final file = File(filePath);

    final dataBytes = _totalSamples * 2;
    final header = buildWavHeader(
      dataByteLength: dataBytes,
      sampleRate: sampleRate,
      channels: channels,
    );

    final raf = await file.open(mode: FileMode.write);
    try {
      await raf.writeFrom(header);
      for (final page in _pages) {
        await raf.writeFrom(page.buffer.asUint8List(0, page.length * 2));
      }
      if (_pageOffset > 0) {
        await raf.writeFrom(
          _currentPage.buffer.asUint8List(0, _pageOffset * 2),
        );
      }
      await raf.flush();
    } finally {
      await raf.close();
    }

    return WavRecordingResult(
      filePath: filePath,
      fileName: fileName,
      duration: recordedDuration,
      sampleCount: _totalSamples,
      fileSizeBytes: 44 + dataBytes,
    );
  }
}
