import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_models.dart';
import 'claude_provider.dart';
import 'openrouter_provider.dart';

enum AiService {
  claude('Claude', 'Anthropic', 'https://console.anthropic.com/settings/keys', 'sk-ant-'),
  openRouter('OpenRouter', 'OpenRouter', 'https://openrouter.ai/settings/keys', 'sk-or-');

  final String label;
  final String company;

  /// Where to make a key.
  final String keyPage;

  /// How its keys start, to catch a key pasted under the wrong service.
  final String keyPrefix;
  const AiService(this.label, this.company, this.keyPage, this.keyPrefix);

  String get defaultModel => switch (this) {
    claude => ClaudeProvider.defaultModel,
    openRouter => OpenRouterProvider.defaultModel,
  };
}

/// API keys, in the Keychain / Keystore on this device only: never backed
/// up, never synced, sent only to their own service.
class AiKeys {
  static const _storage = FlutterSecureStorage();
  static const _options = IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device);

  const AiKeys();

  static String _slot(AiService s) => 'ai_key_${s.name}';

  Future<String?> read(AiService s) => _storage.read(key: _slot(s), iOptions: _options);

  Future<void> write(AiService s, String key) =>
      _storage.write(key: _slot(s), value: key, iOptions: _options);

  Future<void> delete(AiService s) => _storage.delete(key: _slot(s), iOptions: _options);
}

final aiKeysProvider = Provider<AiKeys>((_) => const AiKeys());

/// Which services have a key saved.
final savedKeysProvider = FutureProvider<Set<AiService>>((ref) async {
  final keys = ref.watch(aiKeysProvider);
  return {
    for (final s in AiService.values)
      if ((await keys.read(s))?.isNotEmpty ?? false) s,
  };
});

/// Makes the provider for a service and key; replaced in tests.
final chatProviderFactory = Provider<ChatProvider Function(AiService, String)>(
  (_) =>
      (service, key) => switch (service) {
        AiService.claude => ClaudeProvider(key),
        AiService.openRouter => OpenRouterProvider(key),
      },
);

class AiSettings {
  final AiService service;
  final Map<AiService, String> models;
  final Effort effort;

  /// Ask before a chat's cost goes past this many dollars (another step each time).
  final double costCap;

  const AiSettings({
    this.service = AiService.claude,
    this.models = const {},
    this.effort = Effort.medium,
    this.costCap = 1.0,
  });

  String modelFor(AiService s) => models[s] ?? s.defaultModel;
  String get model => modelFor(service);

  AiSettings copyWith({
    AiService? service,
    Map<AiService, String>? models,
    Effort? effort,
    double? costCap,
  }) => AiSettings(
    service: service ?? this.service,
    models: models ?? this.models,
    effort: effort ?? this.effort,
    costCap: costCap ?? this.costCap,
  );
}

class AiSettingsController extends AsyncNotifier<AiSettings> {
  static const _service = 'ai_service';
  static const _modelPrefix = 'ai_model_';
  static const _effort = 'ai_effort';
  static const _cap = 'ai_cost_cap';

  @override
  Future<AiSettings> build() async {
    final p = await SharedPreferences.getInstance();
    return AiSettings(
      service: AiService.values.asNameMap()[p.getString(_service)] ?? AiService.claude,
      models: {for (final s in AiService.values) s: ?p.getString('$_modelPrefix${s.name}')},
      effort: Effort.values.asNameMap()[p.getString(_effort)] ?? Effort.medium,
      costCap: p.getDouble(_cap) ?? 1.0,
    );
  }

  Future<void> _update(AiSettings next) async {
    state = AsyncData(next);
    final p = await SharedPreferences.getInstance();
    await p.setString(_service, next.service.name);
    for (final MapEntry(:key, :value) in next.models.entries) {
      await p.setString('$_modelPrefix${key.name}', value);
    }
    await p.setString(_effort, next.effort.name);
    await p.setDouble(_cap, next.costCap);
  }

  AiSettings get _now => state.value ?? const AiSettings();

  Future<void> setService(AiService s) => _update(_now.copyWith(service: s));
  Future<void> setModel(AiService s, String model) =>
      _update(_now.copyWith(models: {..._now.models, s: model}));
  Future<void> setEffort(Effort e) => _update(_now.copyWith(effort: e));
  Future<void> setCostCap(double dollars) => _update(_now.copyWith(costCap: dollars));
}

final aiSettingsProvider = AsyncNotifierProvider<AiSettingsController, AiSettings>(
  AiSettingsController.new,
);

/// The models a service offers, for its saved key.
final aiModelsProvider = FutureProvider.family<List<ModelInfo>, AiService>((ref, service) async {
  final key = await ref.watch(aiKeysProvider).read(service);
  if (key == null || key.isEmpty) {
    return service == AiService.claude ? ClaudeProvider.knownModels : const [];
  }
  return ref.watch(chatProviderFactory)(service, key).models();
});

/// What [model] costs, as far as we know; unknown models are priced as zero.
ModelInfo priceOf(String model, List<ModelInfo> known) =>
    known.where((m) => m.id == model).firstOrNull ??
    ClaudeProvider.knownModels.where((m) => m.id == model).firstOrNull ??
    ModelInfo(id: model, name: model, inputPrice: 0, outputPrice: 0);

/// Dollars as the app shows them: cents, or tenths of a cent under 10¢.
String formatCost(double dollars) => dollars < 0.1 && dollars > 0
    ? '\$${dollars.toStringAsFixed(3)}'
    : '\$${dollars.toStringAsFixed(2)}';
