import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/pairing.dart';
import '../state/app_controller.dart';
import 'expressive.dart';

/// Opens the native file picker first (matching KMP desktop), then shows the
/// Upload dialog if files were chosen.
Future<void> pickAndUploadFiles(
  BuildContext context,
  AppController controller,
) async {
  final res = await FilePicker.pickFiles(allowMultiple: true);
  if (res == null || !context.mounted) return;
  final picked = <File>[];
  for (final f in res.files) {
    if (f.path != null) picked.add(File(f.path!));
  }
  if (picked.isEmpty) return;
  await showUploadDialog(context, controller, initialFiles: picked);
}

/// Centered Material 3 Expressive upload dialog (closes immediately on submit
/// and runs uploads in the background with live progress cards in the file list).
Future<void> showUploadDialog(
  BuildContext context,
  AppController controller, {
  List<File> initialFiles = const [],
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _UploadDialog(
      controller: controller,
      initialFiles: initialFiles,
    ),
  );
}

class _UploadDialog extends StatefulWidget {
  const _UploadDialog({
    required this.controller,
    this.initialFiles = const [],
  });

  final AppController controller;
  final List<File> initialFiles;

  @override
  State<_UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends State<_UploadDialog> {
  final List<File> _picked = [];
  late int _expiryDays;
  late int _downloads;
  final TextEditingController _passwordController = TextEditingController();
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

  Future<void> _addMoreFiles() async {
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

  void _submit() {
    if (_picked.isEmpty) return;
    final pw = _passwordController.text;
    try {
      validatePassword(pw);
    } catch (e) {
      setState(() => _error = e.toString());
      return;
    }

    final filesToUpload = List<File>.of(_picked);
    final options = UploadOptions(
      expiryDays: _expiryDays,
      downloads: _downloads,
      password: pw,
    );
    final ctrl = widget.controller;
    Navigator.of(context).pop();

    // Run non-blocking in the background so live Uploading cards show in the list.
    unawaited(() async {
      try {
        final uploaded = await ctrl.uploadFiles(
          localFiles: filesToUpload,
          options: options,
        );
        final creds = ctrl.credentials;
        if (ctrl.settings.autoCopyLink &&
            creds != null &&
            uploaded.isNotEmpty) {
          final links = uploaded
              .map((f) => f.link(creds.serverUrl, imageHotlink: f.isImage))
              .join('\n');
          await Clipboard.setData(ClipboardData(text: links));
        }
        ctrl.postNotice(
          uploaded.length == 1
              ? 'Uploaded ${uploaded.first.name}${ctrl.settings.autoCopyLink ? ' (link copied)' : ''}'
              : 'Uploaded ${uploaded.length} files${ctrl.settings.autoCopyLink ? ' (links copied)' : ''}',
        );
      } catch (e) {
        ctrl.postNotice('Upload failed: $e');
      }
    }());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return AlertDialog(
      title: Text(
        _picked.length == 1 ? 'Upload 1 file' : 'Upload ${_picked.length} files',
        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w800,
            ),
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_picked.isNotEmpty) ...[
                for (var i = 0; i < _picked.length; i++) ...[
                  if (i > 0) const SizedBox(height: kSegmentGap),
                  Material(
                    color: cs.surfaceContainer,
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
                              style: const TextStyle(fontWeight: FontWeight.w500),
                            ),
                          ),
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
                const SizedBox(height: 10),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _addMoreFiles,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add more files'),
                ),
              ),
              const SizedBox(height: 12),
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
                onSelect: (d) => setState(() => _expiryDays = d),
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
                onSelect: (d) => setState(() => _downloads = d),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _passwordController,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'Optional download password',
                  filled: true,
                  fillColor: cs.surfaceContainerHighest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: TextStyle(color: cs.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ExpressiveHoverScale(
          hoverScale: 0.96,
          pressScale: 0.92,
          child: FilledButton.icon(
            onPressed: _picked.isEmpty ? null : _submit,
            icon: const Icon(Icons.upload_rounded, size: 18),
            label: const Text('Upload'),
          ),
        ),
      ],
    );
  }
}
