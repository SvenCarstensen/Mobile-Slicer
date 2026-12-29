import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../l10n/strings.dart';
import '../../services/remote_engine.dart';
import '../../services/slicing_server_settings.dart';
import 'slicing_server_pairing_dialog.dart';

class SlicingServerPreferences extends StatefulWidget {
  const SlicingServerPreferences({
    super.key,
    this.settings,
    this.probe = RemoteEngine.probe,
  });

  final SlicingServerSettings? settings;
  final Future<String> Function(SlicingServerConfig) probe;

  @override
  State<SlicingServerPreferences> createState() =>
      _SlicingServerPreferencesState();
}

class _SlicingServerPreferencesState extends State<SlicingServerPreferences>
    with AutomaticKeepAliveClientMixin {
  late final _settings = widget.settings ?? SlicingServerSettings.instance;
  final _endpoint = TextEditingController();
  final _token = TextEditingController();
  Uri? _draftOrigin;
  bool _useRemote = false;
  bool _allowHttp = false;
  bool _manualSetup = false;
  bool _busy = true;
  String? _message;
  bool _error = false;

  @override
  bool get wantKeepAlive => true;

  bool get _supportsPairing =>
      _settings.requiredRemote || defaultTargetPlatform == TargetPlatform.iOS;

  Uri? get _origin => SlicingServerConfig.parseEndpoint(
    _endpoint.text,
    allowInsecureHttp: _allowHttp,
  );

  SlicingServerConfig? get _pairedConfig {
    final saved = _settings.config;
    return _supportsPairing && saved?.identity != null ? saved : null;
  }

  SlicingServerConfig? get _sameOriginConfig {
    if (_pairedConfig != null) return null;
    final saved = _settings.config;
    return saved?.endpoint == _origin ? saved : null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _settings.load();
    if (!mounted) return;
    setState(() {
      _readSettings();
      _busy = false;
      if (_settings.storageUnavailable) {
        _message = 'Could not read the protected server settings.';
        _error = true;
      }
    });
  }

  void _readSettings() {
    final saved = _pairedConfig == null ? _settings.config : null;
    _useRemote = _settings.useRemote;
    _manualSetup = false;
    _allowHttp = saved?.allowInsecureHttp ?? false;
    _endpoint.text = saved?.endpoint.toString() ?? '';
    _token.clear();
    _draftOrigin = _origin;
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _token.dispose();
    super.dispose();
  }

  void _edit(VoidCallback change) {
    setState(() {
      change();
      _message = null;
      final origin = _origin;
      if (origin != _draftOrigin) {
        _draftOrigin = origin;
        _token.clear();
      }
    });
  }

  SlicingServerConfig? _validatedConfig() {
    final endpoint = _origin;
    if (endpoint == null) {
      _showMessage(
        _allowHttp
            ? 'Enter an HTTPS origin or an HTTP origin with a private IPv4 or loopback address.'
            : 'Enter an HTTPS origin with the host and optional port.',
        error: true,
      );
      return null;
    }
    final saved = _sameOriginConfig;
    if (_token.text.isEmpty &&
        saved != null &&
        saved.allowInsecureHttp == _allowHttp) {
      return saved;
    }
    final token = _token.text.isEmpty ? saved?.token : _token.text;
    if (token == null || !SlicingServerConfig.isValidToken(token)) {
      _showMessage(
        'Enter a token of 32 to 256 letters, digits, hyphens or underscores.',
        error: true,
      );
      return null;
    }
    return SlicingServerConfig(
      endpoint: endpoint,
      token: token,
      allowInsecureHttp: _allowHttp,
      identity: saved?.identity,
    );
  }

  void _showMessage(String message, {required bool error}) {
    setState(() {
      _message = message;
      _error = error;
    });
  }

  Future<void> _run(
    Future<void> Function() task, {
    required String success,
    required String failure,
    bool refresh = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await task();
      if (!mounted) return;
      if (refresh) _readSettings();
      _showMessage(success, error: false);
    } catch (_) {
      if (mounted) _showMessage(failure, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _testConnection() {
    final paired = _manualSetup ? null : _pairedConfig;
    final config = paired ?? _validatedConfig();
    if (config == null) return;
    _run(
      () async {
        await widget.probe(config);
      },
      success: 'Connected to the slicing server.',
      failure: paired == null
          ? 'Could not connect to the slicing server. Check the URL and token.'
          : 'Could not verify or reach this computer.',
    );
  }

  void _save() {
    if (_useRemote) {
      final config =
          (_manualSetup ? null : _pairedConfig) ?? _validatedConfig();
      if (config == null) return;
      _run(
        () => _settings.save(config),
        success: 'Slicing server settings saved.',
        failure: 'Could not save the protected server settings.',
        refresh: true,
      );
    } else {
      _useOnDevice();
    }
  }

  void _useOnDevice() => _run(
    _settings.useOnDevice,
    success: 'Slicing on this device is selected.',
    failure: 'Could not save the protected server settings.',
    refresh: true,
  );

  void _forget() => _run(
    _settings.forget,
    success: 'Slicing server settings removed.',
    failure: 'Could not remove the protected server settings.',
    refresh: true,
  );

  Future<void> _pair() async {
    final paired = await showSlicingServerPairing(context, _settings);
    if (!mounted || !paired) return;
    _readSettings();
    _showMessage('Computer paired.', error: false);
  }

  void _startManualSetup() => setState(() {
    _manualSetup = true;
    _useRemote = true;
    _message = null;
  });

  void _cancelManualSetup() => setState(() {
    _readSettings();
    _message = null;
  });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final saved = _settings.config;
    final paired = _pairedConfig;
    final showManualForm = paired == null || _manualSetup;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      children: [
        Text(
          context.tr(
            'When you use a self-hosted slicing server, Mobile Slicer sends models and print settings to that server for slicing.',
          ),
        ),
        if (_settings.requiredRemote) ...[
          const SizedBox(height: 8),
          Text(
            context.tr(
              'On iPad, the server is required and also handles workspace imports, model editing and project operations.',
            ),
          ),
        ] else ...[
          if (_supportsPairing) ...[
            const SizedBox(height: 8),
            Text(
              context.tr(
                'Slicing runs on this iPad by default. When you select a server, it also handles model imports, editing and project operations.',
              ),
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('Use a self-hosted slicing server')),
            value: _useRemote,
            onChanged: _busy
                ? null
                : (value) => _edit(() => _useRemote = value),
          ),
        ],
        if (_supportsPairing) ...[
          const SizedBox(height: 8),
          if (paired?.identity case final identity?)
            Text(context.tr('Paired with {0}', [identity.name])),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : _pair,
                icon: const Icon(Icons.computer_outlined),
                label: Text(context.tr('Find a computer')),
              ),
              if (!showManualForm)
                TextButton(
                  onPressed: _busy ? null : _startManualSetup,
                  child: Text(context.tr('Manual server setup')),
                ),
              if (!_settings.requiredRemote && _settings.useRemote)
                TextButton(
                  key: const Key('select-on-device-slicing'),
                  onPressed: _busy ? null : _useOnDevice,
                  child: Text(context.tr('Use on-device slicing')),
                ),
            ],
          ),
        ],
        if (_useRemote && showManualForm) ...[
          const SizedBox(height: 14),
          TextField(
            key: const Key('slicing-server-url'),
            controller: _endpoint,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            enableSuggestions: false,
            autocorrect: false,
            onChanged: (_) => _edit(() {}),
            decoration: InputDecoration(
              labelText: context.tr('Server URL'),
              hintText: 'https://slicer.example.com:8443',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('slicing-server-token'),
            controller: _token,
            enabled: !_busy,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.visiblePassword,
            onChanged: (_) => setState(() => _message = null),
            decoration: InputDecoration(
              labelText: context.tr('Access token'),
              hintText: _sameOriginConfig == null
                  ? null
                  : context.tr('Saved token is kept if left blank'),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('Allow unencrypted HTTP to a local IP')),
            subtitle: Text(
              context.tr(
                'HTTP sends the token, models and settings without encryption. Use a private IPv4 or loopback address.',
              ),
            ),
            value: _allowHttp,
            onChanged: _busy
                ? null
                : (value) => _edit(() => _allowHttp = value),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (saved != null || _settings.storageUnavailable)
              TextButton(
                onPressed: _busy ? null : _forget,
                child: Text(context.tr('Forget server')),
              ),
            if (_useRemote)
              OutlinedButton(
                onPressed: _busy ? null : _testConnection,
                child: Text(context.tr('Test connection')),
              ),
            if (_manualSetup)
              TextButton(
                onPressed: _busy ? null : _cancelManualSetup,
                child: Text(context.tr('Cancel')),
              ),
            if ((_useRemote && showManualForm) ||
                _useRemote != _settings.useRemote ||
                !_supportsPairing)
              FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(context.tr('Save')),
              ),
          ],
        ),
        if (_busy) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
        if (_message case final message?) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              context.tr(message),
              style: _error
                  ? TextStyle(color: Theme.of(context).colorScheme.error)
                  : null,
            ),
          ),
        ],
        if (saved != null) ...[
          const SizedBox(height: 14),
          Text(
            context.tr('Server source code (AGPL)'),
            style: Theme.of(context).textTheme.labelMedium,
          ),
          SelectableText(saved.endpoint.replace(path: '/v1/source').toString()),
        ],
      ],
    );
  }
}
