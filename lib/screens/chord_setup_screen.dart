import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/chord_engine.dart';
import 'performance_screen.dart';

/// Screen 1: Portrait-locked chord progression setup and validation screen.
class ChordSetupScreen extends StatefulWidget {
  const ChordSetupScreen({super.key});

  @override
  State<ChordSetupScreen> createState() => _ChordSetupScreenState();
}

class _ChordSetupScreenState extends State<ChordSetupScreen> {
  final TextEditingController _controller = TextEditingController(
    text: 'C, G, Am, F, C, G, C',
  );
  final FocusNode _inputFocusNode = FocusNode();

  late ChordParseResult _parseResult;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
    _parseResult = ChordEngine.parseProgression(_controller.text);
    _controller.addListener(_onInputChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onInputChanged);
    _controller.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    setState(() {
      _parseResult = ChordEngine.parseProgression(_controller.text);
      _submitError = null;
    });
  }

  void _applyPreset(String progression) {
    _controller.text = progression;
    _controller.selection = TextSelection.collapsed(
      offset: progression.length,
    );
  }

  Future<void> _onSubmit() async {
    final result = ChordEngine.parseProgression(_controller.text);
    if (result.isEmpty) {
      setState(() {
        _submitError = 'Enter at least one chord (e.g., C, G, Am, F).';
      });
      return;
    }
    if (result.invalidTokens.isNotEmpty) {
      setState(() {
        _submitError =
            'Unsupported chord(s): ${result.invalidTokens.join(', ')}. '
            'Use roots C–B (#/b) with "", "m", "7", or "m7".';
      });
      return;
    }

    _inputFocusNode.unfocus();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PerformanceScreen(chords: result.chords),
      ),
    );

    if (mounted) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasInvalid = _parseResult.invalidTokens.isNotEmpty;

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 36,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildHeader(theme),
                        const SizedBox(height: 24),
                        _buildProgressionCard(theme, hasInvalid),
                        const SizedBox(height: 18),
                        _buildPresetsSection(theme),
                        const SizedBox(height: 18),
                        _buildPreviewCard(theme),
                      ],
                    ),
                    const SizedBox(height: 24),
                    _buildSubmitButton(theme),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFFE88D38), Color(0xFFB55618)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFE88D38).withValues(alpha: 0.28),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Icon(
            Icons.music_note_rounded,
            color: Color(0xFF1A130D),
            size: 28,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'StrumPocket',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              Text(
                'Pocket multi-touch acoustic guitar',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFFB3A394),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildProgressionCard(ThemeData theme, bool hasInvalid) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1D1814),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: (_submitError != null || hasInvalid)
              ? const Color(0xFFE06C5B)
              : const Color(0xFF332922),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'CHORD PROGRESSION',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: const Color(0xFFE88D38),
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const Spacer(),
              if (_controller.text.isNotEmpty)
                GestureDetector(
                  onTap: () => _controller.clear(),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      'Clear',
                      style: TextStyle(
                        color: Color(0xFFA69688),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _controller,
            focusNode: _inputFocusNode,
            maxLines: 3,
            minLines: 2,
            textCapitalization: TextCapitalization.words,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
              color: Color(0xFFF6EFE7),
            ),
            decoration: InputDecoration(
              hintText: 'e.g. C, G, Am, F, C, G, C',
              hintStyle: const TextStyle(color: Color(0xFF6B5D51)),
              filled: true,
              fillColor: const Color(0xFF130F0C),
              contentPadding: const EdgeInsets.all(14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Separate chords with commas or spaces. Supports Major, m, 7, and m7 across all 12 roots (C–B, # / b).',
            style: theme.textTheme.bodySmall?.copyWith(
              color: const Color(0xFF9C8D7F),
              height: 1.35,
            ),
          ),
          if (_submitError != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFF3A1D19),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE06C5B)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: Color(0xFFFF8F7E),
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _submitError!,
                      style: const TextStyle(
                        color: Color(0xFFFFC5BC),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPresetsSection(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'QUICK PRESETS',
          style: theme.textTheme.labelSmall?.copyWith(
            color: const Color(0xFF9E8E80),
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: ChordEngine.presets.map((preset) {
            return ActionChip(
              label: Text(preset.title),
              labelStyle: const TextStyle(
                color: Color(0xFFF3E7DB),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
              backgroundColor: const Color(0xFF261F19),
              side: const BorderSide(color: Color(0xFF3C3128)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              onPressed: () => _applyPreset(preset.progression),
            );
          }).toList(growable: false),
        ),
      ],
    );
  }

  Widget _buildPreviewCard(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF191410),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF2D241E)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'QUEUE PREVIEW',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: const Color(0xFF9E8E80),
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const Spacer(),
              Text(
                '${_parseResult.chords.length} chord${_parseResult.chords.length == 1 ? '' : 's'}',
                style: const TextStyle(
                  color: Color(0xFFE88D38),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_parseResult.isEmpty)
            const Text(
              'Type chords above to preview your performance queue.',
              style: TextStyle(color: Color(0xFF7B6D61), fontSize: 13),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (int i = 0; i < _parseResult.chords.length; i++)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF28211B),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF42362C)),
                    ),
                    child: RichText(
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: '${i + 1}. ',
                            style: const TextStyle(
                              color: Color(0xFF9C8B7B),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          TextSpan(
                            text: _parseResult.chords[i].symbol,
                            style: const TextStyle(
                              color: Color(0xFFF6EFE7),
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                for (final bad in _parseResult.invalidTokens)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3E1F1B),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE06C5B)),
                    ),
                    child: Text(
                      '$bad ?',
                      style: const TextStyle(
                        color: Color(0xFFFFB2A6),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildSubmitButton(ThemeData theme) {
    return SizedBox(
      height: 56,
      child: ElevatedButton.icon(
        onPressed: _onSubmit,
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFFE88D38),
          foregroundColor: const Color(0xFF1A120C),
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
          ),
        ),
        icon: const Icon(Icons.play_arrow_rounded, size: 26),
        label: const Text('Submit & Play'),
      ),
    );
  }
}
