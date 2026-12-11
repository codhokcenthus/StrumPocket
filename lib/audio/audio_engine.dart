import 'dart:async';
import 'dart:typed_data';

import 'package:mp_audio_stream/mp_audio_stream.dart';

import '../models/chord_engine.dart';
import 'karplus_strong_synth.dart';
import 'wav_recorder.dart';

/// Coordinates real-time 44.1 kHz PCM synthesis via `mp_audio_stream` and
/// simultaneous lossless 16-bit WAV recording via [WavRecorder].
class GuitarAudioEngine {
  GuitarAudioEngine({
    this.sampleRate = 44100,
  })  : _synth = KarplusStrongSynth(sampleRate: sampleRate),
        _recorder = WavRecorder(sampleRate: sampleRate, channels: 1),
        _blockBuffer = Float32List(_blockSize);

  static const int _blockSize = 512; // ~11.6 ms at 44.1 kHz.

  final int sampleRate;
  final KarplusStrongSynth _synth;
  final WavRecorder _recorder;
  final Float32List _blockBuffer;

  AudioStream? _audioStream;
  Timer? _tickTimer;
  final Stopwatch _stopwatch = Stopwatch();

  int _generatedFrames = 0;
  bool _isRunning = false;
  bool _recordingActive = false;
  bool _isDisposed = false;

  Duration get recordedDuration => _recorder.recordedDuration;

  /// Starts the low-latency PCM output stream and prepares recording.
  Future<void> start() async {
    if (_isRunning || _isDisposed) return;

    _recorder.clear();
    _recordingActive = false;
    _generatedFrames = 0;

    final stream = getAudioStream();
    _audioStream = stream;
    stream.init(
      bufferMilliSec: 160,
      waitingBufferMilliSec: 25,
      channels: 1,
      sampleRate: sampleRate,
    );
    await stream.resume();

    // Prime the stream with two silent blocks to prevent initial underrun.
    _blockBuffer.fillRange(0, _blockSize, 0.0);
    stream.push(_blockBuffer);
    stream.push(_blockBuffer);

    _stopwatch
      ..reset()
      ..start();

    _isRunning = true;
    _tickTimer = Timer.periodic(
      const Duration(milliseconds: 8),
      (_) => _onAudioTick(),
    );
  }

  void _onAudioTick() {
    if (!_isRunning || _isDisposed) return;
    final stream = _audioStream;
    if (stream == null) return;

    final elapsedUs = _stopwatch.elapsedMicroseconds;
    final targetFrames = (elapsedUs * sampleRate) ~/ 1000000;
    int pending = targetFrames - _generatedFrames;

    // If the UI thread paused briefly, resync frame clock cleanly.
    if (pending > sampleRate ~/ 4) {
      _generatedFrames = targetFrames - _blockSize * 2;
      pending = _blockSize * 2;
    }

    int blocksThisTick = 0;
    while (pending >= _blockSize && blocksThisTick < 4) {
      _synth.renderBlock(_blockBuffer, _blockSize);
      stream.push(_blockBuffer);
      if (_recordingActive) {
        _recorder.addFloatSamples(_blockBuffer, _blockSize);
      }
      _generatedFrames += _blockSize;
      pending -= _blockSize;
      blocksThisTick++;
    }
  }

  /// Marks that the user has begun interacting so recording captures from the
  /// first chord hold or strum without leading dead air.
  void _ensureRecordingStarted() {
    if (!_recordingActive) {
      _recordingActive = true;
    }
  }

  /// Notifies the engine that the user pressed the Current Chord hold pad.
  void onChordHeld() {
    _ensureRecordingStarted();
  }

  /// Gently damps ringing notes when the user lifts their fretting finger.
  void onChordReleased() {
    _synth.softDampAll();
  }

  /// Triggers a string pluck or muted percussive chuck.
  ///
  /// When [isChordHeld] is false or [activeChord] is null, or when the string
  /// is muted (`-1`) in [activeChord], a dampened percussive chuck is played.
  void triggerString({
    required int stringIndex,
    required GuitarChord? activeChord,
    required bool isChordHeld,
    required PluckStyle style,
    double velocity = 0.85,
  }) {
    _ensureRecordingStarted();

    if (!isChordHeld || activeChord == null) {
      _synth.triggerString(
        stringIndex: stringIndex,
        frequencyHz: -1.0,
        velocity: velocity,
        style: PluckStyle.mutedChuck,
      );
      return;
    }

    final freq = activeChord.frequenciesHz[stringIndex];
    if (freq <= 0.0) {
      _synth.triggerString(
        stringIndex: stringIndex,
        frequencyHz: -1.0,
        velocity: velocity * 0.85,
        style: PluckStyle.mutedChuck,
      );
      return;
    }

    _synth.triggerString(
      stringIndex: stringIndex,
      frequencyHz: freq,
      velocity: velocity,
      style: style,
    );
  }

  /// Stops live playback, renders a short natural release tail into the buffer,
  /// and writes the timestamped `.wav` file to local storage.
  Future<WavRecordingResult> finalizeAndSaveRecording() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    _stopwatch.stop();
    _isRunning = false;

    _synth.softDampAll();

    // Render ~140 ms natural decay tail so the ending never clicks abruptly.
    if (!_recordingActive) {
      _recordingActive = true;
    }
    const tailBlocks = 12;
    for (int i = 0; i < tailBlocks; i++) {
      _synth.renderBlock(_blockBuffer, _blockSize);
      _recorder.addFloatSamples(_blockBuffer, _blockSize);
    }

    // Ensure at least a valid short audio clip if user exited instantly.
    if (_recorder.totalSamples < sampleRate ~/ 4) {
      final neededBlocks =
          ((sampleRate ~/ 4) - _recorder.totalSamples + _blockSize - 1) ~/
              _blockSize;
      for (int i = 0; i < neededBlocks; i++) {
        _synth.renderBlock(_blockBuffer, _blockSize);
        _recorder.addFloatSamples(_blockBuffer, _blockSize);
      }
    }

    _teardownAudioStream();
    return _recorder.saveToFile();
  }

  void _teardownAudioStream() {
    final stream = _audioStream;
    _audioStream = null;
    if (stream != null) {
      try {
        stream.uninit();
      } catch (_) {
        // Ignore platform cleanup errors if already uninitialized.
      }
    }
  }

  /// Stops audio output and discards any unsaved recording.
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _isRunning = false;
    _tickTimer?.cancel();
    _tickTimer = null;
    _stopwatch.stop();
    _teardownAudioStream();
    _recorder.clear();
  }
}
