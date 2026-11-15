import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../library/ducky_script.dart';
import '../library/library_item.dart';
import '../library/macro_step.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import 'library_editor.dart';

/// Opens the DuckyScript importer; returns the saved macro, if any.
Future<LibraryItem?> openDuckyImport(BuildContext context, {required int categoryId}) =>
    Navigator.of(context).push(
      MaterialPageRoute<LibraryItem>(
        fullscreenDialog: true,
        builder: (_) => DuckyImport(categoryId: categoryId),
      ),
    );

/// Turns a pasted or opened DuckyScript into a library macro. The parsed steps
/// are shown as you go, then open in the item editor; nothing is saved until
/// you save there, and nothing is ever played from here.
class DuckyImport extends StatefulWidget {
  final int categoryId;

  const DuckyImport({super.key, required this.categoryId});

  @override
  State<DuckyImport> createState() => _DuckyImportState();
}

class _DuckyImportState extends State<DuckyImport> {
  /// Bigger than any script worth importing; stops a wrong file being read in.
  static const _maxBytes = 256 * 1024;

  final _script = TextEditingController();
  String? _fileName;
  List<MacroStep>? _steps;
  String? _error;

  @override
  void initState() {
    super.initState();
    _script.addListener(_parse);
  }

  @override
  void dispose() {
    _script.dispose();
    super.dispose();
  }

  void _parse() {
    final text = _script.text;
    List<MacroStep>? steps;
    String? error;
    if (text.trim().isNotEmpty) {
      try {
        steps = DuckyScript.parse(text);
      } on DuckyScriptException catch (e) {
        error = e.message;
      }
    }
    setState(() {
      _steps = steps;
      _error = error;
    });
  }

  void _snack(String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return _snack('The phone clipboard has no text.');
    _fileName = null;
    _script.text = text;
  }

  Future<void> _open() async {
    final XFile? file;
    try {
      file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'DuckyScript',
            extensions: ['txt', 'ducky', 'duck'],
            uniformTypeIdentifiers: ['public.text', 'public.data'],
          ),
        ],
      );
    } on PlatformException catch (e) {
      return _snack('Couldn\'t open the file picker: ${e.message}');
    }
    if (file == null) return;
    if (await file.length() > _maxBytes) return _snack('That file is too big to be a script.');
    final String text;
    try {
      text = utf8.decode(await file.readAsBytes());
    } on FormatException {
      return _snack('That isn\'t a text file.');
    }
    _fileName = file.name;
    _script.text = text;
  }

  Future<void> _review() async {
    final steps = _steps;
    if (steps == null) return;
    final fromFile = _fileName?.replaceFirst(RegExp(r'\.[^.]*$'), '');
    final saved = await openLibraryEditor(
      context,
      LibraryItem(
        categoryId: widget.categoryId,
        name: DuckyScript.title(_script.text) ?? fromFile ?? '',
        kind: LibraryKind.macro,
        steps: steps,
        notes: _fileName == null ? 'Imported from DuckyScript' : 'Imported from $_fileName',
      ),
    );
    if (saved != null && mounted) Navigator.of(context).pop(saved);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final steps = _steps;

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'IMPORT DUCKYSCRIPT',
                leading: SquareIconButton(
                  tooltip: 'Cancel',
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.close),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: [
                    Text(
                      'STRING, STRINGLN, DELAY, DEFAULT_DELAY, REPEAT, REM and keys like '
                      'ENTER or GUI r. Anything else is refused.',
                      style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _paste,
                            icon: const Icon(Icons.content_paste, size: 16),
                            label: const Text('paste'),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _open,
                            icon: const Icon(Icons.folder_open, size: 16),
                            label: const Text('open file'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SectionLabel(_fileName == null ? 'Script' : 'Script · $_fileName'),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _script,
                      minLines: 6,
                      maxLines: 14,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: CbType.mono(13, scheme.onSurface),
                      decoration: const InputDecoration(hintText: 'GUI SPACE\nSTRINGLN Terminal'),
                    ),
                    const SizedBox(height: 16),
                    if (_error case final error?)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: scheme.error),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.error_outline, size: 18, color: scheme.error),
                            const SizedBox(width: 8),
                            Expanded(child: Text(error, style: CbType.mono(13, scheme.error))),
                          ],
                        ),
                      )
                    else if (steps != null) ...[
                      SectionLabel(
                        '${steps.length} ${steps.length == 1 ? 'step' : 'steps'} · review',
                      ),
                      const SizedBox(height: 6),
                      for (final (i, s) in steps.indexed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 32,
                                child: Text(
                                  '${i + 1}',
                                  style: CbType.heading(context, 11, scheme.onSurfaceVariant),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  s is TextStep ? _quoted(s.text) : s.label,
                                  style: CbType.mono(13, scheme.onSurface),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  border: Border(top: BorderSide(color: scheme.outlineVariant)),
                ),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: steps == null ? null : _review,
                  child: const Text('CONTINUE TO SAVE'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The whole text, with line breaks shown, so nothing hides in a long string.
  static String _quoted(String text) => '"${text.replaceAll('\n', '↵')}"';
}
