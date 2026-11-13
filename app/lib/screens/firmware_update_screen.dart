import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../firmware/firmware_image.dart';
import '../firmware/firmware_source.dart';
import '../firmware/firmware_updater.dart';
import '../state/dongle_controller.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';

Future<void> openFirmwareUpdate(BuildContext context) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const FirmwareUpdateScreen()));

enum _Phase { choosing, loading, ready, sending, done }

/// Picks signed firmware (bundled, latest GitHub Release or a file) and sends it
/// to the connected dongle over the encrypted session.
class FirmwareUpdateScreen extends ConsumerStatefulWidget {
  const FirmwareUpdateScreen({super.key});

  @override
  ConsumerState<FirmwareUpdateScreen> createState() => _FirmwareUpdateScreenState();
}

class _FirmwareUpdateScreenState extends ConsumerState<FirmwareUpdateScreen> {
  _Phase _phase = _Phase.choosing;
  FirmwareImage? _image;
  FirmwareImage? _bundled;
  String? _error;
  double _progress = 0;
  final _watch = Stopwatch();

  @override
  void initState() {
    super.initState();
    unawaited(
      FirmwareSources.bundled()
          .then((fw) {
            if (mounted) setState(() => _bundled = fw);
          })
          .catchError((Object e) {
            if (mounted) setState(() => _error = 'The bundled firmware is damaged: $e');
          }),
    );
  }

  Future<void> _load(Future<FirmwareImage?> Function() get) async {
    setState(() {
      _phase = _Phase.loading;
      _error = null;
    });
    try {
      final fw = await get();
      if (!mounted) return;
      setState(() {
        _image = fw ?? _image;
        _phase = _image == null ? _Phase.choosing : _Phase.ready;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _phase = _image == null ? _Phase.choosing : _Phase.ready;
        });
      }
    }
  }

  Future<FirmwareImage?> _pickFile() async {
    final XFile? file;
    try {
      file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'ClipBridge firmware',
            extensions: ['cbfw'],
            uniformTypeIdentifiers: ['public.data'],
          ),
        ],
      );
    } on PlatformException catch (e) {
      throw Exception('Couldn\'t open the file picker: ${e.message}');
    }
    if (file == null) return null;
    return FirmwareImage.parse(await file.readAsBytes(), source: file.name);
  }

  Future<void> _install() async {
    final fw = _image;
    if (fw == null) return;
    setState(() {
      _phase = _Phase.sending;
      _progress = 0;
      _error = null;
    });
    _watch
      ..reset()
      ..start();
    try {
      await ref
          .read(dongleProvider.notifier)
          .updateFirmware(
            fw,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          );
      if (mounted) setState(() => _phase = _Phase.done);
    } on FirmwareUpdateCancelled {
      if (mounted) setState(() => _phase = _Phase.ready);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _phase = _Phase.ready;
        });
      }
    } finally {
      _watch.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dongle = ref.watch(dongleProvider);
    final sending = _phase == _Phase.sending;
    final fw = _image;

    return PopScope(
      canPop: !sending,
      child: Scaffold(
        body: CellBackground(
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenHeader(
                  title: 'UPDATE FIRMWARE',
                  leading: SquareIconButton(
                    tooltip: 'Close',
                    onPressed: sending ? null : () => Navigator.of(context).pop(),
                    child: const Icon(Icons.close),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    children: [
                      Text(
                        'The dongle only installs firmware signed with the ClipBridge release '
                        'key, and goes back to its current firmware if the new one fails to '
                        'start. Pairing and the dongle\'s name are kept.',
                        style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
                      ),
                      const SizedBox(height: 14),
                      if (!sending && _phase != _Phase.done) ...[
                        const SectionLabel('Firmware'),
                        const SizedBox(height: 8),
                        if (_bundled case final b?)
                          _SourceButton(
                            icon: Icons.inventory_2_outlined,
                            label: 'bundled · ${b.version}',
                            onPressed: _phase == _Phase.loading ? null : () => _load(() async => b),
                          ),
                        _SourceButton(
                          icon: Icons.cloud_download_outlined,
                          label: 'latest GitHub release',
                          onPressed: _phase == _Phase.loading
                              ? null
                              : () => _load(FirmwareSources.latestRelease),
                        ),
                        _SourceButton(
                          icon: Icons.folder_open,
                          label: 'open .cbfw file',
                          onPressed: _phase == _Phase.loading ? null : () => _load(_pickFile),
                        ),
                        if (_phase == _Phase.loading)
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                      ],
                      if (fw != null) ...[const SizedBox(height: 10), _ImageCard(image: fw)],
                      if (sending) ...[
                        const SizedBox(height: 16),
                        LinearProgressIndicator(value: _progress, minHeight: 8),
                        const SizedBox(height: 8),
                        Text(
                          _progressText(fw),
                          style: CbType.mono(13, scheme.onSurface),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Keep the app open and the phone near the dongle.',
                          style: CbType.mono(12, scheme.onSurfaceVariant),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      if (_phase == _Phase.done) ...[
                        const SizedBox(height: 16),
                        Text(
                          'Installed. The dongle is restarting and reconnects by itself in a few '
                          'seconds.',
                          style: CbType.mono(13, scheme.primary).copyWith(height: 1.45),
                        ),
                      ],
                      if (_error case final error?) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: scheme.error),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.error_outline, size: 18, color: scheme.error),
                              const SizedBox(width: 8),
                              Expanded(child: Text(error, style: CbType.mono(13, scheme.error))),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border(top: BorderSide(color: scheme.outlineVariant)),
                  ),
                  child: switch (_phase) {
                    _Phase.sending => OutlinedButton(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: ref.read(dongleProvider.notifier).cancelFirmwareUpdate,
                      child: const Text('cancel'),
                    ),
                    _Phase.done => FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('DONE'),
                    ),
                    _ => FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: fw != null && dongle.canSend && _phase == _Phase.ready
                          ? _install
                          : null,
                      child: Text(dongle.canSend ? 'INSTALL' : 'CONNECT A PAIRED DONGLE'),
                    ),
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _progressText(FirmwareImage? fw) {
    final pct = (_progress * 100).floor();
    final secs = _watch.elapsedMilliseconds / 1000;
    if (fw == null || secs < 1 || _progress == 0) return '$pct %';
    final kbs = _progress * fw.length / 1024 / secs;
    return '$pct % · ${kbs.toStringAsFixed(0)} KB/s';
  }
}

class _SourceButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const _SourceButton({required this.icon, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        minimumSize: const Size.fromHeight(44),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label),
    ),
  );
}

class _ImageCard extends StatelessWidget {
  final FirmwareImage image;

  const _ImageCard({required this.image});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = [
      ('version', image.version),
      ('size', '${(image.length / 1024).round()} KB'),
      ('security level', '${image.securityVersion}'),
      ('from', image.source),
    ];
    return Semantics(
      container: true,
      label: 'Selected firmware',
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CbColors.card(scheme),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.primary),
        ),
        child: Column(
          children: [
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Text(k, style: CbType.mono(13, scheme.onSurfaceVariant)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        v,
                        textAlign: TextAlign.end,
                        style: CbType.mono(13, scheme.onSurface),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
