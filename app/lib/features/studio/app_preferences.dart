import 'dart:convert';
import 'dart:io';
import '../../store_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../l10n/language.dart';
import '../../l10n/strings.dart';
import '../../services/slicer_engine.dart';
import 'slicing_server_preferences.dart';
import 'studio_icon.dart';

const appVersion = '0.4.2 (17)';

Future<void> showPreferences(
  BuildContext context, {
  bool info = false,
  bool server = false,
}) => showDialog<void>(
  context: context,
  builder: (_) => _Preferences(initialTab: server ? 1 : (info ? 2 : 0)),
);

class _Preferences extends StatefulWidget {
  final int initialTab;
  const _Preferences({required this.initialTab});
  @override
  State<_Preferences> createState() => _PreferencesState();
}

class _PreferencesState extends State<_Preferences> {
  bool saving = false;
  bool failed = false;
  late final version = _engineVersion();

  Future<String> _engineVersion() async {
    // Prefer the loaded library. Even a failed engine initialization should
    // leave the packaged OrcaSlicer version available for support requests.
    if (storeClient) return '2.5.4';
    if (!Platform.isIOS) {
      try {
        final match = RegExp(
          r'^OrcaSlicer ([^ ]+)',
        ).firstMatch(SlicerEngine().version);
        if (match != null) return match[1]!;
      } on ArgumentError {
        // The native library or version symbol could not be resolved.
      }
    }
    final source = await rootBundle.loadString('assets/profiles/sources.json');
    return jsonDecode(source)['version'] as String;
  }

  Future<void> choose(String? language) async {
    if (saving) return;
    final preference = LanguageScope.of(context);
    setState(() {
      saving = true;
      failed = false;
    });
    try {
      await preference.select(language);
    } on Exception {
      failed = true;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preference = LanguageScope.of(context);
    return Dialog(
      clipBehavior: Clip.antiAlias,
      backgroundColor: studioPanel,
      child: SizedBox(
        width: 490,
        height: 465,
        child: DefaultTabController(
          length: 3,
          initialIndex: widget.initialTab,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 6, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.tr('Settings'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      tooltip: context.tr('Close'),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  Tab(
                    key: const Key('preferences-language'),
                    text: context.tr('Language'),
                  ),
                  Tab(
                    key: const Key('preferences-slicing-server'),
                    text: context.tr('Slicing server'),
                  ),
                  Tab(
                    key: const Key('preferences-info'),
                    text: context.tr('Info'),
                  ),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    ListView(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      children: [
                        for (final code in <String?>[
                          null,
                          ...supportedLanguages,
                        ])
                          ListTile(
                            key: Key('language-${code ?? 'system'}'),
                            leading: Icon(
                              code == null ? Icons.language : Icons.translate,
                              size: 20,
                            ),
                            title: Text(
                              code == null
                                  ? context.tr('Device language')
                                  : languageNames[code]!,
                            ),
                            trailing: preference.value == code
                                ? const Icon(
                                    Icons.check_rounded,
                                    color: studioAccent,
                                  )
                                : null,
                            selected: preference.value == code,
                            selectedColor: studioAccent,
                            enabled: !saving,
                            onTap: () => choose(code),
                          ),
                        if (failed)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              context.tr(
                                'Could not save your language choice.',
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SlicingServerPreferences(),
                    ListView(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                      children: [
                        Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.asset(
                                'assets/icons/brand/mobile_slicer_icon.png',
                                width: 54,
                                height: 54,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Mobile Slicer',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                  const Text(
                                    appVersion,
                                    style: TextStyle(color: Colors.white70),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          context.tr('Slicing engine'),
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        FutureBuilder<String>(
                          future: version,
                          builder: (_, snapshot) => Text(
                            'OrcaSlicer ${snapshot.data ?? '…'}',
                            key: const Key('engine-version'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 17,
                              color: studioAccent,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          context.tr(
                            'Thank you to the OrcaSlicer community for building the open-source slicing engine and sharing printer profiles, translations and expertise.',
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          context.tr(
                            'Mobile Slicer is an independent project. It is not an official product of OrcaSlicer or Bambu Lab.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () => showLicensePage(
                            context: context,
                            applicationName: 'Mobile Slicer',
                            applicationVersion: appVersion,
                            applicationLegalese: storeClient
                                ? 'Mobile Slicer · MIT\nOrcaSlicer Server · AGPL-3.0'
                                : 'Mobile Slicer Community · AGPL-3.0',
                          ),
                          icon: const Icon(
                            Icons.description_outlined,
                            size: 18,
                          ),
                          label: Text(context.tr('Open-source licenses')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
