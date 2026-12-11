import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../audio/wav_recorder.dart';
import '../models/chord_engine.dart';
import 'chord_setup_screen.dart';

/// Screen 3: Portrait-restored performance summary, WAV playback, and sharing.
class PlaybackShareScreen extends StatefulWidget {
  const PlaybackShareScreen({
    super.key,
    required this.chords,
    required this.recording,
  });

  final List<GuitarChord> chords;
  final WavRecordingResult recording;

  @override
  State<PlaybackShareScreen> createState() => _PlaybackShareScreenState();
}

class _PlaybackShareScreenState extends State<PlaybackShareScreen> {
  final AudioPlayer _player = AudioPlayer();
  final GlobalKey _shareButtonKey = GlobalKey();

  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<void>? _completeSub;

  PlayerState _playerState = PlayerState.stopped;
  Duration _position = Duration.zero;
  late Duration _duration;
  bool _isDraggingSlider = false;
  double _dragValueMs = 0.0;
  bool _isSharing = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);

    _duration = widget.recording.duration;
    _setupAudioPlayer();
  }

  Future<void> _setupAudioPlayer() async {
    _stateSub = _player.onPlayerStateChanged.listen((state) {
      if (!mounted) return;
      setState(() {
        _playerState = state;
      });
    });

    _positionSub = _player.onPositionChanged.listen((pos) {
      if (!mounted || _isDraggingSlider) return;
      setState(() {
        _position = pos > _duration ? _duration : pos;
      });
    });

    _durationSub = _player.onDurationChanged.listen((dur) {
      if (!mounted || dur <= Duration.zero) return;
      setState(() {
        _duration = dur;
      });
    });

    _completeSub = _player.onPlayerComplete.listen((_) {
      if (!mounted) return;
      setState(() {
        _playerState = PlayerState.completed;
        _position = Duration.zero;
      });
    });

    await _player.setSource(DeviceFileSource(widget.recording.filePath));
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _completeSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _togglePlayPause() async {
    if (_playerState == PlayerState.playing) {
      await _player.pause();
      return;
    }

    if (_playerState == PlayerState.completed ||
        _position >= _duration - const Duration(milliseconds: 50)) {
      await _player.seek(Duration.zero);
    }

    if (_playerState == PlayerState.stopped ||
        _playerState == PlayerState.completed) {
      await _player.play(DeviceFileSource(widget.recording.filePath));
    } else {
      await _player.resume();
    }
  }

  Future<void> _shareRecording() async {
    if (_isSharing) return;
    setState(() {
      _isSharing = true;
    });

    try {
      final box =
          _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
      final origin =
          box != null ? (box.localToGlobal(Offset.zero) & box.size) : null;

      final chordSummary = widget.chords.map((c) => c.symbol).join(' - ');
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(
              widget.recording.filePath,
              name: widget.recording.fileName,
              mimeType: 'audio/wav',
            ),
          ],
          subject: 'StrumPocket Recording',
          text: 'StrumPocket performance ($chordSummary)',
          sharePositionOrigin: origin,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open share sheet: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSharing = false;
        });
      }
    }
  }

  Future<void> _startNewSong() async {
    await _player.stop();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(
        builder: (_) => const ChordSetupScreen(),
      ),
      (_) => false,
    );
  }

  String _formatDuration(Duration d) {
    final totalSeconds = d.inSeconds;
    final mins = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final isPlaying = _playerState == PlayerState.playing;
    final maxMs =
        _duration.inMilliseconds > 0 ? _duration.inMilliseconds.toDouble() : 1.0;
    final currentMs = _isDraggingSlider
        ? _dragValueMs.clamp(0.0, maxMs)
        : _position.inMilliseconds.toDouble().clamp(0.0, maxMs);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _startNewSong();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTopBanner(),
                const SizedBox(height: 20),
                _buildSummaryCard(),
                const SizedBox(height: 18),
                _buildPlayerCard(
                  isPlaying: isPlaying,
                  currentMs: currentMs,
                  maxMs: maxMs,
                ),
                const Spacer(),
                _buildActionButtons(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBanner() {
    return Row(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: const Color(0xFF203425),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFF478557)),
          ),
          child: const Icon(
            Icons.check_rounded,
            color: Color(0xFF7BE294),
            size: 26,
          ),
        ),
        const SizedBox(width: 14),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Performance Recorded',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFF6EFE7),
                ),
              ),
              Text(
                'Ready to listen or share your WAV track',
                style: TextStyle(
                  fontSize: 13.5,
                  color: Color(0xFFA89889),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF1D1814),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF332922)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'CHORD PROGRESSION',
            style: TextStyle(
              color: Color(0xFFE88D38),
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: widget.chords
                .map(
                  (chord) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2B221B),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF47392E)),
                    ),
                    child: Text(
                      chord.symbol,
                      style: const TextStyle(
                        color: Color(0xFFF6EFE7),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                )
                .toList(growable: false),
          ),
          const SizedBox(height: 16),
          const Divider(color: Color(0xFF2D241E), height: 1),
          const SizedBox(height: 14),
          _buildInfoRow(
            Icons.audio_file_rounded,
            'File',
            widget.recording.fileName,
          ),
          const SizedBox(height: 8),
          _buildInfoRow(
            Icons.timer_outlined,
            'Duration',
            '${_formatDuration(_duration)} · 44.1 kHz 16-bit WAV (${_formatFileSize(widget.recording.fileSizeBytes)})',
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 17, color: const Color(0xFFA79687)),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: const TextStyle(
            color: Color(0xFFA79687),
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        Expanded(
          child: Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFFF2E8DD),
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPlayerCard({
    required bool isPlaying,
    required double currentMs,
    required double maxMs,
  }) {
    final displayPosition = Duration(milliseconds: currentMs.round());

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF251D17), Color(0xFF191410)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF3E3127)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: _togglePlayPause,
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE88D38),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFE88D38).withValues(alpha: 0.3),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(
                    isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: const Color(0xFF1A120C),
                    size: 34,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPlaying ? 'Playing Performance' : 'Listen Back',
                      style: const TextStyle(
                        color: Color(0xFFF6EFE7),
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_formatDuration(displayPosition)} / ${_formatDuration(_duration)}',
                      style: const TextStyle(
                        color: Color(0xFFB5A596),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: const Color(0xFFE88D38),
              inactiveTrackColor: const Color(0xFF3A2E25),
              thumbColor: const Color(0xFFFFD6AA),
              overlayColor: const Color(0xFFE88D38).withValues(alpha: 0.2),
              trackHeight: 4,
            ),
            child: Slider(
              value: currentMs,
              min: 0.0,
              max: maxMs,
              onChangeStart: (v) {
                setState(() {
                  _isDraggingSlider = true;
                  _dragValueMs = v;
                });
              },
              onChanged: (v) {
                setState(() {
                  _dragValueMs = v;
                });
              },
              onChangeEnd: (v) async {
                final target = Duration(milliseconds: v.round());
                await _player.seek(target);
                if (!mounted) return;
                setState(() {
                  _position = target;
                  _isDraggingSlider = false;
                });
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 54,
          child: ElevatedButton.icon(
            key: _shareButtonKey,
            onPressed: _isSharing ? null : _shareRecording,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE88D38),
              foregroundColor: const Color(0xFF1A120C),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            icon: _isSharing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Color(0xFF1A120C),
                    ),
                  )
                : const Icon(Icons.share_rounded),
            label: Text(_isSharing ? 'Opening Share Sheet...' : 'Share Audio File'),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 52,
          child: OutlinedButton.icon(
            onPressed: _startNewSong,
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFF3E7DB),
              side: const BorderSide(color: Color(0xFF47392E), width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('New Song'),
          ),
        ),
      ],
    );
  }
}
