import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/models/media_item.dart';
import '../../../core/privacy/credential_vault.dart';
import '../../../core/models/source_config.dart';
import '../../../core/sources/media_source.dart';
import 'webdav_browser_dialog.dart';

/// Result returned when the user submits [AddSourceDialog].
class AddSourceResult {
  const AddSourceResult({
    required this.config,
    this.password = '',
  });

  final SourceConfig config;
  final String password;
}

/// Dialog allowing users to add or edit a Local Directory / SMB / WebDAV source.
/// When [existing] is provided the dialog pre-fills fields and keeps the id.
class AddSourceDialog extends StatefulWidget {
  const AddSourceDialog({super.key, this.existing});

  final SourceConfig? existing;

  @override
  State<AddSourceDialog> createState() => _AddSourceDialogState();
}

class _AddSourceDialogState extends State<AddSourceDialog> {
  MediaSourceType _type = MediaSourceType.local;
  final _nameCtrl = TextEditingController();
  final _pathCtrl = TextEditingController();
  final _webdavUrlCtrl = TextEditingController();
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '445');
  final _shareCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _domainCtrl = TextEditingController();

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e == null) {
      unawaited(_prefillLastWebDav());
      return;
    }
    _type = e.type;
    _nameCtrl.text = e.name;
    _userCtrl.text = e.username;
    _domainCtrl.text = e.domain;
    switch (e.type) {
      case MediaSourceType.local:
        _pathCtrl.text = e.rootPath;
        break;
      case MediaSourceType.webdav:
        _webdavUrlCtrl.text = e.rootPath;
        break;
      case MediaSourceType.smb:
        _hostCtrl.text = e.host;
        _portCtrl.text = e.port.toString();
        _shareCtrl.text = e.shareName;
        _pathCtrl.text = e.rootPath;
        break;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _pathCtrl.dispose();
    _webdavUrlCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _shareCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _domainCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickLocalDirectory() async {
    if (kIsWeb) {
      _pathCtrl.text = '/demo_videos';
      if (_nameCtrl.text.isEmpty) _nameCtrl.text = 'Web 演示目录';
      setState(() {});
      return;
    }
    final picked = await FilePicker.pickDirectory(
      dialogTitle: '选择本地视频文件夹',
    );
    if (picked != null) {
      final resolved = _normalizePickedDirectoryUri(picked);
      _pathCtrl.text = resolved;
      if (_nameCtrl.text.isEmpty) {
        final parts =
            resolved.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty);
        _nameCtrl.text = parts.isNotEmpty ? parts.last : '本地文件夹';
      }
      setState(() {});
    }
  }

  /// Normalizes Android SAF tree URIs such as
  /// `content://com.android.externalstorage.documents/tree/primary%3ADCIM`
  /// into readable `/storage/emulated/0/DCIM` paths.
  String _normalizePickedDirectoryUri(Uri uri) {
    if (uri.scheme == 'file') return uri.toFilePath();
    final raw = Uri.decodeFull(uri.toString());
    final treeIdx = raw.indexOf('/tree/');
    if (treeIdx != -1) {
      final docId = raw.substring(treeIdx + '/tree/'.length);
      final colonIdx = docId.indexOf(':');
      if (colonIdx != -1) {
        final volume = docId.substring(0, colonIdx);
        final subPath = docId.substring(colonIdx + 1).replaceAll(RegExp(r'^/+|/+$'), '');
        if (volume.toLowerCase() == 'primary') {
          return subPath.isEmpty
              ? '/storage/emulated/0'
              : '/storage/emulated/0/$subPath';
        }
        return subPath.isEmpty ? '/storage/$volume' : '/storage/$volume/$subPath';
      }
    }
    return raw;
  }

  Widget _buildTypeButton(MediaSourceType type, IconData icon, String label) {
    final selected = _type == type;
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Material(
        color: selected ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(() => _type = type),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(
              border: Border.all(
                color: selected ? cs.primary : cs.outlineVariant,
                width: selected ? 1.6 : 1,
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 22,
                  color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
                const SizedBox(height: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _browseWebDav() async {
    final base = _webdavUrlCtrl.text.trim();
    if (base.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('请先填 WebDAV 地址，例如 http://192.168.1.107:50045'),
          ),
        );
      }
      return;
    }
    final result = await showDialog<WebDavBrowserResult>(
      context: context,
      builder: (_) => WebDavBrowserDialog(
        baseUrl: base,
        username: _userCtrl.text.trim(),
        password: _passCtrl.text,
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _webdavUrlCtrl.text = result.url;
        if (_nameCtrl.text.trim().isEmpty) {
          _nameCtrl.text = result.name;
        }
      });
    }
  }

  Future<void> _prefillLastWebDav() async {
    try {
      final vault = CredentialVault();
      final url = await vault.readLastWebDavUrl();
      if (url == null || url.isEmpty || !mounted) return;
      final user = await vault.readLastWebDavUser();
      final pwd = await vault.readLastWebDavPassword();
      if (!mounted) return;
      setState(() {
        _type = MediaSourceType.webdav;
        _webdavUrlCtrl.text = url;
        if (user != null) _userCtrl.text = user;
        if (pwd != null) _passCtrl.text = pwd;
      });
    } catch (_) {
      // Best-effort: no remembered credentials yet, keep empty fields.
    }
  }

  void _submit() {
    final nowId =
        widget.existing?.id ?? 'src_${DateTime.now().millisecondsSinceEpoch}';
    final createdAt = widget.existing?.createdAt ?? DateTime.now();
    if (_type == MediaSourceType.local) {
      final path = _pathCtrl.text.trim();
      if (path.isEmpty) return;
      final name = _nameCtrl.text.trim().isEmpty ? '本地目录' : _nameCtrl.text.trim();
      Navigator.of(context).pop(
        AddSourceResult(
          config: SourceConfig(
            id: nowId,
            name: name,
            type: MediaSourceType.local,
            rootPath: path,
            createdAt: createdAt,
          ),
        ),
      );
      return;
    }

    if (_type == MediaSourceType.webdav) {
      final url = _webdavUrlCtrl.text.trim();
      if (url.isEmpty) return;
      final name =
          _nameCtrl.text.trim().isEmpty ? 'WebDAV' : _nameCtrl.text.trim();
      // Remember these credentials for the next "add source" flow.
      unawaited(CredentialVault().saveLastWebDav(
        url: url,
        username: _userCtrl.text.trim(),
        password: _passCtrl.text,
      ));
      Navigator.of(context).pop(
        AddSourceResult(
          config: SourceConfig(
            id: nowId,
            name: name,
            type: MediaSourceType.webdav,
            rootPath: url,
            username: _userCtrl.text.trim(),
            createdAt: createdAt,
          ),
          password: _passCtrl.text,
        ),
      );
      return;
    }

    final host = _hostCtrl.text.trim();
    final share = _shareCtrl.text.trim();
    if (host.isEmpty || share.isEmpty) return;
    final name = _nameCtrl.text.trim().isEmpty ? '$host/$share' : _nameCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 445;
    Navigator.of(context).pop(
      AddSourceResult(
        config: SourceConfig(
          id: nowId,
          name: name,
          type: MediaSourceType.smb,
          host: host,
          port: port,
          shareName: share,
          rootPath: _pathCtrl.text.trim(),
          username: _userCtrl.text.trim(),
          domain: _domainCtrl.text.trim(),
          createdAt: createdAt,
        ),
        password: _passCtrl.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isEditing ? '编辑数据源' : '添加数据源'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _buildTypeButton(
                    MediaSourceType.local,
                    Icons.folder_outlined,
                    '本地',
                  ),
                  const SizedBox(width: 8),
                  _buildTypeButton(
                    MediaSourceType.smb,
                    Icons.dns_outlined,
                    'SMB',
                  ),
                  const SizedBox(width: 8),
                  _buildTypeButton(
                    MediaSourceType.webdav,
                    Icons.cloud_outlined,
                    'WebDAV',
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '显示名称（可选）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              if (_type == MediaSourceType.local) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      label: const Text('本机全部视频'),
                      onPressed: () {
                        setState(() {
                          _pathCtrl.text = kDefaultDeviceMediaRoot;
                          if (_nameCtrl.text.isEmpty) {
                            _nameCtrl.text = '本机媒体库';
                          }
                        });
                      },
                    ),
                    ActionChip(
                      label: const Text('DCIM'),
                      onPressed: () {
                        setState(() {
                          _pathCtrl.text = '/storage/emulated/0/DCIM';
                          if (_nameCtrl.text.isEmpty) _nameCtrl.text = 'DCIM';
                        });
                      },
                    ),
                    ActionChip(
                      label: const Text('Movies'),
                      onPressed: () {
                        setState(() {
                          _pathCtrl.text = '/storage/emulated/0/Movies';
                          if (_nameCtrl.text.isEmpty) _nameCtrl.text = 'Movies';
                        });
                      },
                    ),
                    ActionChip(
                      label: const Text('Download'),
                      onPressed: () {
                        setState(() {
                          _pathCtrl.text = '/storage/emulated/0/Download';
                          if (_nameCtrl.text.isEmpty) {
                            _nameCtrl.text = 'Download';
                          }
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _pathCtrl,
                        decoration: const InputDecoration(
                          labelText: '目录路径',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: _pickLocalDirectory,
                      icon: const Icon(Icons.folder_open),
                      label: const Text('选择'),
                    ),
                  ],
                ),
              ] else if (_type == MediaSourceType.smb) ...[
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _hostCtrl,
                        decoration: const InputDecoration(
                          labelText: 'NAS / 电脑 IP 或主机名 *',
                          hintText: '192.168.1.100',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _portCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '端口',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _shareCtrl,
                  decoration: const InputDecoration(
                    labelText: '共享名 (Share Name) *',
                    hintText: 'movies',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pathCtrl,
                  decoration: const InputDecoration(
                    labelText: '子目录路径（可选，默认共享根目录）',
                    hintText: '/collection',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _userCtrl,
                        decoration: const InputDecoration(
                          labelText: '用户名（匿名留空）',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _passCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: '密码（加密存储）',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _domainCtrl,
                  decoration: const InputDecoration(
                    labelText: '工作组 / 域（可选）',
                    border: OutlineInputBorder(),
                  ),
                ),
              ] else ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _webdavUrlCtrl,
                        decoration: const InputDecoration(
                          labelText: 'WebDAV 地址 *',
                          hintText: 'http://192.168.1.107:50045',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: _browseWebDav,
                      icon: const Icon(Icons.folder_open),
                      label: const Text('浏览'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '可只填服务器地址，点「浏览」点选文件夹，不用手打完整路径',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _userCtrl,
                        decoration: const InputDecoration(
                          labelText: '用户名（匿名留空）',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _passCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: '密码（加密存储）',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('保存并扫描'),
        ),
      ],
    );
  }
}
