import 'dart:math' as math;

/// Supported chord qualities for StrumPocket.
enum ChordQuality {
  major('Major', ''),
  minor('Minor', 'm'),
  dominant7('Dominant 7th', '7'),
  minor7('Minor 7th', 'm7');

  const ChordQuality(this.label, this.suffix);

  final String label;
  final String suffix;
}

/// Represents a playable 6-string guitar chord in standard tuning (E2-A2-D3-G3-B3-E4).
///
/// String indices run top-to-bottom as displayed on the fretboard:
/// `0` = 6th string (Low E2), ..., `5` = 1st string (High E4).
/// A fret or MIDI value of `-1` indicates a muted string.
class GuitarChord {
  const GuitarChord({
    required this.symbol,
    required this.root,
    required this.quality,
    required this.frets,
    required this.midiNotes,
    required this.frequenciesHz,
  });

  final String symbol;
  final String root;
  final ChordQuality quality;
  final List<int> frets;
  final List<int> midiNotes;
  final List<double> frequenciesHz;

  /// Human-readable fret summary such as `X 3 2 0 1 0`.
  String get fretDiagramLabel =>
      frets.map((fret) => fret < 0 ? 'X' : '$fret').join(' ');

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GuitarChord &&
          runtimeType == other.runtimeType &&
          symbol == other.symbol;

  @override
  int get hashCode => symbol.hashCode;

  @override
  String toString() => symbol;
}

/// Result of parsing a user-entered chord progression string.
class ChordParseResult {
  const ChordParseResult({
    required this.chords,
    required this.invalidTokens,
  });

  final List<GuitarChord> chords;
  final List<String> invalidTokens;

  bool get isEmpty => chords.isEmpty && invalidTokens.isEmpty;
  bool get isValid => chords.isNotEmpty && invalidTokens.isEmpty;
}

/// Parses chord symbols and maps them to standard-tuning guitar voicings.
class ChordEngine {
  ChordEngine._();

  /// Standard guitar tuning MIDI note numbers from 6th (Low E2) to 1st (High E4).
  static const List<int> openStringMidi = <int>[40, 45, 50, 55, 59, 64];

  /// Labels for strings 6 down to 1.
  static const List<String> stringLabels = <String>[
    '6 · E2',
    '5 · A2',
    '4 · D3',
    '3 · G3',
    '2 · B3',
    '1 · E4',
  ];

  /// Short string note names from 6th to 1st string.
  static const List<String> shortStringNames = <String>[
    'E',
    'A',
    'D',
    'G',
    'B',
    'e',
  ];

  static const List<String> supportedRoots = <String>[
    'C',
    'C#',
    'Db',
    'D',
    'D#',
    'Eb',
    'E',
    'F',
    'F#',
    'Gb',
    'G',
    'G#',
    'Ab',
    'A',
    'A#',
    'Bb',
    'B',
  ];

  static const Map<String, int> _rootToPitchClass = <String, int>{
    'C': 0,
    'C#': 1,
    'Db': 1,
    'D': 2,
    'D#': 3,
    'Eb': 3,
    'E': 4,
    'F': 5,
    'F#': 6,
    'Gb': 6,
    'G': 7,
    'G#': 8,
    'Ab': 8,
    'A': 9,
    'A#': 10,
    'Bb': 10,
    'B': 11,
  };

  /// Accurate standard-tuning fret voicings keyed by `(pitchClass, quality)`.
  /// Each list has 6 fret numbers (Low E2 -> High E4), with `-1` for muted strings.
  static const Map<int, Map<ChordQuality, List<int>>> _voicingTable =
      <int, Map<ChordQuality, List<int>>>{
    // C
    0: {
      ChordQuality.major: [-1, 3, 2, 0, 1, 0],
      ChordQuality.minor: [-1, 3, 5, 5, 4, 3],
      ChordQuality.dominant7: [-1, 3, 2, 3, 1, 0],
      ChordQuality.minor7: [-1, 3, 5, 3, 4, 3],
    },
    // C# / Db
    1: {
      ChordQuality.major: [-1, 4, 6, 6, 6, 4],
      ChordQuality.minor: [-1, 4, 6, 6, 5, 4],
      ChordQuality.dominant7: [-1, 4, 6, 4, 6, 4],
      ChordQuality.minor7: [-1, 4, 6, 4, 5, 4],
    },
    // D
    2: {
      ChordQuality.major: [-1, -1, 0, 2, 3, 2],
      ChordQuality.minor: [-1, -1, 0, 2, 3, 1],
      ChordQuality.dominant7: [-1, -1, 0, 2, 1, 2],
      ChordQuality.minor7: [-1, -1, 0, 2, 1, 1],
    },
    // D# / Eb
    3: {
      ChordQuality.major: [-1, 6, 8, 8, 8, 6],
      ChordQuality.minor: [-1, 6, 8, 8, 7, 6],
      ChordQuality.dominant7: [-1, 6, 8, 6, 8, 6],
      ChordQuality.minor7: [-1, 6, 8, 6, 7, 6],
    },
    // E
    4: {
      ChordQuality.major: [0, 2, 2, 1, 0, 0],
      ChordQuality.minor: [0, 2, 2, 0, 0, 0],
      ChordQuality.dominant7: [0, 2, 0, 1, 0, 0],
      ChordQuality.minor7: [0, 2, 0, 0, 0, 0],
    },
    // F
    5: {
      ChordQuality.major: [1, 3, 3, 2, 1, 1],
      ChordQuality.minor: [1, 3, 3, 1, 1, 1],
      ChordQuality.dominant7: [1, 3, 1, 2, 1, 1],
      ChordQuality.minor7: [1, 3, 1, 1, 1, 1],
    },
    // F# / Gb
    6: {
      ChordQuality.major: [2, 4, 4, 3, 2, 2],
      ChordQuality.minor: [2, 4, 4, 2, 2, 2],
      ChordQuality.dominant7: [2, 4, 2, 3, 2, 2],
      ChordQuality.minor7: [2, 4, 2, 2, 2, 2],
    },
    // G
    7: {
      ChordQuality.major: [3, 2, 0, 0, 0, 3],
      ChordQuality.minor: [3, 5, 5, 3, 3, 3],
      ChordQuality.dominant7: [3, 2, 0, 0, 0, 1],
      ChordQuality.minor7: [3, 5, 3, 3, 3, 3],
    },
    // G# / Ab
    8: {
      ChordQuality.major: [4, 6, 6, 5, 4, 4],
      ChordQuality.minor: [4, 6, 6, 4, 4, 4],
      ChordQuality.dominant7: [4, 6, 4, 5, 4, 4],
      ChordQuality.minor7: [4, 6, 4, 4, 4, 4],
    },
    // A
    9: {
      ChordQuality.major: [-1, 0, 2, 2, 2, 0],
      ChordQuality.minor: [-1, 0, 2, 2, 1, 0],
      ChordQuality.dominant7: [-1, 0, 2, 0, 2, 0],
      ChordQuality.minor7: [-1, 0, 2, 0, 1, 0],
    },
    // A# / Bb
    10: {
      ChordQuality.major: [-1, 1, 3, 3, 3, 1],
      ChordQuality.minor: [-1, 1, 3, 3, 2, 1],
      ChordQuality.dominant7: [-1, 1, 3, 1, 3, 1],
      ChordQuality.minor7: [-1, 1, 3, 1, 2, 1],
    },
    // B
    11: {
      ChordQuality.major: [-1, 2, 4, 4, 4, 2],
      ChordQuality.minor: [-1, 2, 4, 4, 3, 2],
      ChordQuality.dominant7: [-1, 2, 1, 2, 0, 2],
      ChordQuality.minor7: [-1, 2, 4, 2, 3, 2],
    },
  };

  /// Converts a MIDI note number to frequency in Hz (A4 = 440 Hz).
  static double midiToFrequency(int midi) {
    if (midi < 0) return -1.0;
    return 440.0 * math.pow(2.0, (midi - 69) / 12.0);
  }

  /// Parses a single chord token (e.g., `C`, `Am`, `F#7`, `Bbm7`).
  /// Returns `null` if the token is not a supported chord.
  static GuitarChord? parseChord(String rawToken) {
    final trimmed = rawToken.trim();
    if (trimmed.isEmpty) return null;

    final match = RegExp(r'^([A-Ga-g])([#bB]?)(m7|7|m)?$').firstMatch(trimmed);
    if (match == null) return null;

    final letter = match.group(1)!.toUpperCase();
    final accidentalRaw = match.group(2) ?? '';
    final accidental = accidentalRaw == 'B' ? 'b' : accidentalRaw;
    final root = '$letter$accidental';

    final pitchClass = _rootToPitchClass[root];
    if (pitchClass == null) return null;

    final suffix = match.group(3) ?? '';
    final ChordQuality quality;
    switch (suffix) {
      case '':
        quality = ChordQuality.major;
        break;
      case 'm':
        quality = ChordQuality.minor;
        break;
      case '7':
        quality = ChordQuality.dominant7;
        break;
      case 'm7':
        quality = ChordQuality.minor7;
        break;
      default:
        return null;
    }

    final frets = _voicingTable[pitchClass]![quality]!;
    final midiNotes = List<int>.generate(
      6,
      (i) => frets[i] < 0 ? -1 : openStringMidi[i] + frets[i],
      growable: false,
    );
    final frequenciesHz = List<double>.generate(
      6,
      (i) => midiToFrequency(midiNotes[i]),
      growable: false,
    );

    return GuitarChord(
      symbol: '$root${quality.suffix}',
      root: root,
      quality: quality,
      frets: List<int>.unmodifiable(frets),
      midiNotes: List<int>.unmodifiable(midiNotes),
      frequenciesHz: List<double>.unmodifiable(frequenciesHz),
    );
  }

  /// Parses an entire chord progression separated by commas and/or spaces.
  static ChordParseResult parseProgression(String input) {
    final tokens = input
        .split(RegExp(r'[\s,]+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList(growable: false);

    final chords = <GuitarChord>[];
    final invalidTokens = <String>[];

    for (final token in tokens) {
      final parsed = parseChord(token);
      if (parsed == null) {
        invalidTokens.add(token);
      } else {
        chords.add(parsed);
      }
    }

    return ChordParseResult(
      chords: chords,
      invalidTokens: invalidTokens,
    );
  }

  /// Preset progressions shown as optional quick-fill suggestions on Screen 1.
  static const List<({String title, String progression})> presets = [
    (title: 'Classic Pop', progression: 'C, G, Am, F, C, G, C'),
    (title: 'Acoustic Folk', progression: 'G, D, Em, C, G, D, G'),
    (title: 'Warm Jazz', progression: 'Dm7, G7, C, Am7, Dm7, G7, C'),
    (title: 'Blues Turn', progression: 'A7, D7, A7, E7, D7, A7, E7'),
  ];
}
