import 'dart:io';

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/pairing.dart';
import '../data/settings_store.dart';
import '../state/app_controller.dart';
import 'theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.controller,
    required this.onBack,
  });

  final AppController controller;
  final VoidCallback onBack;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _urlController;
  late final TextEditingController _keyController;
  late final TextEditingController _ntfyController;
  RelayRoute? _relay;
  bool _testing = false;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    final creds = widget.controller.credentials;
    _urlController = TextEditingController(text: creds?.serverUrl ?? '');
    _keyController = TextEditingController(text: creds?.apiKey ?? '');
    _ntfyController =
        TextEditingController(text: widget.controller.settings.ntfyUrl);
    _relay = creds?.relay;
  }

  @override
  void dispose() {
    _urlController.dispose();
    _keyController.dispose();
    _ntfyController.dispose();
    super.dispose();
  }

  ServerCredentials? _buildCredentials() {
    final normalizedUrl = normalizeServerUrl(_urlController.text);
    final key = _keyController.text.trim();
    if (key.isEmpty) {
      throw const GokapiException('Enter an API key.');
    }
    return ServerCredentials(
      serverUrl: normalizedUrl,
      apiKey: key,
      relay: _relay,
    );
  }

  Future<void> _saveOnly() async {
    try {
      final creds = _buildCredentials()!;
      await widget.controller.saveCredentials(creds);
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Saved server credentials.';
        _statusIsError = false;
      });
    } catch (e) {
      setState(() {
        _statusMessage = e.toString();
        _statusIsError = true;
      });
    }
  }

  Future<void> _testAndSave() async {
    setState(() {
      _testing = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final creds = _buildCredentials()!;
      final report = await widget.controller.testConnection(creds);
      await widget.controller.saveCredentials(creds);
      if (!mounted) return;
      final routeLabel =
          report.route == RouteKind.relay ? 'Relay' : 'Direct (Tailnet)';
      final perms = [
        if (report.canViewFiles) 'VIEW',
        if (report.canUpload) 'UPLOAD',
      ].join(', ');
      final relayNote =
          report.relayError.isNotEmpty ? ' | Relay: ${report.relayError}' : '';
      setState(() {
        _statusMessage =
            'Connected to Gokapi ${report.version} via $routeLabel (${perms.isEmpty ? 'no file perms' : perms})$relayNote';
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.toString();
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _pastePairingLink() async {
    final linkController = TextEditingController();
    final pasted = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste pairing link'),
        content: TextField(
          controller: linkController,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'https://files.example.ts.net/pair#...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, linkController.text),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    linkController.dispose();
    if (pasted == null || pasted.trim().isEmpty) return;
    try {
      final parsed = parsePairingLink(pasted);
      setState(() {
        _urlController.text = parsed.credentials.serverUrl;
        _keyController.text = parsed.credentials.apiKey;
        _relay = parsed.credentials.relay;
        _statusMessage =
            'Paired for "${parsed.device}". Testing connection...';
        _statusIsError = false;
      });
      await _testAndSave();
    } catch (e) {
      setState(() {
        _statusMessage = e.toString();
        _statusIsError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isWide = MediaQuery.sizeOf(context).width >= 840;
    final isDesktop = Platform.isLinux || Platform.isWindows;

    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final s = widget.controller.settings;

        final serverCard = Card(
          elevation: 0,
          color: cs.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Server', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Connect over Tailscale, or pair for remote relay access.',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _urlController,
                  decoration: const InputDecoration(
                    labelText: 'Server URL',
                    hintText: 'https://files.example.ts.net',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _keyController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'API key',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_relay != null) ...[
                  const SizedBox(height: 8),
                  Chip(
                    avatar: const Icon(Icons.cloud_done_outlined, size: 16),
                    label: Text('Relay: ${hostOf(_relay!.url)}'),
                    onDeleted: () => setState(() => _relay = null),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _testing ? null : _testAndSave,
                      child: Text(
                        _testing ? 'Testing...' : 'Test connection',
                      ),
                    ),
                    FilledButton.tonal(
                      onPressed: _testing ? null : _saveOnly,
                      child: const Text('Save'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _testing ? null : _pastePairingLink,
                      icon: const Icon(Icons.qr_code_2),
                      label: const Text('Paste pairing link'),
                    ),
                    if (widget.controller.credentials != null)
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: cs.error),
                        onPressed: () async {
                          await widget.controller.disconnect();
                          setState(() {
                            _urlController.clear();
                            _keyController.clear();
                            _relay = null;
                            _statusMessage = 'Disconnected.';
                            _statusIsError = false;
                          });
                        },
                        child: const Text('Disconnect'),
                      ),
                  ],
                ),
                Text(
                  Platform.isWindows
                      ? 'API key is encrypted with Windows DPAPI.'
                      : 'API key is stored in an owner-only file (0600).',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _statusMessage!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: _statusIsError ? cs.error : cs.primary,
                        ),
                  ),
                ],
              ],
            ),
          ),
        );

        final appearanceCard = Card(
          elevation: 0,
          color: cs.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Appearance',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 12),
                SegmentedButton<AppThemeMode>(
                  segments: const [
                    ButtonSegment(
                        value: AppThemeMode.system, label: Text('System')),
                    ButtonSegment(
                        value: AppThemeMode.light, label: Text('Light')),
                    ButtonSegment(
                        value: AppThemeMode.dark, label: Text('Dark')),
                  ],
                  selected: {s.themeMode},
                  onSelectionChanged: (sel) => widget.controller
                      .updateSettings(s.copyWith(themeMode: sel.first)),
                ),
                const SizedBox(height: 16),
                Text('Theme color',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<AppColorSource>(
                  segments: const [
                    ButtonSegment(
                        value: AppColorSource.defaultSeed,
                        label: Text('Default')),
                    ButtonSegment(
                        value: AppColorSource.custom, label: Text('Custom')),
                  ],
                  selected: {s.colorSource},
                  onSelectionChanged: (sel) => widget.controller
                      .updateSettings(s.copyWith(colorSource: sel.first)),
                ),
                if (s.colorSource == AppColorSource.custom) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: kSeedSwatchesHex.map((hex) {
                      final selected =
                          s.userSeedHex.toUpperCase() == hex.toUpperCase();
                      final color = parseHexColor(hex);
                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => widget.controller
                            .updateSettings(s.copyWith(userSeedHex: hex)),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: selected
                                ? Border.all(color: cs.onSurface, width: 2.5)
                                : null,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
        );

        final defaultsCard = Card(
          elevation: 0,
          color: cs.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Upload defaults',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 12),
                Text('Default expiry',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 1, label: Text('1d')),
                    ButtonSegment(value: 7, label: Text('7d')),
                    ButtonSegment(value: 30, label: Text('30d')),
                    ButtonSegment(value: 0, label: Text('Never')),
                  ],
                  selected: {s.uploadExpiryDays},
                  onSelectionChanged: (sel) => widget.controller
                      .updateSettings(s.copyWith(uploadExpiryDays: sel.first)),
                ),
                const SizedBox(height: 12),
                Text('Default downloads',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Unlimited')),
                    ButtonSegment(value: 1, label: Text('1')),
                    ButtonSegment(value: 5, label: Text('5')),
                    ButtonSegment(value: 10, label: Text('10')),
                  ],
                  selected: {s.uploadDownloads},
                  onSelectionChanged: (sel) => widget.controller
                      .updateSettings(s.copyWith(uploadDownloads: sel.first)),
                ),
              ],
            ),
          ),
        );

        final notifyCard = Card(
          elevation: 0,
          color: cs.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('New-file notifications',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 12),
                SegmentedButton<NotifyMode>(
                  segments: const [
                    ButtonSegment(value: NotifyMode.off, label: Text('Off')),
                    ButtonSegment(
                        value: NotifyMode.poll5Min, label: Text('Every 5 min')),
                    ButtonSegment(
                        value: NotifyMode.instantNtfy, label: Text('Instant')),
                  ],
                  selected: {s.notifyMode},
                  onSelectionChanged: (sel) => widget.controller
                      .updateSettings(s.copyWith(notifyMode: sel.first)),
                ),
                if (s.notifyMode == NotifyMode.instantNtfy) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _ntfyController,
                    decoration: const InputDecoration(
                      labelText: 'ntfy topic URL',
                      hintText: 'https://ntfy.sh/your-topic',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (v) => widget.controller
                        .updateSettings(s.copyWith(ntfyUrl: v.trim())),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    onPressed: () => widget.controller.updateSettings(
                      s.copyWith(ntfyUrl: _ntfyController.text.trim()),
                    ),
                    child: const Text('Apply ntfy topic'),
                  ),
                ],
              ],
            ),
          ),
        );

        final explorerCard = Platform.isWindows
            ? Card(
                elevation: 0,
                color: cs.surfaceContainerLow,
                child: SwitchListTile(
                  title: const Text('Windows Explorer right-click menu'),
                  subtitle: const Text(
                    'Add "Upload to Gokapi" to Explorer context menu for files (turn off before uninstalling).',
                  ),
                  value: widget.controller.explorerMenuEnabled,
                  onChanged: (v) async {
                    try {
                      await widget.controller.setExplorerMenuEnabled(v);
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(e.toString())),
                        );
                      }
                    }
                  },
                ),
              )
            : null;

        return Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    IconButton.filledTonal(
                      tooltip: 'Back',
                      onPressed: widget.onBack,
                      icon: const Icon(Icons.arrow_back_rounded, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Settings',
                      style: Theme.of(context)
                          .textTheme
                          .headlineMedium
                          ?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                          ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: isWide
                    ? SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                children: [
                                  serverCard,
                                  if (isDesktop) ...[
                                    const SizedBox(height: 16),
                                    notifyCard,
                                  ],
                                  if (explorerCard != null) ...[
                                    const SizedBox(height: 16),
                                    explorerCard,
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                children: [
                                  appearanceCard,
                                  const SizedBox(height: 16),
                                  defaultsCard,
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        children: [
                          serverCard,
                          const SizedBox(height: 16),
                          appearanceCard,
                          const SizedBox(height: 16),
                          defaultsCard,
                          if (isDesktop) ...[
                            const SizedBox(height: 16),
                            notifyCard,
                          ],
                          if (explorerCard != null) ...[
                            const SizedBox(height: 16),
                            explorerCard,
                          ],
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
