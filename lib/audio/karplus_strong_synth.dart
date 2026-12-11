import 'dart:math' as math;
import 'dart:typed_data';

/// Strum or pick gesture classification used to shape pluck dynamics.
enum PluckStyle {
  downStrum,
  upStrum,
  pick,
  mutedChuck,
}

/// Pure-Dart Karplus-Strong physical modeling guitar voice for one string.
class _GuitarStringVoice {
  _GuitarStringVoice(this.stringIndex, this.sampleRate);

  static const int _bufferSize = 1024; // Power of two for fast bitmasking.
  static const int _bufferMask = _bufferSize - 1;

  final int stringIndex;
  final int sampleRate;

  final Float32List _delayLine = Float32List(_bufferSize);
  int _writeIndex = 0;
  int _intDelay = 200;
  double _fracDelay = 0.0;

  double _filterBlend = 0.35; // 2-tap FIR low-pass coefficient (phase delay = b).
  double _feedbackGain = 0.996;
  double _prevDelayed = 0.0;

  bool _isActive = false;
  bool _isReleasing = false;
  double _releaseGain = 1.0;
  double _releaseCoeff = 0.9985;
  double _silenceCounter = 0;

  /// Deterministic fast LCG PRNG state (seeded per string so chords sound wide).
  int _rngState = 0x13579BDF;

  double _nextNoise() {
    _rngState = (1664525 * _rngState + 1013904223) & 0x7FFFFFFF;
    return (_rngState / 1073741823.5) - 1.0;
  }

  /// Triggers a plucked string or muted percussive chuck.
  void trigger({
    required double frequencyHz,
    required double velocity,
    required PluckStyle style,
  }) {
    final clampedVel = velocity.clamp(0.05, 1.0);
    final isMuted = style == PluckStyle.mutedChuck || frequencyHz <= 0.0;

    // Shape tone brightness & decay based on gesture type.
    final double brightness;
    final double effectiveFreq;

    if (isMuted) {
      // Short woody muted string "chuck" across string gauges.
      effectiveFreq = 185.0 + (5 - stringIndex) * 28.0;
      brightness = 0.32;
      _feedbackGain = 0.80;
    } else {
      effectiveFreq = frequencyHz.clamp(65.0, 1400.0);
      switch (style) {
        case PluckStyle.downStrum:
          brightness = 0.62;
          break;
        case PluckStyle.upStrum:
          brightness = 0.82;
          break;
        case PluckStyle.pick:
          brightness = 0.74;
          break;
        case PluckStyle.mutedChuck:
          brightness = 0.32;
          break;
      }
      // Bass strings sustain naturally longer than treble strings.
      final targetTauSeconds = 2.9 - stringIndex * 0.24;
      _feedbackGain = math.exp(-1.0 / (targetTauSeconds * effectiveFreq));
    }

    // 2-tap FIR filter (1 - b) * x[n] + b * x[n-1] has exact phase delay = b.
    _filterBlend = (0.48 - brightness * 0.28).clamp(0.16, 0.48);

    final rawPeriod = (sampleRate / effectiveFreq) - _filterBlend;
    final clampedPeriod = rawPeriod.clamp(16.0, (_bufferSize - 4).toDouble());
    _intDelay = clampedPeriod.floor();
    _fracDelay = clampedPeriod - _intDelay;

    // Seed PRNG uniquely per trigger + string so repeated strums sound organic.
    _rngState ^= (stringIndex + 1) * 0x9E3779B9;

    // Generate shaped pluck excitation in the delay line.
    final exciteLen = _intDelay + 2;
    double lpState = 0.0;
    final lpAlpha = isMuted ? 0.45 : (0.35 + brightness * 0.45);
    final pickOffset = math.max(2, (_intDelay * 0.16).round());

    double mean = 0.0;
    // Write forward into temporary positions then copy into ring buffer.
    for (int i = 0; i < exciteLen; i++) {
      final white = _nextNoise();
      lpState = lpState + lpAlpha * (white - lpState);
      // Add subtle warm fundamental body impulse at start of pluck.
      final fundamental = isMuted
          ? 0.0
          : 0.24 * math.sin(2.0 * math.pi * i / clampedPeriod);
      final sample = lpState * 0.85 + fundamental;
      final idx = (_writeIndex - i) & _bufferMask;
      _delayLine[idx] = sample;
      mean += sample;
    }

    // Remove DC offset and apply pick-position comb notch + amplitude scaling.
    mean /= exciteLen;
    final gain = clampedVel * (isMuted ? 0.55 : 0.92);
    for (int i = exciteLen - 1; i >= 0; i--) {
      final idx = (_writeIndex - i) & _bufferMask;
      double s = _delayLine[idx] - mean;
      if (!isMuted && i >= pickOffset) {
        final combIdx = (_writeIndex - (i - pickOffset)) & _bufferMask;
        s -= 0.35 * (_delayLine[combIdx] - mean);
      }
      _delayLine[idx] = s * gain;
    }

    _prevDelayed = 0.0;
    _isActive = true;
    _isReleasing = isMuted;
    _releaseGain = 1.0;
    _releaseCoeff = isMuted ? 0.9980 : 0.9990;
    _silenceCounter = 0;
  }

  /// Gently damps ringing notes when the user lifts their fretting hand.
  void softDamp() {
    if (!_isActive) return;
    _isReleasing = true;
    _releaseCoeff = 0.9984; // ~65ms smooth damp.
  }

  /// Computes the next single audio sample for this string.
  double nextSample() {
    if (!_isActive) return 0.0;

    final readPos0 = (_writeIndex - _intDelay) & _bufferMask;
    final readPos1 = (_writeIndex - _intDelay - 1) & _bufferMask;

    final s0 = _delayLine[readPos0];
    final s1 = _delayLine[readPos1];
    final delayed = s0 + _fracDelay * (s1 - s0);

    final filtered =
        (1.0 - _filterBlend) * delayed + _filterBlend * _prevDelayed;
    _prevDelayed = delayed;

    double output = filtered * _feedbackGain;
    _delayLine[_writeIndex] = output;
    _writeIndex = (_writeIndex + 1) & _bufferMask;

    if (_isReleasing) {
      _releaseGain *= _releaseCoeff;
      output *= _releaseGain;
      if (_releaseGain < 0.0015) {
        _isActive = false;
        return 0.0;
      }
    }

    if (output.abs() < 1e-5) {
      _silenceCounter++;
      if (_silenceCounter > 512) {
        _isActive = false;
      }
    } else {
      _silenceCounter = 0;
    }

    return output;
  }
}

/// 6-string polyphonic Karplus-Strong acoustic guitar synthesizer.
///
/// Pre-allocates all delay lines and renders directly into caller-provided
/// `Float32List` buffers with zero per-frame heap allocations.
class KarplusStrongSynth {
  KarplusStrongSynth({this.sampleRate = 44100})
      : _voices = List<_GuitarStringVoice>.generate(
          6,
          (index) => _GuitarStringVoice(index, sampleRate),
          growable: false,
        );

  final int sampleRate;
  final List<_GuitarStringVoice> _voices;

  /// Triggers string [stringIndex] (0 = 6th Low E .. 5 = 1st High E).
  void triggerString({
    required int stringIndex,
    required double frequencyHz,
    required double velocity,
    required PluckStyle style,
  }) {
    if (stringIndex < 0 || stringIndex >= _voices.length) return;
    _voices[stringIndex].trigger(
      frequencyHz: frequencyHz,
      velocity: velocity,
      style: style,
    );
  }

  /// Gently damps all ringing strings when a chord hold pad is released.
  void softDampAll() {
    for (int i = 0; i < _voices.length; i++) {
      _voices[i].softDamp();
    }
  }

  /// Renders [frameCount] mono float32 samples (`-1.0..1.0`) into [output].
  void renderBlock(Float32List output, int frameCount) {
    final count = math.min(frameCount, output.length);
    for (int n = 0; n < count; n++) {
      double mix = 0.0;
      for (int s = 0; s < 6; s++) {
        mix += _voices[s].nextSample();
      }
      // Scale for 6-string polyphony and apply smooth soft-clipping limiter.
      final scaled = mix * 0.32;
      output[n] = scaled / (1.0 + 0.28 * scaled.abs());
    }
  }
}
