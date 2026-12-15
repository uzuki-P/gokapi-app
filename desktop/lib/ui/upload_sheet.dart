import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/pairing.dart';
import '../state/app_controller.dart';
import 'expressive.dart';

Future<void> showUploadSheet(
  BuildContext context,
  AppController controller, {
  List<File> initialFiles = const [],
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 540),
    builder: (ctx) => _UploadSheet(
      controller: controller,
      initialFiles: initialFiles,
    ),
  );
}

class _UploadSheet extends StatefulWidget {
  const _UploadSheet({
    required this.controller,
    this.initialFiles = const [],
  });
  final AppController controller;
  final List<File> initialFiles;

  @override
  State<_UploadSheet> createState() => _UploadSheetState();
}

class _UploadSheetState extends State<_UploadSheet> {
  final List<File> _picked = [];
  late int _expiryDays;
  late int _downloads;
  final TextEditingController _passwordController = TextEditingController();
  bool _uploading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _picked.addAll(widget.initialFiles);
    _expiryDays = widget.controller.settings.uploadExpiryDays;
    _downloads = widget.controller.settings.uploadDownloads;
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    final res = await FilePicker.pickFiles(allowMultiple: true);
    if (res == null) return;
    setState(() {
      for (final f in res.files) {
        if (f.path != null && !_picked.any((e) => e.path == f.path)) {
          _picked.add(File(f.path!));
        }
      }
      _error = null;
    });
  }

  Future<void> _startUpload() async {
    if (_picked.isEmpty) return;
    final pw = _passwordController.text;
    try {
      validatePassword(pw);
    } catch (e) {
      setState(() => _error = e.toString());
      return;
    }
    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      final uploaded = await widget.controller.uploadFiles(
        localFiles: List.of(_picked),
        options: UploadOptions(
          expiryDays: _expiryDays,
          downloads: _downloads,
          password: pw,
        ),
      );
      if (!mounted) return;
      final creds = widget.controller.credentials;
      if (widget.controller.settings.autoCopyLink &&
          creds != null &&
          uploaded.isNotEmpty) {
        final links = uploaded
            .map((f) => f.link(creds.serverUrl, imageHotlink: f.isImage))
            .join('\n');
        await Clipboard.setData(ClipboardData(text: links));
      }
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uploaded.length == 1
                ? 'Uploaded ${uploaded.first.name}${widget.controller.settings.autoCopyLink ? ' (link copied)' : ''}'
                : 'Uploaded ${uploaded.length} files${widget.controller.settings.autoCopyLink ? ' (links copied)' : ''}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final progress = widget.controller.activeUpload;
        return Padding(
          padding: EdgeInsets.fromLTRB(22, 4, 22, 22 + bottomInset),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Upload files',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w800,
                      ),
                ),
                const SizedBox(height: 14),
                FilledButton.tonalIcon(
                  onPressed: _uploading ? null : _pickFiles,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(
                    _picked.isEmpty
                        ? 'Choose files'
                        : 'Add more files (${_picked.length} selected)',
                  ),
                ),
                if (_picked.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (var i = 0; i < _picked.length; i++) ...[
                    if (i > 0) const SizedBox(height: kSegmentGap),
                    Material(
                      color: cs.surfaceContainerHigh,
                      borderRadius: segmentBorderRadius(i, _picked.length),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                        child: Row(
                          children: [
                            Icon(
                              Icons.insert_drive_file_outlined,
                              size: 18,
                              color: cs.primary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _picked[i].uri.pathSegments.last,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            if (!_uploading)
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () =>
                                    setState(() => _picked.removeAt(i)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 16),
                Text(
                  'Expiry',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 8),
                ConnectedChoiceRow<int>(
                  options: const [
                    ChoiceOption(value: 1, label: '1d'),
                    ChoiceOption(value: 7, label: '7d'),
                    ChoiceOption(value: 30, label: '30d'),
                    ChoiceOption(value: 0, label: 'Never'),
                  ],
                  selected: _expiryDays,
                  onSelect: _uploading
                      ? (_) {}
                      : (d) => setState(() => _expiryDays = d),
                ),
                const SizedBox(height: 14),
                Text(
                  'Allowed downloads',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 8),
                ConnectedChoiceRow<int>(
                  options: const [
                    ChoiceOption(value: 0, label: 'Unlimited'),
                    ChoiceOption(value: 1, label: '1'),
                    ChoiceOption(value: 5, label: '5'),
                    ChoiceOption(value: 10, label: '10'),
                  ],
                  selected: _downloads,
                  onSelect: _uploading
                      ? (_) {}
                      : (d) => setState(() => _downloads = d),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _passwordController,
                  enabled: !_uploading,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'Optional download password',
                    filled: true,
                    fillColor: cs.surfaceContainerHigh,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                if (progress != null) ...[
                  const SizedBox(height: 16),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: progress.fraction,
                      minHeight: 6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Uploading ${progress.label} (${formatBytes(progress.doneBytes)} / ${formatBytes(progress.totalBytes)})',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: cs.error)),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed:
                        (_uploading || _picked.isEmpty) ? null : _startUpload,
                    icon: const Icon(Icons.upload_rounded),
                    label: Text(_uploading ? 'Uploading...' : 'Upload'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
