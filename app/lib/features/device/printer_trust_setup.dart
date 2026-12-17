import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../services/bambu/printer_trust.dart';

class PrinterTrustSetup extends StatefulWidget {
  const PrinterTrustSetup({super.key});

  @override
  State<PrinterTrustSetup> createState() => _PrinterTrustSetupState();
}

class _PrinterTrustSetupState extends State<PrinterTrustSetup> {
  bool _ready = false;
  bool _busy = true;
  bool _failed = false;
  final _trust = PrinterTrust.instance;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      await _trust.load();
      _ready = true;
    } catch (_) {
      _ready = false;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _setup({required bool offline}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      if (offline) {
        final file = await openFile(
          acceptedTypeGroups: const [
            XTypeGroup(
              label: 'PEM',
              extensions: ['cer', 'pem'],
              uniformTypeIdentifiers: ['public.data'],
            ),
          ],
        );
        if (file == null) return;
        await _trust.install(file.openRead());
      } else {
        await _trust.download();
      }
      _ready = true;
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: _ready
        ? Text(context.tr('Printer certificates verified.'))
        : _busy
        ? const LinearProgressIndicator()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr(
                  'For secure LAN access, download Bambu Lab’s public printer certificates from GitHub once or import printer.cer from Files.',
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.tonal(
                    key: const Key('printer-trust-download'),
                    onPressed: () => _setup(offline: false),
                    child: Text(context.tr('Download certificates')),
                  ),
                  OutlinedButton(
                    key: const Key('printer-trust-import'),
                    onPressed: () => _setup(offline: true),
                    child: Text(context.tr('Import file')),
                  ),
                ],
              ),
              if (_failed)
                Text(
                  context.tr(
                    'Could not verify certificates. Check your connection or use the original printer.cer file.',
                  ),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
  );
}
