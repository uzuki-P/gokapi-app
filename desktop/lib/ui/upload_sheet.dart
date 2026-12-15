import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/pairing.dart';
import '../state/app_controller.dart';

Future<void> showUploadSheet(
  BuildContext context,
  AppController controller, {
  List<File> initialFiles = const [],
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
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
        if (f.path != null) {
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
          padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Upload files',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _uploading ? null : _pickFiles,
                  icon: const Icon(Icons.add),
                  label: Text(
                    _picked.isEmpty
                        ? 'Choose files'
                        : 'Add more files (${_picked.length} selected)',
                  ),
                ),
                if (_picked.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ..._picked.asMap().entries.map(
                        (entry) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.insert_drive_file_outlined),
                          title: Text(
                            entry.value.uri.pathSegments.last,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: _uploading
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () =>
                                      setState(() => _picked.removeAt(entry.key)),
                                ),
                        ),
                      ),
                ],
                const SizedBox(height: 12),
                Text('Expiry', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 1, label: Text('1d')),
                    ButtonSegment(value: 7, label: Text('7d')),
                    ButtonSegment(value: 30, label: Text('30d')),
                    ButtonSegment(value: 0, label: Text('Never')),
                  ],
                  selected: {_expiryDays},
                  onSelectionChanged: _uploading
                      ? null
                      : (s) => setState(() => _expiryDays = s.first),
                ),
                const SizedBox(height: 12),
                Text('Allowed downloads',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Unlimited')),
                    ButtonSegment(value: 1, label: Text('1')),
                    ButtonSegment(value: 5, label: Text('5')),
                    ButtonSegment(value: 10, label: Text('10')),
                  ],
                  selected: {_downloads},
                  onSelectionChanged: _uploading
                      ? null
                      : (s) => setState(() => _downloads = s.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _passwordController,
                  enabled: !_uploading,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Optional download password',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (progress != null) ...[
                  const SizedBox(height: 16),
                  LinearProgressIndicator(value: progress.fraction),
                  const SizedBox(height: 6),
                  Text(
                    'Uploading ${progress.label} (${formatBytes(progress.doneBytes)} / ${formatBytes(progress.totalBytes)})',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: cs.error)),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed:
                      (_uploading || _picked.isEmpty) ? null : _startUpload,
                  icon: const Icon(Icons.upload),
                  label: Text(_uploading ? 'Uploading...' : 'Upload'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
