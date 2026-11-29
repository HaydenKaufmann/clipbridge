import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/modules/block_feedback.dart';
import 'ai_settings.dart';
import 'chat_models.dart';

/// Keys, model, thinking and the cost cap.
class AiSettingsScreen extends ConsumerWidget {
  const AiSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final settings = ref.watch(aiSettingsProvider).value ?? const AiSettings();
    final saved = ref.watch(savedKeysProvider).value ?? const {};
    final controller = ref.read(aiSettingsProvider.notifier);
    final service = settings.service;

    Widget label(String text) =>
        Padding(padding: const EdgeInsets.only(top: 18, bottom: 8), child: SectionLabel(text));

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'AI SETTINGS',
                leading: SquareIconButton(
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Icon(Icons.arrow_back),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                  children: [
                    BlockCard(
                      child: TipRow(
                        Icons.payments_outlined,
                        'Chat uses your own key. You pay ${service.company} for what you use: short '
                        'chats cost cents, long ones can reach dollars. Every chat shows its cost.',
                      ),
                    ),
                    label('Service'),
                    SegmentedButton<AiService>(
                      segments: [
                        for (final s in AiService.values)
                          ButtonSegment(
                            value: s,
                            label: Text(s.label),
                            icon: saved.contains(s) ? const Icon(Icons.key, size: 16) : null,
                          ),
                      ],
                      selected: {service},
                      showSelectedIcon: false,
                      onSelectionChanged: (s) => controller.setService(s.first),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Claude is made by Anthropic. OpenRouter lets you pick from many AIs.',
                        style: CbType.mono(11, scheme.onSurfaceVariant),
                      ),
                    ),
                    label('${service.label} key'),
                    BlockCard(
                      child: _KeyEditor(service: service, saved: saved.contains(service)),
                    ),
                    label('Ask before a chat costs more than'),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final cap in const [0.25, 1.0, 5.0, 20.0])
                          ChoiceChip(
                            label: Text(formatCost(cap)),
                            selected: settings.costCap == cap,
                            onSelected: (_) => controller.setCostCap(cap),
                          ),
                      ],
                    ),
                    // The finer choices wait until there's a key to use them with.
                    if (saved.contains(service)) ...[
                      label('Model'),
                      BlockGroup(
                        children: [
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                            title: Text(settings.model),
                            subtitle: const Text('used for new chats'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () async {
                              final m = await pickModel(context, service, current: settings.model);
                              if (m != null) await controller.setModel(service, m);
                            },
                          ),
                        ],
                      ),
                      label('Thinking'),
                      SegmentedButton<Effort>(
                        segments: [
                          for (final e in Effort.values)
                            ButtonSegment(value: e, label: Text(e.label)),
                        ],
                        selected: {settings.effort},
                        showSelectedIcon: false,
                        onSelectionChanged: (e) => controller.setEffort(e.first),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'Deeper thinking gives better answers to hard requests, and costs more.',
                          style: CbType.mono(11, scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KeyEditor extends ConsumerStatefulWidget {
  final AiService service;
  final bool saved;

  const _KeyEditor({required this.service, required this.saved});

  @override
  ConsumerState<_KeyEditor> createState() => _KeyEditorState();
}

class _KeyEditorState extends ConsumerState<_KeyEditor> {
  final _field = TextEditingController();
  bool _checking = false;
  String? _error;

  @override
  void didUpdateWidget(_KeyEditor old) {
    super.didUpdateWidget(old);
    if (old.service != widget.service) {
      _field.clear();
      _error = null;
    }
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final key = _field.text.trim();
    if (key.isEmpty) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      await ref.read(chatProviderFactory)(widget.service, key).checkKey();
      await ref.read(aiKeysProvider).write(widget.service, key);
      ref
        ..invalidate(savedKeysProvider)
        ..invalidate(aiModelsProvider(widget.service));
      _field.clear();
      await _keepModelAvailable();
      if (mounted) showBlockNotice(context, 'Your ${widget.service.label} key works and is saved.');
    } on ChatError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// If the chosen model isn't one this key offers, picks one that is:
  /// a Claude Sonnet if there is one, else the first.
  Future<void> _keepModelAvailable() async {
    try {
      final models = await ref.read(aiModelsProvider(widget.service).future);
      final settings = await ref.read(aiSettingsProvider.future);
      final current = settings.modelFor(widget.service);
      if (models.isEmpty || models.any((m) => m.id == current)) return;
      final pick = models.where((m) => m.id.contains('claude-sonnet')).firstOrNull ?? models.first;
      await ref.read(aiSettingsProvider.notifier).setModel(widget.service, pick.id);
    } on Object {
      // The picker shows the list; the user can choose there.
    }
  }

  Future<void> _remove() async {
    await ref.read(aiKeysProvider).delete(widget.service);
    ref
      ..invalidate(savedKeysProvider)
      ..invalidate(aiModelsProvider(widget.service));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = widget.service;
    final wrongPrefix =
        _field.text.trim().isNotEmpty && !_field.text.trim().startsWith(s.keyPrefix);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.saved)
          Row(
            children: [
              Icon(Icons.check_circle, color: scheme.primary, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Saved on this phone only', style: CbType.mono(12, scheme.onSurface)),
              ),
              TextButton(onPressed: _remove, child: const Text('remove')),
            ],
          )
        else ...[
          TipRow(
            Icons.looks_one_outlined,
            'Copy this link and open it in your browser: ${s.keyPage}',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.copy, size: 16),
              label: const Text('copy link'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: s.keyPage));
                if (context.mounted) showBlockNotice(context, 'Link copied');
              },
            ),
          ),
          TipRow(
            Icons.looks_two_outlined,
            'Sign in or make an account, and add some credit: ${s.company} charges as you go.',
          ),
          const TipRow(Icons.looks_3_outlined, 'Make a new key and copy it.'),
          const TipRow(Icons.looks_4_outlined, 'Paste it below and tap SAVE AND TEST.'),
          const SizedBox(height: 6),
        ],
        const SizedBox(height: 4),
        TextField(
          controller: _field,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: widget.saved ? 'Paste a new key to replace it' : '${s.keyPrefix}…',
            errorText: _error,
            errorMaxLines: 4,
            helperText: wrongPrefix ? '${s.label} keys usually start with ${s.keyPrefix}' : null,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: _checking || _field.text.trim().isEmpty ? null : _save,
          child: Text(_checking ? 'CHECKING…' : 'SAVE AND TEST'),
        ),
      ],
    );
  }
}

/// A searchable list of [service]'s models; returns the chosen id.
Future<String?> pickModel(BuildContext context, AiService service, {String? current}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ModelPicker(service: service, current: current),
    );

class _ModelPicker extends ConsumerStatefulWidget {
  final AiService service;
  final String? current;

  const _ModelPicker({required this.service, this.current});

  @override
  ConsumerState<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends ConsumerState<_ModelPicker> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final models = ref.watch(aiModelsProvider(widget.service));
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.75,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: SectionLabel('${widget.service.label} models'),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SearchField(
              hint: 'search models',
              controller: _search,
              searching: _query.isNotEmpty,
              onChanged: (q) => setState(() => _query = q.trim().toLowerCase()),
              onClear: () => setState(() {
                _search.clear();
                _query = '';
              }),
            ),
          ),
          Expanded(
            child: switch (models) {
              AsyncData(:final value) when value.isEmpty => _notice(
                Icons.key_outlined,
                'Save a ${widget.service.label} key to see its models.',
              ),
              AsyncData(:final value) => ListView(
                children: [
                  for (final m in value)
                    if (_query.isEmpty ||
                        m.name.toLowerCase().contains(_query) ||
                        m.id.toLowerCase().contains(_query))
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                        selected: m.id == widget.current,
                        title: Text(m.name),
                        subtitle: Text(
                          '${m.id} · ${_price(m.inputPrice)} in / ${_price(m.outputPrice)} out per M tokens',
                        ),
                        onTap: () => Navigator.pop(context, m.id),
                      ),
                ],
              ),
              AsyncError(:final error) => _notice(Icons.error_outline, '$error'),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }

  Widget _notice(IconData icon, String text) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
    children: [BlockCard(child: TipRow(icon, text))],
  );

  static String _price(double p) => p == 0
      ? 'free'
      : '\$${p < 1 ? p.toStringAsFixed(2) : p.toStringAsFixed(p.truncateToDouble() == p ? 0 : 2)}';
}
