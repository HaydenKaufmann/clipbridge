import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/clipbridge_device.dart';
import '../ble/dongle_version.dart';
import '../home/pixel_icons.dart';
import '../pairing/computer_type.dart';
import '../state/dongle_controller.dart';
import '../theme/cb_theme.dart';
import '../workspace/modules/block_feedback.dart';
import 'cb_widgets.dart';

/// Opens the pairing screen. Returns true if pairing completed.
Future<bool> runPairingFlow(BuildContext context, WidgetRef ref) async {
  final ok = await Navigator.of(context)
      .push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const PairingScreen()));
  return ok ?? false;
}

enum _Step { pickComputer, waitForWindow, exchanging, compare, done, failed }

/// One screen that follows the dongle: it starts the key exchange as soon as
/// the dongle's pairing window is open (a new dongle opens it by itself), shows
/// the code, and finishes when BOOT is pressed. The BOOT press is the "codes
/// match" answer, so there is nothing to tap on the phone.
class PairingScreen extends ConsumerStatefulWidget {
  const PairingScreen({super.key});

  @override
  ConsumerState<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends ConsumerState<PairingScreen> {
  _Step _step = _Step.waitForWindow;
  ComputerType? _computer;
  String? _code;
  String? _error;
  bool _loaded = false;

  /// Bumped on every new attempt, so a stale one's result is ignored.
  int _attempt = 0;

  /// The dongle refused to start in its current pairing state; wait for it to change.
  bool _blocked = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final saved = await ComputerType.load();
    if (!mounted) return;
    setState(() {
      _computer = saved;
      _loaded = true;
      _step = _needsComputer ? _Step.pickComputer : _Step.waitForWindow;
    });
    _startIfOpen();
  }

  DongleState get _dongle => ref.read(dongleProvider);

  bool get _agentRunning => _dongle.status?.clipboardMode ?? false;

  /// Dongles before protocol 4 only type where the cursor is, whatever the computer.
  bool get _easyFirmware => (_dongle.version?.protocol ?? 0) >= DongleVersion.easyPairingProtocol;

  /// Ask only when the answer changes anything: a new dongle, no agent to show
  /// the code, and nothing remembered.
  bool get _needsComputer => _easyFirmware && !_agentRunning && _computer == null;

  void _pickComputer(ComputerType t) {
    unawaited(t.save());
    setState(() {
      _computer = t;
      _step = _Step.waitForWindow;
    });
    _startIfOpen();
  }

  /// Pairing states the phone can start (or restart) an exchange in. A dongle on
  /// protocol 4 lets this phone restart one it left waiting for BOOT.
  static const _startable = {PairState.windowOpen, PairState.exchanging, PairState.awaitingConfirm};

  void _startIfOpen() {
    if (!mounted || _step != _Step.waitForWindow || _blocked) return;
    final s = _dongle;
    if (s.connection == DongleConnection.connected && _startable.contains(s.pairing?.state)) {
      unawaited(_exchange());
    }
  }

  Future<void> _exchange() async {
    final attempt = ++_attempt;
    setState(() => _step = _Step.exchanging);
    final dongle = ref.read(dongleProvider.notifier);
    try {
      final (session, code) = await dongle.beginPairing(host: _computer?.hostByte);
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _code = code;
        _step = _Step.compare;
      });
      await dongle.finishPairing(session);
      if (!mounted || attempt != _attempt) return;
      setState(() => _step = _Step.done);
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      if (mounted) Navigator.of(context).pop(true);
    } on ClipBridgeWriteException catch (e) {
      if (!mounted || attempt != _attempt) return;
      if (e.code == ClipBridgeWriteException.pairingNotOpen) {
        // The window closed, or another try holds it: wait for the dongle to move on.
        setState(() {
          _blocked = true;
          _step = _Step.waitForWindow;
        });
      } else {
        _fail('$e');
      }
    } catch (e) {
      if (mounted && attempt == _attempt) _fail('$e');
    }
  }

  void _fail(String message) => setState(() {
    _error = message;
    _step = _Step.failed;
  });

  void _retry() {
    setState(() {
      _error = null;
      _code = null;
      _step = _Step.waitForWindow;
    });
    _startIfOpen();
  }

  void _cancel({bool mismatch = false}) {
    _attempt++;
    if (mismatch) {
      ScaffoldMessenger.of(
        context,
      ).notice('Pairing cancelled. Don\'t press BOOT; the dongle gives up on its own in a minute.');
    }
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dongle = ref.watch(dongleProvider);

    ref.listen(dongleProvider, (before, now) {
      if (now.pairing?.state != before?.pairing?.state) {
        _blocked = false;
        _startIfOpen();
      }
      final lost =
          before?.connection == DongleConnection.connected &&
          now.connection != DongleConnection.connected;
      if (lost && _step != _Step.done && _step != _Step.failed) {
        _attempt++;
        _fail('Lost the dongle. Check it\'s plugged in and nearby, then try again.');
      }
    });

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _attempt++;
      },
      child: Scaffold(
        body: CellBackground(
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ScreenHeader(title: 'PAIR WITH CLIPBRIDGE'),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    children: [
                      Center(
                        child: _DongleLight(
                          light: switch (_step) {
                            _Step.waitForWindow => _Light.slow,
                            _Step.exchanging => _Light.fast,
                            _Step.compare => _Light.solid,
                            _ => _Light.off,
                          },
                        ),
                      ),
                      const SizedBox(height: 24),
                      if (_loaded) ..._body(context, dongle),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: _step == _Step.compare
                      ? OutlinedButton(
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          onPressed: () => _cancel(mismatch: true),
                          child: const Text('Codes don\'t match'),
                        )
                      : _step == _Step.done
                      ? const SizedBox(height: 48)
                      : TextButton(
                          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          onPressed: _cancel,
                          child: Text('Cancel', style: TextStyle(color: scheme.onSurfaceVariant)),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, DongleState dongle) {
    final scheme = Theme.of(context).colorScheme;
    final title = CbType.heading(context, 22, scheme.onSurface);
    final prose = CbType.prose(15, scheme.onSurfaceVariant);

    Widget computerLine() {
      if (!_easyFirmware || _agentRunning || _computer == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Computer: ${_computer!.label}', style: CbType.prose(13, scheme.onSurfaceVariant)),
            TextButton(
              onPressed: () {
                _attempt++;
                setState(() => _step = _Step.pickComputer);
              },
              child: const Text('Change'),
            ),
          ],
        ),
      );
    }

    switch (_step) {
      case _Step.pickComputer:
        return [
          Text('What is the dongle plugged into?', style: title, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(
            'So it can show the pairing code in your computer\'s search. You only pick this once.',
            style: prose,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          for (final t in ComputerType.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: () => _pickComputer(t),
                child: Text(t.label),
              ),
            ),
        ];

      case _Step.waitForWindow:
        final notConnected = dongle.connection != DongleConnection.connected;
        final busy = _blocked && _startable.contains(dongle.pairing?.state);
        final (heading, detail) = notConnected
            ? ('Looking for the dongle…', 'Plug it into your computer and keep your phone nearby.')
            : busy
            ? (
                'Finishing an earlier try…',
                'The dongle is still waiting on another pairing. It gives up within a minute, '
                    'then this screen carries on.',
              )
            : (
                'Hold BOOT for 2 seconds',
                'Hold the button on the dongle until its light blinks slowly. '
                    'This screen moves on by itself.',
              );
        return [
          Text(heading, style: title, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(detail, style: prose, textAlign: TextAlign.center),
          if (!notConnected && !_easyFirmware) ...[
            const SizedBox(height: 12),
            Text(
              'First click into an empty text field on your computer: the dongle types the '
              'code there.',
              style: prose,
              textAlign: TextAlign.center,
            ),
          ],
          computerLine(),
        ];

      case _Step.exchanging:
        return [
          Text('Connecting…', style: title, textAlign: TextAlign.center),
          const SizedBox(height: 20),
          const Center(child: CircularProgressIndicator()),
        ];

      case _Step.compare:
        final code = _code ?? '';
        final where = _agentRunning
            ? 'A ClipBridge window on your computer shows a code.'
            : !_easyFirmware
            ? 'The dongle typed a code where your cursor is on the computer.'
            : (_computer ?? ComputerType.other).whereCodeShows;
        return [
          Text(where, style: prose, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          Semantics(
            label: 'Pairing code ${code.split('').join(' ')}',
            excludeSemantics: true,
            child: Text(
              code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.displayMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
                color: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('Same code?', style: title, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(
            'Press BOOT once on the dongle. That finishes pairing.',
            style: prose,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Text('Waiting for BOOT…', style: CbType.prose(13, scheme.onSurfaceVariant)),
            ],
          ),
        ];

      case _Step.done:
        final hint = _agentRunning || !_easyFirmware ? null : _computer?.closeHint;
        return [
          Icon(Icons.check_circle, size: 48, color: scheme.primary),
          const SizedBox(height: 12),
          Text('Paired', style: title, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(
            ['What you send is encrypted.', ?hint].join(' '),
            style: prose,
            textAlign: TextAlign.center,
          ),
        ];

      case _Step.failed:
        return [
          Text('That didn\'t work', style: title, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(_error ?? '', style: prose, textAlign: TextAlign.center),
          const SizedBox(height: 20),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _retry,
            child: const Text('Try again'),
          ),
        ];
    }
  }
}

enum _Light { off, slow, fast, solid }

/// The dongle with its light doing what the real one should be doing, so the
/// user can tell at a glance whether they're in step.
class _DongleLight extends StatefulWidget {
  final _Light light;

  const _DongleLight({required this.light});

  @override
  State<_DongleLight> createState() => _DongleLightState();
}

class _DongleLightState extends State<_DongleLight> {
  // A timer rather than a repeating animation, so tests can still settle.
  Timer? _timer;
  bool _on = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _apply();
  }

  @override
  void didUpdateWidget(_DongleLight old) {
    super.didUpdateWidget(old);
    if (old.light != widget.light) _apply();
  }

  void _apply() {
    _timer?.cancel();
    final period = switch (widget.light) {
      _Light.slow => const Duration(milliseconds: 500),
      _Light.fast => const Duration(milliseconds: 150),
      _ => null,
    };
    _on = widget.light != _Light.off;
    if (period != null && MediaQuery.maybeDisableAnimationsOf(context) != true) {
      _timer = Timer.periodic(period, (_) => setState(() => _on = !_on));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: SizedBox(
        width: 96,
        height: 96,
        child: Stack(
          alignment: Alignment.center,
          children: [
            PixelIcon('dongle', size: 80, color: scheme.secondary),
            Positioned(
              top: 6,
              right: 6,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _on ? Colors.orange : scheme.outlineVariant,
                  boxShadow: _on
                      ? [BoxShadow(color: Colors.orange.withValues(alpha: 0.6), blurRadius: 8)]
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
