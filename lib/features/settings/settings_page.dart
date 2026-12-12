import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/local_llm_client.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_themes.dart';

/// Playback preferences, Apple-inspired themes, 50-language picker,
/// privacy/anti-peek lock, thumbnail cache controls, and local-LLM BYOK settings.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _webDavHostCtrl;
  late final TextEditingController _webDavLanCtrl;
  late final TextEditingController _webDavTsCtrl;
  late final TextEditingController _previewTokenCtrl;
  late final TextEditingController _previewPortCtrl;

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
    final webDavPrefs = ref.read(appPreferencesProvider);
    _webDavHostCtrl = TextEditingController(text: webDavPrefs.webDavHost);
    _webDavLanCtrl = TextEditingController(text: webDavPrefs.webDavLanHost);
    _webDavTsCtrl = TextEditingController(text: webDavPrefs.webDavTailscaleHost);
    _previewTokenCtrl = TextEditingController(text: webDavPrefs.previewToken);
    _previewPortCtrl = TextEditingController(text: webDavPrefs.previewPort);
    _refreshCacheSize();
  }

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _apiKeyCtrl.dispose();
    _webDavHostCtrl.dispose();
    _webDavLanCtrl.dispose();
    _webDavTsCtrl.dispose();
    _previewTokenCtrl.dispose();
    _previewPortCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshCacheSize() async {
    final bytes = await ref.read(thumbnailServiceProvider).getCacheSizeBytes();
    if (mounted) setState(() => _cacheBytes = bytes);
  }

  Future<void> _clearThumbnails(AppLocalizations l10n) async {
    await ref.read(thumbnailServiceProvider).clearCache();
    await _refreshCacheSize();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.cacheClearedSnack)),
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

  Future<void> _openLanguagePicker(
    AppLocalizations l10n,
    String currentLocaleCode,
    ValueChanged<String> onSelect,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        var query = '';
        return StatefulBuilder(
          builder: (context, setModalState) {
            final tokens = AppThemeTokens.of(context);
            final accent = Theme.of(context).colorScheme.primary;
            final q = query.trim().toLowerCase();
            final filtered = q.isEmpty
                ? kTop50Languages
                : kTop50Languages.where((lang) {
                    return lang.nativeName.toLowerCase().contains(q) ||
                        lang.englishName.toLowerCase().contains(q) ||
                        lang.chineseName.toLowerCase().contains(q) ||
                        lang.code.toLowerCase().contains(q);
                  }).toList();

            return SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.78,
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.hairlineSeparator,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.languagePickerTitle,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.of(sheetCtx).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: TextField(
                      onChanged: (v) => setModalState(() => query = v),
                      decoration: InputDecoration(
                        hintText: l10n.searchLanguageHint,
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: filtered.length + (q.isEmpty ? 1 : 0),
                      separatorBuilder: (_, _) => const Divider(indent: 16),
                      itemBuilder: (context, index) {
                        if (q.isEmpty && index == 0) {
                          final selected = currentLocaleCode == 'system';
                          return ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            leading: Icon(
                              Icons.phone_iphone_rounded,
                              color: selected ? accent : tokens.mutedText,
                            ),
                            title: Text(
                              l10n.followSystem,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                              ),
                            ),
                            subtitle: Text(
                              l10n.followSystemSubtitle,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.mutedText,
                              ),
                            ),
                            trailing: selected
                                ? Icon(Icons.check_circle_rounded, color: accent)
                                : null,
                            onTap: () {
                              onSelect('system');
                              Navigator.of(sheetCtx).pop();
                            },
                          );
                        }
                        final lang = filtered[q.isEmpty ? index - 1 : index];
                        final selected = currentLocaleCode == lang.code;
                        return ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          title: Text(
                            lang.nativeName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w500,
                              fontSize: 15,
                            ),
                          ),
                          subtitle: Text(
                            '${lang.chineseName} · ${lang.englishName}',
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.mutedText,
                            ),
                          ),
                          trailing: selected
                              ? Icon(Icons.check_circle_rounded, color: accent)
                              : Text(
                                  lang.code,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: tokens.mutedText,
                                  ),
                                ),
                          onTap: () {
                            onSelect(lang.code);
                            Navigator.of(sheetCtx).pop();
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// Pick which host all WebDAV sources resolve to. This only swaps the
  /// address, not the configured folder path, so no source needs re-adding.
  /// The LAN / Tailscale shortcut addresses are user-configured in the
  /// advanced sheet — no private address is hardcoded in the app.
  Future<void> _openWebDavHostPicker(String current) async {
    final tokens = AppThemeTokens.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final prefs = ref.read(appPreferencesProvider);
    final lanHost = prefs.webDavLanHost;
    final tsHost = prefs.webDavTailscaleHost;
    _webDavHostCtrl.text = current;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) => Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(sheetCtx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'WebDAV 访问地址',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '在家选局域网、外出选 Tailscale，文件夹路径不变，切换后重新扫描一次即可。地址可在下方「编辑快捷地址」里填写。',
              style: TextStyle(fontSize: 12, color: tokens.mutedText),
            ),
            const SizedBox(height: 12),
            _hostOption(sheetCtx, '跟随媒体库原地址', '', current, accent, Icons.storage_rounded),
            _hostOption(
              sheetCtx,
              lanHost.isEmpty ? '${WebDavHostPreset.lan.label} · 未设置' : '${WebDavHostPreset.lan.label} · $lanHost',
              lanHost,
              current,
              accent,
              Icons.home_outlined,
              enabled: lanHost.isNotEmpty,
            ),
            _hostOption(
              sheetCtx,
              tsHost.isEmpty ? '${WebDavHostPreset.tailscale.label} · 未设置' : '${WebDavHostPreset.tailscale.label} · $tsHost',
              tsHost,
              current,
              accent,
              Icons.vpn_key_outlined,
              enabled: tsHost.isNotEmpty,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _webDavHostCtrl,
              decoration: const InputDecoration(
                labelText: '自定义地址（可含端口，如 100.x.y.z）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(sheetCtx)
                    .pop(_webDavHostCtrl.text.trim()),
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('使用自定义地址'),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: () {
                  Navigator.of(sheetCtx).pop();
                  _openWebDavAdvancedSheet();
                },
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('编辑快捷地址与预览令牌'),
              ),
            ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    await ref.read(appPreferencesProvider.notifier).setWebDavHost(picked);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(picked.isEmpty
              ? '已恢复媒体库原始地址'
              : 'WebDAV 地址已切换为 $picked，请重新扫描媒体库使视频地址生效'),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  /// Edit the user-supplied LAN / Tailscale shortcut addresses and the shared
  /// secret for the NAS preview trigger service. Nothing here is hardcoded.
  Future<void> _openWebDavAdvancedSheet() async {
    final tokens = AppThemeTokens.of(context);
    _webDavLanCtrl.text = ref.read(appPreferencesProvider).webDavLanHost;
    _webDavTsCtrl.text = ref.read(appPreferencesProvider).webDavTailscaleHost;
    _previewTokenCtrl.text = ref.read(appPreferencesProvider).previewToken;
    _previewPortCtrl.text = ref.read(appPreferencesProvider).previewPort;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) => Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(sheetCtx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '编辑快捷地址与预览令牌',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '只填主机和端口（如 192.168.x.x 或 100.x.y.z），不要带路径。这些信息只保存在本机。',
              style: TextStyle(fontSize: 12, color: tokens.mutedText),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _webDavLanCtrl,
              decoration: const InputDecoration(
                labelText: '局域网地址',
                hintText: '192.168.x.x',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _webDavTsCtrl,
              decoration: const InputDecoration(
                labelText: 'Tailscale 地址',
                hintText: '100.x.y.z',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _previewTokenCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: '预览服务令牌（NAS 触发服务）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _previewPortCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '预览服务端口',
                hintText: '你部署触发服务时设置的端口',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(sheetCtx).pop(true),
                icon: const Icon(Icons.save_rounded, size: 18),
                label: const Text('保存'),
              ),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    final notifier = ref.read(appPreferencesProvider.notifier);
    await notifier.setWebDavLanHost(_webDavLanCtrl.text);
    await notifier.setWebDavTailscaleHost(_webDavTsCtrl.text);
    await notifier.setPreviewToken(_previewTokenCtrl.text);
    await notifier.setPreviewPort(_previewPortCtrl.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('快捷地址、预览令牌与端口已保存到本机'),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  Widget _hostOption(
    BuildContext ctx,
    String label,
    String value,
    String current,
    Color accent,
    IconData icon, {
    bool enabled = true,
  }) {
    final selected = enabled && current == value;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, size: 20, color: selected ? accent : null),
      title: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          color: enabled ? null : AppThemeTokens.of(ctx).mutedText,
        ),
      ),
      trailing: selected
          ? Icon(Icons.check_circle_rounded, color: accent, size: 20)
          : null,
      onTap: enabled ? () => Navigator.of(ctx).pop(value) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(appPreferencesProvider);
    final notifier = ref.read(appPreferencesProvider.notifier);
    final l10n = AppLocalizations.of(context);
    final tokens = AppThemeTokens.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final cacheMb = (_cacheBytes / (1024 * 1024)).toStringAsFixed(1);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          // 1. Appearance & Language (iOS Inset Grouped Style)
          _SettingsSectionHeader(l10n.sectionAppearanceLanguage),
          _GroupedInsetCard(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.palette_outlined, size: 20, color: accent),
                        const SizedBox(width: 10),
                        Text(
                          l10n.themeTitle,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          l10n.themeName(prefs.themePreset),
                          style: TextStyle(
                            fontSize: 13,
                            color: tokens.mutedText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      height: 106,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: AppThemePreset.values.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (context, index) {
                          final preset = AppThemePreset.values[index];
                          final selected = prefs.themePreset == preset;
                          return _ThemePreviewTile(
                            preset: preset,
                            label: l10n.themeName(preset),
                            selected: selected,
                            onTap: () => notifier.setThemePreset(preset),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(indent: 48),
              InkWell(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14),
                ),
                onTap: () => _openLanguagePicker(
                  l10n,
                  prefs.localeCode,
                  notifier.setLocaleCode,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.language_rounded, size: 20, color: accent),
                      const SizedBox(width: 12),
                      Text(
                        l10n.languageTitle,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          l10n.currentLanguageDisplayName(prefs.localeCode),
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: tokens.mutedText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: tokens.mutedText,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // 2. Remote access (LAN / Tailscale host switching)
          _SettingsSectionHeader('远程访问'),
          _GroupedInsetCard(
            children: [
              InkWell(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(14),
                  bottom: Radius.circular(14),
                ),
                onTap: () => _openWebDavHostPicker(prefs.webDavHost),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.dns_outlined, size: 20, color: accent),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'WebDAV 主机地址',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              prefs.webDavHost.isEmpty
                                  ? '跟随媒体库原地址'
                                  : prefs.webDavHost,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: tokens.mutedText,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // 3. Playback Cleanup & Cache
          _SettingsSectionHeader(l10n.sectionPlaybackStorage),
          _GroupedInsetCard(
            children: [
              _RadioOptionRow(
                icon: Icons.restore_from_trash_outlined,
                title: l10n.deleteMoveToTrashTitle,
                subtitle: l10n.deleteMoveToTrashSubtitle,
                selected:
                    prefs.deleteBehavior == DeleteBehavior.moveToSwipeTrash,
                onTap: () =>
                    notifier.setDeleteBehavior(DeleteBehavior.moveToSwipeTrash),
              ),
              const Divider(indent: 48),
              _RadioOptionRow(
                icon: Icons.delete_forever_outlined,
                title: l10n.deletePermanentTitle,
                subtitle: l10n.deletePermanentSubtitle,
                selected:
                    prefs.deleteBehavior == DeleteBehavior.permanentWithConfirm,
                onTap: () => notifier
                    .setDeleteBehavior(DeleteBehavior.permanentWithConfirm),
              ),
              const Divider(indent: 48),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.photo_library_outlined,
                      size: 20,
                      color: tokens.mutedText,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.thumbnailCacheTitle,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            l10n.thumbnailCacheSubtitle(cacheMb),
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.mutedText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        visualDensity: VisualDensity.compact,
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () => _clearThumbnails(l10n),
                      child: Text(
                        l10n.clearCacheButton,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // 3. Privacy & Security
          _SettingsSectionHeader(l10n.sectionPrivacy),
          _GroupedInsetCard(
            children: [
              _SwitchOptionRow(
                icon: Icons.blur_on_rounded,
                title: l10n.privacyCurtainTitle,
                subtitle: l10n.privacyCurtainSubtitle,
                value: prefs.privacyCurtainEnabled,
                onChanged: notifier.setPrivacyCurtainEnabled,
              ),
              const Divider(indent: 48),
              _SwitchOptionRow(
                icon: Icons.screen_lock_portrait_rounded,
                title: l10n.secureScreenTitle,
                subtitle: l10n.secureScreenSubtitle,
                value: prefs.secureScreenEnabled,
                onChanged: notifier.setSecureScreenEnabled,
              ),
              const Divider(indent: 48),
              _SwitchOptionRow(
                icon: Icons.pin_outlined,
                title: l10n.appLockTitle,
                subtitle: l10n.appLockSubtitle,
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
              if (prefs.appLockEnabled) ...[
                const Divider(indent: 48),
                _SwitchOptionRow(
                  icon: Icons.fingerprint_rounded,
                  title: l10n.biometricTitle,
                  value: prefs.biometricEnabled,
                  onChanged: notifier.setBiometricEnabled,
                ),
              ],
            ],
          ),

          // 4. Local LLM Engine
          _SettingsSectionHeader(l10n.sectionAiEngine),
          _GroupedInsetCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.aiSubtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.mutedText,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _baseUrlCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Base URL',
                        hintText: 'http://192.168.1.100:11434/v1',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _modelCtrl,
                      decoration: const InputDecoration(
                        labelText: '模型名称',
                        hintText: 'qwen2.5-vl:7b',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _apiKeyCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'API Key（可选）',
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: _testingLlm ? null : _saveAndTestLlm,
                        icon: const Icon(Icons.network_check_rounded, size: 18),
                        label: Text(
                          _testingLlm
                              ? l10n.testingConnection
                              : l10n.saveAndTestConnection,
                        ),
                      ),
                    ),
                    if (_llmStatus != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _llmStatus!,
                        style: TextStyle(fontSize: 13, color: tokens.mutedText),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionHeader extends StatelessWidget {
  const _SettingsSectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: tokens.mutedText,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _GroupedInsetCard extends StatelessWidget {
  const _GroupedInsetCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Container(
      decoration: BoxDecoration(
        color: tokens.cardBackground,
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

class _ThemePreviewTile extends StatelessWidget {
  const _ThemePreviewTile({
    required this.preset,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final AppThemePreset preset;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final tokens = AppThemeTokens.of(context);

    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 84,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 74,
              decoration: BoxDecoration(
                color: preset.backgroundColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected ? accent : tokens.hairlineSeparator,
                  width: selected ? 2.0 : 0.7,
                ),
              ),
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: preset.accentColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const Spacer(),
                      if (selected)
                        Icon(
                          Icons.check_circle_rounded,
                          size: 14,
                          color: accent,
                        ),
                    ],
                  ),
                  const Spacer(),
                  Container(
                    height: 18,
                    decoration: BoxDecoration(
                      color: preset.cardColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: 30,
                      height: 4,
                      decoration: BoxDecoration(
                        color: preset.accentColor,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Container(
                    height: 8,
                    decoration: BoxDecoration(
                      color: preset.secondarySurfaceColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? accent : tokens.mutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RadioOptionRow extends StatelessWidget {
  const _RadioOptionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final tokens = AppThemeTokens.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: selected ? accent : tokens.mutedText),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: tokens.mutedText),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (selected)
              Icon(Icons.check_rounded, size: 20, color: accent)
            else
              const SizedBox(width: 20),
          ],
        ),
      ),
    );
  }
}

class _SwitchOptionRow extends StatelessWidget {
  const _SwitchOptionRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
      child: Row(
        children: [
          Icon(icon, size: 20, color: tokens.mutedText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(fontSize: 12, color: tokens.mutedText),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}
