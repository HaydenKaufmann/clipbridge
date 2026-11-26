import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ble/clipbridge_device.dart';
import '../../state/dongle_controller.dart';
import '../../theme/cb_theme.dart';
import 'block_feedback.dart';

/// Whether the desktop agent is running on the computer the dongle is
/// plugged into, live from the dongle's status. Tap it to ping the agent.
class AgentStatus extends ConsumerStatefulWidget {
  const AgentStatus({super.key});

  @override
  ConsumerState<AgentStatus> createState() => _AgentStatusState();
}

class _AgentStatusState extends ConsumerState<AgentStatus> {
  bool _pinging = false;

  Future<void> _ping() async {
    setState(() => _pinging = true);
    final dongle = ref.read(dongleProvider.notifier);
    String message;
    try {
      final p = await dongle.pingAgent();
      message =
          'The agent answered in ${p.roundTrip.inMilliseconds} ms'
          '${p.version == null ? '' : ': version ${p.version}'}${p.os == null ? '' : ' on ${_osName(p.os!)}'}.';
    } on ClipBridgeWriteException catch (e) {
      message = switch (e.code) {
        ClipBridgeWriteException.needsAgent => 'The agent isn\'t running on the computer.',
        ClipBridgeWriteException.usbNotConnected => 'The dongle isn\'t plugged into a computer.',
        ClipBridgeWriteException.transferFailed =>
          'The agent didn\'t answer. It may be an older version, or the dongle may need a '
              'firmware update.',
        _ => e.message,
      };
    } on StateError catch (e) {
      message = e.message == 'firmware too old'
          ? 'The dongle needs a firmware update to check the agent.'
          : 'Connect to a paired dongle first.';
    } on Object catch (e) {
      message = 'Couldn\'t check the agent: $e';
    }
    if (!mounted) return;
    setState(() => _pinging = false);
    showBlockNotice(context, message);
  }

  static String _osName(String os) => switch (os) {
    'macos' => 'macOS',
    'windows' => 'Windows',
    'linux' => 'Linux',
    _ => os,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    ref.watch(dongleProvider);
    final running = ref.read(dongleProvider.notifier).agentRunning;
    final (title, detail, color) = switch (running) {
      true => ('AGENT RUNNING', 'tap to test it', scheme.primary),
      false => ('NO AGENT', 'not running on this computer', scheme.tertiary),
      null => ('NOT CONNECTED', 'connect to a paired dongle', scheme.outline),
    };
    return Semantics(
      button: running != null,
      label: '$title, $detail',
      child: Material(
        color: CbColors.card(scheme),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: color),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: running == null || _pinging ? null : _ping,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                if (_pinging)
                  const SizedBox.square(
                    dimension: 12,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: ExcludeSemantics(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CbType.heading(context, 13, scheme.onSurface),
                        ),
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CbType.mono(11, scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
