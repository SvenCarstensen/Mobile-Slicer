import 'package:plate_studio/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'studio_controller.dart';

class PrintJobDetails extends StatelessWidget {
  final PrintJob job;
  final bool acceptedImported;
  final ValueChanged<bool>? onAcceptImported;

  const PrintJobDetails(
    this.job, {
    super.key,
    this.acceptedImported = false,
    this.onAcceptImported,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        job.printerPreset,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      if (!job.imported && job.process.isNotEmpty) Text(job.process),
      if (!job.imported && job.materials.isNotEmpty) Text(job.materials),
      if (!job.imported && job.layerHeight.isNotEmpty)
        Text(context.tr('Layer height: {0} mm', [job.layerHeight])),
      const SizedBox(height: 4),
      Text(job.destination),
      const SizedBox(height: 8),
      Text(context.tr('File: {0}', [job.fileName])),
      Text(
        job.imported
            ? context.tr('Imported G-code')
            : job.importedProjectProfile
            ? context.tr('Sliced with settings from an imported project')
            : context.tr('Sliced in Mobile Slicer'),
      ),
      if (job.requiresCompatibilityApproval && onAcceptImported != null)
        CheckboxListTile(
          key: const Key('print-accept-imported'),
          contentPadding: EdgeInsets.zero,
          value: acceptedImported,
          onChanged: (value) => onAcceptImported!(value ?? false),
          title: Text(
            job.imported
                ? context.tr(
                    'I checked that this imported G-code was prepared for this printer.',
                  )
                : context.tr(
                    'I checked that the imported project settings match this printer.',
                  ),
          ),
        ),
    ],
  );
}
