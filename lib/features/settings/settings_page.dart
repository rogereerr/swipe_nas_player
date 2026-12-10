import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/local_llm_client.dart';
import '../../core/providers/app_providers.dart';

/// Playback preferences, privacy/anti-peek lock, thumbnail cache controls,
/// and Phase 2 BYOK local-LLM configuration page.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _apiKeyCtrl;

  int _cacheBytes = 0;
  bool _testingLlm = false;
  String? _llmStatus;

  @override
  void initState() {
    super.initState();
    final llm = ref.read(appPreferencesProvider).llmConfig;
    _baseUrlCtrl = TextEditingController(text: llm.baseUrl);
    _modelCtrl = TextEditingController(text: llm.modelName);
    _apiKeyCtrl = TextEditingController(text: llm.apiKey);
    _refreshCacheSize();
  }

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _apiKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshCacheSize() async {
    final bytes = await ref.read(thumbnailServiceProvider).getCacheSizeBytes();
    if (mounted) setState(() => _cacheBytes = bytes);
  }

  Future<void> _clearThumbnails() async {
    await ref.read(thumbnailServiceProvider).clearCache();
    await _refreshCacheSize();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已清空封面缩略图缓存（已保留 .nomedia 隔离）')),
    );
  }

  Future<void> _configurePin() async {
    final ctrl = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('设置应用隐私 PIN 码'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          decoration: const InputDecoration(
            labelText: '输入 4～6 位数字 PIN',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (pin == null || pin.length < 4) return;
    await ref.read(credentialVaultProvider).savePin(pin);
    ref.read(appPreferencesProvider.notifier).setAppLockEnabled(true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已加密保存 PIN 码并开启应用锁')),
    );
  }

  Future<void> _saveAndTestLlm() async {
    final config = LocalLlmConfig(
      baseUrl: _baseUrlCtrl.text.trim(),
      modelName: _modelCtrl.text.trim(),
      apiKey: _apiKeyCtrl.text.trim(),
    );
    ref.read(appPreferencesProvider.notifier).updateLlmConfig(config);
    await ref.read(credentialVaultProvider).saveLlmApiKey(config.apiKey);

    setState(() {
      _testingLlm = true;
      _llmStatus = '正在测试局域网接口连通性...';
    });
    final (ok, msg) = await ref.read(localLlmClientProvider).testConnection(config);
    if (!mounted) return;
    setState(() {
      _testingLlm = false;
      _llmStatus = ok ? '✅ $msg' : '❌ $msg';
    });
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(appPreferencesProvider);
    final notifier = ref.read(appPreferencesProvider.notifier);
    final cacheMb = (_cacheBytes / (1024 * 1024)).toStringAsFixed(1);

    return Scaffold(
      appBar: AppBar(title: const Text('设置与本地 AI')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '播放与硬盘清理策略',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<DeleteBehavior>(
                    segments: const [
                      ButtonSegment(
                        value: DeleteBehavior.moveToSwipeTrash,
                        icon: Icon(Icons.restore_from_trash),
                        label: Text('移入 .swipe_trash（推荐防误删）'),
                      ),
                      ButtonSegment(
                        value: DeleteBehavior.permanentWithConfirm,
                        icon: Icon(Icons.delete_forever),
                        label: Text('二次确认彻底删除'),
                      ),
                    ],
                    selected: {prefs.deleteBehavior},
                    onSelectionChanged: (sel) =>
                        notifier.setDeleteBehavior(sel.first),
                  ),
                  const Divider(height: 24),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.image_outlined),
                    title: const Text('封面缩略图缓存（.nomedia 隔离 / 上限 500 MB）'),
                    subtitle: Text('当前占用：$cacheMb MB'),
                    trailing: OutlinedButton(
                      onPressed: _clearThumbnails,
                      child: const Text('清空缓存'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '隐私与防社死保护',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('切后台自动模糊遮罩并暂停播放'),
                    subtitle: const Text('切出应用瞬间覆盖全屏高斯模糊，防止旁人窥屏'),
                    value: prefs.privacyCurtainEnabled,
                    onChanged: notifier.setPrivacyCurtainEnabled,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('禁止截屏与隐藏多任务预览（FLAG_SECURE）'),
                    subtitle: const Text('Android 最近任务卡片不显示视频画面'),
                    value: prefs.secureScreenEnabled,
                    onChanged: notifier.setSecureScreenEnabled,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('应用隐私锁（PIN 码）'),
                    subtitle: const Text('冷启动或切后台返回时需验证解锁'),
                    value: prefs.appLockEnabled,
                    onChanged: (enabled) async {
                      if (enabled) {
                        await _configurePin();
                      } else {
                        await ref.read(credentialVaultProvider).clearPin();
                        notifier.setAppLockEnabled(false);
                      }
                    },
                  ),
                  if (prefs.appLockEnabled)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('允许指纹 / 面容生物识别解锁'),
                      value: prefs.biometricEnabled,
                      onChanged: notifier.setBiometricEnabled,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本地大模型配置（BYOK / OpenAI 兼容接口）',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '默认面向局域网 Ollama / LM Studio / vLLM，私密视频抽帧绝不上传公网。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _baseUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Base URL',
                      hintText: 'http://192.168.1.100:11434/v1',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _modelCtrl,
                    decoration: const InputDecoration(
                      labelText: '视觉 / 文本模型名',
                      hintText: 'qwen2.5-vl:7b',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _apiKeyCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'API Key（局域网本地服务通常留空）',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: _testingLlm ? null : _saveAndTestLlm,
                        icon: const Icon(Icons.network_check),
                        label: Text(_testingLlm ? '测试中...' : '保存并测试连接'),
                      ),
                    ],
                  ),
                  if (_llmStatus != null) ...[
                    const SizedBox(height: 8),
                    Text(_llmStatus!),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
