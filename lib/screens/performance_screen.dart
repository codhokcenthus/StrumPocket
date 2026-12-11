import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../audio/audio_engine.dart';
import '../audio/karplus_strong_synth.dart';
import '../models/chord_engine.dart';
import 'playback_share_screen.dart';

/// Screen 2: Landscape-locked multi-touch guitar performance & WAV recorder.
class PerformanceScreen extends StatefulWidget {
  const PerformanceScreen({
    super.key,
    required this.chords,
  });

  final List<GuitarChord> chords;

  @override
  State<PerformanceScreen> createState() => _PerformanceScreenState();
}

class _StrumPointerState {
  _StrumPointerState({
    required this.lastY,
    required this.lastTriggeredString,
    required int initialTimeMs,
  }) : lastTriggerMsByString = List<int>.filled(6, 0) {
    lastTriggerMsByString[lastTriggeredString] = initialTimeMs;
  }

  double lastY;
  int lastTriggeredString;
  final List<int> lastTriggerMsByString;
}

class _StringsVisualController extends ChangeNotifier {
  final Float64List amplitudes = Float64List(6);
  final Float64List phases = Float64List(6);
  final List<bool> isMutedFlash = List<bool>.filled(6, false);
  Offset? touchGlowPosition;

  double _lastElapsedSec = 0.0;

  void triggerString(int index, {required bool muted, required double intensity}) {
    if (index < 0 || index >= 6) return;
    amplitudes[index] = intensity.clamp(0.35, 1.0);
    isMutedFlash[index] = muted;
  }

  void setTouchGlow(Offset? position) {
    touchGlowPosition = position;
    notifyListeners();
  }

  void step(Duration elapsed) {
    final nowSec = elapsed.inMicroseconds / 1000000.0;
    final dt = (_lastElapsedSec == 0.0)
        ? 0.016
        : (nowSec - _lastElapsedSec).clamp(0.001, 0.05);
    _lastElapsedSec = nowSec;

    bool hasMotion = touchGlowPosition != null;
    for (int i = 0; i < 6; i++) {
      final amp = amplitudes[i];
      if (amp > 0.004) {
        hasMotion = true;
        final decayRate = isMutedFlash[i] ? 22.0 : 5.5;
        amplitudes[i] = amp * math.exp(-decayRate * dt);
        // Visually distinct vibration speeds from thicker Low E to thinner High E.
        final visualHz = 28.0 + i * 7.5;
        phases[i] += 2.0 * math.pi * visualHz * dt;
      } else if (amp != 0.0) {
        amplitudes[i] = 0.0;
      }
    }

    if (hasMotion) {
      notifyListeners();
    }
  }
}

class _PerformanceScreenState extends State<PerformanceScreen>
    with SingleTickerProviderStateMixin {
  final GuitarAudioEngine _audioEngine = GuitarAudioEngine();
  final _StringsVisualController _visualController = _StringsVisualController();
  final Stopwatch _gestureClock = Stopwatch();

  final Set<int> _holdingPointers = <int>{};
  final Map<int, _StrumPointerState> _strumPointers =
      <int, _StrumPointerState>{};

  late final Ticker _ticker;
  Timer? _clockUiTimer;

  int _currentIndex = 0;
  bool _isChordHeld = false;
  bool _isFinalizing = false;
  Duration _elapsedRecording = Duration.zero;
  String? _audioInitError;

  GuitarChord get _currentChord => widget.chords[_currentIndex];
  GuitarChord? get _nextChord => (_currentIndex + 1 < widget.chords.length)
      ? widget.chords[_currentIndex + 1]
      : null;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _gestureClock.start();
    _ticker = createTicker(_visualController.step)..start();

    _initAudio();

    _clockUiTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || _isFinalizing) return;
      final duration = _audioEngine.recordedDuration;
      if (duration != _elapsedRecording) {
        setState(() {
          _elapsedRecording = duration;
        });
      }
    });
  }

  Future<void> _initAudio() async {
    try {
      await _audioEngine.start();
    } catch (e) {
      if (mounted) {
        setState(() {
          _audioInitError = 'Audio stream unavailable: $e';
        });
      }
    }
  }

  void _restorePortrait() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
  }

  @override
  void dispose() {
    _clockUiTimer?.cancel();
    _ticker.dispose();
    _visualController.dispose();
    _audioEngine.dispose();
    _restorePortrait();
    super.dispose();
  }

  // --- Left Panel Hold & Release State Machine ---

  void _onHoldPadPointerDown(PointerDownEvent event) {
    if (_isFinalizing) return;
    _holdingPointers.add(event.pointer);
    if (!_isChordHeld) {
      setState(() {
        _isChordHeld = true;
      });
      _audioEngine.onChordHeld();
    }
  }

  void _onHoldPadPointerEnd(int pointerId) {
    if (_isFinalizing) return;
    if (!_holdingPointers.remove(pointerId)) return;

    if (_holdingPointers.isEmpty && _isChordHeld) {
      _audioEngine.onChordReleased();

      if (_currentIndex < widget.chords.length - 1) {
        setState(() {
          _isChordHeld = false;
          _currentIndex++;
        });
      } else {
        setState(() {
          _isChordHeld = false;
          _isFinalizing = true;
        });
        _finalizeAndNavigate();
      }
    }
  }

  Future<void> _finalizeAndNavigate() async {
    _clockUiTimer?.cancel();
    final result = await _audioEngine.finalizeAndSaveRecording();
    _restorePortrait();

    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => PlaybackShareScreen(
          chords: widget.chords,
          recording: result,
        ),
      ),
    );
  }

  Future<void> _onExitRequested() async {
    if (_isFinalizing) return;
    _audioEngine.dispose();
    _restorePortrait();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  // --- Right Panel Multi-Touch Strumming & Picking ---

  void _triggerStringHit({
    required int stringIndex,
    required PluckStyle style,
    required double velocity,
  }) {
    final chord = _currentChord;
    final isMutedInChord = chord.frequenciesHz[stringIndex] <= 0.0;
    final effectiveMuted = !_isChordHeld || isMutedInChord;

    _audioEngine.triggerString(
      stringIndex: stringIndex,
      activeChord: chord,
      isChordHeld: _isChordHeld,
      style: style,
      velocity: velocity,
    );

    _visualController.triggerString(
      stringIndex,
      muted: effectiveMuted,
      intensity: effectiveMuted ? 0.55 : velocity,
    );
  }

  void _onStrumPointerDown(PointerDownEvent event, double zoneHeight) {
    if (_isFinalizing || zoneHeight <= 0) return;

    final bandHeight = zoneHeight / 6.0;
    final stringIdx = (event.localPosition.dy / bandHeight).floor().clamp(0, 5);
    final nowMs = _gestureClock.elapsedMilliseconds;

    _strumPointers[event.pointer] = _StrumPointerState(
      lastY: event.localPosition.dy,
      lastTriggeredString: stringIdx,
      initialTimeMs: nowMs,
    );

    _visualController.setTouchGlow(event.localPosition);
    _triggerStringHit(
      stringIndex: stringIdx,
      style: PluckStyle.pick,
      velocity: 0.90,
    );
  }

  void _onStrumPointerMove(PointerMoveEvent event, double zoneHeight) {
    if (_isFinalizing || zoneHeight <= 0) return;

    final state = _strumPointers[event.pointer];
    if (state == null) return;

    final prevY = state.lastY;
    final currY = event.localPosition.dy;
    _visualController.setTouchGlow(event.localPosition);

    if ((currY - prevY).abs() < 0.5) return;

    final bandHeight = zoneHeight / 6.0;
    final nowMs = _gestureClock.elapsedMilliseconds;
    final speed = event.delta.dy.abs();

    if (currY > prevY) {
      // Down-strum: 6th Low E (index 0) -> 1st High E (index 5).
      final velocity = (0.78 + (speed / 28.0) * 0.22).clamp(0.78, 1.0);
      for (int i = 0; i < 6; i++) {
        final centerY = (i + 0.5) * bandHeight;
        if (prevY < centerY && currY >= centerY) {
          final elapsedThisString = nowMs - state.lastTriggerMsByString[i];
          if (i != state.lastTriggeredString || elapsedThisString > 75) {
            state.lastTriggeredString = i;
            state.lastTriggerMsByString[i] = nowMs;
            _triggerStringHit(
              stringIndex: i,
              style: PluckStyle.downStrum,
              velocity: velocity,
            );
          }
        }
      }
    } else {
      // Up-strum: 1st High E (index 5) -> 6th Low E (index 0).
      final velocity = (0.62 + (speed / 30.0) * 0.22).clamp(0.62, 0.84);
      for (int i = 5; i >= 0; i--) {
        final centerY = (i + 0.5) * bandHeight;
        if (prevY > centerY && currY <= centerY) {
          final elapsedThisString = nowMs - state.lastTriggerMsByString[i];
          if (i != state.lastTriggeredString || elapsedThisString > 75) {
            state.lastTriggeredString = i;
            state.lastTriggerMsByString[i] = nowMs;
            _triggerStringHit(
              stringIndex: i,
              style: PluckStyle.upStrum,
              velocity: velocity,
            );
          }
        }
      }
    }

    state.lastY = currY;
  }

  void _onStrumPointerEnd(int pointerId) {
    _strumPointers.remove(pointerId);
    if (_strumPointers.isEmpty) {
      _visualController.setTouchGlow(null);
    }
  }

  String _formatElapsed(Duration d) {
    final mins = d.inMinutes.toString().padLeft(2, '0');
    final secs = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _onExitRequested();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0E0B09),
        body: SafeArea(
          child: Stack(
            children: [
              Row(
                children: [
                  Expanded(
                    flex: 35,
                    child: _buildLeftChordPanel(),
                  ),
                  Container(
                    width: 2,
                    color: const Color(0xFF2D231B),
                  ),
                  Expanded(
                    flex: 65,
                    child: _buildRightStrumPanel(),
                  ),
                ],
              ),
              if (_audioInitError != null)
                Positioned(
                  top: 8,
                  right: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4A1E19),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _audioInitError!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
              if (_isFinalizing)
                Container(
                  color: Colors.black.withValues(alpha: 0.72),
                  child: const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: Color(0xFFE88D38)),
                        SizedBox(height: 14),
                        Text(
                          'Saving WAV recording...',
                          style: TextStyle(
                            color: Color(0xFFF6EFE7),
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLeftChordPanel() {
    final nextChord = _nextChord;
    final isLastChord = nextChord == null;

    return Container(
      color: const Color(0xFF15110E),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Compact header: back, recording badge, progression step.
          Row(
            children: [
              InkWell(
                onTap: _onExitRequested,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF241D18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.arrow_back_rounded,
                    color: Color(0xFFD6C7B8),
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF281614),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF6B2820)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: Color(0xFFFF5247),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _formatElapsed(_elapsedRecording),
                      style: const TextStyle(
                        color: Color(0xFFF6EFE7),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                '${_currentIndex + 1} / ${widget.chords.length}',
                style: const TextStyle(
                  color: Color(0xFFA99787),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Top smaller box: Next Chord preview.
          Expanded(
            flex: 32,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1814),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF332820)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'NEXT CHORD',
                    style: TextStyle(
                      color: isLastChord
                          ? const Color(0xFFE07C67)
                          : const Color(0xFF9E8D7D),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      isLastChord ? 'END' : nextChord.symbol,
                      style: TextStyle(
                        color: isLastChord
                            ? const Color(0xFFE07C67)
                            : const Color(0xFFE9DDD0),
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Bottom large box: Current Chord raw Listener hold pad.
          Expanded(
            flex: 68,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _onHoldPadPointerDown,
              onPointerUp: (e) => _onHoldPadPointerEnd(e.pointer),
              onPointerCancel: (e) => _onHoldPadPointerEnd(e.pointer),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: _isChordHeld
                      ? const LinearGradient(
                          colors: [Color(0xFF5C3414), Color(0xFF3A1F0B)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        )
                      : const LinearGradient(
                          colors: [Color(0xFF261E18), Color(0xFF1C1612)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _isChordHeld
                        ? const Color(0xFFF39C42)
                        : const Color(0xFF47392E),
                    width: _isChordHeld ? 2.5 : 1.5,
                  ),
                  boxShadow: _isChordHeld
                      ? [
                          BoxShadow(
                            color:
                                const Color(0xFFE88D38).withValues(alpha: 0.36),
                            blurRadius: 20,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'CURRENT CHORD',
                          style: TextStyle(
                            color: _isChordHeld
                                ? const Color(0xFFFFCA92)
                                : const Color(0xFF9F8E7F),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.1,
                          ),
                        ),
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _isChordHeld
                                ? const Color(0xFF6CE58C)
                                : const Color(0xFF4D4036),
                          ),
                        ),
                      ],
                    ),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _currentChord.symbol,
                          style: TextStyle(
                            color: _isChordHeld
                                ? const Color(0xFFFFF7EE)
                                : const Color(0xFFDED2C6),
                            fontSize: 54,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1.0,
                          ),
                        ),
                      ),
                    ),
                    Column(
                      children: [
                        Text(
                          _currentChord.fretDiagramLabel,
                          style: TextStyle(
                            color: _isChordHeld
                                ? const Color(0xFFFFD5A8)
                                : const Color(0xFF8C7B6C),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 2.0,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _isChordHeld
                                ? const Color(0xFFE88D38).withValues(alpha: 0.24)
                                : const Color(0xFF14100D),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            _isChordHeld
                                ? (isLastChord
                                    ? 'HOLDING · RELEASE TO FINISH'
                                    : 'HOLDING · RELEASE FOR NEXT')
                                : 'HOLD TO FRET · STRUM RIGHT',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: _isChordHeld
                                  ? const Color(0xFFFFDFBA)
                                  : const Color(0xFF9E8D7D),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRightStrumPanel() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final zoneHeight = constraints.maxHeight;
        final bandHeight = zoneHeight / 6.0;

        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => _onStrumPointerDown(e, zoneHeight),
          onPointerMove: (e) => _onStrumPointerMove(e, zoneHeight),
          onPointerUp: (e) => _onStrumPointerEnd(e.pointer),
          onPointerCancel: (e) => _onStrumPointerEnd(e.pointer),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Rosewood fretboard + vibrating strings painter.
              CustomPaint(
                painter: _GuitarStringsPainter(
                  visualController: _visualController,
                  isChordHeld: _isChordHeld,
                  activeChord: _currentChord,
                ),
              ),

              // String labels & live fret indicators along the left edge.
              IgnorePointer(
                child: Column(
                  children: List<Widget>.generate(6, (index) {
                    final fret = _currentChord.frets[index];
                    final isMuted = !_isChordHeld || fret < 0;
                    final badgeText = !_isChordHeld
                        ? 'MUTE'
                        : (fret < 0 ? 'X' : '$fret');

                    return SizedBox(
                      height: bandHeight,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: [
                            Container(
                              width: 26,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: const Color(0xFF1A130E)
                                    .withValues(alpha: 0.86),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: const Color(0xFF3E3026),
                                ),
                              ),
                              child: Text(
                                ChordEngine.shortStringNames[index],
                                style: const TextStyle(
                                  color: Color(0xFFD6C4B2),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: isMuted
                                    ? const Color(0xFF281917)
                                        .withValues(alpha: 0.85)
                                    : const Color(0xFF3B2412)
                                        .withValues(alpha: 0.90),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: isMuted
                                      ? const Color(0xFF5D342E)
                                      : const Color(0xFFE88D38),
                                ),
                              ),
                              child: Text(
                                badgeText,
                                style: TextStyle(
                                  color: isMuted
                                      ? const Color(0xFFC58C82)
                                      : const Color(0xFFFFD8B0),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _GuitarStringsPainter extends CustomPainter {
  _GuitarStringsPainter({
    required this.visualController,
    required this.isChordHeld,
    required this.activeChord,
  }) : super(repaint: visualController);

  final _StringsVisualController visualController;
  final bool isChordHeld;
  final GuitarChord activeChord;

  static const List<double> _stringThickness = <double>[
    4.4, // 6th Low E
    3.8, // 5th A
    3.2, // 4th D
    2.6, // 3rd G
    2.0, // 2nd B
    1.5, // 1st High E
  ];

  static const List<Color> _stringBaseColors = <Color>[
    Color(0xFFC98B4B), // Warm phosphor-bronze wound bass strings
    Color(0xFFD19658),
    Color(0xFFD9A369),
    Color(0xFFE2B480),
    Color(0xFFDAD5CE), // Plain steel treble strings
    Color(0xFFEBE7E1),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // Fretboard / soundhole wood background.
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF1F1610), Color(0xFF140E0A), Color(0xFF1B130D)],
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
      ).createShader(rect);
    canvas.drawRect(rect, bgPaint);

    // Subtle acoustic soundhole circle in the strumming sweet spot.
    final holeCenter = Offset(size.width * 0.62, size.height * 0.5);
    final holeRadius = size.height * 0.36;
    canvas.drawCircle(
      holeCenter,
      holeRadius,
      Paint()..color = const Color(0xFF0A0705),
    );
    canvas.drawCircle(
      holeCenter,
      holeRadius + 5,
      Paint()
        ..color = const Color(0xFF6B4728).withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawCircle(
      holeCenter,
      holeRadius + 12,
      Paint()
        ..color = const Color(0xFFE88D38).withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Subtle vertical fret wire guides.
    final fretPaint = Paint()
      ..color = const Color(0xFF3E3127).withValues(alpha: 0.42)
      ..strokeWidth = 1.5;
    for (final frac in const [0.18, 0.34, 0.50, 0.82]) {
      final x = size.width * frac;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), fretPaint);
    }

    // Subtle horizontal lane dividers.
    final bandHeight = size.height / 6.0;
    final lanePaint = Paint()
      ..color = const Color(0xFF2C221A).withValues(alpha: 0.35)
      ..strokeWidth = 1;
    for (int i = 1; i < 6; i++) {
      final y = i * bandHeight;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), lanePaint);
    }

    // Draw the 6 vibrating guitar strings.
    final path = Path();
    const int segments = 36;
    final dx = size.width / segments;

    for (int i = 0; i < 6; i++) {
      final centerY = (i + 0.5) * bandHeight;
      final amp = visualController.amplitudes[i];
      final phase = visualController.phases[i];
      final isMutedString = !isChordHeld || activeChord.frets[i] < 0;

      // Shadow beneath each string.
      final shadowPaint = Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..strokeWidth = _stringThickness[i] + 1.5
        ..style = PaintingStyle.stroke;
      canvas.drawLine(
        Offset(0, centerY + 3),
        Offset(size.width, centerY + 3),
        shadowPaint,
      );

      final baseColor = isMutedString
          ? _stringBaseColors[i].withValues(alpha: 0.42)
          : _stringBaseColors[i];

      final activeColor = amp > 0.02
          ? Color.lerp(
              baseColor,
              visualController.isMutedFlash[i]
                  ? const Color(0xFFE07A68)
                  : const Color(0xFFFFD8A6),
              amp.clamp(0.0, 1.0),
            )!
          : baseColor;

      final stringPaint = Paint()
        ..color = activeColor
        ..strokeWidth = _stringThickness[i]
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      if (amp > 0.01) {
        final maxDisplacement = (bandHeight * 0.22) * amp;
        path.reset();
        path.moveTo(0, centerY);
        for (int s = 1; s <= segments; s++) {
          final t = s / segments;
          final envelope = math.sin(math.pi * t);
          final yOffset =
              math.sin(phase + t * math.pi) * maxDisplacement * envelope;
          path.lineTo(s * dx, centerY + yOffset);
        }

        // Glow aura when vibrating strongly.
        final glowPaint = Paint()
          ..color = activeColor.withValues(alpha: 0.28 * amp)
          ..strokeWidth = _stringThickness[i] + 6.0 * amp
          ..style = PaintingStyle.stroke;
        canvas.drawPath(path, glowPaint);
        canvas.drawPath(path, stringPaint);
      } else {
        canvas.drawLine(
          Offset(0, centerY),
          Offset(size.width, centerY),
          stringPaint,
        );
      }
    }

    // Touch position glow while strumming.
    final touchPos = visualController.touchGlowPosition;
    if (touchPos != null) {
      canvas.drawCircle(
        touchPos,
        18,
        Paint()..color = const Color(0xFFE88D38).withValues(alpha: 0.24),
      );
      canvas.drawCircle(
        touchPos,
        6,
        Paint()..color = const Color(0xFFFFDFBA).withValues(alpha: 0.72),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GuitarStringsPainter oldDelegate) {
    return oldDelegate.isChordHeld != isChordHeld ||
        oldDelegate.activeChord != activeChord;
  }
}
