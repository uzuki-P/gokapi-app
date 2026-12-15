import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/pairing.dart';
import '../data/settings_store.dart';
import '../state/app_controller.dart';
import 'expressive.dart';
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
  late final TextEditingController _downloadsLimitController;
  RelayRoute? _relay;
  bool _showApiKey = false;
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
    _downloadsLimitController = TextEditingController(
      text: widget.controller.settings.uploadDownloads.toString(),
    );
    _relay = creds?.relay;
  }

  @override
  void dispose() {
    _urlController.dispose();
    _keyController.dispose();
    _ntfyController.dispose();
    _downloadsLimitController.dispose();
    super.dispose();
  }

  ServerCredentials _buildCredentials() {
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
      final creds = _buildCredentials();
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
      final creds = _buildCredentials();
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

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onBack,
      },
      child: Focus(
        autofocus: true,
        child: AnimatedBuilder(
          animation: widget.controller,
          builder: (context, _) {
            final s = widget.controller.settings;
            final parsedLimit = int.tryParse(_downloadsLimitController.text);
            final limitChanged =
                parsedLimit != null && parsedLimit != s.uploadDownloads;

            final serverSection = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const GroupLabel('Server'),
                Material(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(24),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Connect over Tailscale, or pair for remote relay access.',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _urlController,
                          decoration: InputDecoration(
                            labelText: 'Server URL',
                            hintText: 'https://files.example.ts.net',
                            filled: true,
                            fillColor: cs.surfaceContainerHigh,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _keyController,
                          obscureText: !_showApiKey,
                          decoration: InputDecoration(
                            labelText: 'API key',
                            filled: true,
                            fillColor: cs.surfaceContainerHigh,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                            suffixIcon: IconButton(
                              tooltip: _showApiKey ? 'Hide key' : 'Show key',
                              icon: Icon(
                                _showApiKey
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 20,
                              ),
                              onPressed: () =>
                                  setState(() => _showApiKey = !_showApiKey),
                            ),
                          ),
                        ),
                        if (_relay != null) ...[
                          const SizedBox(height: 10),
                          Chip(
                            avatar: const Icon(Icons.cloud_done_outlined,
                                size: 16),
                            label: Text('Relay: ${hostOf(_relay!.url)}'),
                            onDeleted: () => setState(() => _relay = null),
                          ),
                        ],
                        const SizedBox(height: 14),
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
                              icon: const Icon(Icons.qr_code_2, size: 18),
                              label: const Text('Paste pairing link'),
                            ),
                            if (widget.controller.credentials != null)
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: cs.error,
                                ),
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
                        const SizedBox(height: 10),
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
                          const SizedBox(height: 8),
                          Text(
                            _statusMessage!,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: _statusIsError ? cs.error : cs.primary,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );

            final notifySection = isDesktop
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const GroupLabel('New file notifications'),
                      ConnectedChoiceRow<NotifyMode>(
                        options: const [
                          ChoiceOption(
                            value: NotifyMode.instantNtfy,
                            label: 'Instant',
                            icon: Icons.bolt_rounded,
                          ),
                          ChoiceOption(
                            value: NotifyMode.poll5Min,
                            label: 'Every 5 min',
                            icon: Icons.schedule_rounded,
                          ),
                          ChoiceOption(
                            value: NotifyMode.off,
                            label: 'Off',
                            icon: Icons.notifications_off_outlined,
                          ),
                        ],
                        selected: s.notifyMode,
                        onSelect: (m) => widget.controller
                            .updateSettings(s.copyWith(notifyMode: m)),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                        child: Text(
                          s.notifyMode == NotifyMode.off
                              ? "Gokapi won't tell you about files others upload."
                              : "Notifications come while Gokapi runs, including from the tray. Your own uploads don't notify.",
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      if (s.notifyMode == NotifyMode.instantNtfy) ...[
                        const SizedBox(height: 12),
                        Material(
                          color: cs.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(24),
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Enter your private ntfy topic URL. 15-minute polling stays on as a fallback.',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _ntfyController,
                                  decoration: InputDecoration(
                                    labelText: 'ntfy topic URL',
                                    hintText: 'https://ntfy.example.ts.net/gokapi-uploads',
                                    filled: true,
                                    fillColor: cs.surfaceContainerHigh,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                  onSubmitted: (v) => widget.controller
                                      .updateSettings(
                                    s.copyWith(ntfyUrl: v.trim()),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                FilledButton.tonal(
                                  onPressed: () => widget.controller
                                      .updateSettings(
                                    s.copyWith(
                                      ntfyUrl: _ntfyController.text.trim(),
                                    ),
                                  ),
                                  child: const Text('Apply ntfy topic'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  )
                : const SizedBox.shrink();

            final explorerSection = Platform.isWindows
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const GroupLabel('Windows'),
                      Material(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: SwitchListTile(
                          secondary: const SettingsIconBadge(
                            icon: Icons.folder_open_rounded,
                            color: Color(0xFF1565C0),
                          ),
                          title: const Text(
                            'Explorer right-click menu',
                            style: TextStyle(fontWeight: FontWeight.w500),
                          ),
                          subtitle: const Text(
                            'Add "Upload to Gokapi" to Explorer for files (turn off before uninstalling)',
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
                      ),
                    ],
                  )
                : const SizedBox.shrink();

            final appearanceSection = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const GroupLabel('Appearance'),
                ConnectedChoiceRow<AppThemeMode>(
                  options: const [
                    ChoiceOption(
                      value: AppThemeMode.system,
                      label: 'System',
                      icon: Icons.contrast_rounded,
                    ),
                    ChoiceOption(
                      value: AppThemeMode.light,
                      label: 'Light',
                      icon: Icons.light_mode_outlined,
                    ),
                    ChoiceOption(
                      value: AppThemeMode.dark,
                      label: 'Dark',
                      icon: Icons.dark_mode_outlined,
                    ),
                  ],
                  selected: s.themeMode,
                  onSelect: (m) => widget.controller
                      .updateSettings(s.copyWith(themeMode: m)),
                ),
                const GroupLabel('Theme color'),
                ConnectedChoiceRow<AppColorSource>(
                  options: const [
                    ChoiceOption(
                      value: AppColorSource.defaultSeed,
                      label: 'Default',
                      icon: Icons.format_color_fill_rounded,
                    ),
                    ChoiceOption(
                      value: AppColorSource.custom,
                      label: 'Custom',
                      icon: Icons.palette_outlined,
                    ),
                  ],
                  selected: s.colorSource,
                  onSelect: (c) => widget.controller
                      .updateSettings(s.copyWith(colorSource: c)),
                ),
                if (s.colorSource == AppColorSource.custom) ...[
                  const SizedBox(height: 12),
                  Material(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(24),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: kSeedSwatchesHex.map((hex) {
                          final selected =
                              s.userSeedHex.toUpperCase() == hex.toUpperCase();
                          final color = parseHexColor(hex);
                          return InkWell(
                            borderRadius: BorderRadius.circular(20),
                            onTap: () => widget.controller
                                .updateSettings(s.copyWith(userSeedHex: hex)),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: selected
                                    ? Border.all(color: cs.onSurface, width: 2.5)
                                    : null,
                              ),
                              child: selected
                                  ? const Icon(
                                      Icons.check,
                                      size: 18,
                                      color: Colors.white,
                                    )
                                  : null,
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ],
            );

            final uploadsSection = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const GroupLabel('Uploads'),
                // Segmented card 0: Default expiry + default allowed downloads
                Material(
                  color: cs.surfaceContainerLow,
                  borderRadius: segmentBorderRadius(0, 2),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Default expiry',
                          style:
                              Theme.of(context).textTheme.labelLarge?.copyWith(
                                    color: cs.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                  ),
                        ),
                        const SizedBox(height: 10),
                        ConnectedChoiceRow<int>(
                          containerColor: cs.surfaceContainerHighest,
                          options: const [
                            ChoiceOption(value: 1, label: '1d'),
                            ChoiceOption(value: 7, label: '7d'),
                            ChoiceOption(value: 30, label: '30d'),
                            ChoiceOption(value: 0, label: 'Never'),
                          ],
                          selected: s.uploadExpiryDays,
                          onSelect: (d) => widget.controller
                              .updateSettings(s.copyWith(uploadExpiryDays: d)),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _downloadsLimitController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Default allowed downloads',
                            helperText: '0 means unlimited',
                            filled: true,
                            fillColor: cs.surfaceContainerHigh,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                            suffixIcon: limitChanged
                                ? IconButton.filled(
                                    tooltip: 'Save download limit',
                                    icon: const Icon(Icons.check, size: 18),
                                    onPressed: () {
                                      widget.controller.updateSettings(
                                        s.copyWith(
                                          uploadDownloads: parsedLimit,
                                        ),
                                      );
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: kSegmentGap),
                // Segmented card 1: Auto copy upload link
                Material(
                  color: cs.surfaceContainerLow,
                  borderRadius: segmentBorderRadius(1, 2),
                  clipBehavior: Clip.antiAlias,
                  child: SwitchListTile(
                    secondary: const SettingsIconBadge(
                      icon: Icons.content_copy_rounded,
                      color: Color(0xFF3C7CAB),
                    ),
                    title: const Text(
                      'Copy upload link automatically',
                      style: TextStyle(fontWeight: FontWeight.w500),
                    ),
                    subtitle: const Text('When an upload finishes'),
                    value: s.autoCopyLink,
                    onChanged: (v) => widget.controller
                        .updateSettings(s.copyWith(autoCopyLink: v)),
                  ),
                ),
              ],
            );

            return Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Row(
                      children: [
                        IconButton.filledTonal(
                          tooltip: 'Back (Esc)',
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
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      serverSection,
                                      notifySection,
                                      explorerSection,
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 20),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      appearanceSection,
                                      uploadsSection,
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                            children: [
                              serverSection,
                              appearanceSection,
                              uploadsSection,
                              notifySection,
                              explorerSection,
                            ],
                          ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
