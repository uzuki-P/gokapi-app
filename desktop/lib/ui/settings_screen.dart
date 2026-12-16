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
        _statusMessage = 'Saved server settings.';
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
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (clip?.text != null && clip!.text!.contains('/pair#')) {
      linkController.text = clip.text!.trim();
    }
    if (!mounted) {
      linkController.dispose();
      return;
    }
    final pasted = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste pairing link'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: linkController,
            autofocus: true,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(
              hintText: 'https://files.example.ts.net/pair#...',
              filled: true,
              fillColor: Theme.of(ctx).colorScheme.surfaceContainerHighest,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, linkController.text),
            child: const Text('Pair device'),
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
        _statusMessage = 'Paired for "${parsed.device}". Checking connection...';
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

  InputDecoration _fieldDecoration(
    ColorScheme cs, {
    required String label,
    String? hint,
    String? helper,
    Widget? suffix,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      helperMaxLines: 2,
      filled: true,
      fillColor: cs.surfaceContainerHigh,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: cs.primary, width: 1.5),
      ),
      suffixIcon: suffix,
    );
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
                  borderRadius: BorderRadius.circular(28),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            ScallopedBadge(
                              size: 44,
                              color: cs.primary.withValues(alpha: 0.16),
                              child: Icon(
                                Icons.dns_outlined,
                                size: 22,
                                color: cs.primary,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Gokapi connection',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Connect over Tailscale, or pair for remote relay access.',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: cs.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        TextField(
                          controller: _urlController,
                          enabled: !_testing,
                          decoration: _fieldDecoration(
                            cs,
                            label: 'Server URL',
                            hint: 'https://files.example.ts.net',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _keyController,
                          enabled: !_testing,
                          obscureText: !_showApiKey,
                          decoration: _fieldDecoration(
                            cs,
                            label: 'API key',
                            helper: Platform.isWindows
                                ? 'Encrypted for your Windows account. Test connection also saves.'
                                : 'Stored in a file only your user can read. Test connection also saves.',
                            suffix: IconButton(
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
                        const SizedBox(height: 14),
                        // Remote Access (Relay) sub-box matching KMP RemoteAccess
                        Material(
                          color: cs.surfaceContainer,
                          borderRadius: BorderRadius.circular(18),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _relay != null
                                      ? Icons.cloud_done_outlined
                                      : Icons.qr_code_2_rounded,
                                  size: 20,
                                  color: _relay != null
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Remote access (Relay)',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                                fontWeight: FontWeight.w600),
                                      ),
                                      Text(
                                        _relay != null
                                            ? 'Active via ${hostOf(_relay!.url)}'
                                            : 'Pair a link to reach Gokapi off Tailscale',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                                color: cs.onSurfaceVariant),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (_relay != null)
                                  TextButton(
                                    onPressed: _testing
                                        ? null
                                        : () => setState(() => _relay = null),
                                    child: const Text('Turn off'),
                                  )
                                else
                                  FilledButton.tonal(
                                    onPressed:
                                        _testing ? null : _pastePairingLink,
                                    child: const Text('Paste link'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        // KMP button row: tonal Save + Expanded primary Test connection
                        Row(
                          children: [
                            ExpressiveHoverScale(
                              hoverScale: 0.96,
                              pressScale: 0.92,
                              child: SizedBox(
                                height: 46,
                                child: FilledButton.tonal(
                                  onPressed: _testing ? null : _saveOnly,
                                  child: const Text('Save'),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: ExpressiveHoverScale(
                                hoverScale: 0.98,
                                pressScale: 0.95,
                                child: SizedBox(
                                  height: 46,
                                  child: FilledButton(
                                    onPressed: _testing ? null : _testAndSave,
                                    child: Text(
                                      _testing
                                          ? 'Checking...'
                                          : 'Test connection',
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_testing) ...[
                          const SizedBox(height: 14),
                          const WavyLinearProgressIndicator(),
                        ],
                        if (_statusMessage != null) ...[
                          const SizedBox(height: 14),
                          Material(
                            color: _statusIsError
                                ? cs.errorContainer
                                : cs.secondaryContainer,
                            borderRadius: BorderRadius.circular(16),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                children: [
                                  Icon(
                                    _statusIsError
                                        ? Icons.error_outline_rounded
                                        : Icons.check_circle_outline_rounded,
                                    size: 20,
                                    color: _statusIsError
                                        ? cs.onErrorContainer
                                        : cs.onSecondaryContainer,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      _statusMessage!,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: _statusIsError
                                                ? cs.onErrorContainer
                                                : cs.onSecondaryContainer,
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (widget.controller.credentials != null) ...[
                          const SizedBox(height: 10),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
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
                              icon: const Icon(Icons.logout_rounded, size: 18),
                              label: const Text('Disconnect'),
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
                              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                                  decoration: _fieldDecoration(
                                    cs,
                                    label: 'ntfy topic URL',
                                    hint:
                                        'https://ntfy.example.ts.net/gokapi-uploads',
                                  ),
                                  onSubmitted: (v) =>
                                      widget.controller.updateSettings(
                                    s.copyWith(ntfyUrl: v.trim()),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: FilledButton.tonal(
                                    onPressed: () =>
                                        widget.controller.updateSettings(
                                      s.copyWith(
                                        ntfyUrl: _ntfyController.text.trim(),
                                      ),
                                    ),
                                    child: const Text('Apply ntfy topic'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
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
                        alignment: WrapAlignment.center,
                        spacing: 10,
                        runSpacing: 10,
                        children: kSeedSwatchesHex.map((hex) {
                          final selected =
                              s.userSeedHex.toUpperCase() == hex.toUpperCase();
                          final color = parseHexColor(hex);
                          return ExpressiveHoverScale(
                            hoverScale: 0.92,
                            pressScale: 0.86,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(24),
                              onTap: () => widget.controller
                                  .updateSettings(s.copyWith(userSeedHex: hex)),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: color,
                                  borderRadius: BorderRadius.circular(
                                    selected ? 14 : 21,
                                  ),
                                  border: selected
                                      ? Border.all(
                                          color: cs.onSurface,
                                          width: 2.5,
                                        )
                                      : null,
                                ),
                                child: selected
                                    ? const Icon(
                                        Icons.check_rounded,
                                        size: 20,
                                        color: Colors.white,
                                      )
                                    : null,
                              ),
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
                            ChoiceOption(value: 1, label: '1 day'),
                            ChoiceOption(value: 7, label: '7 days'),
                            ChoiceOption(value: 30, label: '30 days'),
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
                          decoration: _fieldDecoration(
                            cs,
                            label: 'Default allowed downloads',
                            helper: '0 means unlimited',
                            suffix: limitChanged
                                ? Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: IconButton.filled(
                                      tooltip: 'Save download limit',
                                      icon: const Icon(Icons.check, size: 18),
                                      onPressed: () {
                                        widget.controller.updateSettings(
                                          s.copyWith(
                                            uploadDownloads: parsedLimit,
                                          ),
                                        );
                                      },
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: kSegmentGap),
                Material(
                  color: cs.surfaceContainerLow,
                  borderRadius: segmentBorderRadius(1, 2),
                  clipBehavior: Clip.antiAlias,
                  child: SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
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

            final desktopRowCount = Platform.isWindows ? 2 : 1;
            final desktopSection = isDesktop
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const GroupLabel('Desktop'),
                      Material(
                        color: cs.surfaceContainerLow,
                        borderRadius: segmentBorderRadius(0, desktopRowCount),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          leading: const SettingsIconBadge(
                            icon: Icons.system_update_alt_rounded,
                            color: Color(0xFF7B6A9E),
                          ),
                          title: const Text(
                            'Keep running in the tray',
                            style: TextStyle(fontWeight: FontWeight.w500),
                          ),
                          subtitle: Text(
                            Platform.isWindows
                                ? 'Closing hides to the tray and trims RAM (~0.2 MB). Quit from the tray menu.'
                                : 'Closing hides to the tray. Quit from the tray menu.',
                          ),
                        ),
                      ),
                      if (Platform.isWindows) ...[
                        const SizedBox(height: kSegmentGap),
                        Material(
                          color: cs.surfaceContainerLow,
                          borderRadius: segmentBorderRadius(1, desktopRowCount),
                          clipBehavior: Clip.antiAlias,
                          child: SwitchListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 6,
                            ),
                            secondary: const SettingsIconBadge(
                              icon: Icons.mouse_outlined,
                              color: Color(0xFF3C7CAB),
                            ),
                            title: const Text(
                              "Show in Explorer's right-click menu",
                              style: TextStyle(fontWeight: FontWeight.w500),
                            ),
                            subtitle: const Text(
                              'Upload to Gokapi under Show more options on Windows 11. Turn off before uninstalling.',
                            ),
                            value: widget.controller.explorerMenuEnabled,
                            onChanged: (v) async {
                              try {
                                await widget.controller
                                    .setExplorerMenuEnabled(v);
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
                    ],
                  )
                : const SizedBox.shrink();

            return Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1240),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
                        child: Row(
                          children: [
                            ExpressiveHoverScale(
                              hoverScale: 0.94,
                              pressScale: 0.88,
                              child: IconButton.filledTonal(
                                tooltip: 'Back (Esc)',
                                onPressed: widget.onBack,
                                icon: const Icon(Icons.arrow_back_rounded,
                                    size: 20),
                              ),
                            ),
                            const SizedBox(width: 14),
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
                    ),
                  ),
                  Expanded(
                    child: Scrollbar(
                      interactive: true,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isWide ? 1240 : 760,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (isWide)
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            serverSection,
                                            notifySection,
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 24),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            appearanceSection,
                                            uploadsSection,
                                            desktopSection,
                                          ],
                                        ),
                                      ),
                                    ],
                                  )
                                else ...[
                                  serverSection,
                                  appearanceSection,
                                  uploadsSection,
                                  notifySection,
                                  desktopSection,
                                ],
                                const SizedBox(height: 28),
                                Text(
                                  'Files - Gokapi Desktop (Flutter)',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelMedium
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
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
